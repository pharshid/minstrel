#!/usr/bin/env python3
"""Host-only restore rehearsal of a complete ordinary Minstrel snapshot.

No device APIs are imported. The supplied snapshot is never opened by SQLite:
all database recovery, checkpointing and restore operations use separate copies.
A complete result proves host byte/logical restoration, not an iPad restore.
"""
import argparse
from collections import Counter
from contextlib import closing, redirect_stdout
import datetime
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path, PurePosixPath
import plistlib
import re
import sqlite3
import stat
import struct
import sys
import tempfile

BUNDLE = "local.dev.minstreltext"
ROOTS = ("Documents", "Library/Application Support", "Library/Preferences",
         "Library/MinstrelTransfers")
SIDECARS = ("-wal", "-shm", "-journal")
SQLITE_HEADER = b"SQLite format 3\x00"
SQLITE_SUFFIXES = {".sqlite", ".sqlite3", ".db"}
NATIVE_READING_STORE = "Documents/native-reading.sqlite"
OS_PREFERENCE_LINKS = {
    "Library/Preferences/.GlobalPreferences.plist": "/private/var/mobile/Library/Preferences/.GlobalPreferences.plist",
    "Library/Preferences/com.apple.PeoplePicker.plist": "/private/var/mobile/Library/Preferences/com.apple.PeoplePicker.plist",
}
CHUNK = 1024 * 1024
HEX64 = re.compile(r"[0-9a-f]{64}\Z")
HEX40 = re.compile(r"[0-9a-f]{40}\Z")


class RestoreError(ValueError):
    """A fixed diagnostic code, safe to print without private data."""


def fail(code):
    raise RestoreError(code)


def _regular(info):
    return stat.S_ISREG(info.st_mode)


def _link(info):
    return (stat.S_ISLNK(info.st_mode) or
            bool(getattr(info, "st_file_attributes", 0) &
                 getattr(stat, "FILE_ATTRIBUTE_REPARSE_POINT", 0x400)))


def _state(info):
    # Windows 3.12 lstat/fstat can disagree on the deprecated ctime alias for
    # copied files. birthtime is the consistent creation-time field there.
    # POSIX ctime remains essential for detecting metadata/content changes.
    change = (getattr(info, "st_birthtime_ns", info.st_ctime_ns)
              if sys.platform == "win32" else info.st_ctime_ns)
    return (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, change)


def _safe_host_path(path, *, existing=True):
    path = Path(os.path.abspath(os.fspath(path)))
    chain = [path, *path.parents]
    for part in reversed(chain):
        try:
            info = part.lstat()
        except FileNotFoundError:
            if part == path and not existing:
                continue
            fail("host_parent_missing")
        if _link(info):
            fail("host_symlink_or_reparse_point")
    return path


def _relative(value):
    if (not isinstance(value, str) or not value or "\\" in value or ":" in value or
            any(ord(c) < 32 for c in value)):
        fail("invalid_manifest_path")
    path = PurePosixPath(value)
    if (path.is_absolute() or value != path.as_posix() or
            any(part in ("", ".", "..") for part in path.parts)):
        fail("invalid_manifest_path")
    return value


def _under(path, root):
    return path == root or path.startswith(root + "/")


def _inside(path, parent):
    try:
        path.relative_to(parent)
        return True
    except ValueError:
        return False


def _unique_pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            fail("duplicate_manifest_key")
        result[key] = value
    return result


def _json_bytes(data):
    try:
        return json.loads(data.decode("utf-8"), object_pairs_hook=_unique_pairs,
                          parse_constant=lambda _: fail("nonfinite_manifest_number"))
    except RestoreError:
        raise
    except (UnicodeError, ValueError, TypeError):
        fail("invalid_json")


