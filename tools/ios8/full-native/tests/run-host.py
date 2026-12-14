#!/usr/bin/env python3
"""Run native C and offline catalog regressions before optional ARMv7 builds."""
import argparse
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tempfile

native = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--build", type=Path, metavar="OUTPUT", help="build the IPA in OUTPUT")
targets = parser.add_mutually_exclusive_group()
targets.add_argument("--ios6", dest="ios6", action="store_true", help="target the default classic reader")
targets.add_argument("--ios8", dest="ios6", action="store_false", help="target iOS 8 in optional builds")
parser.set_defaults(ios6=True)
parser.add_argument("--repro", action="store_true", help="compare two independent builds")
parser.add_argument("--refs", type=Path, default=Path.home() / "tools/minstrel-ios8-build/audit/full-native")
for option in ("sdk", "toolchain", "signer"):
    parser.add_argument("--" + option, type=Path)
args = parser.parse_args()


def flags(name):
    return shlex.split(os.environ.get(name, ""))


def package_flags(package, fallback):
    if shutil.which("pkg-config") and subprocess.run(
        ["pkg-config", "--exists", package]
    ).returncode == 0:
        return shlex.split(subprocess.check_output(
            ["pkg-config", "--cflags", "--libs", package], text=True
        ))
    return fallback


def verify():
    compiler = shlex.split(os.environ.get("CC", "cc"))
    xml = package_flags("libxml-2.0", ["-lxml2"])
    sqlite = (flags("SQLITE_FLAGS") if "SQLITE_FLAGS" in os.environ
              else package_flags("sqlite3", ["-lsqlite3"]))
    suites = [
        ("test-listening-policy", [], ["-lm"], []),
        ("test-smil", [], [*xml, "-lm"], []),
        ("test-book-search", ["RBBookSearch.c"], xml, []),
        ("test-package-properties", [], xml, []),
        ("test-publication-workspace", [], xml, []),
        ("test-package-inspection", [], xml, []),
        ("test-classic-base64", [], [], []),
        ("test-reading-progress", [], [], []),
        ("test-cache-generation", ["RBCacheGeneration.c"], [], []),
        ("test-online-cache-policy", ["RBOnlineCachePolicy.c"], [], []),
        ("bookmark-sql", [], sqlite, []),
        ("test-study-sql", [], sqlite, []),
        ("test-find-limits", [], [], []),
        ("test-id3", ["RBID3.c"], [], []),
        ("test-custom-css", ["RBCustomCSS.c"], [], []),
        ("transfer-core", [], [], []),
        ("test-parallel-ranges", [], [], []),
        ("test-remote-zip", ["RBRemoteZIP.c"], [], []),
        ("test-audiobook-time", [], ["-lm"], []),
        ("catalog-fields", ["RBCatalogFields.c"], xml,
         [native / "tests/catalog-fields.opf"]),
        ("test-opds-core", ["RBOPDSCore.c"], xml, []),
        ("test-storyteller-core", ["RBStorytellerCore.c"], ["-lm"], []),
        ("test-storyteller-journal", ["RBStorytellerJournal.c", "RBStorytellerCore.c"], [*sqlite, "-lm"], []),
        ("test-comic-policy", ["RBComicPolicy.c"], [], []),
        ("test-abz-playlist", ["RBABZPlaylist.c"], [], []),
    ]
    with tempfile.TemporaryDirectory(prefix="minstrel-tests-") as directory:
        for name, sources, libraries, arguments in suites:
            print("Running", name, flush=True)
            binary = Path(directory) / name
            command = [*compiler, "-std=c99", "-D_POSIX_C_SOURCE=200809L",
                       *flags("CPPFLAGS"), *flags("CFLAGS"), "-I", native, "-UNDEBUG",
                       native / "tests" / (name + ".c"), *(native / s for s in sources),
                       *flags("LDFLAGS"), *libraries, "-o", binary]
            if subprocess.run(command).returncode:
                raise SystemExit(f"{name} compilation failed. See compiler diagnostics and "
                                 "host development prerequisites in VERIFICATION.md.")
            actual_arguments = [Path(directory) / "pending-position-test.sqlite"] if name == "test-storyteller-journal" else arguments
            subprocess.run([binary, *actual_arguments], check=True)

    print("Running offline OPDS catalog tests", flush=True)
    subprocess.run([sys.executable, "-B", "-m", "unittest", "discover", "-v",
                    "-s", native.parents[1] / "opds"], check=True)

    for script in ("test-epub-profile.py", "test-localization.py", "verify-store-recovery.py", "test-reliability-fixtures.py", "test-user-guide.py",
                   "test-minstrel-usb.py", "test-minstrel-suites.py", "test-online-fixture.py",
                   "test-minstrel-launch.py", "test-minstrel-client.py",
                   "test-minstrel-observations.py", "test-reader-backup.py",
                   "test-reader-restore.py", "test-reader-update.py",
                   "test-reader-preservation.py", "test-keychain-signing.py", "background/test-companion.py"):
        print("Running", script, flush=True)
        subprocess.run([sys.executable, "-B", native / "tests" / script], check=True)

    if args.build or args.repro:
        refs = args.refs.resolve()
        for checkout in ("DTCoreText-1.6.27", "DTFoundation-1.7.5"):
            if not (refs / checkout).is_dir():
                raise SystemExit(f"Missing local dependency checkout: {refs / checkout}")
        options = ["--refs", refs]
        options.append("--ios6" if args.ios6 else "--ios8")
        for option in ("sdk", "toolchain", "signer"):
            path = getattr(args, option)
            if path:
                options.extend(["--" + option, path.resolve()])
        if args.build:
            subprocess.run([sys.executable, native / "build.py", *options,
                            "--build", args.build.resolve()], check=True)
        if args.repro:
            subprocess.run([sys.executable, native / "tests/check-reproducible.py",
                            *options], check=True)


try:
    verify()
except (OSError, subprocess.CalledProcessError) as error:
    sys.exit(str(error))
print("All requested checks passed.")
