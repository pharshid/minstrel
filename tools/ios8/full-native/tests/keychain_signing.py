#!/usr/bin/env python3
"""Development signing of Minstrel Checks only, using an existing Apple identity.

The signing step requires macOS and an authorized provisioning profile.
No credential, private key, profile, or device identifier is written to the
repository. A host pass does not certify installation on iOS 6.
"""
import argparse
import datetime as dt
import hashlib
import io
import json
from pathlib import Path
import plistlib
import re
import stat
import struct
import subprocess
import sys
import tempfile
import zipfile

from minstrel_usb import _verify_ipa

BUNDLE = "local.dev.minstreltext.validation"
ROOT = "Payload/NativeText.app/"
HEX40 = re.compile(r"[0-9a-fA-F]{40}")
PREFIX = re.compile(r"[A-Z0-9]{10}")


class SigningError(ValueError):
    pass


def require(condition, message):
    if not condition:
        raise SigningError(message)


def permits(pattern, identifier):
    """Match only exact identifiers and trailing-dot wildcard grants."""
    return isinstance(pattern, str) and (
        pattern == identifier or (
            pattern.endswith(".*") and pattern.count("*") == 1
            and identifier.startswith(pattern[:-1])
            and len(identifier) > len(pattern) - 1
        )
    )


def utc(value):
    require(isinstance(value, dt.datetime), "Missing profile date")
    return value.replace(tzinfo=dt.timezone.utc) if value.tzinfo is None else value.astimezone(dt.timezone.utc)


def expected_entitlements(profile, device, identity, now=None):
    """Derive the least-privilege app entitlements from a decoded profile."""
    now = now or dt.datetime.now(dt.timezone.utc)
    require(isinstance(profile, dict), "Expected a provisioning profile dictionary")
    require(isinstance(device, str) and HEX40.fullmatch(device), "Expected a legacy iPad device ID")
    require(isinstance(identity, str) and HEX40.fullmatch(identity), "Expected a signing certificate fingerprint")
    require(utc(profile.get("CreationDate")) <= now < utc(profile.get("ExpirationDate")),
            "Provisioning profile is not currently valid")
    require("ProvisionsAllDevices" not in profile or profile["ProvisionsAllDevices"] is False,
            "Expected device-restricted development provisioning")
    devices = profile.get("ProvisionedDevices")
    require(isinstance(devices, list) and any(isinstance(v, str) and v.lower() == device.lower() for v in devices),
            "Profile does not authorize the selected device")
    ent = profile.get("Entitlements")
    require(isinstance(ent, dict) and ent.get("get-task-allow") is True,
            "Expected development profile with debugger authorization")
    identifier = ent.get("application-identifier")
    require(isinstance(identifier, str) and "." in identifier,
            "Missing application identifier grant")
    prefix = identifier.split(".", 1)[0]
    prefixes = profile.get("ApplicationIdentifierPrefix")
    require(PREFIX.fullmatch(prefix) and isinstance(prefixes, list) and prefix in prefixes,
            "Application ID prefix is not authorized by the profile")
    exact = prefix + "." + BUNDLE
    require(permits(identifier, exact), "Profile does not authorize Minstrel Checks")
    groups = ent.get("keychain-access-groups")
    require(isinstance(groups, list) and any(permits(g, exact) for g in groups),
            "Profile does not authorize the Checks private Keychain group")
    certs = profile.get("DeveloperCertificates")
    require(isinstance(certs, list) and all(isinstance(c, bytes) and c for c in certs),
            "Missing authorized development certificates")
    require(identity.lower() in {hashlib.sha1(c).hexdigest() for c in certs},
            "Signing identity is not included in the provisioning profile")
    result = {"application-identifier": exact, "keychain-access-groups": [exact],
              "get-task-allow": True}
    if "com.apple.developer.team-identifier" in ent:
        team = ent["com.apple.developer.team-identifier"]
        teams = profile.get("TeamIdentifier")
        require(isinstance(team, str) and PREFIX.fullmatch(team) and
                isinstance(teams, list) and team in teams,
                "Invalid profile team identifier")
        result["com.apple.developer.team-identifier"] = team
    return result


def command(args, cwd=None):
    result = subprocess.run(args, cwd=cwd, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, check=False)
    # Tool diagnostics can contain certificate names, identifiers and paths.
    require(result.returncode == 0, Path(args[0]).name + " failed")
    return result.stdout


