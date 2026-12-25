#!/usr/bin/env python3
"""Check both Minstrel 0.40 iPad archives before deployment."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import struct
import zipfile


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def check(path, validation, version="0.40", build="42"):
    prefix = "Payload/NativeText.app/"
    bundle = "local.dev.minstreltext" + (".validation" if validation else "")
    with zipfile.ZipFile(path) as ipa:
        names = ipa.namelist()
        require(len(names) == len(set(names)) and not ipa.testzip(), "Damaged or duplicate member")
        require(all(p.startswith(prefix) and ".." not in p.split("/") for p in names), "Unexpected app path")
        require(not any(p.lower().endswith((".js", ".apk", ".dex")) for p in names), "Unexpected application code")
        def member(name):
            return ipa.read(prefix + name)
        info = plistlib.loads(member("Info.plist"))
        properties = dict(CFBundleIdentifier=bundle, CFBundleExecutable="NativeText",
                          CFBundleVersion=build, CFBundleShortVersionString=version,
                          MinimumOSVersion="6.1", UIDeviceFamily=[2], UIFileSharingEnabled=True)
        for key, expected in properties.items():
            require(info.get(key) == expected, "Unexpected " + key)
        binary = member("NativeText")
        require(binary[:16] == bytes.fromhex("cefaedfe 0c000000 09000000 02000000"), "Expected ARMv7")
        require(not any(x in binary for x in (b"UIWebView", b"WKWebView", b"_OBJC_CLASS_$_NSURLSession",
                                                b"_OBJC_CLASS_$_UIAlertController",
                                                b"_OBJC_CLASS_$_AVAudioEngine")), "Unexpected runtime dependency")
        ncmds, size = struct.unpack_from("<II", binary, 16)
        i = 28
        deployment = signature = None
        for _ in range(ncmds):
            cmd, length = struct.unpack_from("<II", binary, i)
            require(length >= 8 and i + length <= 28 + size, "Malformed load command")
            if cmd == 0x25:
                deployment = struct.unpack_from("<I", binary, i + 8)[0]
            if cmd == 0x1d:
                signature = struct.unpack_from("<II", binary, i + 8)
            i += length
        require(i == 28 + size and deployment == 0x60100, "Expected Mach-O minimum OS 6.1")
        require(signature and signature[1] > 0 and sum(signature) <= len(binary), "Missing signature data")
        guide = member("UserGuide.plist")
        require(plistlib.loads(guide), "Empty user guide")
        template = member("TranslationTemplate.pot")
        require(len(info.get("UIAppFonts", [])) == 4 and all(member(f) for f in info["UIAppFonts"]), "Missing fonts")
        keys = sum(line.startswith(b"msgid ") for line in template.splitlines()) - 1
        require(keys > 700, "Unexpected localization template")
        epub = [p for p in names if p.endswith(".epub")]
        require(len(epub) == (9 if validation else 0), "Unexpected number of embedded test books")
        require(("CFBundleURLTypes" in info) == validation and
                (prefix + "MinstrelSuites.json" in names) == validation and
                (b"RBValidationMailbox" in binary) == validation,
                "USB runner isolation failed")
        for marker in (b"--verify-online-live", b"--verify-online-fixture", b"native-online-live.plist",
                       b"--verify-storyteller-health=https://192.168.137.1:18443"):
            require((marker in binary) == validation, "External reading check leaked or missing")
        if validation:
            manifest = Path(__file__).with_name("minstrel-suites.json")
            require(member("MinstrelSuites.json") == manifest.read_bytes(), "Stale suite list")
        return {"bundle": bundle, "bytes": path.stat().st_size,
                "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
                "guideSHA256": hashlib.sha256(guide).hexdigest(),
                "templateSHA256": hashlib.sha256(template).hexdigest(),
                "translationKeys": keys, "bundledTestBooks": len(epub)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reader", type=Path)
    parser.add_argument("checks", type=Path)
    args = parser.parse_args()
    reader, checks = check(args.reader, False), check(args.checks, True)
    for k in ("guideSHA256", "templateSHA256"):
        require(reader[k] == checks[k], "Reader and Checks resources differ")
    print(json.dumps({"reader": reader, "checks": checks}, indent=2))


if __name__ == "__main__":
    main()
