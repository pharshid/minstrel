"""Offline ordinary-reader snapshot tests; no device services are imported."""
from contextlib import asynccontextmanager
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path, PurePosixPath
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import AsyncMock, patch

import reader_backup as backup


IDENTITY = dict(bundle=backup.BUNDLE, model=backup.MODEL, os=backup.OS,
                version="0.39.1", build="41", device_udid_sha256="a" * 64)


class Files:
    def __init__(self):
        self.dirs = {"/", "/Documents", "/Documents/Empty", "/Library",
                     "/Library/Application Support", "/Library/Preferences",
                     "/Library/MinstrelTransfers"}
        self.data = {"/Documents/Book.epub": b"synthetic book" * 7,
                     "/Documents/native-reading.sqlite": b"synthetic database",
                     "/Library/Preferences/reader.plist": b"synthetic preferences",
                     "/Library/MinstrelTransfers/empty.part": b""}
        self.links = {}
        self.overrides = {}
        self.bad_names = {}
        self.opened = []
        self.closed = []
        self.scans = 0
        self.on_scan = None
        self.on_hash = None
        self.hash_counts = {}
        self.corrupt = False
        self.when_open = None
        self.short = False

    async def listdir(self, directory):
        if directory == "/":
            self.scans += 1
            if self.on_scan:
                self.on_scan(self.scans)
        if directory in self.bad_names:
            return self.bad_names[directory]
        return sorted({PurePosixPath(path).name for path in self.dirs | set(self.data) | set(self.links)
                       if path != "/" and str(PurePosixPath(path).parent) == directory})

    async def stat(self, path):
        if path not in self.data and path not in self.dirs and path not in self.links:
            raise FileNotFoundError("synthetic missing item")
        result = dict(st_ifmt="S_IFDIR" if path in self.dirs else "S_IFLNK" if path in self.links else "S_IFREG",
                      st_size=0 if path in self.dirs else len(self.links[path].encode()) if path in self.links else len(self.data[path]),
                      st_mtime=datetime(2026, 12, 1, tzinfo=timezone.utc),
                      st_birthtime=datetime(2026, 1, 1, tzinfo=timezone.utc),
                      st_blocks=1, st_nlink=1)
        if path in self.links:
            result["LinkTarget"] = self.links[path]
        result.update(self.overrides.get(path, {}))
        return result

    async def get_file_hash(self, path):
        if path in self.links:
            raise AssertionError("An OS preference link target was hashed")
        self.hash_counts[path] = self.hash_counts.get(path, 0) + 1
        if self.on_hash:
            self.on_hash(path, self.hash_counts[path])
        return hashlib.sha1(self.data[path]).digest()

    async def fopen(self, path, mode):
        if path in self.links:
            raise AssertionError("An OS preference link target was opened")
        if mode != "r":
            raise AssertionError("A device write was attempted")
        self.opened.append(path)
        if self.when_open:
            self.when_open(path)
        return [path, 0]

    async def fread(self, handle, count):
        data = self.data[handle[0]][handle[1]:handle[1] + count]
        handle[1] += len(data)
        if self.short:
            return b""
        if self.corrupt and data:
            return bytes([data[0] ^ 1]) + data[1:]
        return data

    async def fclose(self, handle):
        self.closed.append(handle[0])

    async def __aenter__(self):
        return self

    async def __aexit__(self, *_):
        pass


class Proxy:
    def __init__(self, version="0.39.1", build="41"):
        self.version, self.build = version, build
        self.queries = []

    async def __aenter__(self):
        return self

    async def __aexit__(self, *_):
        pass

    async def get_apps(self, **query):
        self.queries.append(query)
        return {backup.BUNDLE: dict(CFBundleIdentifier=backup.BUNDLE,
                                  CFBundleExecutable="NativeText",
                                  CFBundleShortVersionString=self.version,
                                  CFBundleVersion=self.build)}


class CaptureTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.snapshot = self.root / "snapshot"
        self.snapshot.mkdir(mode=0o700)
        self.files = Files()

    async def capture(self, **kwargs):
        return await backup.capture(self.files, self.snapshot, IDENTITY, **kwargs)

    def incomplete(self):
        self.assertFalse((self.snapshot / "manifest.json").exists())

    async def test_complete_snapshot_preserves_bytes_empty_files_and_empty_directories(self):
        manifest = await self.capture(confirm_identity=AsyncMock(return_value=IDENTITY))
        self.assertEqual(json.loads((self.snapshot / "manifest.json").read_text()), manifest)
        self.assertEqual(manifest["roots"], [{"path": root, "present": True} for root in backup.ROOTS])
        self.assertIn("Documents/Empty", manifest["directories"])
        self.assertFalse(manifest["consistency"]["atomic"])
        self.assertEqual(len(manifest["files"]), len(self.files.data))
        for row in manifest["files"]:
            raw = self.files.data["/" + row["path"]]
            self.assertEqual((self.snapshot / row["path"]).read_bytes(), raw)
            self.assertEqual(row["sha256"], hashlib.sha256(raw).hexdigest())
            self.assertEqual(row["remote_sha1"], hashlib.sha1(raw).hexdigest())
        self.assertEqual(sorted(self.files.opened), sorted(self.files.closed))
        self.assertEqual(self.files.scans, 4)

    async def test_absent_optional_roots_are_recorded(self):
        self.files.dirs.remove("/Library/Preferences")
        self.files.data.pop("/Library/Preferences/reader.plist")
        manifest = await self.capture()
        self.assertEqual(manifest["roots"][2], dict(path="Library/Preferences", present=False))
        self.assertFalse((self.snapshot / "Library/Preferences").exists())

    async def test_same_size_corruption_during_read_is_rejected(self):
        self.files.corrupt = True
        with self.assertRaises(backup.BackupError):
            await self.capture()
        self.incomplete()
        self.assertEqual(self.files.opened, self.files.closed)

    async def test_truncated_read_is_rejected_and_handle_closed(self):
        self.files.short = True
        with self.assertRaises(backup.BackupError):
            await self.capture()
        self.incomplete()
        self.assertEqual(self.files.opened, self.files.closed)

    async def test_source_changes_after_initial_hash_without_metadata_change(self):
        def change(path):
            if path.endswith("Book.epub"):
                self.files.data[path] = b"x" * len(self.files.data[path])
        self.files.when_open = change
        with self.assertRaises(backup.BackupError):
            await self.capture()
        self.incomplete()

    async def test_added_removed_and_new_root_entries_reject_whole_snapshot(self):
        for mutation in ("add", "remove", "root"):
            with self.subTest(mutation=mutation):
                self.files = Files()
                self.snapshot = self.root / mutation
                self.snapshot.mkdir()
                if mutation == "root":
                    self.files.dirs.remove("/Library/Preferences")
                    self.files.data.pop("/Library/Preferences/reader.plist")
                def change(scan):
                    if scan != 3:
                        return
                    if mutation == "add":
                        self.files.data["/Documents/New.txt"] = b"new"
                    elif mutation == "remove":
                        self.files.data.pop("/Documents/Book.epub")
                    else:
                        self.files.dirs.add("/Library/Preferences")
                self.files.on_scan = change
                with self.assertRaises(backup.BackupError):
                    await self.capture()
                self.incomplete()

    async def test_absent_root_appearing_late_in_final_scan_is_rejected(self):
        self.files.dirs.remove("/Library/Preferences")
        self.files.data.pop("/Library/Preferences/reader.plist")
        def change(path, count):
            if path == "/Library/MinstrelTransfers/empty.part" and count == 2:
                self.files.dirs.add("/Library/Preferences")
        self.files.on_hash = change
        with self.assertRaises(backup.BackupError):
            await self.capture()
        self.assertTrue((self.snapshot / "Documents/Book.epub").exists())
        self.incomplete()

    async def test_metadata_change_is_detected_even_when_contents_match(self):
        def change(scan):
            if scan == 3:
                self.files.overrides["/Documents/Book.epub"] = {"st_mtime": datetime(2026, 12, 2, tzinfo=timezone.utc)}
        self.files.on_scan = change
        with self.assertRaises(backup.BackupError):
            await self.capture()
        self.incomplete()

    async def test_host_corruption_or_extra_file_prevents_manifest_publication(self):
        for extra in (False, True):
            with self.subTest(extra=extra):
                self.files = Files()
                self.snapshot = self.root / ("extra" if extra else "corrupt")
                self.snapshot.mkdir()
                def change(scan):
                    if scan == 3:
                        path = self.snapshot / ("extra.txt" if extra else "Documents/Book.epub")
                        path.write_bytes(b"unexpected")
                self.files.on_scan = change
                with self.assertRaises(backup.BackupError):
                    await self.capture()
                self.incomplete()

    async def test_unsafe_remote_names_symlinks_and_irregular_files_are_rejected(self):
        cases = [
            ("../escape", None), ("a/b", None), ("a\\b", None), ("stream:secret", None),
            ("NUL.txt", None), ("trailing.", None), ("bad\x00name", None),
            (None, {"st_ifmt": "S_IFLNK", "LinkTarget": "/outside"}),
            (None, {"st_ifmt": "S_IFIFO"}),
        ]
        for index, (name, attrs) in enumerate(cases):
            with self.subTest(name=name, attrs=attrs):
                self.files = Files()
                self.snapshot = self.root / ("unsafe-" + str(index))
                self.snapshot.mkdir()
                if name:
                    self.files.bad_names["/Documents"] = [name]
                else:
                    self.files.overrides["/Documents/Book.epub"] = attrs
                with self.assertRaises(backup.BackupError):
                    await self.capture()
                self.incomplete()

    async def test_exact_os_preference_links_are_recorded_without_following_or_materializing(self):
        self.files.links = {"/" + path: target for path, target in backup.OS_LINKS.items()}
        manifest = await self.capture()
        self.assertEqual(manifest["links"], [{"path": path, "target": target}
                                            for path, target in sorted(backup.OS_LINKS.items())])
        self.assertEqual(len(manifest["files"]), len(self.files.data))
        for path, target in backup.OS_LINKS.items():
            self.assertEqual(manifest["tree_metadata"][path]["st_ifmt"], "S_IFLNK")
            self.assertEqual(manifest["tree_metadata"][path]["LinkTarget"], target)
            self.assertFalse((self.snapshot / path).exists())
            self.assertFalse((self.snapshot / path).is_symlink())
            self.assertNotIn("/" + path, self.files.opened)
            self.assertNotIn("/" + path, self.files.hash_counts)
            self.assertNotIn(target, self.files.opened)
            self.assertNotIn(target, self.files.hash_counts)
        result = await backup.compare_current_tree(self.files, manifest)
        self.assertEqual(result["links"], 2)

    async def test_os_preference_link_allowlist_requires_exact_path_and_target(self):
        known = next(iter(backup.OS_LINKS))
        cases = [("Library/Preferences/unexpected.plist", backup.OS_LINKS[known]),
                 (known, "/private/var/mobile/Library/Preferences/unexpected.plist"),
                 (known, "../../Preferences/.GlobalPreferences.plist"),
                 ("Library/Preferences/" + known.rsplit("/", 1)[1].lower(), backup.OS_LINKS[known])]
        for index, (path, target) in enumerate(cases):
            with self.subTest(index=index):
                self.files = Files()
                self.files.links["/" + path] = target
                self.snapshot = self.root / ("wrong-link-" + str(index))
                self.snapshot.mkdir()
                with self.assertRaises(backup.BackupError):
                    await self.capture()
                self.incomplete()

    async def test_os_link_disappearance_target_or_metadata_change_rejects_snapshot(self):
        path = next(iter(backup.OS_LINKS))
        for change in ("remove", "target", "metadata"):
            with self.subTest(change=change):
                self.files = Files()
                self.files.links["/" + path] = backup.OS_LINKS[path]
                self.snapshot = self.root / ("changed-link-" + change)
                self.snapshot.mkdir()
                def mutate(scan):
                    if scan != 3:
                        return
                    if change == "remove":
                        self.files.links.clear()
                    elif change == "target":
                        self.files.links["/" + path] += ".changed"
                    else:
                        self.files.overrides["/" + path] = {"st_mtime": datetime(2026, 12, 2, tzinfo=timezone.utc)}
                self.files.on_scan = mutate
                with self.assertRaises(backup.BackupError):
                    await self.capture()
                self.incomplete()

    async def test_manifest_link_record_and_metadata_cannot_disagree(self):
        self.files.links = {"/" + path: target for path, target in backup.OS_LINKS.items()}
        manifest = await self.capture()
        for change in ("duplicate", "metadata", "path", "missing"):
            with self.subTest(change=change):
                modified = json.loads(json.dumps(manifest))
                path = modified["links"][0]["path"]
                if change == "duplicate":
                    modified["links"].append(modified["links"][0])
                elif change == "metadata":
                    modified["tree_metadata"][path]["LinkTarget"] += ".changed"
                elif change == "path":
                    modified["links"][0]["path"] = "Documents/unsafe.plist"
                else:
                    del modified["links"]
                with self.assertRaises(backup.BackupError):
                    backup._validate_tree(modified, complete=True)

    async def test_older_manifest_without_links_field_remains_compatible_when_empty(self):
        manifest = await self.capture()
        del manifest["links"]
        result = await backup.compare_current_tree(self.files, manifest)
        self.assertEqual(result["links"], 0)

    async def test_case_collisions_are_rejected_before_copying(self):
        self.files.data["/Documents/book.epub"] = b"another"
        with self.assertRaises(backup.BackupError):
            await self.capture()
        self.assertFalse(self.files.opened)
        self.incomplete()

    async def test_nonempty_destination_is_not_overwritten(self):
        sentinel = self.snapshot / "keep"
        sentinel.write_bytes(b"original")
        with self.assertRaises(backup.BackupError):
            await self.capture()
        self.assertEqual(sentinel.read_bytes(), b"original")
        self.assertEqual(self.files.scans, 0)

    async def test_seed_reuse_requires_matching_bytes_and_validates_target(self):
        seed = self.root / "seed"
        (seed / "Documents").mkdir(parents=True)
        (seed / "Documents/Book.epub").write_bytes(self.files.data["/Documents/Book.epub"])
        # A same-size damaged seed must fall back to a real device read.
        raw = self.files.data["/Documents/native-reading.sqlite"]
        (seed / "Documents/native-reading.sqlite").write_bytes(b"x" * len(raw))
        manifest = await self.capture(seed_dir=seed)
        self.assertNotIn("/Documents/Book.epub", self.files.opened)
        self.assertIn("/Documents/native-reading.sqlite", self.files.opened)
        self.assertEqual((self.snapshot / "Documents/native-reading.sqlite").read_bytes(), raw)
        self.assertEqual(len(manifest["files"]), len(self.files.data))

    async def test_seed_symlink_is_rejected_without_reading_its_target(self):
        seed = self.root / "seed"
        (seed / "Documents").mkdir(parents=True)
        try:
            (seed / "Documents/Book.epub").symlink_to(self.root / "outside")
        except OSError:
            self.skipTest("Host does not allow creating a test symbolic link")
        with self.assertRaises(backup.BackupError):
            await self.capture(seed_dir=seed)
        self.incomplete()

    async def test_identity_change_prevents_complete_manifest(self):
        changed = dict(IDENTITY, device_udid_sha256="b" * 64)
        with self.assertRaises(backup.BackupError):
            await self.capture(confirm_identity=AsyncMock(return_value=changed))
        self.incomplete()

    async def test_host_drift_during_final_identity_check_is_rejected(self):
        async def identify():
            (self.snapshot / "Documents/Book.epub").write_bytes(b"changed during callback")
            return IDENTITY
        with self.assertRaises(backup.BackupError):
            await self.capture(confirm_identity=identify)
        self.incomplete()

    async def test_manifest_is_not_published_if_its_durable_write_fails(self):
        # Each copied file is flushed first; only the final manifest flush fails.
        operations = [None] * len(self.files.data) + [OSError("synthetic storage failure")]
        with patch.object(backup.os, "fsync", side_effect=operations):
            with self.assertRaises(OSError):
                await self.capture()
        self.incomplete()
        self.assertTrue((self.snapshot / ".manifest-pending.json").exists())

    async def test_post_install_comparison_may_ignore_mtime_but_never_contents(self):
        manifest = await self.capture()
        self.files.overrides["/Documents/Book.epub"] = {"st_mtime": datetime(2026, 12, 2, tzinfo=timezone.utc)}
        with self.assertRaises(backup.BackupError):
            await backup.compare_current_tree(self.files, manifest)
        counts = await backup.compare_current_tree(self.files, manifest, ignore_mtime=True)
        self.assertEqual(counts["files"], len(self.files.data))
        self.files.data["/Documents/Book.epub"] = b"x" * len(self.files.data["/Documents/Book.epub"])
        with self.assertRaises(backup.BackupError):
            await backup.compare_current_tree(self.files, manifest, ignore_mtime=True)