def _hash_file(path, *, collect=False):
    before = path.lstat()
    if _link(before) or not _regular(before):
        fail("nonregular_snapshot_file")
    flags = os.O_RDONLY | getattr(os, "O_BINARY", 0) | getattr(os, "O_NOFOLLOW", 0)
    fd = os.open(path, flags)
    sha256, sha1 = hashlib.sha256(), hashlib.sha1()
    size, chunks = 0, []
    with os.fdopen(fd, "rb") as stream:
        if _state(os.fstat(stream.fileno())) != _state(before):
            fail("file_changed_before_read")
        while True:
            data = stream.read(CHUNK)
            if not data:
                break
            sha256.update(data)
            sha1.update(data)
            size += len(data)
            if collect:
                if size > 16 * CHUNK:
                    fail("manifest_too_large")
                chunks.append(data)
        if _state(os.fstat(stream.fileno())) != _state(before):
            fail("file_changed_during_read")
    after = path.lstat()
    if _link(after) or _state(after) != _state(before):
        fail("file_changed_after_read")
    return size, sha256.hexdigest(), sha1.hexdigest(), b"".join(chunks)


def _manifest(root):
    _, digest, _, data = _hash_file(root / "manifest.json", collect=True)
    value = _json_bytes(data)
    if not isinstance(value, dict) or type(value.get("schema")) is not int or value.get("schema") != 1 or value.get("status") != "complete":
        fail("incomplete_snapshot")
    if value.get("bundle") != BUNDLE:
        fail("wrong_snapshot_bundle")
    for key in ("model", "os", "version", "build"):
        if not isinstance(value.get(key), str) or not value[key]:
            fail("missing_snapshot_identity")
    if not isinstance(value.get("device_udid_sha256"), str) or not HEX64.fullmatch(value["device_udid_sha256"]):
        fail("missing_snapshot_device_identity")
    consistency = value.get("consistency")
    if (not isinstance(consistency, dict) or
            not isinstance(consistency.get("atomic"), bool) or
            consistency.get("pre_post_match") is not True or
            consistency.get("per_copy_verified") is not True):
        fail("unverified_snapshot_consistency")
    roots = value.get("roots")
    if not isinstance(roots, list) or len(roots) != len(ROOTS):
        fail("wrong_snapshot_roots")
    present = {}
    for item in roots:
        if (not isinstance(item, dict) or set(item) != {"path", "present"} or
                item["path"] not in ROOTS or not isinstance(item["present"], bool) or
                item["path"] in present):
            fail("wrong_snapshot_roots")
        present[item["path"]] = item["present"]
    if set(present) != set(ROOTS) or present["Documents"] is not True:
        fail("wrong_snapshot_roots")
    directories = value.get("directories")
    if not isinstance(directories, list):
        fail("missing_snapshot_directories")
    dirs = set()
    for name in directories:
        name = _relative(name)
        if name in dirs or not any(enabled and _under(name, base) for base, enabled in present.items()):
            fail("invalid_snapshot_directory")
        dirs.add(name)
    for base, enabled in present.items():
        if enabled != (base in dirs):
            fail("root_directory_mismatch")
    for name in dirs:
        parent = PurePosixPath(name).parent.as_posix()
        if any(_under(parent, base) for base in ROOTS) and parent not in dirs:
            fail("missing_parent_directory")
    records = value.get("files")
    if not isinstance(records, list):
        fail("missing_snapshot_files")
    seen = set()
    for record in records:
        if not isinstance(record, dict) or set(record) != {"path", "size", "sha256", "remote_sha1"}:
            fail("invalid_file_record")
        name = _relative(record["path"])
        if (name in seen or name in dirs or not any(enabled and name.startswith(base + "/")
                                                   for base, enabled in present.items())):
            fail("invalid_file_path")
        if PurePosixPath(name).parent.as_posix() not in dirs:
            fail("missing_parent_directory")
        if type(record["size"]) is not int or record["size"] < 0:
            fail("invalid_file_size")
        if (not isinstance(record["sha256"], str) or not HEX64.fullmatch(record["sha256"]) or
                not isinstance(record["remote_sha1"], str) or not HEX40.fullmatch(record["remote_sha1"])):
            fail("invalid_file_digest")
        seen.add(name)
    links = value.get("links", [])
    if not isinstance(links, list):
        fail("invalid_os_preference_links")
    references = {}
    for link in links:
        if not isinstance(link, dict) or set(link) != {"path", "target"}:
            fail("invalid_os_preference_link")
        name = _relative(link["path"])
        if (OS_PREFERENCE_LINKS.get(name) != link["target"] or
                name not in OS_PREFERENCE_LINKS or name in dirs | seen or name in references or
                not present["Library/Preferences"] or "Library/Preferences" not in dirs):
            fail("unapproved_os_preference_link")
        references[name] = link["target"]
    metadata = value.get("tree_metadata")
    expected_paths = dirs | seen | set(references)
    if (not isinstance(metadata, dict) or set(metadata) != expected_paths or
            any(not isinstance(item, dict) for item in metadata.values())):
        fail("invalid_tree_metadata")
    for name, row in metadata.items():
        kind = "S_IFDIR" if name in dirs else ("S_IFLNK" if name in references else "S_IFREG")
        if row.get("st_ifmt") != kind or "st_mtime" not in row:
            fail("invalid_tree_metadata")
        if ((name in references and row.get("LinkTarget") != references[name]) or
                (name not in references and "LinkTarget" in row)):
            fail("invalid_os_preference_link_metadata")
    # These two OS references remain manifest-only: never follow their targets
    # or create a host symlink. Every actual host symlink is still rejected.
    # Reject aliases before host filesystem case folding can merge two records.
    folded = [name.casefold() for name in expected_paths]
    if len(set(folded)) != len(folded):
        fail("case_colliding_snapshot_paths")
    return value, digest, data