def validate_input(data, digest):
    try:
        _verify_ipa(data, digest, "6.1.3")
    except (ValueError, KeyError, zipfile.BadZipFile):
        raise SigningError("Unsigned Checks IPA failed identity, checksum or payload verification") from None
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        for item in archive.infolist():
            name = item.filename
            parts = name[len(ROOT):].split("/")
            require(not item.is_dir() and all(p not in ("", ".", "..") for p in parts),
                    "Expected the original unsigned file-only IPA")
            require(stat.S_IFMT(item.external_attr >> 16) in (0, stat.S_IFREG),
                    "Unexpected nonregular IPA member")
            require(parts[0] not in ("_CodeSignature", "embedded.mobileprovision", "SC_Info"),
                    "Expected an unsigned package without provisioning resources")
        binary = archive.read(ROOT + "NativeText")
        require(len(binary) >= 28, "Truncated Mach-O header")
        count, size = struct.unpack_from("<II", binary, 16)
        end = 28 + size
        require(end <= len(binary) and count <= size // 8, "Invalid Mach-O load commands")
        offset = 28
        for _ in range(count):
            require(offset + 8 <= end, "Truncated Mach-O load command")
            cmd, length = struct.unpack_from("<II", binary, offset)
            require(length >= 8 and offset + length <= end, "Invalid Mach-O load command")
            require(cmd != 0x1d, "Expected unsigned Mach-O, not a pseudo-signed executable")
            offset += length
        require(offset == end, "Invalid Mach-O command table")


def sign(args):
    require(sys.platform == "darwin", "Apple codesign/security are required on macOS")
    data = args.ipa.read_bytes()
    validate_input(data, args.sha256)
    require(not args.output.exists(), "Output already exists; refusing to overwrite")
    device = args.device_id_file.read_text(encoding="ascii").strip()
    identity = args.identity.upper()
    profile_bytes = args.profile.read_bytes()
    require(0 < len(profile_bytes) <= 8 * 1024**2, "Unexpected profile size")
    # Keep the original CMS bytes and pass them to Apple's own decoder.
    # Decoding/profile consistency and codesign verification are host checks;
    # the device must still accept the Apple-issued profile and signature.
    with tempfile.TemporaryDirectory(prefix="minstrel-sign-") as directory:
        stage = Path(directory)
        profile_path = stage / "profile.mobileprovision"
        profile_path.write_bytes(profile_bytes)
        profile = plistlib.loads(command(["/usr/bin/security", "cms", "-D", "-i", str(profile_path)]))
        entitlements = expected_entitlements(profile, device, identity)
        identities = command(["/usr/bin/security", "find-identity", "-v", "-p", "codesigning"]).decode("utf-8", "replace")
        require(any(re.match(r"^\s*\d+\)\s+" + identity + r"\s", line) for line in identities.splitlines()),
                "Matching valid signing identity is not available in the Mac keychain")
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            for item in archive.infolist():
                target = stage / item.filename
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(archive.read(item))
                target.chmod(0o755 if item.filename == ROOT + "NativeText" else 0o644)
        app = stage / ROOT.rstrip("/")
        # Do not sign another bundle, copy other access groups, or alter the
        # credential accessibility policy. Include the exact input profile.
        (app / "embedded.mobileprovision").write_bytes(profile_bytes)
        ent_path = stage / "Entitlements.plist"
        ent_path.write_bytes(plistlib.dumps(entitlements))
        command(["/usr/bin/codesign", "--sign", identity, "--force",
                 "--digest-algorithm=sha1,sha256", "--entitlements", str(ent_path), str(app)])
        command(["/usr/bin/codesign", "--verify", "--strict", "-R", "anchor apple generic", str(app)])
        actual = plistlib.loads(command(["/usr/bin/codesign", "--display", "--entitlements", ":-", str(app)]))
        require(actual == entitlements, "Embedded entitlements differ from the approved app-only grants")
        certdir = stage / "certificates"
        certdir.mkdir()
        command(["/usr/bin/codesign", "--display", "--extract-certificates", str(app)], cwd=certdir)
        leaf = (certdir / "codesign0").read_bytes()
        require(leaf in profile["DeveloperCertificates"] and hashlib.sha1(leaf).hexdigest() == identity.lower(),
                "Actual signing certificate differs from the authorized identity")
        require((app / "embedded.mobileprovision").read_bytes() == profile_bytes,
                "Embedded provisioning profile changed")
        candidate = stage / "signed.ipa"
        with zipfile.ZipFile(candidate, "w", compression=zipfile.ZIP_DEFLATED) as archive:
            for p in sorted(app.rglob("*")):
                if p.is_file():
                    require(not p.is_symlink(), "Unexpected symlink in signed payload")
                    archive.write(p, p.relative_to(stage).as_posix())
        signed = candidate.read_bytes()
        sha = hashlib.sha256(signed).hexdigest()
        _verify_ipa(signed, sha, "6.1.3")
        # Exclusive creation; no ordinary reader, installed app or device data
        # is touched by this host helper.
        with args.output.open("xb") as output:
            output.write(signed)
        print(json.dumps({"bundle": BUNDLE, "bytes": len(signed), "sha256": sha,
                          "hostSignatureVerified": True, "deviceAcceptance": False}, indent=2))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ipa", type=Path, required=True, help="exact unsigned Checks IPA")
    parser.add_argument("--sha256", required=True, help="reviewed unsigned IPA digest")
    parser.add_argument("--profile", type=Path, required=True)
    parser.add_argument("--identity", required=True, help="authorized certificate SHA-1 fingerprint")
    parser.add_argument("--device-id-file", type=Path, required=True, help="private local file containing the iPad UDID")
    parser.add_argument("--output", type=Path, required=True, help="new signed Checks IPA")
    try:
        sign(parser.parse_args())
    except SigningError as exc:
        parser.exit(1, str(exc) + "\n")
    except (OSError, ValueError, TypeError, KeyError, plistlib.InvalidFileException, zipfile.BadZipFile):
        parser.exit(1, "Signing preflight or output failed.\n")


if __name__ == "__main__":
    main()
