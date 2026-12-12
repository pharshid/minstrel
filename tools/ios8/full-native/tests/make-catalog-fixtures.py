"""Generate small local metadata/cover/cache test books; no copyrighted media."""
import argparse
import struct
import zlib
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED, ZIP_STORED
from xml.sax.saxutils import escape

p=argparse.ArgumentParser(description=__doc__)
p.add_argument("output",type=Path)
a=p.parse_args()
a.output.mkdir(parents=True,exist_ok=True)

def png(rgb):
    def chunk(name,data):
        return struct.pack(">I",len(data))+name+data+struct.pack(">I",zlib.crc32(name+data)&0xffffffff)
    w,h=80,120
    return (b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",w,h,8,2,0,0,0))
            +chunk(b"IDAT",zlib.compress((b"\0"+bytes(rgb)*w)*h))+chunk(b"IEND",b""))

def book(name,title,author,version,cover,changed=False):
    path=a.output/f"Minstrel-catalog-{name}.epub"
    cover_item=""
    cover_meta=""
    if cover:
        ext="svg" if cover=="svg" else "png"
        prop=' properties="cover-image"' if version==3 else ''
        cover_item=f'<item id="cover" href="cover.{ext}" media-type="image/{"svg+xml" if cover=="svg" else "png"}"{prop}/>'
        if version==2:cover_meta='<meta name="cover" content="cover"/>'
    # The catalog validation uses this OPF's timed associations to model
    # positions; its timeline is a separate synthetic test value.
    timed=version==3 and name in ("a","changed")
    overlay=' media-overlay="moa"' if timed else ''
    smil='<item id="moa" href="first.smil" media-type="application/smil+xml"/>' if timed else ''
    modified='<meta property="dcterms:modified">2026-12-08T00:00:00Z</meta>' if version==3 else ''
    organization=('<dc:subject>History, local</dc:subject><dc:language>pt-BR</dc:language>'
                  '<meta property="belongs-to-collection" id="series">Coastal walks</meta>'
                  '<meta property="collection-type" refines="#series">series</meta>') if name=="a" else ''
    foreign='<x:title>Ignore foreign title</x:title><x:creator>Ignore foreign author</x:creator><x:subject>Ignore foreign tag</x:subject>'
    # Book b has one linear section and a supplement. The no-cover book
    # mixes a reflowable first section with a fixed-layout second page.
    second=' linear="no"' if name=="b" else ' properties="rendition:layout-pre-paginated"' if name=="none" else ''
    with ZipFile(path,"w",compression=ZIP_DEFLATED) as z:
        z.writestr("mimetype","application/epub+zip",compress_type=ZIP_STORED)
        z.writestr("META-INF/container.xml",'<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:x="urn:catalog-extension" version="1.0"><x:rootfiles><x:rootfile full-path="missing.opf" media-type="application/oebps-package+xml"/></x:rootfiles><rootfiles><rootfile full-path="Book/package.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
        z.writestr("Book/package.opf",f'<package xmlns="http://www.idpf.org/2007/opf" xmlns:x="urn:catalog-extension" version="{version}.0" unique-identifier="uid"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">{foreign}<dc:identifier id="uid">urn:catalog-test:{name}</dc:identifier><dc:title>{escape(title)}</dc:title><dc:creator>{escape(author)}</dc:creator><dc:language>en</dc:language>{modified}{cover_meta}{organization}</metadata><manifest><x:item id="foreign" href="foreign.xhtml" media-type="application/xhtml+xml"/><item id="first" href="first.xhtml" media-type="application/xhtml+xml"{overlay}/><item id="second" href="second.xhtml" media-type="application/xhtml+xml"/>{cover_item}{smil}</manifest><spine><x:itemref idref="foreign"/><itemref idref="first"/><itemref idref="second"{second}/></spine></package>')
        for ch in ("first","second"):
            viewport = '<meta name="viewport" content="width=768,height=1024"/>' if name == "none" and ch == "second" else ''
            z.writestr(f"Book/{ch}.xhtml", f'<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Test</title>{viewport}</head><body><p id="one">Catalog fixture</p></body></html>')
        if timed:z.writestr("Book/first.smil",'<smil xmlns="http://www.w3.org/ns/SMIL" version="3.0"><body><seq/></body></smil>')
        if cover=="svg":
            z.writestr("Book/cover.svg",'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 80 120"><rect width="80" height="120" fill="#326e9a"/><circle cx="40" cy="50" r="20" fill="#ffffff"/></svg>')
        elif cover:z.writestr("Book/cover.png",png((40,160,80) if changed else (180,50,35)),compress_type=ZIP_STORED)
    return path

book("a","Zeta Catalog","Ada Baker",3,"png")
book("b","Alpha Catalog","Zed Author",2,"svg")
book("changed","Beta Revised","Ada Revised",3,"png",True)
book("none","No Cover Catalog","Unknown",3,None)
(a.output/"Minstrel-catalog-bad.epub").write_bytes(b"Not a ZIP archive")
# CRC mismatch of the stored cover member (container and OPF are untouched).
path=book("crc","CRC Catalog","Invalid cover",3,"png")
data=bytearray(path.read_bytes())
with ZipFile(path) as z:
    info=z.getinfo("Book/cover.png")
    offset=info.header_offset
    n,x=struct.unpack_from("<HH",data,offset+26)
    pos=offset+30+n+x
    data[pos+min(32,info.file_size-1)]^=0x40
path.write_bytes(data)
print("Created catalog fixtures:",*[x.name for x in sorted(a.output.glob("Minstrel-catalog-*.epub"))])