def _walk(root):
    directories, files = set(), set()
    stack = [root]
    while stack:
        folder = stack.pop()
        with os.scandir(folder) as entries:
            for entry in entries:
                path = Path(entry.path)
                info = path.lstat()
                if _link(info):
                    fail("snapshot_symlink_or_reparse_point")
                name = path.relative_to(root).as_posix()
                if stat.S_ISDIR(info.st_mode):
                    directories.add(name)
                    stack.append(path)
                elif _regular(info):
                    files.add(name)
                else:
                    fail("nonregular_snapshot_entry")
    return directories, files


def _expected_directories(manifest):
    expected = set(manifest["directories"])
    for name in tuple(expected):
        for parent in PurePosixPath(name).parents:
            if parent.as_posix() != ".":
                expected.add(parent.as_posix())
    return expected


def _verify_with_manifest(root, manifest):
    directories, files = _walk(root)
    if directories != _expected_directories(manifest):
        fail("snapshot_directory_inventory_mismatch")
    expected = {item["path"] for item in manifest["files"]}
    if files != expected | {"manifest.json"}:
        fail("snapshot_file_inventory_mismatch")
    for record in manifest["files"]:
        size, sha256, sha1, _ = _hash_file(root / record["path"])
        if (size, sha256, sha1) != (record["size"], record["sha256"], record["remote_sha1"]):
            fail("snapshot_file_digest_mismatch")
    # A sidecar cannot quietly become absent or appear while the rest is read.
    if _walk(root) != (directories, files):
        fail("snapshot_inventory_changed")


def verify_snapshot(snapshot):
    """Read-only full manifest, directory and dual-digest verification.

    Returns (parsed_manifest, SHA256_of_exact_manifest_bytes). No SQLite or
    plist parsing takes place before every declared file has been verified.
    """
    root = _safe_host_path(snapshot)
    if not root.is_dir():
        fail("snapshot_not_directory")
    manifest, digest, _ = _manifest(root)
    _verify_with_manifest(root, manifest)
    _, final_digest, _, _ = _hash_file(root / "manifest.json", collect=True)
    if final_digest != digest:
        fail("snapshot_manifest_changed")
    return manifest, digest


