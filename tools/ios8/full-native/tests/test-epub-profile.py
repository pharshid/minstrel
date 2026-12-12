#!/usr/bin/env python3
"""Exercise native EPUB package and source readers on temporary in-memory ZIPs.

No renderer or audio engine runs here. See EPUB-PROFILE.md for the device
checks required before making any claim about presentation or playback.
"""
import io
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import unittest
from zipfile import ZipFile, ZIP_DEFLATED

ROOT = Path(__file__).resolve().parents[1]
CONTAINER = """<c:container xmlns:c="urn:oasis:names:tc:opendocument:xmlns:container">
<c:rootfiles><c:rootfile full-path="main.opf" media-type="application/oebps-package+xml"/>
</c:rootfiles></c:container>"""
CHAPTER = '<item id="a" href="a.xhtml" media-type="application/xhtml+xml"/>'
REF = '<itemref idref="a"/>'
XHTML = "http://www.w3.org/1999/xhtml"


def xhtml(content):
    return f'<html xmlns="{XHTML}"><head><title>Fixture</title></head><body>{content}</body></html>'


def package(manifest=CHAPTER, refs=REF, spine="", version="3.0", meta=""):
    return f"""<package xmlns="http://www.idpf.org/2007/opf" version="{version}"
        xmlns:d="http://purl.org/dc/elements/1.1/" xmlns:x="urn:other">
        <metadata><d:title>Profile</d:title>{meta}</metadata>
        <manifest>{manifest}</manifest><spine {spine}>{refs}</spine></package>"""


def archive(opf, resources, container=CONTAINER):
    data = io.BytesIO()
    with ZipFile(data, "w") as book:
        book.writestr("mimetype", "application/epub+zip")
        for path, content in {"META-INF/container.xml": container, "main.opf": opf, **resources}.items():
            book.writestr(path, content, compress_type=ZIP_DEFLATED)
    return data.getvalue()


def flags(name):
    return shlex.split(os.environ.get(name, ""))


def xml_flags():
    if shutil.which("pkg-config") and subprocess.run(
            ["pkg-config", "--exists", "libxml-2.0"]).returncode == 0:
        return shlex.split(subprocess.check_output(
            ["pkg-config", "--cflags", "--libs", "libxml-2.0"], text=True))
    return ["-lxml2"]


def compile_probe(output, *sources):
    subprocess.run([*shlex.split(os.environ.get("CC", "cc")), "-std=c99",
                    "-D_POSIX_C_SOURCE=200809L", *flags("CPPFLAGS"), *flags("CFLAGS"),
                    "-I", ROOT, "-UNDEBUG", *(ROOT / source for source in sources),
                    *flags("LDFLAGS"), *xml_flags(), "-lm", "-o", output], check=True)


def probe(binary, mode, data, *args):
    return subprocess.run([binary, mode, *args], input=data, stdout=subprocess.PIPE,
                          check=True).stdout.decode("utf-8").splitlines()


