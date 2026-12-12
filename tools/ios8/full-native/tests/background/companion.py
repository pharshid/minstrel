#!/usr/bin/env python3
"""Install or remove one temporary Minstrel Checks timer on a paired USB iPad."""
import argparse
import asyncio
import hashlib
from io import BytesIO
import json
import os
from pathlib import Path, PurePosixPath
import plistlib
import re
import stat
import sys
from zipfile import ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import minstrel_usb


BUNDLE = "local.dev.minstreltext.validation.returner"
NAME = "MinstrelReturner"
APP = {"CFBundleIdentifier": BUNDLE, "CFBundleShortVersionString": minstrel_usb.VERSION,
       "CFBundleVersion": minstrel_usb.BUILD, "CFBundleExecutable": NAME}
LIMIT = 1024 * 1024


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def digest(value):
    return hashlib.sha256(value.encode("utf-8")).hexdigest()


def verify(ipa, sha256):
    with ipa.open("rb") as stream:
        data = stream.read(LIMIT + 1)
    require(len(data) <= LIMIT and hashlib.sha256(data).hexdigest() == sha256,
            "Expected the matching MinstrelReturner.ipa SHA-256.")
    root = "Payload/" + NAME + ".app/"
    with ZipFile(BytesIO(data)) as archive:
        require(sorted(archive.namelist()) == [root + "Info.plist", root + NAME]
                and sum(z.file_size for z in archive.infolist()) <= LIMIT
                and all(stat.S_ISREG(z.external_attr >> 16) for z in archive.infolist()),
                "Unexpected companion package contents.")
        info = plistlib.loads(archive.read(root + "Info.plist"))
        expected = dict(APP, CFBundlePackageType="APPL", MinimumOSVersion="6.1", UIDeviceFamily=[2],
                        CFBundleURLTypes=[{"CFBundleURLName": BUNDLE, "CFBundleURLSchemes": ["minstrel371-away"]}])
        require(all(info.get(k) == v for k, v in expected.items())
                and not info.get("UIFileSharingEnabled") and not info.get("UIBackgroundModes"),
                f"Expected only the {minstrel_usb.VERSION} ({minstrel_usb.BUILD}) Minstrel Checks timer.")
        require(archive.read(root + NAME).startswith(bytes.fromhex("cefaedfe 0c000000 09000000 02000000")),
                "Expected an ARMv7 companion executable.")
    return data


def receipt_file(path, create):
    # Exclusive creation reserves the receipt before any change on the iPad.
    # Record only hashes of the device identifier and the installed bundle path.
    require(not path.is_symlink(), "Refusing a symbolic link as the receipt.")
    def opener(name, flags):
        flags |= getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
        return os.open(name, flags, 0o600)
    return open(path, "x+b" if create else "r+b", opener=opener)


def check_private(stream):
    attrs = os.fstat(stream.fileno())
    require(stat.S_ISREG(attrs.st_mode) and attrs.st_nlink == 1 and attrs.st_size <= 4096,
            "Expected a small private receipt file.")
    if os.name == "posix":
        require(attrs.st_uid == os.geteuid() and attrs.st_mode & 0o077 == 0,
                "The receipt must belong to this user and have mode 0600.")


def record(stream, base, state, fingerprint=None):
    value = dict(base, state=state, installation=fingerprint)
    stream.seek(0)
    stream.write((json.dumps(value, sort_keys=True) + "\n").encode())
    stream.truncate()
    stream.flush()
    os.fsync(stream.fileno())


async def lookup(usb):
    async with usb._services.installer(usb._device) as proxy:
        apps = await asyncio.wait_for(proxy.get_apps(application_type="User",
                                                     bundle_identifiers=[BUNDLE]), 30)
    require(isinstance(apps, dict), "No reliable application lookup result.")
    if BUNDLE not in apps:
        return None
    app = apps[BUNDLE]
    require(isinstance(app, dict) and all(app.get(k) == v for k, v in APP.items()),
            "An unexpected app occupies the timer bundle identifier. No change made.")
    path = PurePosixPath(app.get("Path") or "")
    require(path.is_absolute() and ".." not in path.parts and path.name == NAME + ".app"
            and re.fullmatch(r"[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}", path.parent.name),
            "Cannot identify the timer's installed application directory.")
    return digest(str(path))


async def run(args):
    require(args.action in ("install", "remove"), "Expected install or remove.")
    require(re.fullmatch(r"[0-9a-fA-F]{40}", args.udid), "Specify a paired iPad UDID.")
    require(re.fullmatch(r"[0-9a-fA-F]{64}", args.sha256), "Specify the companion IPA SHA-256.")
    sha256 = args.sha256.lower()
    base = dict(APP, device=digest(args.udid.lower()), sha256=sha256)
    installing = args.action == "install"
    data = verify(args.ipa, sha256) if installing else None
    async with minstrel_usb.connect(args.udid) as usb:
        require(usb.udid.lower() == args.udid.lower()
                and (usb.os.split(".")[:2] == ["6", "1"] or usb.os.startswith("8.")),
                "Expected the exact paired iOS 6.1 or 8 iPad.")
        existing = await lookup(usb)
        if installing:
            require(existing is None, "Refusing to replace an installed timer.")
        else:
            require(existing is not None, "No matching installed timer.")
        with receipt_file(args.receipt, installing) as receipt:
            check_private(receipt)
            if installing:
                record(receipt, base, "pending")
                async with usb._services.installer(usb._device) as proxy:
                    await asyncio.wait_for(proxy.install_from_bytes(data, cmd="Install"), 120)
                fingerprint = await lookup(usb)
                require(fingerprint, "Could not confirm the companion installation.")
                record(receipt, base, "installed", fingerprint)
            else:
                require(json.loads(receipt.read(4097)) == dict(base, state="installed", installation=existing),
                        "Receipt does not match this device, package and installed copy. No removal attempted.")
                async with usb._services.installer(usb._device) as proxy:
                    await asyncio.wait_for(proxy.uninstall(BUNDLE), 120)
                require(await lookup(usb) is None, "Companion removal could not be confirmed.")
                record(receipt, base, "removed", existing)


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    actions = parser.add_subparsers(dest="action", required=True)
    for action in ("install", "remove"):
        command = actions.add_parser(action, allow_abbrev=False)
        command.add_argument("--udid", required=True)
        command.add_argument("--sha256", required=True, help="SHA-256 of the companion IPA")
        command.add_argument("--receipt", type=Path, required=True, help="Private host receipt path")
        if action == "install":
            command.add_argument("--ipa", type=Path, required=True)
    args = parser.parse_args()
    try:
        asyncio.run(run(args))
    except Exception as error:
        parser.exit(1, f"Companion {args.action} failed. {type(error).__name__}: {error}\n")
    print("Timer installation confirmed." if args.action == "install" else "Timer removal confirmed.")


if __name__ == "__main__":
    main()
