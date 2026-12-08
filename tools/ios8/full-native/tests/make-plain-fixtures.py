"""Generate two self-contained reflowable, text-only EPUB fixtures."""
import argparse
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED, ZIP_STORED
p=argparse.ArgumentParser()
p.add_argument("output",type=Path)
a=p.parse_args()
a.output.mkdir(parents=True,exist_ok=True)
for version in (2,3):
    dst=a.output/f"Minstrel-plain{version}-fixture.epub"
    title=f"Native Plain EPUB {version}"
    with ZipFile(dst,"w",compression=ZIP_DEFLATED) as z:
        z.writestr("mimetype","application/epub+zip",compress_type=ZIP_STORED)
        z.writestr("META-INF/container.xml",'<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0"><rootfiles><rootfile full-path="Book/package.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
        nav_item='<item id="nav" href="toc.ncx" media-type="application/x-dtbncx+xml"/>' if version==2 else '<item id="nav" href="toc.xhtml" media-type="application/xhtml+xml" properties="nav"/>'
        spine_attr=' toc="nav"' if version==2 else ''
        modified='<meta property="dcterms:modified">2026-12-08T00:00:00Z</meta>' if version==3 else ''
        z.writestr("Book/package.opf",f'<package xmlns="http://www.idpf.org/2007/opf" version="{version}.0" unique-identifier="uid"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="uid">urn:plain-test:{version}</dc:identifier><dc:title>{title}</dc:title><dc:creator>Minstrel Tests</dc:creator><dc:language>en</dc:language>{modified}</metadata><manifest><item id="a" href="first.xhtml" media-type="application/xhtml+xml"/><item id="b" href="second.xhtml" media-type="application/xhtml+xml"/>{nav_item}</manifest><spine{spine_attr}><itemref idref="a"/><itemref idref="b"/></spine></package>')
        if version==2:
            z.writestr("Book/toc.ncx",'''<?xml version="1.0"?>
<!DOCTYPE ncx PUBLIC "-//NISO//DTD ncx 2005-1//EN" "http://www.daisy.org/z3986/2005/ncx-2005-1.dtd">
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><head><meta name="dtb:uid" content="urn:plain-test:2"/></head><docTitle><text>Plain</text></docTitle><navMap><navPoint id="first" playOrder="1"><navLabel><text>First section</text></navLabel><content src="first.xhtml"/></navPoint><navPoint id="second" playOrder="2"><navLabel><text>Second section</text></navLabel><content src="second.xhtml"/><navPoint id="middle" playOrder="3"><navLabel><text>Middle heading</text></navLabel><content src="second.xhtml#middle"/></navPoint></navPoint></navMap></ncx>''')
        else:
            z.writestr("Book/toc.xhtml",'<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head><body><nav epub:type="toc"><ol><li><a href="first.xhtml">First section</a></li><li><a href="second.xhtml">Second section</a><ol><li><a href="second.xhtml#middle">Middle heading</a></li></ol></li></ol></nav></body></html>')
        dtd='<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.1//EN" "http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd">' if version==2 else '<!DOCTYPE html>'
        paragraphs="".join(f"<p>Paragraph {i}. This is a deliberately long native pagination fixture. It contains ordinary text, no audio, and distinct headings for navigation.</p>" for i in range(40))
        for section in ("first","second"):
            z.writestr(f"Book/{section}.xhtml",f'{dtd}<html xmlns="http://www.w3.org/1999/xhtml"><head><title>{section}</title></head><body><h1>{section}</h1>{paragraphs}<h2 id="middle">Middle heading</h2>{paragraphs}</body></html>')
    print(dst,dst.stat().st_size)
