#!/usr/bin/env python3
"""Build a reproducible R1 EPUB corpus and OPDS feed using only synthetic text."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import struct
from zipfile import ZipFile, ZipInfo

# The first verdict is the package inspector's result. The second requires
# extracting the book and opening it on the device.
CASES = {
    "single": ("supported", "open"),
    "unequal": ("supported", "open"),
    "multiple": ("needs-inspection", "open-first"),
    "package-fxl": ("unsupported", "reject"),
    "spine-fxl": ("unsupported", "reject"),
    "encryption": ("unsupported", "reject"),
    "dangling-id": ("corrupt", "reject"),
    "late-crc": ("supported", "crc-error"),
}


def navigation(legacy, uid, chapters):
    if legacy:
        return (
            '<!DOCTYPE ncx PUBLIC "-//NISO//DTD ncx 2005-1//EN" '
            '"http://www.daisy.org/z3986/2005/ncx-2005-1.dtd">'
            '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">'
            f'<head><meta name="dtb:uid" content="{uid}"/><meta name="dtb:depth" content="1"/>'
            '<meta name="dtb:totalPageCount" content="0"/><meta name="dtb:maxPageNumber" content="0"/></head>'
            '<docTitle><text>R1 single</text></docTitle><navMap>'
            '<navPoint id="start" playOrder="1"><navLabel><text>Start</text></navLabel>'
            '<content src="first.xhtml"/></navPoint>'
            '<navPoint id="half" playOrder="2"><navLabel><text>Halfway</text></navLabel>'
            '<content src="first.xhtml#half"/></navPoint></navMap></ncx>')
    items = "".join(f'<li><a href="{name}.xhtml#start">{name.title()}</a></li>'
                    for name, _ in chapters)
    return ('<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">'
            '<head><title>Contents</title></head><body><nav epub:type="toc">'
            f'<ol>{items}</ol></nav></body></html>')


def chapter(name, count, fixed):
    viewport = '<meta name="viewport" content="width=768,height=1024"/>' if fixed else ''
    paragraphs = []
    for i in range(count):
        anchor = ' id="half"' if i == count // 2 else ''
        paragraphs.append(
            f'<p{anchor}>{name.title()} paragraph {i+1:03d}. The café near the river '
            'opens at dawn. The first train reaches the next town before breakfast.</p>')
    return ('<html xmlns="http://www.w3.org/1999/xhtml">'
            f'<head><title>{name.title()}</title>{viewport}</head>'
            f'<body><h1 id="start">{name.title()}</h1>{"".join(paragraphs)}</body></html>')


def book(case):
    legacy = case == "single"
    uid = f"urn:minstrel:r1:{case}"
    version = "2.0" if legacy else "3.0"
    chapters = [("first", 2)]
    if legacy:
        chapters = [("first", 100)]
    elif case == "unequal":
        chapters = [("first", 4), ("supplement", 60), ("last", 96)]
    elif case == "late-crc":
        chapters.append(("last", 4))

    nav = "toc.ncx" if legacy else "nav.xhtml"
    toc = ' toc="nav"' if legacy else ''
    metadata = '' if legacy else '<meta property="dcterms:modified">2026-12-12T00:00:00Z</meta>'
    if case == "package-fxl":
        metadata += '<meta property="rendition:layout">pre-paginated</meta>'
    manifest = ('<item id="nav" href="toc.ncx" media-type="application/x-dtbncx+xml"/>' if legacy
                else '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>')
    spine = ""
    for name, _ in chapters:
        manifest += f'<item id="{name}" href="{name}.xhtml" media-type="application/xhtml+xml"/>'
        ref = "missing" if case == "dangling-id" else name
        attrs = ' linear="no"' if name == "supplement" else ''
        if case == "spine-fxl":
            attrs = ' properties="page-spread-right rendition:layout-pre-paginated"'
        spine += f'<itemref idref="{ref}"{attrs}/>'

    package = (
        f'<package xmlns="http://www.idpf.org/2007/opf" version="{version}" unique-identifier="uid">'
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
        f'<dc:identifier id="uid">{uid}</dc:identifier><dc:title>R1 {case}</dc:title>'
        f'<dc:language>en</dc:language>{metadata}</metadata>'
        f'<manifest>{manifest}</manifest><spine{toc}>{spine}</spine></package>')
    members = {
        "mimetype": "application/epub+zip",
        "META-INF/container.xml": (
            '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">'
            '<rootfiles><rootfile full-path="Book/package.opf" '
            'media-type="application/oebps-package+xml"/></rootfiles></container>'),
        "Book/package.opf": package,
        "Book/" + nav: navigation(legacy, uid, chapters),
    }
    if case == "multiple":
        alternate = '<rootfile full-path="Book/alternate.opf" media-type="application/oebps-package+xml"/>'
        members["META-INF/container.xml"] = members["META-INF/container.xml"].replace(
            "</rootfiles>", alternate + "</rootfiles>")
        members["Book/alternate.opf"] = package.replace("R1 multiple", "R1 alternate")
    if case == "encryption":
        # Declaration only. The reader explicitly rejects encryption.xml.
        members["META-INF/encryption.xml"] = (
            '<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container"/>')
    for name, count in chapters:
        prefix = ('<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.1//EN" '
                  '"http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd">' if legacy else '')
        members[f"Book/{name}.xhtml"] = prefix + chapter(name, count, case.endswith("-fxl"))

    buffer = io.BytesIO()
    with ZipFile(buffer, "w") as archive:
        for path, content in members.items():
            entry = ZipInfo(path, date_time=(2026, 12, 12, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = 0o100644 << 16
            archive.writestr(entry, content)
        last = archive.infolist()[-1]
    result = bytearray(buffer.getvalue())
    if case == "late-crc":
        # Flip one content byte in the last stored member. Both ZIP headers
        # and all other entries stay intact, making this a late CRC failure.
        offset = last.header_offset
        name_size, extra_size = struct.unpack_from("<HH", result, offset + 26)
        offset += 30 + name_size + extra_size
        result[result.index(b"river", offset)] = ord("g")
    return bytes(result)


def generate(output):
    output.mkdir(parents=True, exist_ok=True)
    if any(output.iterdir()):
        raise SystemExit("Use an empty fixture directory.")
    expected, publications = {}, []
    for case, (verdict, outcome) in CASES.items():
        name = f"Minstrel-R1-{case}.epub"
        data = book(case)
        (output / name).write_bytes(data)
        expected[name] = dict(package=verdict, reader=outcome, sha256=hashlib.sha256(data).hexdigest())
        publications.append({"metadata": {"title": f"R1 {case}"},
                             "links": [{"href": name, "type": "application/epub+zip",
                                        "rel": "http://opds-spec.org/acquisition/open-access"}]})
    feed = {"metadata": {"title": "Minstrel R1"}, "publications": publications}
    for path, obj in (("catalog.json", feed), ("expected.json", expected)):
        (output / path).write_bytes((json.dumps(obj, indent=2, sort_keys=True) + "\n").encode())
    print(f"Generated {len(CASES)} EPUBs, catalog.json and expected.json in {output}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="empty fixture directory")
    generate(parser.parse_args().output)
