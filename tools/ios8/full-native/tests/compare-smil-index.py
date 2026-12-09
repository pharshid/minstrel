#!/usr/bin/env python3
"""Compare the portable production SMIL walker against a known device index.

Read one SMIL member at a time; never unpack the book or its audio.
The reference index must be the previously exported, independently verified
index for this same EPUB, containing explicit begin/end times.
"""
import argparse
import json
import math
import plistlib
import posixpath
import subprocess
import tempfile
from pathlib import Path
from urllib.parse import unquote
from xml.etree import ElementTree as ET
from zipfile import ZipFile

p = argparse.ArgumentParser(description=__doc__)
p.add_argument("epub", type=Path)
p.add_argument("index", type=Path)
p.add_argument("walker", type=Path)
a = p.parse_args()
old = plistlib.loads(a.index.read_bytes())
assert old["format"] >= 3
stats = dict(chapters=0, cues=0, clockAttributes=0, doubleDifferences=0,
             roundedFrameDifferences=0, maximumAbsoluteClockError=0)
seen = set()

def resolve(parent, reference):
    return posixpath.normpath(posixpath.join(posixpath.dirname(parent), unquote(reference)))

with ZipFile(a.epub) as archive, tempfile.TemporaryDirectory() as directory:
    temp = Path(directory) / "overlay.smil"
    container = ET.fromstring(archive.read("META-INF/container.xml"))
    package_path = container.find(".//{*}rootfile").get("full-path")
    package = ET.fromstring(archive.read(package_path))
    manifest = {i.get("id"): i for i in package.findall(".//{*}manifest/{*}item")}
    spine = package.findall(".//{*}spine/{*}itemref")
    assert old["chapters"] == [resolve(package_path, manifest[x.get("idref")].get("href")) for x in spine]
    for ref in spine:
        item = manifest[ref.get("idref")]
        chapter = resolve(package_path, item.get("href"))
        overlay = item.get("media-overlay")
        if not overlay:
            assert old["cues"][chapter] == []
            continue
        name = resolve(package_path, manifest[overlay].get("href"))
        temp.write_bytes(archive.read(name))
        lines = subprocess.check_output([str(a.walker.resolve()), str(temp)], text=True).splitlines()
        cues = old["cues"][chapter]
        assert len(cues) == len(lines), chapter
        seen.add(chapter)
        stats["chapters"] += 1
        for line, cue in zip(lines, cues):
            text, audio, begin, end, role = line.split("\t")
            path, fragment = text.split("#", 1)
            assert resolve(name, path) == chapter
            assert unquote(fragment) == cue["fragment"]
            assert resolve(name, audio) == cue["audio"]
            assert role == cue["role"]
            stats["cues"] += 1
            for key, actual in (("begin", float(begin)), ("end", float(end))):
                expected = cue[key]
                error = abs(actual - expected)
                stats["clockAttributes"] += 1
                stats["maximumAbsoluteClockError"] = max(stats["maximumAbsoluteClockError"], error)
                stats["doubleDifferences"] += actual != expected
                assert math.isclose(actual, expected, abs_tol=1e-8, rel_tol=0), (chapter, key)
                for rate in (44100, 48000):
                    stats["roundedFrameDifferences"] += math.floor(actual * rate + .5) != math.floor(expected * rate + .5)
    assert seen == {key for key, value in old["cues"].items() if value}
    assert stats["roundedFrameDifferences"] == 0
print(json.dumps(stats, indent=2))
