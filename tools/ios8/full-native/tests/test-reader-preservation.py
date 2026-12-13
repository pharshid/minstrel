#!/usr/bin/env python3
"""Synthetic preservation gates: no device APIs or private publication reads."""
from contextlib import closing, redirect_stderr, redirect_stdout
import datetime
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import plistlib
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

import reader_preservation as preservation
import reader_restore as restore

SPEC = importlib.util.spec_from_file_location(
    "preservation_store_fixture", Path(__file__).with_name("verify-store-recovery.py"))
STORE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(STORE)

PREFS = "Library/Preferences/local.dev.minstreltext.plist"
UPDATED = datetime.datetime(2026, 1, 1, 12, 0, 1, 500000, tzinfo=datetime.timezone.utc).timestamp()
CATALOG_SCHEMA = """
CREATE TABLE reading_intent(book TEXT PRIMARY KEY NOT NULL,format TEXT NOT NULL,data BLOB NOT NULL);
CREATE TABLE reading_profile(id INTEGER PRIMARY KEY,path TEXT NOT NULL,identity TEXT NOT NULL,profile TEXT NOT NULL,UNIQUE(path,identity,profile));
CREATE TABLE reading_length(profile_id INTEGER NOT NULL REFERENCES reading_profile(id) ON DELETE CASCADE,chapter TEXT NOT NULL,units INTEGER NOT NULL CHECK(units>=0 AND units<=4294967295),PRIMARY KEY(profile_id,chapter));
CREATE TRIGGER trim_reading_profiles AFTER INSERT ON reading_profile BEGIN
 DELETE FROM reading_profile WHERE path=NEW.path AND (identity<>NEW.identity OR id NOT IN
 (SELECT id FROM reading_profile WHERE path=NEW.path AND identity=NEW.identity ORDER BY id DESC LIMIT 3)); END;
CREATE TABLE metadata(path TEXT PRIMARY KEY NOT NULL,identity TEXT NOT NULL,data BLOB NOT NULL);
CREATE TABLE listening_summary(path TEXT PRIMARY KEY NOT NULL,identity TEXT NOT NULL,data BLOB NOT NULL);
"""


def manifest_for(snapshot):
    directories, files, metadata = [], [], {}
    for path in sorted(snapshot.rglob("*")):
        name = path.relative_to(snapshot).as_posix()
        if path.name == "manifest.json" or name == "Library":
            continue
        if path.is_dir():
            directories.append(name)
            metadata[name] = {"st_ifmt": "S_IFDIR", "st_mtime": "2026-01-01T12:00:02.000000+00:00"}
        else:
            data = path.read_bytes()
            files.append({"path": name, "size": len(data),
                          "sha256": hashlib.sha256(data).hexdigest(),
                          "remote_sha1": hashlib.sha1(data).hexdigest()})
            metadata[name] = {"st_ifmt": "S_IFREG", "st_size": len(data),
                              "st_mtime": "2026-01-01T12:00:02.000000+00:00"}
    result = {"schema": 1, "status": "complete", "bundle": restore.BUNDLE,
              "model": "iPad2,6", "os": "6.1.3", "version": "0.39.1", "build": "41",
              "device_udid_sha256": "a" * 64,
              "roots": [{"path": name, "present": (snapshot / name).is_dir()} for name in restore.ROOTS],
              "directories": directories, "files": files, "tree_metadata": metadata,
              "consistency": {"atomic": False, "pre_post_match": True, "per_copy_verified": True}}
    (snapshot / "manifest.json").write_text(json.dumps(result, sort_keys=True), encoding="utf-8")
    return result


def hashes(root):
    return {path.relative_to(root).as_posix(): hashlib.sha256(path.read_bytes()).hexdigest()
            for path in root.rglob("*") if path.is_file()}