class IdentityTests(unittest.IsolatedAsyncioTestCase):
    def device(self, proxy=None):
        self.proxy = proxy or Proxy()
        self.house = AsyncMock(side_effect=PermissionError("private device path must not be printed"))
        return SimpleNamespace(model=backup.MODEL, os=backup.OS, udid="1234ABCD" * 5,
                               _device=object(),
                               _services=SimpleNamespace(installer=lambda _: self.proxy,
                                                         house=SimpleNamespace(create=self.house)))

    async def test_identity_is_explicit_scoped_and_hides_serial(self):
        dev = self.device()
        identity = await backup.inspect_reader(dev, "0.39.1", "41")
        self.assertEqual(identity["device_udid_sha256"], hashlib.sha256(dev.udid.lower().encode("ascii")).hexdigest())
        self.assertNotIn(dev.udid, json.dumps(identity))
        self.assertEqual(self.proxy.queries, [dict(application_type="User", bundle_identifiers=[backup.BUNDLE])])
        for expected in [("0.39", "40"), ("0.39.1", "42")]:
            with self.assertRaises(backup.BackupError):
                await backup.inspect_reader(dev, *expected)
        with self.assertRaises(backup.BackupError):
            backup.check_device_binding(identity, dict(identity, device_udid_sha256="0" * 64))

    async def test_denied_full_container_access_has_no_fallback_or_snapshot(self):
        dev = self.device()
        @asynccontextmanager
        async def paired(_):
            yield dev
        with tempfile.TemporaryDirectory() as output, patch.object(backup, "connect", paired):
            with self.assertRaises(PermissionError):
                await backup.main(["--output-parent", output, "--expected-version", "0.39.1",
                                   "--expected-build", "41"])
            self.house.assert_awaited_once_with(lockdown=dev._device, bundle_id=backup.BUNDLE,
                                               documents_only=False)
            self.assertEqual(list(Path(output).iterdir()), [])


if __name__ == "__main__":
    unittest.main()
