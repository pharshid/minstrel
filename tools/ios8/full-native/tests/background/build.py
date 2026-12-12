#!/usr/bin/env python3
"""Build the iPad-only ARMv7 Minstrel Checks foreground timer. No deployment."""
import argparse
import hashlib
from pathlib import Path
import plistlib
import subprocess
import tempfile
import zipfile


NAME = "MinstrelReturner"
BUNDLE = "local.dev.minstreltext.validation.returner"
TOOLS = Path.home() / "tools/ipad-reader-build"


def metadata():
    return {
        "CFBundleExecutable": NAME,
        "CFBundleIdentifier": BUNDLE,
        "CFBundleName": NAME,
        "CFBundleDisplayName": "Checks Timer",
        "CFBundleVersion": "38",
        "CFBundleShortVersionString": "0.37.1",
        "CFBundlePackageType": "APPL",
        "MinimumOSVersion": "6.1",
        "UIDeviceFamily": [2],
        "CFBundleURLTypes": [{
            "CFBundleURLName": BUNDLE,
            "CFBundleURLSchemes": ["minstrel371-away"],
        }],
        "UISupportedInterfaceOrientations": [
            "UIInterfaceOrientation" + direction
            for direction in ("Portrait", "PortraitUpsideDown", "LandscapeLeft", "LandscapeRight")
        ],
    }


def package(ipa, stage, app):
    with zipfile.ZipFile(ipa, "w") as archive:
        for path in (app / "Info.plist", app / NAME):
            entry = zipfile.ZipInfo(path.relative_to(stage).as_posix())
            entry.create_system = 3
            entry.external_attr = (0o100755 if path.name == NAME else 0o100644) << 16
            archive.writestr(entry, path.read_bytes(), zipfile.ZIP_DEFLATED)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build", type=Path, required=True, help="host output directory")
    parser.add_argument("--toolchain", type=Path, default=TOOLS / "toolchain/linux/iphone")
    parser.add_argument("--sdk", type=Path, default=TOOLS / "sdk/iPhoneOS10.3.sdk")
    parser.add_argument("--signer", type=Path, default=TOOLS / "ldid")
    args = parser.parse_args()
    build = args.build.resolve()
    build.mkdir(parents=True, exist_ok=True)
    source = Path(__file__).resolve().with_name("main.m")
    base = [str(args.toolchain.resolve() / "bin/clang"), "-target", "armv7-apple-ios6.1",
            "-isysroot", str(args.sdk.resolve())]
    with tempfile.TemporaryDirectory(dir=build) as temp:
        stage = Path(temp)
        app = stage / "Payload" / (NAME + ".app")
        app.mkdir(parents=True)
        executable = str((app / NAME).relative_to(stage))
        (app / "Info.plist").write_bytes(plistlib.dumps(metadata()))
        subprocess.run(base + ["-O2", "-fobjc-arc", "-fblocks", "-Werror=unguarded-availability",
                               "-Wno-deprecated-declarations", "-c", str(source), "-o", "main.o"],
                       cwd=stage, check=True)
        subprocess.run(base + ["-Wl,-no_deduplicate", "-Wl,-no_objc_category_merging",
                               "-framework", "Foundation", "-framework", "UIKit",
                               "-framework", "CoreGraphics", "main.o", "-o", executable],
                       cwd=stage, check=True)
        package(build / (NAME + "-unsigned.ipa"), stage, app)
        subprocess.run([str(args.signer.resolve()), "-S", "-Hsha1", executable],
                       cwd=stage, check=True)
        ipa = build / (NAME + ".ipa")
        package(ipa, stage, app)
        print(ipa, ipa.stat().st_size, "bytes", hashlib.sha256(ipa.read_bytes()).hexdigest())


if __name__ == "__main__":
    main()