def startup(*, fresh):
    return {"runID": "00000000-0000-4000-8000-00000000000" + ("2" if fresh else "1"),
            "startedAt": datetime.datetime(2026, 1, 1, 12, 0, 1 if fresh else 0),
            "chapter": "one", "layoutLines": 20, "renderedCharacters": 1234,
            "pageCount": 4, "readySeconds": 0.4, "backend": "AVAudioPlayer",
            "diagnostics": {"audioSession": {"activationAttempts": 0,
                            "activationSuccesses": 0, "ownsActivation": False}}}


class PreservationTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="minstrel-preservation-test-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.before = self.root / "before"
        self.before.mkdir()
        for name in restore.ROOTS:
            (self.before / name).mkdir(parents=True, exist_ok=True)
        (self.before / "Library/Application Support/Minstrel").mkdir()
        (self.before / "Documents/fixture.epub").write_bytes(b"synthetic publication bytes\x00\xff")
        self.prefs = {"captions": True, "fontSize": 22.0, "theme": "night",
                      "RBBookAppearance.v1.A": {"captions": True, "customCSS": "p { color: white; }"},
                      "integer": 1, "real": 1.0, "list": [1, False, "Café"],
                      "date": datetime.datetime(2020, 1, 2), "data": b"\x00\xff"}
        self.write_plist(self.before, PREFS, self.prefs)
        self.write_plist(self.before, preservation.STARTUP, startup(fresh=False))
        STORE.seed(self.before / preservation.NATIVE)
        self.sql(self.before, preservation.NATIVE,
                 "UPDATE reading_position SET listening_chapter='four' WHERE book='B';"
                 "UPDATE reading_position SET chapter='three' WHERE book='C';")
        self.intent = {"manual": {"chapter": "one", "textAnchor": 4},
                       "linear": {"chapter": "one", "textAnchor": 4},
                       "profile": "fixture-profile", "complete": False}
        with closing(sqlite3.connect(self.before / preservation.CATALOG)) as db:
            db.executescript(CATALOG_SCHEMA)
            db.execute("INSERT INTO reading_intent VALUES ('A','v1',?)",
                       (plistlib.dumps(self.intent, fmt=plistlib.FMT_BINARY),))
            db.execute("INSERT INTO reading_profile VALUES (1,'book','edition','profile')")
            db.execute("INSERT INTO reading_length VALUES (1,'one',1200)")
            db.execute("INSERT INTO metadata VALUES ('book','edition',?)", (b"derived metadata",))
            db.execute("INSERT INTO listening_summary VALUES ('book','edition',?)", (b"derived listening",))
            db.commit()
        self.sql(self.before, preservation.PORTABLE,
                 "CREATE TABLE restores_v1(book TEXT PRIMARY KEY,target BLOB NOT NULL,locator BLOB NOT NULL,committed INTEGER NOT NULL);"
                 "INSERT INTO restores_v1 VALUES ('A',x'0102',x'0304',1);")
        manifest_for(self.before)
        self.reset_after()

    def reset_after(self):
        self.after = self.root / "after"
        if self.after.exists():
            shutil.rmtree(self.after)
        shutil.copytree(self.before, self.after)
        self.write_plist(self.after, preservation.STARTUP, startup(fresh=True))
        manifest_for(self.after)

    def write_plist(self, root, name, value, *, fmt=plistlib.FMT_BINARY, sort_keys=True):
        (root / name).write_bytes(plistlib.dumps(value, fmt=fmt, sort_keys=sort_keys))

    def sql(self, root, name, script):
        with closing(sqlite3.connect(root / name)) as db:
            db.executescript(script)
            db.commit()

    def check(self, *, expected=True, key=None, after=None):
        target = after or self.after
        manifest_for(target)
        saved_before, saved_after = hashes(self.before), hashes(target)
        result = preservation.compare(self.before, target, reopened_book=key)
        self.assertEqual(result["preserved"], expected, result["differences"])
        self.assertEqual(result["status"], "complete" if expected else "different")
        self.assertEqual(saved_before, hashes(self.before))
        self.assertEqual(saved_after, hashes(target))
        self.assertEqual(result["device_operations"], 0)
        return result

    def codes(self, report):
        return {item["code"] for item in report["differences"]}

    def test_exact_durable_state_and_fresh_paused_startup_pass(self):
        result = self.check()
        self.assertEqual(result["sqlite_databases_compared"], 3)
        self.assertEqual(result["preferences_compared"], 1)
        self.assertTrue(result["startup_evidence"]["zero_audio_activations_at_report"])
        self.assertFalse(result["startup_evidence"]["captions_runtime_proven"])
        self.assertFalse(result["startup_evidence"]["restored_anchor_in_report"])

    def test_real_replace_of_reopened_position_allows_only_timestamp_and_implicit_rowid(self):
        self.sql(self.after, preservation.NATIVE,
                 "INSERT OR REPLACE INTO reading_position SELECT book,chapter,fragment,resource,cue,"
                 "offset,text_anchor," + str(UPDATED) + ",listening_chapter,listening_text_anchor,follow_playback,resume_mode "
                 "FROM reading_position WHERE book='A';")
        result = self.check()
        self.assertEqual({row["code"] for row in result["allowed_changes"]},
                         {"reopened_position_timestamp", "reopened_position_implicit_rowid"})

    def test_other_book_timestamp_is_not_exempt(self):
        self.sql(self.after, preservation.NATIVE, "UPDATE reading_position SET updated=200 WHERE book='B'")
        result = self.check(expected=False)
        self.assertIn("reading_positions_changed", self.codes(result))

    def test_every_reading_and_listening_value_is_preserved(self):
        changes = {"chapter": "'changed'", "fragment": "'other-cue'", "resource": "'other.mp3'",
                   "cue": "4", "offset": "1.2500000000001", "text_anchor": "5",
                   "listening_chapter": "'other-chapter'", "listening_text_anchor": "18",
                   "follow_playback": "1", "resume_mode": "'listening'"}
        for column, value in changes.items():
            with self.subTest(column=column):
                self.reset_after()
                self.sql(self.after, preservation.NATIVE,
                         "UPDATE reading_position SET " + column + "=" + value + " WHERE book='A'")
                self.check(expected=False)

    def test_storage_type_change_is_detected_even_same_printable_value(self):
        self.sql(self.after, preservation.NATIVE, "UPDATE reading_position SET chapter=x'7468726565' WHERE book='C'")
        result = self.check(expected=False)
        changed = next(item for item in result["differences"] if item["code"] == "reading_positions_changed")
        self.assertIn("chapter", changed["changed_columns"])

    def test_current_timestamp_cannot_change_storage_type_or_move_backwards(self):
        for value in ("'corrupt'", "100"):
            with self.subTest(value=value):
                self.reset_after()
                self.sql(self.after, preservation.NATIVE,
                         "UPDATE reading_position SET updated=" + value + " WHERE book='A'")
                manifest_for(self.after)
                if value == "'corrupt'":
                    with self.assertRaises(preservation.PreservationError):
                        preservation.compare(self.before, self.after)
                else:
                    self.check(expected=False)

    def test_changed_timestamp_is_bounded_by_startup_and_native_file_time(self):
        for value, expected in ((UPDATED - 1.0, False), (UPDATED, True),
                                (UPDATED + 1.5, True), (UPDATED + 1.5001, False),
                                (1e200, False)):
            with self.subTest(value=value):
                self.reset_after()
                with closing(sqlite3.connect(self.after / preservation.NATIVE)) as db:
                    db.execute("UPDATE reading_position SET updated=? WHERE book='A'", (value,))
                    db.commit()
                result = self.check(expected=expected)
                if not expected:
                    self.assertIn("reopened_timestamp_outside_startup_window", self.codes(result))

    def test_ambiguous_mtime_requires_review_only_when_timestamp_changed(self):
        for value in (None, 1767268802, "2026-01-01T12:00:02",
                      "invalid", "2026-01-01T00:00:00+00:00"):
            with self.subTest(value=value):
                self.reset_after()
                with closing(sqlite3.connect(self.after / preservation.NATIVE)) as db:
                    db.execute("UPDATE reading_position SET updated=? WHERE book='A'", (UPDATED,))
                    db.commit()
                manifest = manifest_for(self.after)
                manifest["tree_metadata"][preservation.NATIVE]["st_mtime"] = value
                (self.after / "manifest.json").write_text(json.dumps(manifest))
                before_hashes, after_hashes = hashes(self.before), hashes(self.after)
                result = preservation.compare(self.before, self.after)
                self.assertFalse(result["preserved"])
                self.assertIn("reopened_timestamp_window_unavailable", self.codes(result))
                self.assertEqual((before_hashes, after_hashes), (hashes(self.before), hashes(self.after)))
        self.reset_after()
        manifest = manifest_for(self.after)
        manifest["tree_metadata"][preservation.NATIVE]["st_mtime"] = None
        (self.after / "manifest.json").write_text(json.dumps(manifest))
        self.assertTrue(preservation.compare(self.before, self.after)["preserved"])

    def test_subsecond_mtime_does_not_receive_a_whole_second_allowance(self):
        for value, expected in ((UPDATED, True), (UPDATED + 0.2, False)):
            with self.subTest(value=value):
                self.reset_after()
                with closing(sqlite3.connect(self.after / preservation.NATIVE)) as db:
                    db.execute("UPDATE reading_position SET updated=? WHERE book='A'", (value,))
                    db.commit()
                manifest = manifest_for(self.after)
                manifest["tree_metadata"][preservation.NATIVE]["st_mtime"] = "2026-01-01T12:00:01.600000+00:00"
                (self.after / "manifest.json").write_text(json.dumps(manifest))
                result = preservation.compare(self.before, self.after)
                self.assertEqual(result["preserved"], expected)
                if expected:
                    allowed = next(item for item in result["allowed_changes"]
                                   if item["code"] == "reopened_position_timestamp")
                    self.assertEqual(allowed["upper_precision_seconds"], 0.000001)

    def test_later_wal_time_bounds_background_save_and_missing_wal_time_fails(self):
        writer = sqlite3.connect(self.after / preservation.NATIVE)
        try:
            writer.execute("PRAGMA journal_mode=WAL")
            writer.execute("PRAGMA wal_autocheckpoint=0")
            writer.execute("UPDATE reading_position SET updated=? WHERE book='A'", (UPDATED + 9.0,))
            writer.commit()
            copied = self.root / "later-wal"
            shutil.copytree(self.after, copied)
        finally:
            writer.close()
        manifest = manifest_for(copied)
        manifest["tree_metadata"][preservation.NATIVE]["st_mtime"] = "2026-01-01T12:00:00.000000+00:00"
        manifest["tree_metadata"][preservation.NATIVE + "-wal"]["st_mtime"] = "2026-01-01T12:00:10.000000+00:00"
        (copied / "manifest.json").write_text(json.dumps(manifest))
        original = hashes(copied)
        result = preservation.compare(self.before, copied)
        self.assertTrue(result["preserved"], result["differences"])
        allowed = next(item for item in result["allowed_changes"]
                       if item["code"] == "reopened_position_timestamp")
        self.assertEqual(allowed["metadata_files"], [preservation.NATIVE, preservation.NATIVE + "-wal"])
        self.assertEqual(original, hashes(copied))
        manifest["tree_metadata"][preservation.NATIVE + "-wal"]["st_mtime"] = None
        (copied / "manifest.json").write_text(json.dumps(manifest))
        result = preservation.compare(self.before, copied)
        self.assertFalse(result["preserved"])
        self.assertIn("reopened_timestamp_window_unavailable", self.codes(result))

    def test_bookmark_annotation_and_sequence_rows_are_exact(self):
        statements = (
            "UPDATE bookmark SET excerpt='changed'",
            "UPDATE bookmark SET created=999",
            "UPDATE annotation SET note='lost note' WHERE id=8",
            "UPDATE annotation SET quote='changed quote' WHERE id=9",
            "UPDATE sqlite_sequence SET seq=100 WHERE name='annotation'",
        )
        for statement in statements:
            with self.subTest(statement=statement):
                self.reset_after()
                self.sql(self.after, preservation.NATIVE, statement)
                self.assertIn("database_rows_changed", self.codes(self.check(expected=False)))

    def test_deleted_or_added_position_key_fails(self):
        for statement in ("DELETE FROM reading_position WHERE book='B'",
                          "INSERT INTO reading_position SELECT 'new-key',chapter,fragment,resource,cue,offset,"
                          "text_anchor,updated,listening_chapter,listening_text_anchor,follow_playback,resume_mode "
                          "FROM reading_position WHERE book='B'"):
            with self.subTest(statement=statement):
                self.reset_after()
                self.sql(self.after, preservation.NATIVE, statement)
                self.assertIn("reading_position_keys_changed", self.codes(self.check(expected=False)))

    def test_preferences_serialization_order_may_change_but_values_and_types_may_not(self):
        reordered = dict(reversed(list(self.prefs.items())))
        self.write_plist(self.after, PREFS, reordered, fmt=plistlib.FMT_XML, sort_keys=False)
        self.check()
        for key, value in (("captions", 1), ("integer", True), ("real", 1),
                           ("theme", "day"), ("list", [False, 1, "Café"]),
                           ("RBBookAppearance.v1.A", {"captions": False, "customCSS": "p { color: white; }"})):
            with self.subTest(key=key):
                self.write_plist(self.after, PREFS, {**self.prefs, key: value})
                self.assertIn("preferences_values_changed", self.codes(self.check(expected=False)))

    def test_unknown_preference_key_cannot_be_removed(self):
        changed = dict(self.prefs)
        changed.pop("data")
        self.write_plist(self.after, PREFS, changed)
        self.check(expected=False)

    def test_catalog_derived_tables_may_change_with_each_change_reported(self):
        self.sql(self.after, preservation.CATALOG,
                 "UPDATE metadata SET data=x'ff'; UPDATE listening_summary SET data=x'ee';"
                 "INSERT INTO reading_profile VALUES(2,'book','edition','other-profile');"
                 "INSERT INTO reading_length VALUES(2,'two',1400);")
        result = self.check()
        self.assertEqual({row["table"] for row in result["allowed_changes"]
                          if row["code"] == "catalog_derived_table_rows"},
                         set(preservation.DERIVED_COLUMNS))

    def test_catalog_reading_intent_compares_complete_typed_plist(self):
        for value in (
            {**self.intent, "complete": True},
            {**self.intent, "complete": 0},
            {**self.intent, "manual": {"chapter": "one", "textAnchor": 5}},
            {**self.intent, "profile": "new-profile"},
            {**self.intent, "unexpected": "must not disappear"},
        ):
            with self.subTest(value=value):
                self.reset_after()
                with closing(sqlite3.connect(self.after / preservation.CATALOG)) as db:
                    db.execute("UPDATE reading_intent SET data=?", (plistlib.dumps(value),))
                    db.commit()
                self.assertIn("catalog_reading_intent_changed", self.codes(self.check(expected=False)))

    def test_catalog_intent_reencoding_and_implicit_rowid_do_not_change_semantics(self):
        with closing(sqlite3.connect(self.after / preservation.CATALOG)) as db:
            db.execute("INSERT OR REPLACE INTO reading_intent VALUES('A','v1',?)",
                       (plistlib.dumps(dict(reversed(list(self.intent.items()))),
                                       fmt=plistlib.FMT_XML, sort_keys=False),))
            db.commit()
        result = self.check()
        self.assertIn("catalog_intent_serialization_or_rowid",
                      {item["code"] for item in result["allowed_changes"]})

    def test_unknown_catalog_table_is_durable(self):
        self.sql(self.before, preservation.CATALOG,
                 "CREATE TABLE extra(value); INSERT INTO extra VALUES('durable');")
        manifest_for(self.before)
        self.reset_after()
        self.sql(self.after, preservation.CATALOG, "UPDATE extra SET value='changed'")
        self.assertIn("database_rows_changed", self.codes(self.check(expected=False)))

    def test_catalog_schema_changes_are_not_exempt(self):
        self.sql(self.after, preservation.CATALOG, "ALTER TABLE metadata ADD COLUMN extra TEXT")
        self.assertIn("database_schema_changed", self.codes(self.check(expected=False)))

    def test_portable_restore_journal_is_not_blanket_exempt(self):
        self.sql(self.after, preservation.PORTABLE, "UPDATE restores_v1 SET committed=0")
        self.assertIn("database_rows_changed", self.codes(self.check(expected=False)))

    def test_other_file_changes_include_hashes_and_fail(self):
        name = "Documents/fixture.epub"
        (self.after / name).write_bytes(b"changed")
        result = self.check(expected=False)
        change = next(row for row in result["changed_files"] if row["path"] == name)
        self.assertFalse(change["accepted"])
        self.assertEqual(change["after"]["sha256"], hashlib.sha256(b"changed").hexdigest())

    def test_no_blanket_generated_report_exemption(self):
        (self.after / "Documents/native-unrecognized.plist").write_bytes(plistlib.dumps({"changed": True}))
        self.assertIn("unapproved_file_change", self.codes(self.check(expected=False)))

    def test_directory_inventory_is_preserved(self):
        (self.after / "Documents/new-empty").mkdir()
        self.assertIn("directory_inventory_changed", self.codes(self.check(expected=False)))

    def test_missing_database_and_preferences_fail(self):
        for name in (preservation.CATALOG, preservation.PORTABLE, PREFS):
            with self.subTest(name=name):
                self.reset_after()
                (self.after / name).unlink()
                self.check(expected=False)
        self.reset_after()
        (self.after / preservation.NATIVE).unlink()
        manifest_for(self.after)
        with self.assertRaisesRegex(preservation.PreservationError, "required_schema5_reading_store_missing"):
            preservation.compare(self.before, self.after)

    def test_unknown_database_has_no_raw_file_exemption(self):
        unknown = "Library/Application Support/other.sqlite"
        self.sql(self.before, unknown, "CREATE TABLE durable(value); INSERT INTO durable VALUES(1);")
        manifest_for(self.before)
        self.reset_after()
        self.sql(self.after, unknown, "PRAGMA page_size=8192; VACUUM;")
        result = self.check(expected=False)
        self.assertIn("unapproved_file_change", self.codes(result))
        self.assertNotIn("database_rows_changed", self.codes(result))

    def test_ambiguous_chapter_requires_private_key_and_still_preserves_all_rows(self):
        self.sql(self.before, preservation.NATIVE, "UPDATE reading_position SET chapter='one' WHERE book='C'")
        manifest_for(self.before)
        self.reset_after()
        self.assertIn("reopened_book_ambiguous", self.codes(self.check(expected=False)))
        result = self.check(key="A")
        self.assertEqual(result["startup_evidence"]["selection"], "explicit_private_key")
        self.assertIn("explicit_reopened_book_not_confirmed", self.codes(self.check(expected=False, key="missing")))

    def test_listening_resume_matches_listening_chapter(self):
        self.sql(self.before, preservation.NATIVE, "UPDATE reading_position SET resume_mode='listening' WHERE book='A'")
        manifest_for(self.before)
        self.reset_after()
        report = startup(fresh=True)
        report["chapter"] = "two"
        self.write_plist(self.after, preservation.STARTUP, report)
        self.check()

    def test_stale_missing_malformed_or_wrong_chapter_report_fails(self):
        variants = [startup(fresh=False), {**startup(fresh=True), "chapter": "wrong"},
                    {**startup(fresh=True), "renderedCharacters": 0},
                    {**startup(fresh=True), "runID": "not-a-uuid"}]
        for report in variants:
            with self.subTest(report=report):
                self.write_plist(self.after, preservation.STARTUP, report)
                self.check(expected=False)
        (self.after / preservation.STARTUP).unlink()
        self.check(expected=False)

    def test_audio_activation_or_missing_paused_evidence_fails(self):
        for session in ({"activationAttempts": 1, "activationSuccesses": 1, "ownsActivation": False},
                        {"activationAttempts": 0, "activationSuccesses": 0, "ownsActivation": True},
                        {}):
            with self.subTest(session=session):
                report = startup(fresh=True)
                report["diagnostics"]["audioSession"] = session
                self.write_plist(self.after, preservation.STARTUP, report)
                self.assertIn("startup_paused_audio_evidence_missing", self.codes(self.check(expected=False)))

    def test_text_only_readiness_does_not_claim_audio_state(self):
        report = startup(fresh=True)
        report["textOnly"] = True
        report.pop("diagnostics")
        self.write_plist(self.after, preservation.STARTUP, report)
        result = self.check()
        self.assertFalse(result["startup_evidence"]["zero_audio_activations_at_report"])

    def test_snapshot_identity_and_hash_mismatches_fail(self):
        manifest = manifest_for(self.after)
        manifest["device_udid_sha256"] = "b" * 64
        (self.after / "manifest.json").write_text(json.dumps(manifest))
        self.assertIn("snapshot_identity_changed",
                      self.codes(preservation.compare(self.before, self.after)))
        manifest_for(self.after)
        (self.after / "Documents/fixture.epub").write_bytes(b"unverified modification")
        with self.assertRaisesRegex(preservation.PreservationError, "snapshot_file_digest_mismatch"):
            preservation.compare(self.before, self.after)

    def test_copies_recover_wal_while_originals_remain_byte_exact(self):
        writer = sqlite3.connect(self.after / preservation.NATIVE)
        try:
            writer.execute("PRAGMA journal_mode=WAL")
            writer.execute("PRAGMA wal_autocheckpoint=0")
            writer.execute("UPDATE reading_position SET updated=? WHERE book='A'", (UPDATED,))
            writer.commit()
            copied = self.root / "wal-snapshot"
            shutil.copytree(self.after, copied)
        finally:
            writer.close()
        result = self.check(after=copied)
        self.assertTrue(any(row["path"].endswith("-wal") and row["accepted"]
                            for row in result["changed_files"]))

    def test_copied_database_or_plist_corruption_fails_before_parse(self):
        real_copy = restore._copy_verified
        for selected in (preservation.NATIVE, PREFS):
            with self.subTest(selected=selected):
                def corrupted(source, target, record):
                    real_copy(source, target, record)
                    if record["path"] == selected:
                        with open(target, "r+b") as stream:
                            stream.seek(0)
                            stream.write(b"damaged")
                originals = (hashes(self.before), hashes(self.after))
                with mock.patch.object(restore, "_copy_verified", side_effect=corrupted):
                    with self.assertRaisesRegex(preservation.PreservationError, "comparison_copy_readback_mismatch"):
                        preservation.compare(self.before, self.after)
                self.assertEqual(originals, (hashes(self.before), hashes(self.after)))

    def test_never_sqlite_opens_either_original_snapshot(self):
        original = sqlite3.connect

        def guarded(database, *args, **kwargs):
            location = str(database)
            for root in (self.before, self.after):
                self.assertNotIn(str(root), location)
                self.assertNotIn(root.as_uri(), location)
            return original(database, *args, **kwargs)

        with mock.patch.object(sqlite3, "connect", side_effect=guarded):
            self.check()

    def test_private_values_do_not_appear_in_report_or_cli_output(self):
        result = self.check()
        encoded = json.dumps(result, ensure_ascii=False)
        for private in ("یادداشت", "Café", "customCSS", "fixture-profile", "cue-3"):
            self.assertNotIn(private, encoded)
        output = self.root / "comparison.json"
        process = subprocess.run([sys.executable, "-B", str(Path(preservation.__file__)),
                                  str(self.before), str(self.after), "--report", str(output)],
                                 capture_output=True, text=True)
        self.assertEqual(process.returncode, 0, process.stderr)
        self.assertTrue(json.loads(output.read_text())["preserved"])
        self.assertNotIn(str(self.before), process.stdout + process.stderr)

    def test_cli_report_publication_faults_remove_complete_and_pending_files(self):
        report = self.check()
        real_fdopen = preservation.os.fdopen
        real_replace = Path.replace
        for stage in ("write", "flush", "fsync", "rename_before", "rename_after"):
            with self.subTest(stage=stage):
                output = self.root / ("fault-" + stage + ".json")
                pending = output.with_name("." + output.name + ".pending")

                class FaultWriter:
                    def __init__(self, stream):
                        self.stream = stream

                    def __enter__(self):
                        return self

                    def __exit__(self, *args):
                        self.stream.close()

                    def write(self, data):
                        count = self.stream.write(data)
                        if stage == "write":
                            raise OSError("synthetic write failure")
                        return count

                    def flush(self):
                        self.stream.flush()
                        if stage == "flush":
                            raise OSError("synthetic flush failure")

                    def fileno(self):
                        return self.stream.fileno()

                def fdopen(*args, **kwargs):
                    return FaultWriter(real_fdopen(*args, **kwargs))

                def fsync(descriptor):
                    if stage == "fsync":
                        raise OSError("synthetic fsync failure")

                def replace(source, target):
                    if stage == "rename_before":
                        raise OSError("synthetic rename failure")
                    result = real_replace(source, target)
                    if stage == "rename_after":
                        raise OSError("synthetic uncertain rename")
                    return result

                arguments = ["reader_preservation.py", str(self.before), str(self.after),
                             "--report", str(output)]
                stdout, stderr = io.StringIO(), io.StringIO()
                with mock.patch.object(sys, "argv", arguments), \
                     mock.patch.object(preservation, "compare", return_value=report), \
                     mock.patch.object(preservation.os, "fdopen", side_effect=fdopen), \
                     mock.patch.object(preservation.os, "fsync", side_effect=fsync), \
                     mock.patch.object(Path, "replace", replace), \
                     redirect_stdout(stdout), redirect_stderr(stderr):
                    self.assertEqual(preservation.main(), 2)
                self.assertFalse(output.exists())
                self.assertFalse(pending.exists())
                self.assertNotIn("passed", stdout.getvalue())
                self.assertIn("could not complete", stderr.getvalue())

    def test_report_publication_refuses_existing_files_without_removing_them(self):
        report = self.check()
        for prior in ("complete", "pending"):
            with self.subTest(prior=prior):
                output = self.root / ("existing-" + prior + ".json")
                pending = output.with_name("." + output.name + ".pending")
                existing = output if prior == "complete" else pending
                existing.write_bytes(b"preexisting data")
                with self.assertRaisesRegex(preservation.PreservationError, "comparison_report_already_exists"):
                    preservation._publish_report(output, report)
                self.assertEqual(existing.read_bytes(), b"preexisting data")
                self.assertFalse((pending if prior == "complete" else output).exists())

    def test_manifest_only_system_link_references_are_compared(self):
        def references(root, pairs):
            value = manifest_for(root)
            value["links"] = [{"path": name, "target": target} for name, target in pairs]
            for name, target in pairs:
                value["tree_metadata"][name] = {
                    "st_ifmt": "S_IFLNK", "st_mtime": "2026-01-01T12:00:02.000000+00:00",
                    "LinkTarget": target}
            (root / "manifest.json").write_text(json.dumps(value))

        pairs = list(restore.OS_PREFERENCE_LINKS.items())
        references(self.before, pairs)
        references(self.after, list(reversed(pairs)))
        before_hashes, after_hashes = hashes(self.before), hashes(self.after)
        result = preservation.compare(self.before, self.after)
        self.assertTrue(result["preserved"])
        self.assertEqual((before_hashes, after_hashes), (hashes(self.before), hashes(self.after)))
        for root in (self.before, self.after):
            for name, _ in pairs:
                self.assertFalse((root / name).exists())
        references(self.after, pairs[:1])
        result = preservation.compare(self.before, self.after)
        self.assertFalse(result["preserved"])
        self.assertIn("system_preference_link_references_changed", self.codes(result))


if __name__ == "__main__":
    unittest.main()
