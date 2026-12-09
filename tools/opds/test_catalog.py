import unittest
from pathlib import Path
from catalog import CatalogError, MAX_BYTES, parse

BASE = "https://library.example/catalog/feed"
FIX = Path(__file__).with_name("fixtures")


class CatalogTests(unittest.TestCase):
    def test_equivalent_feeds(self):
        atom, opds = [parse((FIX / name).read_bytes(), BASE)
                      for name in ("feed.xml", "feed.json")]
        self.assertEqual(atom, opds)
        self.assertEqual(opds.publications[0].acquisitions[0].url,
                         "https://library.example/books/example.epub")

    def test_invalid_inputs(self):
        feed = (FIX / "feed.json").read_bytes()
        for data in (b" " * (MAX_BYTES + 1), b"<!DOCTYPE feed><feed/>",
                     b"[" * 33 + b"]" * 33, b"{}", b"<feed/>",
                     feed.replace(b"../books/example.epub", b"file:///tmp/x"),
                     feed.replace(b"../books/example.epub", b"//user@host/x")):
            with self.subTest(data=data[:64]), self.assertRaises(CatalogError):
                parse(data, BASE)