def _copy_verified(source, target, record):
    before = source.lstat()
    if _link(before) or not _regular(before):
        fail("nonregular_copy_source")
    flags = os.O_RDONLY | getattr(os, "O_BINARY", 0) | getattr(os, "O_NOFOLLOW", 0)
    sha256, sha1, size = hashlib.sha256(), hashlib.sha1(), 0
    with os.fdopen(os.open(source, flags), "rb") as src, open(target, "xb") as dst:
        os.chmod(target, 0o600)
        if _state(os.fstat(src.fileno())) != _state(before):
            fail("copy_source_changed")
        while True:
            data = src.read(CHUNK)
            if not data:
                break
            dst.write(data)
            sha256.update(data)
            sha1.update(data)
            size += len(data)
        dst.flush()
        os.fsync(dst.fileno())
        if _state(os.fstat(src.fileno())) != _state(before):
            fail("copy_source_changed")
    if _state(source.lstat()) != _state(before):
        fail("copy_source_changed")
    if (size, sha256.hexdigest(), sha1.hexdigest()) != (record["size"], record["sha256"], record["remote_sha1"]):
        fail("copy_digest_mismatch")
    if os.path.samefile(source, target):
        fail("copy_is_not_independent")


def _write_private(path, data):
    with open(path, "xb") as stream:
        os.chmod(path, 0o600)
        stream.write(data)
        stream.flush()
        os.fsync(stream.fileno())


def _raw_copy(snapshot, output, manifest, manifest_bytes):
    output.mkdir(mode=0o700)
    for name in sorted(_expected_directories(manifest), key=lambda x: (x.count("/"), x)):
        (output / name).mkdir(mode=0o700)
    for record in manifest["files"]:
        _copy_verified(snapshot / record["path"], output / record["path"], record)
    _write_private(output / "manifest.json", manifest_bytes)
    _verify_with_manifest(output, manifest)


def _quote(name):
    return '"' + name.replace('"', '""') + '"'


def _typed_cell(kind, value):
    if kind == b"null" and value is None:
        return (b"null",)
    if kind == b"integer" and type(value) is int:
        return (b"integer", value)
    if kind == b"real" and type(value) is float:
        return (b"real", struct.pack(">d", value))
    if kind in (b"text", b"blob") and isinstance(value, bytes):
        return (kind, value)
    fail("unexpected_sqlite_storage_type")


def _snapshot_connection(db):
    db.text_factory = bytes
    db.execute("PRAGMA trusted_schema=OFF")
    db.execute("PRAGMA cell_size_check=ON")
    db.execute("BEGIN")
    try:
        if db.execute("PRAGMA integrity_check").fetchall() != [(b"ok",)]:
            fail("sqlite_integrity_failure")
        if db.execute("PRAGMA foreign_key_check").fetchone() is not None:
            fail("sqlite_foreign_key_failure")
        version = db.execute("PRAGMA user_version").fetchone()[0]
        application = db.execute("PRAGMA application_id").fetchone()[0]
        encoding = db.execute("PRAGMA encoding").fetchone()[0]
        schema = tuple(db.execute("SELECT type,name,tbl_name,rootpage,sql FROM sqlite_master ORDER BY type,name"))
        tables, rows, columns = [], {}, {}
        for kind, raw_name, _, _, _ in schema:
            if kind != b"table":
                continue
            name = raw_name.decode("utf-8")
            table = _quote(name)
            cursor = db.execute("SELECT * FROM " + table + " LIMIT 0")
            names = tuple(item[0] for item in cursor.description)
            expressions = [_quote(column) for column in names]
            # Preserve accessible implicit row IDs too; duplicate rows remain
            # distinct and Counter retains multiplicity even without a row ID.
            rowid = None
            for alias in ("rowid", "_rowid_", "oid"):
                if alias.casefold() in {column.casefold() for column in names}:
                    continue
                try:
                    db.execute("SELECT " + alias + " FROM " + table + " LIMIT 0")
                    rowid = alias
                    break
                except sqlite3.OperationalError:
                    pass
            if rowid:
                expressions.insert(0, rowid)
            select = ",".join("typeof(" + column + ")," + column for column in expressions)
            counts = Counter()
            for row in db.execute("SELECT " + select + " FROM " + table):
                counts[tuple(_typed_cell(row[i], row[i + 1]) for i in range(0, len(row), 2))] += 1
            tables.append(name)
            columns[name] = (names, rowid)
            rows[name] = counts
        return {"schema": schema, "columns": columns, "rows": rows,
                "user_version": version, "application_id": application,
                "encoding": encoding, "tables": tuple(tables)}
    finally:
        db.rollback()


