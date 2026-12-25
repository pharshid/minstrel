#!/usr/bin/env python3
"""Regression gates for the narrowly pinned ordinary-reader development update."""
import asyncio
import copy
from contextlib import asynccontextmanager
import hashlib
import json
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import AsyncMock, patch

import reader_update as update


class UpdateTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.snapshot = self.root / "snapshot"
        self.snapshot.mkdir()
        self.rehearsal = self.root / "rehearsal"
        self.rehearsal.mkdir()
        self.output = self.root / "update"
        self.output.mkdir()
        self.manifest = dict(bundle=update.backup.BUNDLE, model=update.backup.MODEL,
                             os=update.backup.OS, version=update.VERSION, build=update.BUILD,
                             device_udid_sha256="a" * 64, files=[dict(path="Documents/native-reading.sqlite", size=50)],
                             directories=["Documents"])
        self.digest = "b" * 64
        self.report = dict(schema=1, status="complete", scope="host-only",
                           snapshot_manifest_sha256=self.digest, snapshot_bundle=update.backup.BUNDLE,
                           device_udid_sha256="a" * 64, complete_file_verification=True,
                           files_verified=1, bytes_verified=50, directories_verified=1,
                           native_reading_stores_verified=1, restored_reopens=2,
                           source_atomic=False, restored_to_device=False,
                           databases=[dict(path="Documents/native-reading.sqlite",
                                           native_schema5_recovery=True, restored_reopens=2)])
        self.save_report()
        self.events = []
        self.failure = None
        self.installer = SimpleNamespace(install_from_bytes=self.install)
        @asynccontextmanager
        async def installer(_):
            self.events.append("installer-open")
            try:
                yield self.installer
            finally:
                self.events.append("installer-close")
        @asynccontextmanager
        async def house_context():
            self.events.append("house-open")
            try:
                yield object()
            finally:
                self.events.append("house-close")
        async def house(**kwargs):
            self.assertIs(kwargs["documents_only"], False)
            self.assertEqual(kwargs["bundle_id"], update.backup.BUNDLE)
            return house_context()
        self.dev = SimpleNamespace(_device=object(),
                                  _services=SimpleNamespace(installer=installer,
                                                            house=SimpleNamespace(create=house)))
        self.package = b"reviewed-package-bytes"
        self.rollback = b"prior-installed-package"
        (self.output / "candidate-reader.ipa").write_bytes(self.package)
        (self.output / "rollback-reader.ipa").write_bytes(self.rollback)
        self.prepared = dict(snapshot=self.snapshot, rehearsal=self.rehearsal, output=self.output,
                             manifest=self.manifest, manifest_digest=self.digest, package=self.package,
                             state=dict(status="prepared", phase="host-gates-passed", installer_complete=False,
                                        preinstall_data_verified=False, postinstall_data_verified=False,
                                        launched=False, uninstalled=False))

    def tearDown(self):
        self.temp.cleanup()

    def save_report(self):
        (self.rehearsal / "report.json").write_text(json.dumps(self.report))

    async def install(self, data, cmd):
        self.assertEqual(data, self.package)
        self.assertEqual(cmd, "Upgrade")
        self.assertEqual(self.events[-1], "installer-open")
        self.assertIn("house-close", self.events)
        self.events.append("install")
        if self.failure:
            raise self.failure

    def mocks(self):
        return (
            patch.object(update.backup, "inspect_reader", AsyncMock(return_value=self.manifest)),
            patch.object(update.backup, "check_device_binding", return_value=True),
            patch.object(update.backup, "compare_current_tree", AsyncMock()),
            patch.object(update.backup, "collect_tree", AsyncMock(return_value={})),
            patch.object(update, "verify_postinstall_tree", return_value=dict(files=1, bytes=50)),
            patch.object(update.restore, "verify_snapshot", return_value=(self.manifest, self.digest)),
            patch.object(update, "CANDIDATE", hashlib.sha256(self.package).hexdigest()),
            patch.object(update, "ROLLBACK", hashlib.sha256(self.rollback).hexdigest()),
        )

    async def exercise(self, *, before_error=None, after_error=None, digest=None):
        patches = self.mocks()
        for item in patches:
            item.start()
            self.addCleanup(item.stop)
        if before_error:
            update.backup.compare_current_tree.side_effect = before_error
        if after_error:
            update.verify_postinstall_tree.side_effect = after_error
        if digest:
            update.restore.verify_snapshot.return_value = (self.manifest, digest)
        return await update.perform(self.dev, self.prepared)

    def test_gate_requires_exact_report_binding_and_counts(self):
        with patch.object(update.restore, "verify_snapshot", return_value=(self.manifest, self.digest)), \
             patch.object(update.backup, "_validate_tree"):
            self.assertEqual(update.verify_gate(self.snapshot, self.rehearsal), (self.manifest, self.digest))
            for key, value in (("snapshot_manifest_sha256", "c" * 64),
                               ("device_udid_sha256", "d" * 64), ("bytes_verified", 49),
                               ("restored_reopens", 1), ("complete_file_verification", 1),
                               ("native_reading_stores_verified", 0), ("restored_to_device", True)):
                original = self.report[key]
                self.report[key] = value
                self.save_report()
                with self.assertRaises(update.UpdateError):
                    update.verify_gate(self.snapshot, self.rehearsal)
                self.report[key] = original

    def test_failure_marker_forbids_stale_success_report(self):
        (self.rehearsal / "failure.json").write_text("{}")
        with patch.object(update.restore, "verify_snapshot") as verify:
            with self.assertRaises(update.UpdateError):
                update.verify_gate(self.snapshot, self.rehearsal)
            verify.assert_not_called()

    def test_wrong_package_fails_before_output_or_device(self):
        path = self.root / "wrong.ipa"
        path.write_bytes(b"wrong-package")
        with self.assertRaises(update.UpdateError):
            update._package(path, "a" * 64, "0.40", "42")
        with self.assertRaises(update.UpdateError):
            update._package(path, None, "0.40", "42")
        self.assertNotIn("install", self.events)

    def test_damaged_rehearsed_raw_copy_forbids_update(self):
        with patch.object(update.restore, "verify_snapshot",
                          side_effect=[(self.manifest, self.digest), (self.manifest, "c" * 64)]), \
             patch.object(update.backup, "_validate_tree"):
            with self.assertRaises(update.UpdateError):
                update.verify_gate(self.snapshot, self.rehearsal)

    async def test_device_drift_forbids_install(self):
        with self.assertRaises(update.backup.BackupError):
            await self.exercise(before_error=update.backup.BackupError("changed"))
        self.assertNotIn("install", self.events)
        self.assertFalse(self.prepared["state"]["preinstall_data_verified"])

    async def test_backup_manifest_change_forbids_install(self):
        with self.assertRaises(update.UpdateError):
            await self.exercise(digest="c" * 64)
        self.assertNotIn("install", self.events)

    async def test_timeout_records_unknown_without_retry_or_launch(self):
        self.failure = asyncio.TimeoutError()
        with self.assertRaises(update.UpdateError):
            await self.exercise()
        self.assertEqual(self.events.count("install"), 1)
        state = json.loads((self.output / "receipt.json").read_text())
        self.assertEqual(state["status"], "outcome-unknown")
        self.assertFalse(state["installer_complete"])
        self.assertFalse(state["launched"])

    async def test_postinstall_mismatch_records_need_for_review(self):
        with self.assertRaises(update.UpdateError):
            await self.exercise(after_error=update.backup.BackupError("changed"))
        self.assertEqual(self.events.count("install"), 1)
        state = json.loads((self.output / "receipt.json").read_text())
        self.assertEqual(state["status"], "needs-review")
        self.assertTrue(state["installer_complete"])
        self.assertFalse(state["postinstall_data_verified"])
        self.assertFalse(state["launched"])

    async def test_retained_rollback_corruption_forbids_install(self):
        (self.output / "rollback-reader.ipa").write_bytes(b"damaged")
        with self.assertRaises(update.UpdateError):
            await self.exercise()
        self.assertNotIn("install", self.events)

    async def test_reuse_after_unknown_outcome_forbids_second_install(self):
        self.failure = asyncio.TimeoutError()
        with self.assertRaises(update.UpdateError):
            await self.exercise()
        with self.assertRaisesRegex(update.UpdateError, "already_attempted"):
            await update.perform(self.dev, self.prepared)
        self.assertEqual(self.events.count("install"), 1)

    async def test_complete_upgrade_preserves_order_and_exact_bytes(self):
        state = await self.exercise()
        self.assertEqual(self.events.count("install"), 1)
        self.assertTrue(state["installer_complete"] and state["preinstall_data_verified"]
                        and state["postinstall_data_verified"])
        self.assertEqual(state["status"], "complete")
        self.assertFalse(state["uninstalled"] or state["launched"])
        self.assertEqual(json.loads((self.output / "receipt.json").read_text()), state)
        update.verify_postinstall_tree.assert_called_once_with({}, self.manifest)
        self.assertEqual(state["data_verification"], update.verify_postinstall_tree.return_value)


