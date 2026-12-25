#!/usr/bin/env python3
"""Make a silent synthetic read-along with untimed sections and unusable timing.

The audio is generated here as empty MPEG-1 Layer III frames, so no encoder is
needed and the output is reproducible.
"""
import argparse
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED, ZIP_STORED

# 32 kbit/s mono at 44.1 kHz: 104-byte frames of 1152 samples.
FRAME = bytes.fromhex("fffb10c4") + bytes(100)


def audio(seconds):
    return FRAME * round(seconds * 44100 / 1152)


def par(section, number, name, clocks):
    return (f'<par><text src="{section}.xhtml#p{number}"/>'
            f'<audio src="{name}.mp3"{clocks}/></par>')


# Section, linear, timing entries. None means the section has no overlay.
SECTIONS = [
    ("cover", True, None),
    ("one", True, [("a", ' clipBegin="0s" clipEnd="1s"'),
                   ("a", ' clipBegin="1s" clipEnd="1s"'),
                   ("a", ' clipBegin="1s" clipEnd="1e1s"'),
                   ("a", ' clipBegin="1s" clipEnd="3s"')]),
    ("part", True, None),
    ("note", False, [("a", ' clipBegin="0s" clipEnd="1s"')]),
    ("two", True, [("b", ' clipBegin="0s" clipEnd="1.5s"'),
                   ("b", ' clipBegin="1.5s" clipEnd="3s"')]),
    ("broken", True, [("a", ' clipBegin="2s" clipEnd="1s"'),
                      ("a", ' clipEnd=""')]),
    ("three", True, [("c", ' clipBegin="0s" clipEnd="2s"'),
                     ("c", ' clipBegin="60s" clipEnd="61s"'),
                     ("c", ' clipBegin="2s"')]),
    ("end", True, None),
]


def make(path):
    items, spine, files = [], [], {}
    for name, linear, timing in SECTIONS:
        overlay = f' media-overlay="{name}-smil"' if timing else ""
        items.append(f'<item id="{name}" href="{name}.xhtml" media-type="application/xhtml+xml"{overlay}/>')
        spine.append(f'<itemref idref="{name}"{"" if linear else chr(32) + "linear=" + chr(34) + "no" + chr(34)}/>')
        body = "".join(f'<p id="p{i}">Section {name}, synthetic passage {i}.</p>'
                       for i in range(1, len(timing or [0]) + 1))
        files[f"Book/{name}.xhtml"] = (
            '<html xmlns="http://www.w3.org/1999/xhtml"><head>'
            f'<title>{name}</title></head><body><h1>{name}</h1>{body}</body></html>')
        if timing:
            items.append(f'<item id="{name}-smil" href="{name}.smil" media-type="application/smil+xml"/>')
            files[f"Book/{name}.smil"] = (
                '<smil xmlns="http://www.w3.org/ns/SMIL" version="3.0"><body>'
                + "".join(par(name, i, *entry) for i, entry in enumerate(timing, 1)) + '</body></smil>')
    for name, seconds in (("a", 3), ("b", 3), ("c", 4)):
        items.append(f'<item id="{name}" href="{name}.mp3" media-type="audio/mpeg"/>')
        files[f"Book/{name}.mp3"] = audio(seconds)
    items.append('<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>')
    files["Book/nav.xhtml"] = (
        '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">'
        '<head><title>Contents</title></head><body><nav epub:type="toc"><ol>'
        + "".join(f'<li><a href="{n}.xhtml">{n}</a></li>' for n, _, _ in SECTIONS)
        + '</ol></nav></body></html>')
    files["Book/package.opf"] = (
        '<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">'
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
        '<dc:identifier id="uid">urn:minstrel:gaps:1</dc:identifier>'
        '<dc:title>Narration gaps</dc:title><dc:language>en</dc:language>'
        '<meta property="dcterms:modified">2026-12-25T00:00:00Z</meta></metadata>'
        f'<manifest>{"".join(items)}</manifest><spine>{"".join(spine)}</spine></package>')
    files["META-INF/container.xml"] = (
        '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0"><rootfiles>'
        '<rootfile full-path="Book/package.opf" media-type="application/oebps-package+xml"/>'
        '</rootfiles></container>')
    path.parent.mkdir(parents=True, exist_ok=True)
    with ZipFile(path, "w") as book:
        for name, data in [("mimetype", "application/epub+zip"), *sorted(files.items())]:
            info = ZipInfo(name, (2026, 12, 25, 0, 0, 0))
            info.compress_type = ZIP_STORED if name == "mimetype" else ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            book.writestr(info, data)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    make(parser.parse_args().output)