class EPUBProfile(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix="minstrel-profile-")
        cls.addClassCleanup(temp.cleanup)
        cls.inspect = Path(temp.name) / "inspect"
        cls.source = Path(temp.name) / "source"
        # This existing adapter calls RBInspectContainerDocument and both
        # RBInspectPackageProfile paths with exact sibling-member checks.
        compile_probe(cls.inspect, "tests/reliability-inspect.c")
        compile_probe(cls.source, "tests/test-epub-profile.c", "RBCatalogFields.c", "RBBookSearch.c")

    def profiles(self, opf, resources, flow="supported", workspace="supported", container=CONTAINER):
        with ZipFile(io.BytesIO(archive(opf, resources, container))) as book:
            header = probe(self.inspect, "container", book.read("META-INF/container.xml"))
            self.assertEqual(header[:2], ["supported", "main.opf"])
            data = book.read(header[1])
            for mode, expected in (("package", flow), ("workspace", workspace)):
                with self.subTest(profile=mode):
                    status, _, diagnostic = probe(self.inspect, mode, data, *book.namelist())
                    self.assertEqual(status, expected, diagnostic)
                    self.assertEqual(bool(diagnostic), status != "supported")
            return {name: book.read(name) for name in book.namelist()}

    def scan(self, source, query, expected):
        self.assertEqual(probe(self.source, "scan", source, query.encode("utf-16-be").hex()), expected)

    def test_namespace_uris_and_legacy_packages(self):
        prefixed = """<p:package version="3.0" xmlns:p="http://www.idpf.org/2007/opf"
           xmlns:q="http://purl.org/dc/elements/1.1/" xmlns:ext="urn:example">
           <p:metadata><ext:language>ignored</ext:language><q:language>ja</q:language></p:metadata>
           <p:manifest><ext:item id="a"/><p:item id="a" href="a.xhtml" media-type="application/xhtml+xml"/></p:manifest>
           <p:spine><ext:itemref idref="unknown"/><p:itemref idref="a"/></p:spine></p:package>"""
        resources = {"a.xhtml": f'<h:html xmlns:h="{XHTML}"><h:body>日本語</h:body></h:html>'}
        members = self.profiles(prefixed, resources)
        self.assertEqual(probe(self.source, "catalog", members["main.opf"]), ["languages\tja"])
        self.scan(members["a.xhtml"], "日本語", ["hit 0 3", "rows 1 skipped 0 excluded 0"])
        legacy = package(version="2.0").replace(' xmlns="http://www.idpf.org/2007/opf"', "")
        self.profiles(legacy, resources)
        self.profiles(prefixed.replace("http://www.idpf.org/2007/opf", "urn:wrong"),
                      resources, "corrupt", "corrupt")
        wrong = CONTAINER.replace("urn:oasis:names:tc:opendocument:xmlns:container", "urn:wrong")
        self.assertEqual(probe(self.inspect, "container", wrong.encode())[0], "corrupt")

    def test_navigation_is_optional_for_package_inspection(self):
        nav = '<item id="nav" properties="nav" media-type="application/xhtml+xml" href="nav.xhtml"/>'
        ncx = '<item id="toc" media-type="application/x-dtbncx+xml" href="legacy.ncx"/>'
        toc = """<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap>
            <navPoint id="first"><navLabel><text>Start</text></navLabel>
            <content src="a.xhtml#p"/></navPoint></navMap></ncx>"""
        cases = [
            ("no-nav", package(), {}),
            ("absent-ncx", package(CHAPTER + ncx, spine='toc="toc"', version="2.0"), {}),
            ("ncx-only", package(CHAPTER + ncx, spine='toc="toc"', version="2.0"), {"legacy.ncx": toc}),
            ("absent-nav-with-ncx", package(CHAPTER + nav + ncx, spine='toc="toc"'), {"legacy.ncx": toc}),
            ("bad-nav-with-ncx", package(CHAPTER + nav + ncx, spine='toc="toc"'),
             {"legacy.ncx": toc, "nav.xhtml": "<broken>"}),
        ]
        for description, opf, extra in cases:
            with self.subTest(case=description):
                members = self.profiles(opf, {"a.xhtml": xhtml('<p id="p">Start</p>'), **extra})
                if "legacy.ncx" in members:
                    self.assertEqual(probe(self.source, "xml", members["legacy.ncx"]), ["well-formed"])
                if "nav.xhtml" in members:
                    self.assertEqual(probe(self.source, "xml", members["nav.xhtml"]), ["rejected"])
        self.profiles(package(nav, '<itemref idref="nav"/>'), {}, "corrupt", "corrupt")

    def test_repeated_occurrences_and_shared_smil(self):
        items = CHAPTER + CHAPTER.replace('id="a"', 'id="b"')
        second = '<itemref idref="b" linear="no"/>'
        resources = {"a.xhtml": xhtml('<p id="one">A</p>')}
        self.profiles(package(refs=REF + REF), resources, "unsupported")
        self.profiles(package(items, REF + second), resources, "unsupported")
        timed = items.replace('id="b" href="a.xhtml"', 'id="b" href="b.xhtml"')
        timed = timed.replace("<item ", '<item media-overlay="o" ')
        overlay = '<item id="o" href="shared.smil" media-type="application/smil+xml"/>'
        audio = '<item id="track" href="track.mp3" media-type="audio/mpeg"/>'
        opf = package(timed + overlay + audio, REF + second)
        smil = """<s:smil xmlns:s="http://www.w3.org/ns/SMIL"><s:body><s:seq>
          <s:par><s:text src="a.xhtml#one"/><s:audio src="track.mp3" clipBegin="0s" clipEnd="1s"/></s:par>
          <s:par><s:text src="b.xhtml#two"/><s:audio src="track.mp3" clipBegin="1s" clipEnd="2s"/></s:par>
          </s:seq></s:body></s:smil>"""
        resources.update({"b.xhtml": xhtml('<p id="two">B</p>'), "track.mp3": b"metadata fixture"})
        self.profiles(opf, resources, "corrupt", "corrupt")
        resources["shared.smil"] = smil
        members = self.profiles(opf, resources, "unsupported")
        self.assertEqual(probe(self.source, "smil", members["shared.smil"]),
                         ["a.xhtml#one\ttrack.mp3\t0.000\t1.000", "b.xhtml#two\ttrack.mp3\t1.000\t2.000", "valid-smil"])
        self.profiles(opf.replace("application/smil+xml", "text/plain"), resources, "unsupported", "unsupported")
        self.profiles(opf.replace('media-overlay="o"', 'media-overlay="missing"'),
                      resources, "corrupt", "corrupt")

    def test_multiple_rootfiles_and_mixed_layout(self):
        second = '<c:rootfile full-path="alternate.opf" media-type="application/oebps-package+xml"/>'
        container = CONTAINER.replace("</c:rootfiles>", second + "</c:rootfiles>")
        items = CHAPTER + '<item id="fixed" href="fixed.xhtml" media-type="application/xhtml+xml"/>'
        refs = REF + '<itemref idref="fixed" properties="page-spread-left rendition:layout-pre-paginated"/>'
        alternate = package(items, refs, 'page-progression-direction="rtl"')
        fixed = xhtml('<p style="position:absolute;left:40px;top:80px">Caption</p>').replace(
            "<head>", '<head><meta name="viewport" content="width=720,height=960"/>')
        resources = {"a.xhtml": xhtml("Flow"), "fixed.xhtml": fixed, "alternate.opf": alternate}
        with ZipFile(io.BytesIO(archive(package(), resources, container))) as book:
            header = probe(self.inspect, "container", book.read("META-INF/container.xml"))
            self.assertEqual(header[:2], ["needs-inspection", "main.opf"])
            self.assertEqual(probe(self.inspect, "package", book.read(header[1]), *book.namelist())[0],
                             "supported")
            other = book.read("alternate.opf")
            self.assertEqual(probe(self.inspect, "package", other, *book.namelist())[0], "unsupported")
            self.assertEqual(probe(self.inspect, "workspace", other, *book.namelist())[0], "supported")
        # A missing viewport cannot be diagnosed by the OPF inspector alone.
        self.profiles(alternate, {**resources, "fixed.xhtml": xhtml("No viewport")}, "unsupported")

    def test_embedded_fonts_and_obfuscation(self):
        opf = package(CHAPTER + '<item id="font" href="type.otf" media-type="font/otf"/>')
        chapter = xhtml('<p>Font fallback</p>').replace(
            "<head>", "<head><style>@font-face{font-family:Fixture;src:url('type.otf')}p{font-family:Fixture}</style>")
        resources = {"a.xhtml": chapter, "type.otf": b"metadata fixture"}
        plain = self.profiles(opf, resources)
        self.scan(plain["a.xhtml"], "Font fallback", ["hit 0 13", "rows 1 skipped 0 excluded 0"])
        idpf = "http://www.idpf.org/2008/embedding"
        adobe = "http://ns.adobe.com/pdf/enc#RC"
        for algorithm, name, diagnostic in [(idpf, "type.otf", "obfuscated-fonts"),
                                            (adobe, "type.TTF", "obfuscated-fonts"),
                                            (idpf, "type.woff", "obfuscated-fonts"),
                                            (idpf, "a.xhtml", "unrecognized-protection"),
                                            ("urn:unknown", "type.otf", "unrecognized-protection")]:
            with self.subTest(algorithm=algorithm, file=name):
                encryption = f"""<encryption xmlns:z="http://www.w3.org/2001/04/xmlenc#">
                    <z:EncryptedData><z:EncryptionMethod Algorithm="{algorithm}"/>
                    <z:CipherData><z:CipherReference URI="{name}"/></z:CipherData>
                    </z:EncryptedData></encryption>"""
                filename = name if name != "a.xhtml" else "type.otf"
                members = {filename: resources["type.otf"], "META-INF/encryption.xml": encryption,
                           "a.xhtml": chapter.replace("type.otf", filename)}
                font_opf = opf.replace("type.otf", filename).replace("font/otf", "font/" + filename.split(".")[-1].lower())
                with ZipFile(io.BytesIO(archive(font_opf, members))) as book:
                    self.assertEqual(probe(self.source, "protection", book.read("META-INF/encryption.xml")),
                                     [diagnostic])
                    self.assertEqual(probe(self.inspect, "encrypted", book.read("main.opf"), *book.namelist())[0],
                                     "unsupported")

    def test_source_regions_and_svg_spine(self):
        svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20"><rect width="8" height="9"/></svg>'
        image = '<item id="svg" media-type="image/svg+xml" href="shape.svg"/>'
        members = self.profiles(package(image, '<itemref idref="svg"/>'), {"shape.svg": svg}, "unsupported")
        self.assertEqual(probe(self.source, "xml", members["shape.svg"]), ["well-formed"])
        for region in ('<table><tr><th>hidden</th><td rowspan="2">A</td></tr></table>',
                       '<svg xmlns="http://www.w3.org/2000/svg"><text>hidden</text></svg>',
                       '<math xmlns="http://www.w3.org/1998/Math/MathML"><mi>hidden</mi></math>'):
            with self.subTest(region=region):
                source = self.profiles(package(), {"a.xhtml": xhtml(f"before{region}after")})["a.xhtml"]
                self.scan(source, "hidden", ["rows 0 skipped 0 excluded 1"])
                self.scan(source, "before after", ["rows 0 skipped 0 excluded 1"])
                self.scan(source, "after", ["hit 7 5", "rows 1 skipped 0 excluded 1"])

    def test_mixed_direction_cjk_ruby_vertical_source_order(self):
        cases = [
            ('<p dir="rtl">אב <span dir="ltr">AB</span> 漢字</p>', "אב AB 漢字", 8),
            ('<p lang="ja">日<em>本</em>語😀</p>', "日本語😀", 5),
            ('<p><ruby>漢<rt>かん</rt>字<rt>じ</rt></ruby></p>', "漢かん字じ", 5),
            ('<p style="writing-mode:vertical-rl">縦書き</p>', "縦書き", 3),
        ]
        for content, logical, units in cases:
            with self.subTest(query=logical):
                source = self.profiles(package(spine='page-progression-direction="rtl"'),
                                       {"a.xhtml": xhtml(content)})["a.xhtml"]
                self.scan(source, logical, [f"hit 0 {units}", "rows 1 skipped 0 excluded 0"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
