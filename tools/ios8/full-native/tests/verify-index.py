"""Independently verify a device-exported publication index and structure receipts."""
import argparse
import hashlib
import math
import plistlib
import posixpath
from collections import defaultdict
from pathlib import Path
from urllib.parse import unquote
from xml.etree import ElementTree as ET
from zipfile import ZipFile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("epub", type=Path)
parser.add_argument("audit_directory", type=Path)
args = parser.parse_args()
root = args.audit_directory
index_bytes = (root / "publication-index-v1.plist").read_bytes()
structure_bytes = (root / "structure-v1.plist").read_bytes()
index = plistlib.loads(index_bytes)
structure = plistlib.loads(structure_bytes)
receipt = plistlib.loads((root / "publication-index-receipt-v1.plist").read_bytes())
assert index["format"] in (2, 3)
assert hashlib.sha256(index_bytes).hexdigest() == receipt["digest"]
assert hashlib.sha256(structure_bytes).hexdigest() == receipt["structure"]
assert structure["identity"] == receipt["identity"]

def resolve(parent, reference):
    return posixpath.normpath(posixpath.join(posixpath.dirname(parent), unquote(reference)))

def clock(value):
    value = value.strip()
    if ":" in value:
        result = 0.0
        for part in value.split(":"):
            result = 60 * result + float(part)
        return result
    for unit, scale in (("min", 60), ("ms", 0.001), ("h", 3600), ("s", 1)):
        if value.endswith(unit):
            return float(value[:-len(unit)]) * scale
    return float(value)

expected = defaultdict(list)
ordered = []
complete_spine = []
nonlinear = []
with ZipFile(args.epub) as archive:
    container = ET.fromstring(archive.read("META-INF/container.xml"))
    package_path = container.find(".//{*}rootfile").get("full-path")
    package = ET.fromstring(archive.read(package_path))
    manifest = {item.get("id"): item for item in package.findall(".//{*}manifest/{*}item")}
    spine = package.findall(".//{*}spine/{*}itemref")
    for itemref in spine:
        item = manifest[itemref.get("idref")]
        overlay = item.get("media-overlay")
        chapter = resolve(package_path, item.get("href"))
        complete_spine.append(chapter)
        if itemref.get("linear") == "no":
            nonlinear.append(chapter)
        if not overlay:
            if index["format"] == 3:
                expected[chapter] = []
            continue
        ordered.append(chapter)
        smil_path = resolve(package_path, manifest[overlay].get("href"))
        smil = ET.fromstring(archive.read(smil_path))
        for par in smil.findall(".//{*}par"):
            text, fragment = par.find("{*}text").get("src").split("#", 1)
            assert resolve(smil_path, text) == chapter
            audio = par.find("{*}audio")
            expected[chapter].append((unquote(fragment), resolve(smil_path, audio.get("src")),
                                      clock(audio.get("clipBegin", "0")), clock(audio.get("clipEnd"))))
    if index["format"] == 3:
        assert index["chapters"] == complete_spine, "Complete spine order differs"
        assert set(index["nonlinear"]) == set(nonlinear)
        assert index["omitted"] == 0
        assert {entry["chapter"] for entry in index["navigation"]} == set(complete_spine)
        for entry in index["navigation"]:
            fragment = entry["fragment"]
            if fragment:
                document = ET.fromstring(archive.read(entry["chapter"]))
                assert any(node.get("id") == fragment for node in document.iter()), entry
    else:
        assert index["chapters"] == ordered, "Spine order differs"
        assert index["omitted"] == len(spine) - len(ordered)
    assert set(index["cues"]) == set(expected)
    for chapter, cues in expected.items():
        actual = index["cues"][chapter]
        assert len(actual) == len(cues), chapter
        for row, (fragment, audio, begin, end) in zip(actual, cues):
            assert row["fragment"] == fragment and row["audio"] == audio, chapter
            assert math.isclose(row["begin"], begin, abs_tol=1e-8, rel_tol=0), chapter
            assert math.isclose(row["end"], end, abs_tol=1e-8, rel_tol=0), chapter
    for member, digest in structure["digests"].items():
        assert hashlib.sha256(archive.read(member)).hexdigest() == digest, member
print(f"{len(ordered)} synchronized chapters, {sum(map(len, expected.values()))} ordered cues, "
      f"{len(structure['digests'])} resource digests verified; {len(spine)-len(ordered)} untimed spine items.")