def _open_database(path, *, immutable):
    suffix = "?mode=ro&immutable=1" if immutable else "?mode=rw"
    db = sqlite3.connect(path.resolve().as_uri() + suffix, uri=True, timeout=5)
    db.enable_load_extension(False)
    return db


def _assert_database_matches(expected, path, *, reopens=1):
    for _ in range(reopens):
        with closing(_open_database(path, immutable=True)) as db:
            if _snapshot_connection(db) != expected:
                fail("restored_sqlite_logical_mismatch")


def _consolidate(source, destination):
    with closing(_open_database(source, immutable=False)) as src:
        baseline = _snapshot_connection(src)
        with closing(sqlite3.connect(destination)) as dst:
            src.backup(dst)
            dst.execute("PRAGMA journal_mode=DELETE")
            dst.commit()
    if any(Path(str(destination) + suffix).exists() for suffix in SIDECARS):
        fail("consolidated_database_has_sidecars")
    _assert_database_matches(baseline, destination)
    return baseline


def _native_recovery(path, work):
    helper = Path(__file__).with_name("verify-store-recovery.py")
    spec = importlib.util.spec_from_file_location("minstrel_store_recovery", helper)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    with tempfile.TemporaryDirectory(prefix="native-reading-", dir=work) as temporary:
        os.chmod(temporary, 0o700)
        # Its public exercise() only copies the supplied standalone database.
        # Keep its aggregate stdout in memory; no contents enter our report.
        with redirect_stdout(io.StringIO()):
            module.exercise(Path(temporary), supplied=path)


def _plist_value(value):
    if value is None:
        return ("null",)
    if type(value) is bool:
        return ("bool", value)
    if type(value) is int:
        return ("integer", value)
    if type(value) is float:
        return ("real", struct.pack(">d", value))
    if isinstance(value, str):
        return ("string", value)
    if isinstance(value, bytes):
        return ("data", value)
    if isinstance(value, datetime.datetime):
        return ("date", value.isoformat())
    if isinstance(value, plistlib.UID):
        return ("uid", value.data)
    if isinstance(value, list):
        return ("array", tuple(_plist_value(item) for item in value))
    if isinstance(value, dict) and all(isinstance(key, str) for key in value):
        return ("dictionary", tuple(sorted((key, _plist_value(item)) for key, item in value.items())))
    fail("unsupported_preferences_value")


def _verify_preferences(source, restored):
    try:
        before = _plist_value(plistlib.loads(source.read_bytes()))
        after = _plist_value(plistlib.loads(restored.read_bytes()))
    except (plistlib.InvalidFileException, ValueError, OverflowError, TypeError):
        fail("invalid_preferences_plist")
    if before != after:
        fail("restored_preferences_mismatch")


