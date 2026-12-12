#!/usr/bin/env python3
"""Exercise R1 EPUB headers through the reader's portable inspector, offline."""
import hashlib
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest
from xml.etree import ElementTree as ET
from zipfile import ZipFile, ZIP_STORED

HERE = Path(__file__).resolve().parent
OPF = "{http://www.idpf.org/2007/opf}"
XHTML = "{http://www.w3.org/1999/xhtml}"
NCX = "{http://www.daisy.org/z3986/2005/ncx/}"


def flags(name, default=""):
    return shlex.split(os.environ.get(name, default))


def build_inspector(path):
    xml = ["-lxml2"]
    if shutil.which("pkg-config") and subprocess.run(
            ["pkg-config", "--exists", "libxml-2.0"]).returncode == 0:
        xml = shlex.split(subprocess.check_output(
            ["pkg-config", "--cflags", "--libs", "libxml-2.0"], text=True))
    subprocess.run([*flags("CC", "cc"), "-std=c99", "-D_POSIX_C_SOURCE=200809L",
                    *flags("CPPFLAGS"), *flags("CFLAGS"), HERE / "reliability-inspect.c",
                    *flags("LDFLAGS"), *xml, "-o", path], check=True)


class ReliabilityFixtures(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix="minstrel-r1-")
        cls.root = Path(cls.tmp.name)
        cls.corpus = cls.root / "corpus"
        cls.probe = cls.root / "inspect"
        build_inspector(cls.probe)
        cls.generate(cls.corpus)
        cls.expected = json.loads((cls.corpus / "expected.json").read_bytes())

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    @staticmethod
    def generate(folder):
        subprocess.run([sys.executable, "-B", HERE / "make-reliability-fixtures.py",
                        folder], check=True, stdout=subprocess.PIPE)

    def inspect(self, kind, data, members=()):
        status, path, reason = subprocess.check_output(
            [self.probe, kind, *members], input=data).decode("utf-8").splitlines()
        self.assertEqual(bool(reason), status != "supported")
        return status, path

    def test_deterministic_feed_and_books(self):
        second = self.root / "second"
        self.generate(second)
        def snapshot(folder):
            return {file.name: file.read_bytes() for file in folder.iterdir()}
        self.assertEqual(snapshot(self.corpus), snapshot(second))
        feed = json.loads((self.corpus / "catalog.json").read_bytes())
        links = [row["links"][0] for row in feed["publications"]]
        self.assertCountEqual([link["href"] for link in links], self.expected)
        for link in links:
            self.assertEqual(link["type"], "application/epub+zip")
            path = self.corpus / link["href"]
            self.assertEqual(hashlib.sha256(path.read_bytes()).hexdigest(),
                             self.expected[path.name]["sha256"])

    def test_package_verdicts_and_crc(self):
        expected = {"single": "supported", "unequal": "supported", "multiple": "needs-inspection",
                    "package-fxl": "unsupported", "spine-fxl": "unsupported",
                    "encryption": "unsupported", "dangling-id": "corrupt", "late-crc": "supported"}
        self.assertEqual(set(self.expected), {f"Minstrel-R1-{case}.epub" for case in expected})
        for case, verdict in expected.items():
            name = f"Minstrel-R1-{case}.epub"
            with self.subTest(case=case), ZipFile(self.corpus / name) as archive:
                self.assertEqual(archive.namelist()[0], "mimetype")
                self.assertEqual(archive.getinfo("mimetype").compress_type, ZIP_STORED)
                self.assertEqual(archive.read("mimetype"), b"application/epub+zip")
                status, opf = self.inspect("container", archive.read("META-INF/container.xml"))
                self.assertEqual(status, "needs-inspection" if case == "multiple" else "supported")
                self.assertEqual(opf, "Book/package.opf")
                encrypted = "META-INF/encryption.xml" in archive.namelist()
                siblings = [Path(p).name for p in archive.namelist() if Path(p).parent == Path(opf).parent]
                package, _ = self.inspect("encrypted" if encrypted else "package", archive.read(opf), siblings)
                self.assertEqual(package, "supported" if case == "multiple" else verdict)
                workspace, _ = self.inspect("encrypted" if encrypted else "workspace", archive.read(opf), siblings)
                self.assertEqual(workspace, self.expected[name]["workspacePackage"])
                if case == "unequal":
                    siblings.remove("last.xhtml")
                    self.assertEqual(self.inspect("package", archive.read(opf), siblings)[0], "corrupt")
                self.assertEqual(self.expected[name]["package"], verdict)
                if case == "late-crc":
                    self.assertEqual(archive.namelist()[-1], "Book/last.xhtml")
                    self.assertEqual(archive.testzip(), "Book/last.xhtml")
                    self.assertEqual(self.expected[name]["reader"], "crc-error")
                else:
                    self.assertIsNone(archive.testzip())
                    for member in archive.namelist()[1:]:
                        ET.fromstring(archive.read(member))

    def test_fixed_mixed_and_multiple_renditions(self):
        with ZipFile(self.corpus / "Minstrel-R1-package-fxl.epub") as archive:
            spine = ET.fromstring(archive.read("Book/package.opf")).find(OPF + "spine")
            self.assertEqual(spine.get("page-progression-direction"), "rtl")
            self.assertEqual([r.get("idref") for r in spine], ["first", "right", "left"])
            for side, viewport in (("left", "width=600,height=900"), ("right", "width=960,height=640")):
                page = ET.fromstring(archive.read(f"Book/{side}.xhtml"))
                self.assertEqual(page.find(".//*[@name='viewport']").get("content"), viewport)
                if side == "left":
                    resource = page.find(".//*[@id='colors']").get("src")
                    self.assertEqual(resource, "swatches.svg")
                    self.assertEqual(len(ET.fromstring(archive.read("Book/" + resource))), 2)
                else:
                    self.assertIn("left:96px", page.find(".//*[@id='start']").get("style"))
        with ZipFile(self.corpus / "Minstrel-R1-spine-fxl.epub") as archive:
            spine = ET.fromstring(archive.read("Book/package.opf")).find(OPF + "spine")
            self.assertIn("rendition:layout-pre-paginated", spine[0].get("properties"))
            self.assertIsNone(spine[1].get("properties"))
        with ZipFile(self.corpus / "Minstrel-R1-multiple.epub") as archive:
            mapping = ET.fromstring(archive.read("Book/map.xhtml"))
            anchors = [node.get("href") for node in mapping.iter(XHTML + "a")]
            self.assertEqual(anchors, ["first.xhtml#start", "bonjour.xhtml#salut"])
            for target in anchors:
                name, fragment = target.split("#")
                section = ET.fromstring(archive.read("Book/" + name))
                self.assertIsNotNone(section.find(f".//*[@id='{fragment}']"))
            names = [Path(p).name for p in archive.namelist()]
            alternate = archive.read("Book/alternate.opf")
            self.assertEqual(self.inspect("workspace", alternate, names)[0], "supported")
            self.assertEqual(self.inspect("package", alternate, names)[0], "unsupported")

    def test_navigation_and_linear_spine(self):
        with ZipFile(self.corpus / "Minstrel-R1-single.epub") as archive:
            opf = ET.fromstring(archive.read("Book/package.opf"))
            self.assertEqual(opf.get("version"), "2.0")
            self.assertEqual(len(opf.find(OPF + "spine")), 1)
            ncx = ET.fromstring(archive.read("Book/toc.ncx"))
            self.assertIn("first.xhtml#half", [n.get("src") for n in ncx.iter(NCX + "content")])
            self.assertIsNotNone(ET.fromstring(archive.read("Book/first.xhtml")).find(".//*[@id='half']"))
        with ZipFile(self.corpus / "Minstrel-R1-unequal.epub") as archive:
            opf = ET.fromstring(archive.read("Book/package.opf"))
            self.assertEqual(opf.get("version"), "3.0")
            refs = [(r.get("idref"), r.get("linear", "yes")) for r in opf.find(OPF + "spine")]
            self.assertEqual(refs, [("first", "yes"), ("supplement", "no"), ("last", "yes")])
            nav = ET.fromstring(archive.read("Book/nav.xhtml"))
            self.assertEqual([a.get("href") for a in nav.iter(XHTML + "a")],
                             [name + ".xhtml#start" for name, _ in refs])
            for (name, _), count in zip(refs, (4, 60, 96)):
                section = ET.fromstring(archive.read("Book/" + name + ".xhtml"))
                self.assertEqual(len(section.findall(".//" + XHTML + "p")), count)
                self.assertIsNotNone(section.find(".//*[@id='start']"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