class PostinstallTreeTests(unittest.TestCase):
    def setUp(self):
        self.file = "Documents/native-reading.sqlite"
        self.links = dict(update.backup.OS_LINKS)
        self.manifest = dict(
            schema=1, status="complete", bundle=update.backup.BUNDLE,
            model=update.backup.MODEL, os=update.backup.OS,
            version=update.VERSION, build=update.BUILD, device_udid_sha256="a" * 64,
            roots=[dict(path=path, present=path in ("Documents", "Library/Preferences"))
                   for path in update.backup.ROOTS],
            directories=["Documents", "Library/Preferences"],
            files=[dict(path=self.file, size=50, sha256="b" * 64, remote_sha1="c" * 40)],
            links=[dict(path=path, target=target) for path, target in self.links.items()],
            tree_metadata={},
            consistency=dict(atomic=False, pre_post_match=True, per_copy_verified=True))
        for path in self.manifest["directories"]:
            self.manifest["tree_metadata"][path] = dict(
                st_ifmt="S_IFDIR", st_size=0, st_mtime="before", st_birthtime="original", st_ino=10)
        self.manifest["tree_metadata"][self.file] = dict(
            st_ifmt="S_IFREG", st_size=50, st_mtime="before", st_birthtime="original", st_ino=20)
        for path, target in self.links.items():
            self.manifest["tree_metadata"][path] = dict(
                st_ifmt="S_IFLNK", LinkTarget=target, st_size=len(target),
                st_mtime="before", st_birthtime="original", st_ino=30)
        self.tree = {key: copy.deepcopy(self.manifest[key])
                     for key in ("roots", "directories", "files", "links", "tree_metadata")}
        for row in self.tree["files"]:
            del row["sha256"]

    def renewed_links(self):
        tree = copy.deepcopy(self.tree)
        for path in self.links:
            tree["tree_metadata"][path].update(st_mtime="after", st_birthtime="renewed")
        tree["tree_metadata"]["Library/Preferences"]["st_mtime"] = "after"
        return tree

    def test_exact_os_link_recreation_keeps_evidence_and_records_changes(self):
        tree = self.renewed_links()
        original_tree, original_manifest = copy.deepcopy(tree), copy.deepcopy(self.manifest)
        with self.assertRaises(update.backup.BackupError):
            update.backup.compare_tree(tree, self.manifest, ignore_mtime=True)
        result = update.verify_postinstall_tree(tree, self.manifest)
        self.assertEqual((result["files"], result["bytes"], result["links"]), (1, 50, 2))
        self.assertEqual(result["os_preference_links_with_metadata_changes"], 2)
        self.assertEqual(result["os_preference_link_birthtimes_recreated"], 2)
        self.assertEqual(result["os_preference_link_metadata_changes"], [
            dict(path=path, target=target, changes={
                "st_mtime": dict(before="before", after="after"),
                "st_birthtime": dict(before="original", after="renewed")})
            for path, target in self.links.items()])
        self.assertEqual(tree, original_tree)
        self.assertEqual(self.manifest, original_manifest)

    def test_unchanged_links_and_modification_time_only_are_distinguished(self):
        result = update.verify_postinstall_tree(self.tree, self.manifest)
        self.assertEqual(result["os_preference_links_with_metadata_changes"], 0)
        self.assertEqual(result["os_preference_link_birthtimes_recreated"], 0)
        self.assertEqual(result["os_preference_link_metadata_changes"], [])
        path = next(iter(self.links))
        self.tree["tree_metadata"][path]["st_mtime"] = "after"
        self.tree["tree_metadata"][self.file]["st_mtime"] = "after"
        result = update.verify_postinstall_tree(self.tree, self.manifest)
        self.assertEqual(result["os_preference_links_with_metadata_changes"], 1)
        self.assertEqual(result["os_preference_link_birthtimes_recreated"], 0)
        self.assertEqual(set(result["os_preference_link_metadata_changes"][0]["changes"]), {"st_mtime"})

    def test_ordinary_file_and_directory_birthtimes_remain_strict(self):
        for path in (self.file, "Documents", "Library/Preferences"):
            with self.subTest(path=path):
                tree = self.renewed_links()
                tree["tree_metadata"][path]["st_birthtime"] = "renewed"
                evidence = copy.deepcopy(tree)
                with self.assertRaises(update.backup.BackupError):
                    update.verify_postinstall_tree(tree, self.manifest)
                self.assertEqual(tree, evidence)

    def test_other_os_link_metadata_is_not_normalized(self):
        path = next(iter(self.links))
        for field, value in (("st_ino", 31), ("st_size", 999), ("st_nlink", 2),
                             ("LinkTarget", "/different/target"), ("st_ifmt", "S_IFREG")):
            with self.subTest(field=field):
                tree = self.renewed_links()
                tree["tree_metadata"][path][field] = value
                with self.assertRaises(update.backup.BackupError):
                    update.verify_postinstall_tree(tree, self.manifest)

    def test_missing_added_or_malformed_birthtime_is_not_renewal(self):
        path = next(iter(self.links))
        for case in ("missing", "added", "different_type", "null"):
            with self.subTest(case=case):
                tree, manifest = self.renewed_links(), copy.deepcopy(self.manifest)
                if case == "missing":
                    del tree["tree_metadata"][path]["st_birthtime"]
                elif case == "added":
                    del manifest["tree_metadata"][path]["st_birthtime"]
                else:
                    tree["tree_metadata"][path]["st_birthtime"] = 123 if case == "different_type" else None
                with self.assertRaises((update.backup.BackupError, update.UpdateError)):
                    update.verify_postinstall_tree(tree, manifest)

    def test_link_identity_and_inventory_must_still_match(self):
        path = next(iter(self.links))
        for case in ("target", "path", "removed", "duplicate"):
            with self.subTest(case=case):
                tree = self.renewed_links()
                if case == "target":
                    tree["links"][0]["target"] += ".changed"
                    tree["tree_metadata"][path]["LinkTarget"] = tree["links"][0]["target"]
                elif case == "path":
                    changed = "Library/Preferences/unrecognized.plist"
                    tree["links"][0]["path"] = changed
                    tree["tree_metadata"][changed] = tree["tree_metadata"].pop(path)
                elif case == "removed":
                    tree["links"].pop(0)
                    del tree["tree_metadata"][path]
                else:
                    tree["links"].append(copy.deepcopy(tree["links"][0]))
                with self.assertRaises(update.backup.BackupError):
                    update.verify_postinstall_tree(tree, self.manifest)

    def test_content_and_file_inventory_must_still_match(self):
        for case in ("digest", "size", "removed", "added"):
            with self.subTest(case=case):
                tree = self.renewed_links()
                if case == "digest":
                    tree["files"][0]["remote_sha1"] = "d" * 40
                elif case == "size":
                    tree["files"][0]["size"] += 1
                    tree["tree_metadata"][self.file]["st_size"] += 1
                elif case == "removed":
                    tree["files"].clear()
                    del tree["tree_metadata"][self.file]
                else:
                    changed = "Documents/new.sqlite"
                    tree["files"].append(dict(tree["files"][0], path=changed))
                    tree["tree_metadata"][changed] = copy.deepcopy(tree["tree_metadata"][self.file])
                with self.assertRaises(update.backup.BackupError):
                    update.verify_postinstall_tree(tree, self.manifest)

    def test_absent_optional_links_remain_compatible(self):
        for value in (self.tree, self.manifest):
            del value["links"]
            for path in self.links:
                del value["tree_metadata"][path]
        result = update.verify_postinstall_tree(self.tree, self.manifest)
        self.assertEqual(result["links"], 0)
        self.assertEqual(result["os_preference_link_birthtimes_recreated"], 0)


if __name__ == "__main__":
    unittest.main()