def _database_paths(raw, manifest):
    found = set()
    for record in manifest["files"]:
        path = raw / record["path"]
        with open(path, "rb") as stream:
            header = stream.read(16)
        if header == SQLITE_HEADER:
            found.add(record["path"])
        elif PurePosixPath(record["path"]).suffix.lower() in SQLITE_SUFFIXES:
            # A damaged durable database must fail the logical gate, not be
            # silently reclassified as an ordinary byte-only file.
            fail("sqlite_header_invalid")
    for record in manifest["files"]:
        name = record["path"]
        for suffix in SIDECARS:
            if name.endswith(suffix) and name[:-len(suffix)] not in found:
                fail("orphan_sqlite_sidecar")
    return sorted(found)


def _rehearse_database(raw, work, name, records):
    work.mkdir(mode=0o700)
    incoming = work / "incoming"
    incoming.mkdir(mode=0o700)
    source = incoming / "source.sqlite"
    for suffix in ("", *SIDECARS):
        record = records.get(name + suffix)
        if record:
            _copy_verified(raw / record["path"], Path(str(source) + suffix), record)
    # Validate the bytes actually written, including every sidecar, before
    # SQLite can recover or alter the incoming copy and establish a baseline.
    for suffix in ("", *SIDECARS):
        record = records.get(name + suffix)
        if record:
            size, sha256, sha1, _ = _hash_file(Path(str(source) + suffix))
            if (size, sha256, sha1) != (record["size"], record["sha256"], record["remote_sha1"]):
                fail("incoming_sqlite_copy_digest_mismatch")
    standalone = work / "standalone.sqlite"
    baseline = _consolidate(source, standalone)
    restored = work / "restored.sqlite"
    with closing(_open_database(standalone, immutable=True)) as src, closing(sqlite3.connect(restored)) as dst:
        src.backup(dst)
        dst.execute("PRAGMA journal_mode=DELETE")
        dst.commit()
    if any(Path(str(restored) + suffix).exists() for suffix in SIDECARS):
        fail("restored_database_has_sidecars")
    _assert_database_matches(baseline, restored, reopens=2)
    native = name == NATIVE_READING_STORE
    native_checked = False
    if native and baseline["user_version"] == 5:
        _native_recovery(standalone, work)
        native_checked = True
    return {"path": name, "tables": len(baseline["tables"]),
            "rows": sum(sum(rows.values()) for rows in baseline["rows"].values()),
            "user_version": baseline["user_version"], "application_id": baseline["application_id"],
            "restored_reopens": 2, "native_store": native,
            "native_schema5_recovery": native_checked,
            "standalone_sha256": _hash_file(standalone)[1],
            "restored_sha256": _hash_file(restored)[1]}


def _publish_report(output, report):
    pending = output / ".report-pending.json"
    complete = output / "report.json"
    if complete.exists() or pending.exists():
        fail("report_already_exists")
    data = (json.dumps(report, sort_keys=True, indent=2) + "\n").encode()
    _write_private(pending, data)
    # The complete marker appears only after the entire JSON has been flushed
    # and fsynced successfully. Failure cleanup also handles an uncertain rename.
    pending.replace(complete)


def _discard_report(output):
    clean = True
    for name in ("report.json", ".report-pending.json"):
        try:
            (output / name).unlink()
        except FileNotFoundError:
            pass
        except OSError:
            clean = False
    return clean


