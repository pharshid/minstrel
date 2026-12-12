#!/usr/bin/env python3
"""Exercise the actual guide compiler and the resource included by the native builder."""

from pathlib import Path
import plistlib
import re
import runpy
import subprocess
import sys
import tempfile
import unittest

here = Path(__file__).resolve().parent
script = here / "prepare-user-guide.py"
compile_guide = runpy.run_path(str(script))["compile_guide"]


def bold_labels(topic):
    raw = topic["text"].encode("utf-16-le")
    end = 0
    for start, count in topic["bold"]:
        if start < end or count < 1 or 2 * (start + count) > len(raw):
            raise AssertionError("Invalid UTF-16 range")
        end = start + count
        yield raw[start * 2:end * 2].decode("utf-16-le")


class UserGuideTests(unittest.TestCase):
    def test_native_resource(self):
        source = here.parent / "USER-GUIDE.md"
        expected = compile_guide(source.read_text(encoding="utf-8"))
        with tempfile.TemporaryDirectory() as output:
            target = Path(output) / "UserGuide.plist"
            subprocess.run([sys.executable, "-B", script, source, target], check=True)
            self.assertEqual(expected, target.read_bytes())
        chapters = plistlib.loads(expected)
        self.assertIn("Reading and listening progress", [c["title"] for c in chapters])
        labels = set()
        for chapter in chapters:
            self.assertNotIn("**", chapter["text"])
            labels.update(bold_labels(chapter))
        for label in ("Library → Sources → User guide", "More → User guide",
                      "More → Search this book", "More → Mark as finished",
                      "More → Bookmarks → Add Bookmark", "More → Notes & highlights",
                      "Library → Sources → Online catalogs → Open catalog"):
            self.assertIn(label, labels)

    def test_contextual_help(self):
        controller = (here.parent / "RBUserGuide.m").read_text(encoding="utf-8")
        mapping = controller.split("RBGuideDestinations(void)", 1)[1].split("};", 1)[0]
        topics = dict(re.findall(r'@"(\w+)":@"([^"]+)"', mapping))
        self.assertIn("audio", topics)
        self.assertIn("reading", topics)
        source = (here.parent / "USER-GUIDE.md").read_text(encoding="utf-8")
        chapters = plistlib.loads(compile_guide(source))
        self.assertFalse(set(topics.values()) - {c["title"] for c in chapters})
        labels = {word for c in chapters for word in bold_labels(c)}
        self.assertTrue({"Skip", "Finish", "User guide → Language", "User guide → Replay introduction",
                         "Library → Sources → Book backups", "More → Backup & restore"}.issubset(labels))

    def test_unicode_and_lists(self):
        data = compile_guide("# Test\nIntro\n\n## Search\n- 📖 **Open** the **📚 library**.\n")
        chapter = plistlib.loads(data)[1]
        self.assertEqual(chapter["text"], "• 📖 Open the 📚 library.")
        self.assertEqual(list(bold_labels(chapter)), ["Open", "📚 library"])

    def test_bad_guide_is_a_build_error(self):
        for source in ("", "untitled", "# Title\nNo topics", "# Title\n## Empty",
                       "# Title\nIntro\n## X\n**Unclosed", "# Test\nA\n## Test\nB",
                       "# Title\nA\n### Deep\nB", "# Title\nA\n## X\n"):
            with self.subTest(source=source), self.assertRaises(ValueError):
                compile_guide(source)


if __name__ == "__main__":
    unittest.main(verbosity=2)
