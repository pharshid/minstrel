#!/usr/bin/env python3
"""Build the full reader twice and compare every object and both IPA archives."""
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile

builder = Path(__file__).resolve().parents[1] / "build.py"
with tempfile.TemporaryDirectory(prefix="minstrel-repro-") as tmp:
    builds = [Path(tmp) / name for name in ("first", "second staging directory")]
    for build in builds:
        subprocess.run([sys.executable, "-B", builder, *sys.argv[1:], "--build", build], check=True)

    def objects(build):
        return sorted(path.relative_to(build) for path in (build / "stage/objects").glob("*.o"))

    files = objects(builds[0])
    if not files or files != objects(builds[1]):
        sys.exit("Object lists are empty or differ")
    for path in [*files, Path("MinstrelText-unsigned.ipa"), Path("MinstrelText.ipa")]:
        first, second = [(build / path).read_bytes() for build in builds]
        if first != second:
            sys.exit(f"Builds differ at {path}")
        if path.suffix == ".ipa":
            print(hashlib.sha256(first).hexdigest(), path)
        elif any(bytes(build) in first for build in builds):
            sys.exit(f"Embedded staging path in {path}")
    print(f"Compared {len(files)} objects")
