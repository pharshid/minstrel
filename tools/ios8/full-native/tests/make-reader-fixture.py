#!/usr/bin/env python3
"""Synthetic reflowable EPUB exercising native reading controls and content."""
import argparse
import struct
import zlib
import zipfile
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
p.add_argument("output",type=Path)
p.add_argument("--source-epub",type=Path,help="Also create a two-section timed-to-text fixture using local narration")
a=p.parse_args()
a.output.parent.mkdir(parents=True,exist_ok=True)
def chunk(kind,payload):
    return struct.pack(">I",len(payload))+kind+payload+struct.pack(">I",zlib.crc32(kind+payload)&0xffffffff)
width,height=960,480
pixels=b"".join(b"\0"+b"".join(bytes((40+(x*120//width),70+(y*100//height),150)) for x in range(width)) for y in range(height))
png=b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",width,height,8,2,0,0,0))+chunk(b"IDAT",zlib.compress(pixels))+chunk(b"IEND",b"")
xhtml=lambda body:'<?xml version="1.0" encoding="UTF-8"?><html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Native reading fixture</title><link rel="stylesheet" href="style.css"/></head><body>'+body+'</body></html>'
paragraphs="".join('<p id="paragraph-%d">Paragraph %d. Reading should keep this place when the font changes or the tablet turns. Clear words, italics, and <em>emphasized phrases</em> remain selectable and available to VoiceOver. A small screen needs lines that fit, even when the reader chooses a larger font.</p>'%(i,i) for i in range(1,61))
body='<h1 id="start">Native reader controls</h1><p>This synthetic book exercises local content. Open <a epub:type="noteref" href="notes.xhtml#note-1">the first footnote</a>, then return here. A <a href="notes.xhtml#after-note">local section link</a> goes to the second chapter.</p><figure><img src="landscape.png" alt="A blue and green gradient landscape, twice as wide as it is high."/><figcaption>Raster image with an accessible description.</figcaption></figure><figure><img src="shapes.svg" alt="An orange circle, a blue square, and a curved green path."/><figcaption>Native vector image.</figcaption></figure><table id="sample-table"><caption>Reading comparison</caption><thead><tr><th>Setting</th><th>Small screen</th><th>Large text</th></tr></thead><tbody><tr><th>Line length</th><td>Short</td><td>Shorter</td></tr><tr><th>Spacing</th><td>Comfortable</td><td>Adjustable</td></tr></tbody></table><h2 id="reading">Continuous text</h2>'+paragraphs
notes='<h1>Notes</h1><aside epub:type="footnote" id="note-1"><p>A footnote can be read in a native selectable panel without losing the reading position. <a epub:type="backlink" href="reader.xhtml#start">Return to the reference</a>.</p></aside><h2 id="after-note">A local destination</h2><p>This is the second chapter. Its anchor must be reachable.</p>'
# These extraction-limit cases stay outside the visible reading demonstration.
# Whitespace makes the normalized prefix small even after the bounded walk stops.
overflow_prefix=" "*200001+"VISIBLE PREFIX"
normal_prefix=" "*1000+"VISIBLE PREFIX"
notes+=(
    '<aside id="overflow-note" style="display:none;"><p>'+overflow_prefix+'</p>'
    '<p>REQUIRED NOTE TAIL</p></aside>'
    '<aside id="normal-note" style="display:none;"><p>'+normal_prefix+'</p>'
    '<p>REQUIRED NOTE TAIL</p></aside>'
)
limits=(
    '<h1>Readable-text limit regression</h1><p>😀 Cafe\u0301 needle and <em>Café</em> needle</p>'
    '<table id="overflow-cell-table"><caption>Overflowing cell</caption>'
    '<thead><tr><th>Label</th><th>Value</th></tr></thead><tbody>'
    '<tr><td>Normal row</td><td>Preserved value</td></tr>'
    '<tr><td>Oversized cell</td><td><span>'+overflow_prefix+'</span>'
    '<span>REQUIRED CELL TAIL</span></td></tr></tbody></table>'
    '<table id="overflow-caption-table"><caption><span>'+overflow_prefix+'</span>'
    '<span>REQUIRED CAPTION TAIL</span></caption>'
    '<tbody><tr><td>Normal cell</td></tr></tbody></table>'
)
files={
"mimetype":"application/epub+zip",
"META-INF/container.xml":'<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="Book/package.opf" media-type="application/oebps-package+xml"/></rootfiles></container>',
"Book/package.opf":'<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">urn:minstrel:native-reader-fixture-v1</dc:identifier><dc:title>Native Reader Fixture</dc:title><dc:creator>Minstrel Tests</dc:creator><dc:language>en</dc:language><meta property="dcterms:modified">2026-12-08T00:00:00Z</meta></metadata><manifest><item id="reader" href="reader.xhtml" media-type="application/xhtml+xml"/><item id="notes" href="notes.xhtml" media-type="application/xhtml+xml"/><item id="limits" href="limits.xhtml" media-type="application/xhtml+xml"/><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/><item id="css" href="style.css" media-type="text/css"/><item id="png" href="landscape.png" media-type="image/png"/><item id="svg" href="shapes.svg" media-type="image/svg+xml"/></manifest><spine><itemref idref="reader"/><itemref idref="notes"/><itemref idref="limits" linear="no"/></spine></package>',
"Book/nav.xhtml":xhtml('<nav epub:type="toc"><ol><li><a href="reader.xhtml">Reader controls</a><ol><li><a href="reader.xhtml#reading">Continuous text</a></li></ol></li><li><a href="notes.xhtml">Notes</a></li></ol></nav>'),
"Book/reader.xhtml":xhtml(body),"Book/notes.xhtml":xhtml(notes),"Book/limits.xhtml":xhtml(limits),
"Book/style.css":"body {font-family:Georgia; font-size:1em;} h1 {font-size:1.45em;} h2 {font-size:1.2em;} p {margin:0 0 0.6em;} img {max-width:100%;} table {border-collapse:collapse;} th,td {padding:6px;border:1px solid #444;} figcaption {font-style:italic;}",
"Book/landscape.png":png,
"Book/shapes.svg":'<svg xmlns="http://www.w3.org/2000/svg" width="600" height="240" viewBox="0 0 600 240"><rect width="600" height="240" fill="#ffffff"/><circle cx="110" cy="120" r="80" fill="#ef8f24"/><rect x="240" y="40" width="160" height="160" fill="#246fb3"/><path d="M 440 180 C 450 20 540 20 570 180" fill="none" stroke="#24733d" stroke-width="12"/></svg>'}
with zipfile.ZipFile(a.output,"w") as z:
    for name,value in files.items():
        z.writestr(name,value,compress_type=zipfile.ZIP_STORED if name=="mimetype" else zipfile.ZIP_DEFLATED)
print(a.output)
if a.source_epub:
    with zipfile.ZipFile(a.source_epub) as source:
        audio=source.read("epub/Audio/000-opening.m4a")
    companion=a.output.with_name("Minstrel-timed-plain-fixture.epub")
    package=files["Book/package.opf"].replace("Native Reader Fixture","Native Timed Plain Fixture").replace('urn:minstrel:native-reader-fixture-v1','urn:minstrel:timed-plain-fixture-v1').replace('id="reader" href="reader.xhtml" media-type="application/xhtml+xml"','id="reader" href="reader.xhtml" media-type="application/xhtml+xml" media-overlay="mo"').replace("</manifest>",'<item id="mo" href="reader.smil" media-type="application/smil+xml"/><item id="audio" href="sample.m4a" media-type="audio/mp4"/></manifest>')
    # Keep the timed-to-text companion exactly two sections with no limit cases.
    package=package.replace('<itemref idref="limits" linear="no"/>','').replace('<item id="limits" href="limits.xhtml" media-type="application/xhtml+xml"/>','')
    with zipfile.ZipFile(companion,"w") as z:
        for name,value in files.items():
            if name=="Book/limits.xhtml":continue
            if name=="Book/package.opf":value=package
            elif name=="Book/reader.xhtml":value=xhtml('<h1>Read-along section</h1><p id="spoken">This short timed section advances to a text-only section.</p>')
            elif name=="Book/notes.xhtml":value=xhtml('<h1>Text-only section</h1><p id="after-note">Narration has stopped here. Continue reading normally.</p>')
            elif name=="Book/nav.xhtml":value=xhtml('<nav epub:type="toc"><ol><li><a href="reader.xhtml#spoken">Timed section</a></li><li><a href="notes.xhtml#after-note">Text-only section</a></li></ol></nav>')
            z.writestr(name,value,compress_type=zipfile.ZIP_STORED if name=="mimetype" else zipfile.ZIP_DEFLATED)
        z.writestr("Book/sample.m4a",audio,compress_type=zipfile.ZIP_STORED)
        z.writestr("Book/reader.smil",'<smil xmlns="http://www.w3.org/ns/SMIL" version="3.0"><body><seq><par><text src="reader.xhtml#spoken"/><audio src="sample.m4a" clipBegin="0.1s" clipEnd="0.85s"/></par></seq></body></smil>')
    print(companion)
