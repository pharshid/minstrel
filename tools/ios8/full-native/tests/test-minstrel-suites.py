#!/usr/bin/env python3
"""Offline contract checks for Minstrel Checks. No device or network access."""
import json
from pathlib import Path
import re
import unittest

HERE = Path(__file__).resolve().parent
NATIVE = HERE.parent
GROUPS = {"automatic", "cold", "background", "unsupported", "external", "manual", "observation"}
FIELDS = {"name", "args", "report", "timeout", "group", "notes"}
FORMATS = ("mp3", "m4b", "abz")


def unique_keys(pairs):
    record = dict(pairs)
    if len(record) != len(pairs):
        raise ValueError(f"duplicate JSON key in {record}")
    return record


class SuiteContract(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.rows = json.loads((HERE / "minstrel-suites.json").read_text(encoding="utf-8"),
                              object_pairs_hook=unique_keys)
        cls.by_name = {s["name"]: s for s in cls.rows}
        cls.sources = {p.name: p.read_text(encoding="utf-8") for p in NATIVE.glob("*.m")}
        cls.source = "\n".join(cls.sources.values())

    def test_schema(self):
        self.assertIsInstance(self.rows, list)
        self.assertEqual(len(self.rows), len(self.by_name), "duplicate suite name")
        self.assertEqual(len(self.rows), len({tuple(s["args"]) for s in self.rows}),
                         "two suites use the same launch arguments")
        self.assertEqual({s["group"] for s in self.rows}, GROUPS)
        for s in self.rows:
            with self.subTest(suite=s["name"]):
                self.assertEqual(set(s) - {"reference"}, FIELDS)
                if "reference" in s:
                    self.assertIs(s["reference"], True)
                self.assertRegex(s["name"], r"^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$")
                self.assertRegex(s["report"], r"^native-[a-z0-9-]+\.plist$")
                self.assertIs(type(s["timeout"]), int)
                self.assertTrue(0 < s["timeout"] <= 3600)
                self.assertTrue(s["notes"].strip())
                self.assertIsInstance(s["args"], list)
                self.assertTrue(s["args"])
                self.assertEqual(len(set(s["args"])), len(s["args"]))
                for arg in s["args"]:
                    self.assertRegex(arg, r"^--[a-z][a-z0-9-]*(?:=(?:[a-z0-9-]+|<[a-z-]+>))?$")
                    if "<" in arg:
                        self.assertEqual(s["group"], "external")

    def test_source_coverage(self):
        # Match launch selectors, including selectors whose value is an origin.
        selectors = set(re.findall(r'@"(--(?:verify-|observe-native-)[a-z0-9-]+)=?"', self.source))
        listed = {a.partition("=")[0] for s in self.rows for a in s["args"]}
        self.assertFalse(selectors - listed, f"unlisted native selectors: {selectors - listed}")
        for s in self.rows:
            with self.subTest(suite=s["name"]):
                for arg in s["args"]:
                    flag, eq, _ = arg.partition("=")
                    if flag == "--interactive-reading":
                        self.assertIn(flag, (NATIVE / "R1-FIXTURES.md").read_text(encoding="utf-8"))
                    else:
                        self.assertTrue('@"' + flag + eq + '"' in self.source, f"unknown argument {arg}")
                filename = s["report"]
                # RBAppearanceReport appends the extension inside its path helper.
                if filename == "native-appearance-result.plist":
                    filename = filename[:-6]
                self.assertTrue('@"' + filename + '"' in self.source, f"unknown report {filename}")
        previews = set(re.findall(r'\[self capture:@"([a-z-]+)"\]', self.sources["RBReaderUIValidation.m"]))
        self.assertEqual(previews, {s["name"][8:] for s in self.rows if s["name"].startswith("preview-")})
        for state in previews:
            s = self.by_name["preview-" + state]
            self.assertEqual(s["group"], "observation")
            self.assertEqual(s["args"], ["--verify-native-reader-ui", "--observe-reader-ui=" + state])
            self.assertEqual(s["report"], "native-reader-ui-preview.plist")

    def test_observations(self):
        previews = {s["name"] for s in self.rows if s["name"].startswith("preview-")}
        self.assertEqual(len(previews), 12)
        observations = {s["name"] for s in self.rows if s["group"] == "observation"}
        self.assertEqual(observations, previews | {"library-observation"})
        library = self.by_name["library-observation"]
        self.assertEqual(library["args"], ["--observe-native-library"])
        self.assertEqual(library["report"], "native-catalog-observation.plist")
        for name in observations:
            with self.subTest(suite=name):
                notes = self.by_name[name]["notes"]
                for phrase in ("--with-observations", "system screenshot", "visual review"):
                    self.assertIn(phrase, notes)
        for name in ("hardware", "interactive-reading"):
            self.assertEqual(self.by_name[name]["group"], "manual")

    def test_storyteller_boundary(self):
        diagnostic = self.by_name["storyteller-network"]
        self.assertEqual(diagnostic["args"], ["--verify-storyteller-network"])
        self.assertEqual(diagnostic["group"], "automatic")
        self.assertEqual(diagnostic["report"], "native-storyteller-network.plist")
        for name in ("storyteller-health", "storyteller-live", "storyteller-reader-live", "online-live", "online-fixture"):
            self.assertEqual(self.by_name[name]["group"], "external")

    def test_dispatch_boundaries(self):
        # The local interface diagnostic is the only Storyteller command
        # eligible for automatic dispatch. Live requests require a test origin.
        for s in self.rows:
            with self.subTest(suite=s["name"]):
                args = s["args"]
                if args == ["--verify-storyteller-network"]:
                    self.assertEqual(s["name"], "storyteller-network")
                    continue
                if any("storyteller" in arg for arg in args):
                    self.assertEqual(s["group"], "external")
                if any(a.startswith("--observe-") for a in args):
                    self.assertEqual(s["group"], "manual" if s["name"] == "hardware" else "observation")
                if s["group"] not in ("automatic", "cold"):
                    continue
                self.assertTrue(args[0].startswith("--verify-native-"))
                if s["name"] != "catalog-synthetic" and not s["name"].startswith("audiobook-"):
                    self.assertEqual(len(args), 1)
        for name in ("speed-fallback-only", "background-fallback", "real-interruption", "backend-trace"):
            self.assertEqual(self.by_name[name]["group"], "unsupported")
        for name in ("lifecycle", "endurance", "listening-background"):
            self.assertEqual(self.by_name[name]["group"], "background")
        self.assertEqual({s["name"] for s in self.rows if s.get("reference")}, {"catalog"})

    def test_catalog_editions(self):
        original = self.by_name["catalog"]
        synthetic = self.by_name["catalog-synthetic"]
        self.assertEqual(synthetic["group"], "automatic")
        self.assertEqual(synthetic["args"], ["--verify-native-catalog", "--synthetic-catalog"])
        self.assertEqual(synthetic["report"], "native-catalog-synthetic-result.plist")
        self.assertNotEqual(original["report"], synthetic["report"])
        self.assertNotIn("reference", synthetic)
        self.assertIs(original["reference"], True)
        generator = (HERE / "prepare-device-fixtures.py").read_text(encoding="utf-8")
        validator = self.sources["RBLibraryValidation.m"]
        for value in ("Minstrel-reference-fixture.epub", "Minstrel Synthetic Reference", "Minstrel Tests"):
            self.assertTrue(value in generator, value)
            self.assertTrue('@"' + value + '"' in validator, value)

    def test_foreground_and_storage_reports(self):
        # Lock down the nonuniform report paths, including final reports that
        # share a prefix with an earlier diagnostic or progress file.
        names = "reliability reader catalog appearance smil p0 gaps speed listening comics abz library plain text playback prepared"
        cold = ["storage-write", "storage-restore", "cache-repair"]
        aliases = {"reader": "reader-ui", "plain": "plain-books"}
        reports = {"reader": "reader-ui-result", "p0": "p0-reader-result", "comics": "comic-result",
                   "text": "text-coverage", "playback": "playback-transitions",
                   "prepared": "playback-transitions"}
        for name in names.split() + cold:
            with self.subTest(suite=name):
                s = self.by_name[name]
                self.assertEqual(s["group"], "cold" if name in cold else "automatic")
                self.assertEqual(s["args"], ["--verify-native-" + aliases.get(name, name)])
                stem = name if name in cold else reports.get(name, name + "-result")
                self.assertEqual(s["report"], f"native-{stem}.plist")
        self.assertEqual([s["name"] for s in self.rows if s["name"] in cold], cold)

    def test_keychain_restart_pair(self):
        names = [s["name"] for s in self.rows]
        self.assertLess(names.index("keychain-seed"), names.index("keychain-restore"))
        for phase in ("seed", "restore"):
            suite = self.by_name["keychain-" + phase]
            self.assertEqual(suite["group"], "cold")
            self.assertEqual(suite["args"], ["--verify-native-keychain-" + phase])
            self.assertEqual(suite["report"], "native-keychain-" + phase + ".plist")
            self.assertNotIn("reference", suite)
        self.assertIn("RBStorytellerKeychainRestartValidation", self.sources["main.m"])
        self.assertIn('@"fixture-keychain-cold-restart"', self.sources["RBStorytellerLogin.m"])

    def test_journal_restart_pair(self):
        names = [s["name"] for s in self.rows]
        self.assertLess(names.index("journal-seed"), names.index("journal-restore"))
        for phase in ("seed", "restore"):
            suite = self.by_name["journal-" + phase]
            self.assertEqual(suite["group"], "cold")
            self.assertEqual(suite["args"], ["--verify-native-journal-" + phase])
            self.assertEqual(suite["report"], "native-journal-" + phase + ".plist")
            self.assertNotIn("reference", suite)
        self.assertIn("RBStorytellerJournalRestartValidation", self.sources["main.m"])
        fixture = self.sources["RBStorytellerJournalValidation.m"]
        self.assertIn('#ifdef RB_VALIDATION_MAILBOX', fixture)
        self.assertIn('@"local.dev.minstreltext.validation"', fixture)
        self.assertIn('@"Validation-Pending-Position-v1"', fixture)

    def test_audiobook_variants(self):
        variants = [("", [], "automatic"), ("-background", ["--audiobook-background"], "background"),
                    ("-seed", ["--audiobook-persistence=seed"], "cold"),
                    ("-restore", ["--audiobook-persistence=restore"], "cold")]
        expected = set()
        for fmt in FORMATS:
            for suffix, options, group in variants:
                name = "audiobook-" + fmt + suffix
                expected.add(name)
                s = self.by_name[name]
                self.assertEqual(s["group"], group)
                self.assertEqual(s["args"], ["--verify-native-audiobook", "--audiobook-format=" + fmt, *options])
            names = list(self.by_name)
            self.assertLess(names.index(f"audiobook-{fmt}-seed"), names.index(f"audiobook-{fmt}-restore"))
        for suffix, options, group in variants[:2]:
            name = "audiobook-handoff" + suffix
            expected.add(name)
            s = self.by_name[name]
            self.assertEqual(s["group"], group)
            self.assertEqual(s["args"], ["--verify-native-audiobook", "--audiobook-format=mp3",
                                         "--audiobook-handoff", *options])
        self.assertEqual(expected, {s["name"] for s in self.rows if s["args"][0] == "--verify-native-audiobook"})
        for name in expected:
            self.assertEqual(self.by_name[name]["report"], "native-audiobook-result.plist")


if __name__ == "__main__":
    unittest.main()
