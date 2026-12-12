"""Independently verify a device-exported publication index and structure receipts."""
import argparse
import hashlib
import json
import math
import plistlib
import posixpath
import unicodedata
from collections import defaultdict
from pathlib import Path
from urllib.parse import unquote
from xml.etree import ElementTree as ET
from zipfile import ZipFile

if not __debug__:
    raise SystemExit("Index verification requires Python assertions. Remove -O.")

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("epub", type=Path)
parser.add_argument("audit_directory", type=Path, help="Exported receipts or a single native cache generation")
parser.add_argument("--audio-durations", type=Path, help="Independent source-duration JSON map for omitted clip ends in formats 4 and 5")
args = parser.parse_args()
root = args.audit_directory
source_durations = json.loads(args.audio_durations.read_text()) if args.audio_durations else {}


def exported(*names):
    # Exports may strip the cache files' leading dots. Prefer the current
    # index and never fall back to an old one after an integrity failure.
    for name in names:
        for path in (root / name, root / ("." + name)):
            if path.is_file():
                return path.read_bytes()
    raise SystemExit(f"Missing {' or '.join(names)} in {root}")


index_bytes = exported("publication-index-v2.plist", "publication-index-v1.plist")
structure_bytes = exported("structure-v1.plist")
index = plistlib.loads(index_bytes)
structure = plistlib.loads(structure_bytes)
receipt = plistlib.loads(exported("publication-index-receipt-v1.plist"))
assert index["format"] in (2, 3, 4, 5), "Unsupported publication index format"
assert hashlib.sha256(index_bytes).hexdigest() == receipt["digest"]
assert hashlib.sha256(structure_bytes).hexdigest() == receipt["structure"]
assert structure["identity"] == receipt["identity"]


def vocabulary(element, root_name, namespace):
    # Match the native legacy unqualified vocabulary only if its root is
    # unqualified too. Wildcards admit foreign extension elements.
    prefix = "{" + namespace + "}"
    assert element.tag in (root_name, prefix + root_name), element.tag
    return "" if element.tag == root_name else prefix


def primary_package(archive):
    container = ET.fromstring(archive.read("META-INF/container.xml"))
    ocf = vocabulary(container, "container", "urn:oasis:names:tc:opendocument:xmlns:container")
    paths = [item.get("full-path") for item in container.findall(f"{ocf}rootfiles/{ocf}rootfile")
             if item.get("media-type") == "application/oebps-package+xml"]
    assert paths and all(paths), "Missing EPUB rootfile"
    path = paths[0]
    package = ET.fromstring(archive.read(path))
    opf = vocabulary(package, "package", "http://www.idpf.org/2007/opf")
    if index["format"] == 5:
        # Multiple renditions can share an identical spine but differ in title.
        titles = {"{http://purl.org/dc/elements/1.1/}title"}
        if not opf:
            titles.add("title")
        for child in package.find(opf + "metadata"):
            if child.tag in titles:
                title = unicodedata.normalize("NFC", " ".join("".join(child.itertext()).split()))
                if title:
                    assert index["title"] == title, "Title differs from the primary package"
                    break
    manifest = {}
    for item in package.findall(f"{opf}manifest/{opf}item"):
        identifier = item.get("id")
        assert identifier and identifier not in manifest, "Missing or duplicate manifest ID"
        manifest[identifier] = item
    spine = package.findall(f"{opf}spine/{opf}itemref")
    assert spine, "Missing reading order"
    return path, manifest, spine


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
requires_duration = set()
ordered = []
complete_spine = []
nonlinear = []
with ZipFile(args.epub) as archive:
    package_path, manifest, spine = primary_package(archive)
    if index["format"] == 5:
        assert {"META-INF/container.xml", package_path} <= structure["digests"].keys(), "Missing header digest"
    for itemref in spine:
        item = manifest[itemref.get("idref")]
        overlay = item.get("media-overlay")
        chapter = resolve(package_path, item.get("href"))
        if index["format"] == 5:
            assert item.get("media-type") == "application/xhtml+xml" and chapter in structure["digests"], chapter
        complete_spine.append(chapter)
        if itemref.get("linear") == "no":
            nonlinear.append(chapter)
        if not overlay:
            if index["format"] >= 3:
                expected[chapter] = []
            continue
        ordered.append(chapter)
        smil_path = resolve(package_path, manifest[overlay].get("href"))
        smil = ET.fromstring(archive.read(smil_path))
        if index["format"] == 5:
            assert manifest[overlay].get("media-type") == "application/smil+xml" and smil_path in structure["digests"]
            ns = "{http://www.w3.org/ns/SMIL}"
            assert smil.tag == ns + "smil", smil_path
            paragraphs = smil.findall(f"{ns}body//{ns}par")
            assert paragraphs, f"No timed cues in {smil_path}"
        else:
            ns = "{*}"
            paragraphs = smil.findall(".//{*}par")
        for par in paragraphs:
            text, fragment = par.find(ns + "text").get("src").split("#", 1)
            assert resolve(smil_path, text) == chapter
            audio = par.find(ns + "audio")
            member = resolve(smil_path, audio.get("src"))
            end = audio.get("clipEnd")
            if end is None:
                assert index["format"] >= 4, "Omitted ends require index format 4 or later"
                requires_duration.add(member)
            expected[chapter].append((unquote(fragment), member,
                                      clock(audio.get("clipBegin", "0")), clock(end) if end is not None else None))
    if index["format"] >= 3:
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
            if audio in requires_duration:
                assert audio in source_durations, f"Independent decoded source duration required: {audio}"
                duration = float(source_durations[audio])
                assert math.isfinite(duration) and duration > begin
                end = duration if end is None else min(end, duration)
            assert end is not None and end > begin
            assert row["fragment"] == fragment and row["audio"] == audio, chapter
            assert math.isclose(row["begin"], begin, abs_tol=1e-8, rel_tol=0), chapter
            assert math.isclose(row["end"], end, abs_tol=1e-8, rel_tol=0), chapter
    for member, digest in structure["digests"].items():
        assert hashlib.sha256(archive.read(member)).hexdigest() == digest, member
print(f"{len(ordered)} synchronized chapters, {sum(map(len, expected.values()))} ordered cues, "
      f"{len(structure['digests'])} resource digests verified; {len(spine)-len(ordered)} untimed spine items.")