def rehearse(snapshot, output, *, require_reading_store=False):
    """Create an independent host restore and return a content-free report.

    output must not exist and must be outside snapshot. Originals remain
    byte-for-byte unchanged. Failure leaves only the newly owned private
    output (if created) with a fixed-code failure.json, never a success report.
    """
    snapshot = _safe_host_path(snapshot)
    output = _safe_host_path(output, existing=False)
    if output.exists():
        fail("output_already_exists")
    if _inside(output, snapshot) or _inside(snapshot, output):
        fail("output_overlaps_snapshot")
    manifest, manifest_digest = verify_snapshot(snapshot)
    _, check_digest, manifest_bytes = _manifest(snapshot)
    if check_digest != manifest_digest:
        fail("snapshot_manifest_changed")
    output.mkdir(mode=0o700)
    try:
        raw = output / "raw"
        _raw_copy(snapshot, raw, manifest, manifest_bytes)
        preferences = 0
        for record in manifest["files"]:
            name = record["path"]
            if name.startswith("Library/Preferences/") and name.endswith(".plist"):
                _verify_preferences(snapshot / name, raw / name)
                preferences += 1
        names = _database_paths(raw, manifest)
        database_root = output / "sqlite"
        database_root.mkdir(mode=0o700)
        records = {record["path"]: record for record in manifest["files"]}
        databases = [_rehearse_database(raw, database_root / ("%04d" % index), name, records)
                     for index, name in enumerate(names, 1)]
        native = [item for item in databases if item["native_store"]]
        if require_reading_store and (len(native) != 1 or not native[0]["native_schema5_recovery"]):
            fail("required_schema5_reading_store_missing")
        # No process may quietly change a backup, sidecar or restored raw file
        # while another database is being rehearsed.
        _, final_digest = verify_snapshot(snapshot)
        _, raw_digest = verify_snapshot(raw)
        if final_digest != manifest_digest or raw_digest != manifest_digest:
            fail("snapshot_manifest_changed")
        report = {"schema": 1, "status": "complete", "scope": "host-only",
                  "snapshot_manifest_sha256": manifest_digest,
                  "snapshot_bundle": manifest["bundle"],
                  "device_udid_sha256": manifest["device_udid_sha256"],
                  "complete_file_verification": True,
                  "files_verified": len(manifest["files"]),
                  "bytes_verified": sum(item["size"] for item in manifest["files"]),
                  "directories_verified": len(manifest["directories"]),
                  "preferences_verified": preferences,
                  "os_preference_links_recorded": len(manifest.get("links", [])),
                  "sqlite_databases_verified": len(databases),
                  "sqlite_rows_verified": sum(item["rows"] for item in databases),
                  "native_reading_stores_verified": sum(item["native_schema5_recovery"] for item in native),
                  "restored_reopens": 2 if databases else 0, "source_atomic": manifest["consistency"]["atomic"],
                  "restored_to_device": False, "databases": databases,
                  "transfer_files_verified": sum(item["path"].startswith("Library/MinstrelTransfers/") for item in manifest["files"]),
                  "publication_files_verified": sum(PurePosixPath(item["path"]).suffix.lower() in (".epub", ".cbz", ".abz") for item in manifest["files"])}
        _publish_report(output, report)
        return report
    except Exception as error:
        code = str(error) if isinstance(error, RestoreError) else (
            "sqlite_rehearsal_failure" if isinstance(error, sqlite3.Error) else "host_rehearsal_failure")
        if not _discard_report(output):
            code = "report_cleanup_failure"
        _write_private(output / "failure.json",
                       (json.dumps({"schema": 1, "status": "failed", "error": code}) + "\n").encode())
        if isinstance(error, RestoreError):
            raise
        raise RestoreError(code) from None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("snapshot", type=Path)
    parser.add_argument("output", type=Path, help="New independent private restore directory")
    parser.add_argument("--require-reading-store", action="store_true",
                        help="Require one native schema-5 reading store and its existing recovery check")
    args = parser.parse_args()
    try:
        report = rehearse(args.snapshot, args.output, require_reading_store=args.require_reading_store)
    except (RestoreError, OSError):
        print("Host restore rehearsal failed; no device operation occurred.", file=sys.stderr)
        return 1
    reopens = "two restored reopens" if report["restored_reopens"] else "no SQLite database to reopen"
    print("Host restore rehearsal passed: %d files, %d bytes, %d preferences, %d OS preference links recorded, %d SQLite databases, %d rows, %s. Device restores: 0."
          % (report["files_verified"], report["bytes_verified"], report["preferences_verified"],
             report["os_preference_links_recorded"], report["sqlite_databases_verified"],
             report["sqlite_rows_verified"], reopens))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
