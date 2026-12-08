"""Generate a local synthetic EPUB3 navigation fixture using supplied test audio.
The caller supplies an EPUB containing an M4A resource. No narration is vendored.
"""
import argparse
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED, ZIP_STORED
p=argparse.ArgumentParser()
p.add_argument('source_epub',type=Path)
p.add_argument('output',type=Path)
a=p.parse_args()
with ZipFile(a.source_epub) as source:
    item=min((i for i in source.infolist() if i.filename.lower().endswith('.m4a')),key=lambda i:i.file_size)
    audio=source.read(item)
with ZipFile(a.output,'w',compression=ZIP_DEFLATED) as z:
    z.writestr('mimetype','application/epub+zip',compress_type=ZIP_STORED)
    z.writestr('META-INF/container.xml','<?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0"><rootfiles><rootfile full-path="Book/package.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
    z.writestr('Book/package.opf','''<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="bookid">urn:minstrel:library-fixture</dc:identifier><dc:title>Native Library Fixture</dc:title><dc:creator>Minstrel Tests</dc:creator><dc:language>en</dc:language><meta property="dcterms:modified">2026-12-08T00:00:00Z</meta></metadata><manifest><item id="a" href="first.xhtml" media-type="application/xhtml+xml" media-overlay="moa"/><item id="b" href="second.xhtml" media-type="application/xhtml+xml" media-overlay="mob"/><item id="moa" href="first.smil" media-type="application/smil+xml"/><item id="mob" href="second.smil" media-type="application/smil+xml"/><item id="audio" href="sample.m4a" media-type="audio/mp4"/><item id="nav" href="toc.xhtml" media-type="application/xhtml+xml" properties="nav"/></manifest><spine><itemref idref="a"/><itemref idref="b"/></spine></package>''')
    z.writestr('Book/toc.xhtml','''<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head><body><nav epub:type="toc"><ol><li><a href="first.xhtml">First section</a></li><li><a href="second.xhtml#one">Second section</a></li></ol></nav></body></html>''')
    for section in ('first','second'):
        z.writestr('Book/'+section+'.xhtml','''<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Test</title></head><body><p id="one">A distinct native test passage.</p><p id="two">A second text anchor for position recovery.</p></body></html>''')
        z.writestr('Book/'+section+'.smil',f'''<smil xmlns="http://www.w3.org/ns/SMIL" version="3.0"><body><seq><par><text src="{section}.xhtml#one"/><audio src="sample.m4a" clipBegin="0s" clipEnd="2s"/></par><par><text src="{section}.xhtml#two"/><audio src="sample.m4a" clipBegin="2s" clipEnd="4s"/></par></seq></body></smil>''')
    z.writestr('Book/sample.m4a',audio,compress_type=ZIP_STORED)
print(a.output,a.output.stat().st_size)
