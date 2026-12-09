#!/usr/bin/env python3
"""Make isolated SMIL fixtures from the synthetic mixed-rate test EPUB.

The earlier make-background-fallback-fixture.py generates the two
one-second AAC tones. Reuse its output so ffmpeg need not run again.
No source audiobook material is copied into these fixtures.
"""
import argparse
import json
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED, ZIP_STORED

p = argparse.ArgumentParser(description=__doc__)
p.add_argument("output", type=Path)
p.add_argument("--audio-fixture", type=Path, required=True)
a = p.parse_args()
a.output.mkdir(parents=True, exist_ok=True)
with ZipFile(a.audio_fixture) as source:
    assets = {name: source.read("Book/audio/" + name + ".m4a")
              for name in ("a-44100", "b-48000")}

def par(i, name, clocks, role=""):
    return (f'<par{role}><text src="reader.xhtml#cue-{i}"/>'
            f'<audio src="audio/{name}.m4a"{clocks}/></par>')

valid = (
    '<seq epub:textref="reader.xhtml">'
    + par(1, "a-44100", ' clipEnd="250ms"')
    + '<seq epub:type="footnote">'
    + par(2, "a-44100", ' clipBegin="00:00.25"', ' epub:type="footnote"')
    + '</seq>'
    + par(3, "b-48000", "")
    + par(4, "b-48000", ' clipBegin="0:00:00.5" clipEnd="1.25s"')
    + '</seq>'
)
cases = {
    "valid": valid,
    "empty-end": par(1, "a-44100", ' clipEnd=""'),
    "past-eof": par(1, "a-44100", ' clipBegin="10s"'),
    "undeclared": par(1, "b-48000", ' clipEnd="0.5s"'),
    "invalid-clock": par(1, "a-44100", ' clipBegin="1e-1" clipEnd="0.5s"'),
}
result = {}
for name, sequence in cases.items():
    path = a.output / f"Minstrel-smil-{name}.epub"
    audio_items = "".join(
        f'<item id="{k}" href="audio/{k}.m4a" media-type="audio/mp4"/>'
        for k in assets if not (name == "undeclared" and k == "b-48000")
    )
    package = (
        '<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">'
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
        f'<dc:identifier id="uid">urn:minstrel:smil:{name}</dc:identifier>'
        f'<dc:title>SMIL fixture {name}</dc:title><dc:language>en</dc:language>'
        '<meta property="dcterms:modified">2026-12-09T00:00:00Z</meta>'
        '<meta property="media:duration">0:00:02.500</meta>'
        '<meta property="media:duration" refines="#overlay">0:00:02.500</meta>'
        '</metadata><manifest>'
        '<item id="reader" href="reader.xhtml" media-type="application/xhtml+xml" media-overlay="overlay"/>'
        '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>'
        '<item id="overlay" href="reader.smil" media-type="application/smil+xml"/>'
        + audio_items + '</manifest><spine><itemref idref="reader"/></spine></package>'
    )
    xhtml = (
        '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Timing</title></head><body>'
        + "".join(f'<p id="cue-{i}">Native timing paragraph number {i}.</p>' for i in range(1, 5))
        + '</body></html>'
    )
    smil = (
        '<smil xmlns="http://www.w3.org/ns/SMIL" xmlns:epub="http://www.idpf.org/2007/ops" version="3.0">'
        '<body>' + sequence + '</body></smil>'
    )
    with ZipFile(path, "w", compression=ZIP_DEFLATED) as z:
        z.writestr("mimetype", "application/epub+zip", compress_type=ZIP_STORED)
        z.writestr("META-INF/container.xml", '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0"><rootfiles><rootfile full-path="Book/package.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
        z.writestr("Book/package.opf", package)
        z.writestr("Book/reader.xhtml", xhtml)
        z.writestr("Book/reader.smil", smil)
        z.writestr("Book/nav.xhtml", '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head><body><nav epub:type="toc"><ol><li><a href="reader.xhtml">Timing</a></li></ol></nav></body></html>')
        for k, data in assets.items():
            z.writestr(f"Book/audio/{k}.m4a", data)
    result[name] = dict(file=path.name, bytes=path.stat().st_size)
print(json.dumps(result, indent=2))
