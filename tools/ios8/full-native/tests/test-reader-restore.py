#!/usr/bin/env python3
"""Synthetic host-only restore tests; no device or private publication access."""
from contextlib import closing
import datetime
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from types import SimpleNamespace
from unittest import mock

import reader_restore as restore

SPEC = importlib.util.spec_from_file_location(
    "store_recovery_fixture", Path(__file__).with_name("verify-store-recovery.py"))
STORE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(STORE)


def file_digest(path):
    data = path.read_bytes()
    return len(data), hashlib.sha256(data).hexdigest(), hashlib.sha1(data).hexdigest()


def manifest_for(snapshot):
    directories = []
    files = []
    metadata = {}
    for path in sorted(snapshot.rglob("*")):
        name = path.relative_to(snapshot).as_posix()
        if path.name == "manifest.json" or name == "Library":
            continue
        if path.is_dir():
            directories.append(name)
            metadata[name] = {"st_ifmt": "S_IFDIR", "st_mtime": "2026-01-01T00:00:00+00:00"}
        else:
            size, sha256, sha1 = file_digest(path)
            files.append({"path": name, "size": size, "sha256": sha256, "remote_sha1": sha1})
            metadata[name] = {"st_ifmt": "S_IFREG", "st_size": size,
                              "st_mtime": "2026-01-01T00:00:00+00:00"}
    result = {"schema": 1, "status": "complete", "bundle": restore.BUNDLE,
              "model": "iPad2,6", "os": "6.1.3", "version": "0.39.1", "build": "41",
              "device_udid_sha256": "a" * 64,
              "roots": [{"path": name, "present": (snapshot / name).is_dir()} for name in restore.ROOTS],
              "directories": directories, "files": files, "tree_metadata": metadata,
              "consistency": {"atomic": False, "pre_post_match": True, "per_copy_verified": True}}
    (snapshot / "manifest.json").write_text(json.dumps(result, sort_keys=True), encoding="utf-8")
    return result


class RestoreTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="minstrel-restore-test-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)

    def make_snapshot(self, *, wal=False, native=True):
        live = self.root / "synthetic-live"
        live.mkdir()
        for name in restore.ROOTS:
            (live / name).mkdir(parents=True, exist_ok=True)
        (live / "Documents/books").mkdir()
        (live / "Documents/books/fixture.epub").write_bytes(b"synthetic publication bytes\x00\xff")
        (live / "Library/Application Support/empty").mkdir()
        transfer = live / "Library/MinstrelTransfers/job"
        transfer.mkdir()
        (transfer / "state.plist").write_bytes(plistlib.dumps({"offset": 3, "pending": True}, fmt=plistlib.FMT_BINARY))
        (transfer / "payload.partial").write_bytes(b"partial bytes")
        prefs = {"theme": "night", "fontSize": 22, "enabled": True, "integer": 1,
                 "real": 1.0, "data": b"\x00\xff", "array": [1, False, "Café"],
                 "date": datetime.datetime(2020, 1, 2, 3, 4, 5), "uid": plistlib.UID(7)}
        (live / "Library/Preferences/local.dev.minstreltext.plist").write_bytes(
            plistlib.dumps(prefs, fmt=plistlib.FMT_BINARY))
        with closing(sqlite3.connect(live / "Library/Application Support/mixed.sqlite")) as db:
            db.executescript("CREATE TABLE bag(value); CREATE INDEX bag_idx ON bag(value);"
                             "CREATE VIEW visible AS SELECT value FROM bag;"
                             "PRAGMA user_version=9; PRAGMA application_id=1234;")
            db.executemany("INSERT INTO bag VALUES (?)", [(1,), (1.0,), ("1",), (b"1",), (None,), (1,)])
            db.commit()
        writer = None
        if native:
            path = live / "Documents/native-reading.sqlite"
            STORE.seed(path)
            if wal:
                writer = sqlite3.connect(path)
                writer.execute("PRAGMA journal_mode=WAL")
                writer.execute("PRAGMA wal_autocheckpoint=0")
                writer.execute("INSERT INTO reading_position VALUES "
                               "('WAL-only','three','cue','track',1,2.0,8,105,'three',8,1,'listening')")
                writer.commit()
                self.assertGreater(Path(str(path) + "-wal").stat().st_size, 0)
        snapshot = self.root / "snapshot"
        shutil.copytree(live, snapshot)
        if writer:
            writer.close()
        manifest = manifest_for(snapshot)
        return snapshot, manifest

    def rewrite_manifest(self, snapshot, mutate):
        path = snapshot / "manifest.json"
        value = json.loads(path.read_text())
        mutate(value)
        path.write_text(json.dumps(value), encoding="utf-8")

    def record_links(self, snapshot, links):
        def update(manifest):
            manifest["links"] = links
            for link in links:
                manifest["tree_metadata"][link["path"]] = {
                    "st_ifmt": "S_IFLNK", "st_size": len(link["target"]),
                    "st_mtime": "2026-01-01T00:00:00+00:00", "LinkTarget": link["target"]}
        self.rewrite_manifest(snapshot, update)

    def snapshot_digests(self, snapshot):
        return {p.relative_to(snapshot).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
                for p in snapshot.rglob("*") if p.is_file()}

    def test_windows_creation_time_alias_disagreement_keeps_identity_checks(self):
        fields = dict(st_dev=1, st_ino=2, st_size=3, st_mtime_ns=10,
                      st_ctime_ns=20, st_birthtime_ns=20)
        named = SimpleNamespace(**fields)
        opened = SimpleNamespace(**dict(fields, st_ctime_ns=10))
        with mock.patch.object(restore.sys, "platform", "win32"):
            self.assertEqual(restore._state(named), restore._state(opened))
            for field in ("st_dev", "st_ino", "st_size", "st_mtime_ns", "st_birthtime_ns"):
                changed = SimpleNamespace(**dict(vars(opened), **{field: 99}))
                self.assertNotEqual(restore._state(named), restore._state(changed))
        with mock.patch.object(restore.sys, "platform", "linux"):
            self.assertNotEqual(restore._state(named), restore._state(opened))

    def test_complete_rehearsal_preserves_bytes_preferences_and_empty_directories(self):
        snapshot, manifest = self.make_snapshot()
        before = self.snapshot_digests(snapshot)
        output = self.root / "restore"
        report = restore.rehearse(snapshot, output, require_reading_store=True)
        self.assertEqual(report["status"], "complete")
        self.assertEqual(report["files_verified"], len(manifest["files"]))
        self.assertEqual(report["preferences_verified"], 1)
        self.assertEqual(report["sqlite_databases_verified"], 2)
        self.assertEqual(report["native_reading_stores_verified"], 1)
        self.assertEqual(report["transfer_files_verified"], 2)
        self.assertEqual(report["publication_files_verified"], 1)
        self.assertEqual(report["restored_reopens"], 2)
        self.assertFalse(report["restored_to_device"])
        self.assertFalse(report["source_atomic"])
        self.assertTrue((output / "raw/Library/Application Support/empty").is_dir())
        self.assertEqual(before, self.snapshot_digests(snapshot))
        self.assertEqual(before, self.snapshot_digests(output / "raw"))
        for record in manifest["files"]:
            self.assertFalse(os.path.samefile(snapshot / record["path"], output / "raw" / record["path"]))
        manifest_now, digest = restore.verify_snapshot(snapshot)
        self.assertEqual(manifest_now, manifest)
        self.assertEqual(digest, report["snapshot_manifest_sha256"])
        text = (output / "report.json").read_text()
        self.assertNotIn("یادداشت", text)
        self.assertNotIn("WAL-only", text)
        self.assertNotIn("Café", text)
        self.assertNotIn("fingerprint", text)

    def test_exact_os_preference_links_are_manifest_only_and_counted_separately(self):
        snapshot, _ = self.make_snapshot()
        links = [{"path": path, "target": target} for path, target in restore.OS_PREFERENCE_LINKS.items()]
        self.record_links(snapshot, links)
        before = self.snapshot_digests(snapshot)
        output = self.root / "restore"
        with mock.patch.object(restore, "_hash_file", wraps=restore._hash_file) as hashes:
            report = restore.rehearse(snapshot, output, require_reading_store=True)
        self.assertEqual(report["os_preference_links_recorded"], 2)
        self.assertEqual(report["preferences_verified"], 1)
        self.assertEqual(before, self.snapshot_digests(output / "raw"))
        self.assertEqual(before, self.snapshot_digests(snapshot))
        reference_names = {Path(link["path"]).name for link in links}
        self.assertFalse(any(Path(call.args[0]).name in reference_names for call in hashes.call_args_list))
        for link in links:
            self.assertFalse((snapshot / link["path"]).exists())
            self.assertFalse((output / "raw" / link["path"]).exists())

    def test_unknown_changed_or_duplicate_os_link_reference_is_rejected(self):
        snapshot, _ = self.make_snapshot()
        original = (snapshot / "manifest.json").read_bytes()
        path, target = next(iter(restore.OS_PREFERENCE_LINKS.items()))
        invalid = [
            [{"path": path, "target": target + ".different"}],
            [{"path": "Library/Preferences/unknown.plist", "target": target}],
            [{"path": path, "target": target}, {"path": path, "target": target}],
            [{"path": "Library/Preferences/local.dev.minstreltext.plist", "target": target}],
        ]
        for links in invalid:
            with self.subTest(links=links):
                (snapshot / "manifest.json").write_bytes(original)
                self.record_links(snapshot, links)
                with self.assertRaises(restore.RestoreError):
                    restore.verify_snapshot(snapshot)

    def test_os_link_reference_requires_matching_link_metadata(self):
        snapshot, _ = self.make_snapshot()
        path, target = next(iter(restore.OS_PREFERENCE_LINKS.items()))
        self.record_links(snapshot, [{"path": path, "target": target}])
        good = (snapshot / "manifest.json").read_bytes()
        for change in ({"LinkTarget": target + ".different"}, {"st_ifmt": "S_IFREG"}):
            (snapshot / "manifest.json").write_bytes(good)
            self.rewrite_manifest(snapshot, lambda value: value["tree_metadata"][path].update(change))
            with self.assertRaises(restore.RestoreError):
                restore.verify_snapshot(snapshot)

    def test_actual_host_link_is_rejected_even_at_an_allowlisted_reference_path(self):
        snapshot, _ = self.make_snapshot()
        path, target = next(iter(restore.OS_PREFERENCE_LINKS.items()))
        self.record_links(snapshot, [{"path": path, "target": target}])
        unrelated = self.root / "synthetic-unrelated"
        unrelated.write_bytes(b"not a preference target")
        try:
            (snapshot / path).symlink_to(unrelated)
        except OSError:
            self.skipTest("Host account does not permit symlinks")
        with self.assertRaisesRegex(restore.RestoreError, "symlink"):
            restore.verify_snapshot(snapshot)
        self.assertEqual(unrelated.read_bytes(), b"not a preference target")

    def test_committed_wal_rows_are_recovered_and_original_sidecars_remain(self):
        snapshot, manifest = self.make_snapshot(wal=True)
        sidecars = [item["path"] for item in manifest["files"] if item["path"].endswith(("-wal", "-shm"))]
        self.assertEqual(len(sidecars), 2)
        before = self.snapshot_digests(snapshot)
        output = self.root / "restore"
        report = restore.rehearse(snapshot, output, require_reading_store=True)
        entry = next(item for item in report["databases"] if item["native_store"])
        self.assertEqual(entry["rows"], 8)  # 4 positions, 1 bookmark, 2 annotations, sequence.
        for path in output.glob("sqlite/*/restored.sqlite"):
            with closing(sqlite3.connect(path)) as db:
                if db.execute("PRAGMA user_version").fetchone()[0] == 5:
                    self.assertEqual(db.execute("SELECT count(*) FROM reading_position WHERE book='WAL-only'").fetchone(), (1,))
        self.assertEqual(before, self.snapshot_digests(snapshot))
        for name in sidecars:
            self.assertTrue((snapshot / name).is_file())
            self.assertTrue((output / "raw" / name).is_file())

    def test_hot_rollback_journal_recovers_committed_state_in_copy_only(self):
        snapshot, _ = self.make_snapshot()
        path = snapshot / "Library/Application Support/mixed.sqlite"
        code = """
import os, sqlite3, sys
connection = sqlite3.connect(sys.argv[1])
connection.executescript('PRAGMA journal_mode=DELETE; PRAGMA cache_size=1; CREATE TABLE pending(payload BLOB);')
connection.executemany('INSERT INTO pending VALUES (?)', [(b'A' * 8192,)] * 32)
connection.commit()
connection.execute('BEGIN IMMEDIATE')
connection.execute('UPDATE pending SET payload=?', (b'Z' * 8192,))
os._exit(0)
"""
        subprocess.run([sys.executable, "-B", "-c", code, str(path)], check=True)
        journal = Path(str(path) + "-journal")
        self.assertGreater(journal.stat().st_size, 512)
        manifest_for(snapshot)
        before = self.snapshot_digests(snapshot)
        output = self.root / "restore"
        report = restore.rehearse(snapshot, output)
        self.assertEqual(report["status"], "complete")
        restored = output / "sqlite/0002/restored.sqlite"
        with closing(sqlite3.connect(restored)) as db:
            self.assertEqual(db.execute("SELECT count(*) FROM pending WHERE payload=?", (b'A' * 8192,)).fetchone(), (32,))
            self.assertEqual(db.execute("SELECT count(*) FROM pending WHERE payload=?", (b'Z' * 8192,)).fetchone(), (0,))
        self.assertEqual(before, self.snapshot_digests(snapshot))
        self.assertTrue(journal.exists())

    def test_tampering_is_rejected_before_database_or_preferences_parsing(self):
        snapshot, _ = self.make_snapshot()
        (snapshot / "Documents/books/fixture.epub").write_bytes(b"changed")
        with mock.patch.object(restore, "_database_paths") as database, \
                mock.patch.object(restore, "_verify_preferences") as preferences:
            with self.assertRaisesRegex(restore.RestoreError, "snapshot_file_digest_mismatch"):
                restore.rehearse(snapshot, self.root / "restore")
        database.assert_not_called()
        preferences.assert_not_called()
        self.assertFalse((self.root / "restore").exists())

    def test_missing_and_extra_file_and_extra_directory_are_rejected(self):
        for kind in ("missing", "extra-file", "extra-directory"):
            with self.subTest(kind=kind):
                fixture = self.root / kind
                fixture.mkdir()
                original_root = self.root
                self.root = fixture
                snapshot, _ = self.make_snapshot()
                if kind == "missing":
                    (snapshot / "Documents/books/fixture.epub").unlink()
                elif kind == "extra-file":
                    (snapshot / "Documents/unknown").write_bytes(b"x")
                else:
                    (snapshot / "Documents/extra-empty").mkdir()
                with self.assertRaises(restore.RestoreError):
                    restore.verify_snapshot(snapshot)
                self.root = original_root

    def test_traversal_absolute_and_backslash_manifest_paths_rejected(self):
        snapshot, _ = self.make_snapshot()
        original = (snapshot / "manifest.json").read_bytes()
        for invalid in ("Documents/../outside", "/outside", "Documents\\outside", "C:/outside", "Documents//bad"):
            with self.subTest(path=invalid):
                (snapshot / "manifest.json").write_bytes(original)
                self.rewrite_manifest(snapshot, lambda value: value["files"][0].update(path=invalid))
                with self.assertRaises(restore.RestoreError):
                    restore.verify_snapshot(snapshot)

    def test_symlink_entry_rejected_without_following_target(self):
        snapshot, _ = self.make_snapshot()
        target = self.root / "unrelated"
        target.write_bytes(b"must remain unchanged")
        path = snapshot / "Documents/books/fixture.epub"
        path.unlink()
        try:
            path.symlink_to(target)
        except OSError:
            self.skipTest("Host account does not permit symlinks")
        with self.assertRaisesRegex(restore.RestoreError, "symlink"):
            restore.verify_snapshot(snapshot)
        self.assertEqual(target.read_bytes(), b"must remain unchanged")

    def test_manifest_digest_and_remote_sha1_are_both_enforced(self):
        snapshot, _ = self.make_snapshot()
        self.rewrite_manifest(snapshot, lambda value: value["files"][0].update(remote_sha1="0" * 40))
        with self.assertRaisesRegex(restore.RestoreError, "digest_mismatch"):
            restore.verify_snapshot(snapshot)

    def test_source_change_after_verified_copy_cannot_produce_success(self):
        snapshot, _ = self.make_snapshot(wal=True)
        original = restore._copy_verified
        changed = False

        def change_after_copy(source, target, record):
            nonlocal changed
            original(source, target, record)
            if not changed and source == snapshot / "Documents/native-reading.sqlite-wal":
                source.write_bytes(source.read_bytes() + b"x")
                changed = True

        output = self.root / "restore"
        with mock.patch.object(restore, "_copy_verified", side_effect=change_after_copy):
            with self.assertRaisesRegex(restore.RestoreError, "digest_mismatch"):
                restore.rehearse(snapshot, output)
        self.assertTrue(changed)
        self.assertFalse((output / "report.json").exists())
        self.assertEqual(json.loads((output / "failure.json").read_text())["status"], "failed")

    def test_changed_incoming_sqlite_copy_cannot_become_a_new_baseline(self):
        snapshot, _ = self.make_snapshot()
        original = restore._copy_verified
        changed = False

        def change_incoming_copy(source, target, record):
            nonlocal changed
            original(source, target, record)
            if target.parent.name == "incoming" and record["path"].endswith("mixed.sqlite"):
                with closing(sqlite3.connect(target)) as db:
                    db.execute("UPDATE bag SET value='changed-copy' WHERE rowid=1")
                    db.commit()
                changed = True

        output = self.root / "restore"
        with mock.patch.object(restore, "_copy_verified", side_effect=change_incoming_copy):
            with self.assertRaisesRegex(restore.RestoreError, "incoming_sqlite_copy_digest_mismatch"):
                restore.rehearse(snapshot, output)
        self.assertTrue(changed)
        self.assertFalse((output / "report.json").exists())

    def test_sqlite_comparison_distinguishes_storage_types_and_duplicate_rows(self):
        for change in ("type", "duplicate", "schema", "application", "version"):
            with self.subTest(change=change):
                source = self.root / (change + ".sqlite")
                with closing(sqlite3.connect(source)) as db:
                    db.execute("CREATE TABLE sample(value)")
                    db.executemany("INSERT INTO sample VALUES (?)", [(1,), (1,), ("1",), (b"1",), (1.0,)])
                    db.commit()
                    baseline = restore._snapshot_connection(db)
                target = self.root / (change + "-target.sqlite")
                shutil.copyfile(source, target)
                with closing(sqlite3.connect(target)) as db:
                    if change == "type":
                        db.execute("UPDATE sample SET value=CAST(value AS REAL) WHERE rowid=1")
                    elif change == "duplicate":
                        db.execute("DELETE FROM sample WHERE rowid=2")
                    elif change == "schema":
                        db.execute("CREATE INDEX changed ON sample(value)")
                    elif change == "application":
                        db.execute("PRAGMA application_id=77")
                    else:
                        db.execute("PRAGMA user_version=77")
                    db.commit()
                with self.assertRaisesRegex(restore.RestoreError, "logical_mismatch"):
                    restore._assert_database_matches(baseline, target, reopens=2)

    def test_corrupted_sqlite_with_matching_manifest_fails_integrity_gate(self):
        snapshot, _ = self.make_snapshot()
        path = snapshot / "Documents/native-reading.sqlite"
        path.write_bytes(restore.SQLITE_HEADER + b"\x00" * 512)
        manifest_for(snapshot)
        output = self.root / "restore"
        with self.assertRaises(restore.RestoreError):
            restore.rehearse(snapshot, output)
        self.assertFalse((output / "report.json").exists())

    def test_damaged_headers_for_durable_database_paths_are_not_skipped(self):
        snapshot, _ = self.make_snapshot()
        for index, name in enumerate(("library-v1.sqlite", "MinstrelStudy-v1.sqlite",
                                      "PortableLocations-v1.sqlite", "extra.sqlite3", "extra.db")):
            with self.subTest(database=name):
                path = snapshot / "Library/Application Support" / name
                path.write_bytes(b"damaged SQLite header with otherwise captured bytes")
                manifest_for(snapshot)
                output = self.root / ("restore-%d" % index)
                with self.assertRaisesRegex(restore.RestoreError, "sqlite_header_invalid"):
                    restore.rehearse(snapshot, output)
                self.assertFalse((output / "report.json").exists())
                path.unlink()
        manifest_for(snapshot)

    def test_nested_reading_store_cannot_satisfy_ordinary_store_gate(self):
        snapshot, _ = self.make_snapshot()
        nested = snapshot / "Documents/archive"
        nested.mkdir()
        (snapshot / restore.NATIVE_READING_STORE).rename(nested / "native-reading.sqlite")
        manifest_for(snapshot)
        output = self.root / "restore"
        with self.assertRaisesRegex(restore.RestoreError, "required_schema5_reading_store_missing"):
            restore.rehearse(snapshot, output, require_reading_store=True)
        self.assertFalse((output / "report.json").exists())

    def test_report_write_or_fsync_failure_never_leaves_complete_marker(self):
        snapshot, _ = self.make_snapshot()
        original = restore._write_private

        def fail_report_write(path, data):
            if path.name in ("report.json", ".report-pending.json"):
                # Simulate failure after valid JSON bytes have reached the
                # filesystem but before the fsync contract completes.
                path.write_bytes(data)
                raise OSError("synthetic report flush failure")
            return original(path, data)

        output = self.root / "restore"
        with mock.patch.object(restore, "_write_private", side_effect=fail_report_write):
            with self.assertRaises(restore.RestoreError):
                restore.rehearse(snapshot, output)
        self.assertFalse((output / "report.json").exists())
        self.assertFalse((output / ".report-pending.json").exists())
        self.assertEqual(json.loads((output / "failure.json").read_text())["status"], "failed")

    def test_uncertain_report_rename_failure_removes_published_marker(self):
        snapshot, _ = self.make_snapshot()
        original = Path.replace

        def fail_after_rename(path, target):
            result = original(path, target)
            if path.name == ".report-pending.json":
                raise OSError("synthetic uncertain publication failure")
            return result

        output = self.root / "restore"
        with mock.patch.object(Path, "replace", new=fail_after_rename):
            with self.assertRaises(restore.RestoreError):
                restore.rehearse(snapshot, output)
        self.assertFalse((output / "report.json").exists())
        self.assertFalse((output / ".report-pending.json").exists())
        self.assertEqual(json.loads((output / "failure.json").read_text())["status"], "failed")

    def test_foreign_key_violation_in_source_copy_fails(self):
        snapshot, _ = self.make_snapshot()
        path = snapshot / "Library/Application Support/mixed.sqlite"
        with closing(sqlite3.connect(path)) as db:
            db.executescript("CREATE TABLE parent(id INTEGER PRIMARY KEY);"
                             "CREATE TABLE child(parent_id REFERENCES parent(id));"
                             "INSERT INTO child VALUES(999);")
        manifest_for(snapshot)
        with self.assertRaisesRegex(restore.RestoreError, "foreign_key_failure"):
            restore.rehearse(snapshot, self.root / "restore")

    def test_invalid_binary_preferences_and_typed_value_change_fail(self):
        snapshot, _ = self.make_snapshot()
        path = snapshot / "Library/Preferences/local.dev.minstreltext.plist"
        before = self.root / "before.plist"
        after = self.root / "after.plist"
        before.write_bytes(plistlib.dumps({"value": True}, fmt=plistlib.FMT_BINARY))
        after.write_bytes(plistlib.dumps({"value": 1}, fmt=plistlib.FMT_BINARY))
        with self.assertRaisesRegex(restore.RestoreError, "preferences_mismatch"):
            restore._verify_preferences(before, after)
        path.write_bytes(b"bplist00corrupted")
        manifest_for(snapshot)
        with self.assertRaisesRegex(restore.RestoreError, "invalid_preferences"):
            restore.rehearse(snapshot, self.root / "restore")

    def test_orphan_sidecar_is_rejected(self):
        snapshot, _ = self.make_snapshot()
        (snapshot / "Documents/missing.sqlite-wal").write_bytes(b"orphan")
        manifest_for(snapshot)
        with self.assertRaisesRegex(restore.RestoreError, "orphan_sqlite_sidecar"):
            restore.rehearse(snapshot, self.root / "restore")

    def test_output_must_be_new_and_outside_snapshot(self):
        snapshot, _ = self.make_snapshot()
        existing = self.root / "existing"
        existing.mkdir()
        (existing / "keep").write_bytes(b"unchanged")
        with self.assertRaisesRegex(restore.RestoreError, "already_exists"):
            restore.rehearse(snapshot, existing)
        with self.assertRaisesRegex(restore.RestoreError, "overlaps"):
            restore.rehearse(snapshot, snapshot / "restore")
        self.assertEqual((existing / "keep").read_bytes(), b"unchanged")

    def test_required_native_store_gate_is_explicit(self):
        snapshot, _ = self.make_snapshot(native=False)
        with self.assertRaisesRegex(restore.RestoreError, "required_schema5"):
            restore.rehearse(snapshot, self.root / "restore", require_reading_store=True)

    def test_cli_prints_counts_without_private_content_or_paths(self):
        snapshot, _ = self.make_snapshot(wal=True)
        output = self.root / "restore"
        result = subprocess.run([sys.executable, "-B", str(Path(restore.__file__)),
                                 str(snapshot), str(output), "--require-reading-store"],
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("two restored reopens", result.stdout)
        self.assertNotIn(str(snapshot), result.stdout + result.stderr)
        self.assertNotIn("WAL-only", result.stdout + result.stderr)
        self.assertNotIn("Café", result.stdout + result.stderr)
        self.assertNotIn("یادداشت", result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
