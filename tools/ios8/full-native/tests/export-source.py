#!/usr/bin/env python3
"""Export the reader source from a clean, committed tree with a manifest."""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import subprocess
import zipfile

REPO = Path(__file__).resolve().parents[4]
NATIVE = "tools/ios8/full-native/"
SUFFIXES = {".c", ".h", ".m", ".py", ".md", ".opf", ".svg", ".ttf"}
MINIZIP = "cordova/src_plugins/readbeyond-plugin-unzipper/src/ios/MiniZip/"
REQUIRED = {"README.md", "LICENSE", NATIVE + "tests/minstrel-suites.json",
            NATIVE + "fonts/libron/OFL.txt", NATIVE + "icons/tabler/LICENSE",
            "tools/opds/README.md", "tools/opds/catalog.py", "tools/opds/test_catalog.py",
            "tools/opds/fixtures/feed.json", "tools/opds/fixtures/feed.xml"}
REQUIRED |= {"tools/ios8/native/RBArchiveService" + s for s in (".h", ".m", ".limits.h")}
REQUIRED |= {MINIZIP + n for n in "crypt.h ioapi.c ioapi.h unzip.c unzip.h zip.c zip.h".split()}
REQUIRED |= {"graphics/icon/ios/" + n + s + ".png" for n in ("icon-76", "icon-40", "icon-small")
             for s in ("", "@2x")}


def git(*args):
    return subprocess.check_output(["git", "-C", str(REPO), *args])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="new ZIP file")
    output = parser.parse_args().output
    if git("status", "--porcelain"):
        raise SystemExit("Commit or remove local changes before exporting")
    commit = git("rev-parse", "HEAD").decode().strip()
    files = {}
    for entry in git("ls-tree", "-r", "-z", "--full-tree", commit).split(b"\0"):
        if not entry:
            continue
        meta, name = entry.split(b"\t", 1)
        mode, kind, oid = meta.decode().split()
        name = name.decode()
        native = (name.startswith(NATIVE) and "/tests/evidence/" not in name
                  and PurePosixPath(name).suffix in SUFFIXES)
        if name in REQUIRED or native:
            if kind != "blob" or mode not in ("100644", "100755"):
                raise SystemExit("Unexpected source entry: " + name)
            files[name] = (git("cat-file", "blob", oid), int(mode, 8))
    if REQUIRED - set(files):
        raise SystemExit("Missing source files: " + ", ".join(sorted(REQUIRED - set(files))))
    sums = "".join(f"{hashlib.sha256(d).hexdigest()}  {n}\n" for n, (d, _) in sorted(files.items()))
    files["SOURCE-COMMIT.txt"] = ((commit + "\n").encode(), 0o100644)
    files["SOURCE-FILES.sha256"] = (sums.encode(), 0o100644)
    with output.open("xb") as stream, zipfile.ZipFile(stream, "w") as archive:
        for name, (data, mode) in sorted(files.items()):
            info = zipfile.ZipInfo(name, (1980, 1, 1, 0, 0, 0))
            info.create_system, info.external_attr = 3, mode << 16
            archive.writestr(info, data, zipfile.ZIP_DEFLATED, 9)
    with zipfile.ZipFile(output) as archive:
        if archive.testzip() or any(archive.read(n) != d for n, (d, _) in files.items()):
            raise SystemExit("Archive verification failed")
    print(json.dumps({"commit": commit, "files": len(files) - 2, "bytes": output.stat().st_size,
                      "sha256": hashlib.sha256(output.read_bytes()).hexdigest()}, indent=2))


if __name__ == "__main__":
    main()
