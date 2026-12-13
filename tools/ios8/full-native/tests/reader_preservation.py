#!/usr/bin/env python3
"""Host-only, fail-closed comparison of verified ordinary app snapshots.

Source-bound exceptions:
* main.m writes Documents/native-startup.plist after normal reader readiness.
* RBReadingStore.m savePosition replaces the reopened reading_position row,
  updating its timestamp and potentially its implicit rowid. Changed timestamps
  must fall between fresh startup and verified native DB/WAL modification times,
  allowing only recorded precision (at most one second for classic AFC times).
* RBLibraryCatalog.m declares four derived tables; reading_intent is durable.
  Its plist is compared with all keys and value types, not raw serialization.

No database in either supplied snapshot is SQLite-opened. Independently copied
main/sidecar sets are recovered and checked through reader_restore. Unknown
files, directories, databases and all other durable rows have no exemption.
Portable restore-journal recovery, offset rounding, anchor clamping and
preference migrations intentionally remain differences requiring review.
"""
import argparse
import datetime
import hashlib
import json
import math
import os
from pathlib import Path
import plistlib
import re
import sqlite3
import struct
import sys
import tempfile
import uuid

import reader_restore as restore

NATIVE = restore.NATIVE_READING_STORE
CATALOG = "Library/Application Support/Minstrel/library-v1.sqlite"
PORTABLE = "Library/Application Support/PortableLocations-v1.sqlite"
STARTUP = "Documents/native-startup.plist"
APPROVED_DATABASES = frozenset((NATIVE, CATALOG, PORTABLE))
POSITION_COLUMNS = ("book", "chapter", "fragment", "resource", "cue", "offset",
                    "text_anchor", "updated", "listening_chapter",
                    "listening_text_anchor", "follow_playback", "resume_mode")
DERIVED_COLUMNS = {
    "reading_profile": ("id", "path", "identity", "profile"),
    "reading_length": ("profile_id", "chapter", "units"),
    "metadata": ("path", "identity", "data"),
    "listening_summary": ("path", "identity", "data"),
}
MAX_PLIST = 16 * 1024 * 1024
PreservationError = restore.RestoreError


def _issue(report, code, **details):
    report["differences"].append({"code": code, **details})


def _allowed(report, code, **details):
    report["allowed_changes"].append({"code": code, **details})


def _plist_bytes(data, code):
    try:
        value = plistlib.loads(data)
        if not isinstance(value, dict):
            restore.fail(code)
        # Type-sensitive and recursively complete; dictionary order is ignored.
        return value, restore._plist_value(value)
    except PreservationError:
        raise
    except (ValueError, TypeError, OverflowError, plistlib.InvalidFileException):
        restore.fail(code)


def _copy_checked(source, target, record):
    restore._copy_verified(source, target, record)
    size, sha256, sha1, _ = restore._hash_file(target)
    if (size, sha256, sha1) != (record["size"], record["sha256"], record["remote_sha1"]):
        restore.fail("comparison_copy_readback_mismatch")


def _load(snapshot, work, verification):
    manifest, digest = verification
    records = {record["path"]: record for record in manifest["files"]}
    databases, plists = {}, {}
    names = restore._database_paths(snapshot, manifest)
    for index, name in enumerate(names):
        directory = work / ("db-%04d" % index)
        directory.mkdir(mode=0o700)
        source = directory / "source.sqlite"
        for suffix in ("", *restore.SIDECARS):
            record = records.get(name + suffix)
            if record:
                _copy_checked(snapshot / record["path"],
                              Path(str(source) + suffix), record)
        # Recovery/checkpointing can mutate only these independent copies.
        databases[name] = restore._consolidate(source, directory / "standalone.sqlite")
    for index, record in enumerate(manifest["files"]):
        name = record["path"]
        if name != STARTUP and not (
                name.startswith("Library/Preferences/") and name.endswith(".plist")):
            continue
        if record["size"] > MAX_PLIST:
            restore.fail("comparison_plist_too_large")
        copied = work / ("plist-%04d" % index)
        _copy_checked(snapshot / name, copied, record)
        plists[name] = _plist_bytes(copied.read_bytes(), "invalid_comparison_plist")
    return {"manifest": manifest, "digest": digest, "records": records,
            "databases": databases, "plists": plists}


def _schema(db):
    # rootpage is physical allocation, not schema. Every SQL object, declared
    # column, implicit-rowid availability and database identifier stays exact.
    return (tuple(row[:3] + row[4:] for row in db["schema"]),
            db["columns"], db["user_version"], db["application_id"],
            db["encoding"], db["tables"])


def _keyed(db, table, column):
    names, rowid = db["columns"][table]
    offset = int(rowid is not None)
    column_index = names.index(column) + offset
    result = {}
    for row, count in db["rows"][table].items():
        key = row[column_index]
        if count != 1 or key in result:
            restore.fail("duplicate_semantic_database_key")
        result[key] = (row[0] if rowid else None,
                       dict(zip(names, row[offset:])))
    return result


def _text(cell):
    if len(cell) != 2 or cell[0] != b"text":
        restore.fail("unexpected_position_text_type")
    try:
        return cell[1].decode("utf-8")
    except UnicodeError:
        restore.fail("invalid_position_text")


def _number(cell):
    if cell[0] == b"real":
        return struct.unpack(">d", cell[1])[0]
    if cell[0] == b"integer":
        return cell[1]
    restore.fail("unexpected_position_number_type")


def _display_chapter(row):
    chapter = _text(row["chapter"])
    mode = _text(row["resume_mode"])
    resource = _text(row["resource"])
    listening = _text(row["listening_chapter"])
    if mode not in ("reading", "listening"):
        restore.fail("invalid_position_resume_mode")
    return listening if mode == "listening" and resource and listening else chapter


def _native_rows(state):
    db = state["databases"].get(NATIVE)
    required = {"reading_position", "bookmark", "annotation", "sqlite_sequence"}
    if (db is None or db["user_version"] != 5 or
            not required.issubset(db["tables"]) or
            db["columns"].get("reading_position", (None,))[0] != POSITION_COLUMNS):
        restore.fail("required_schema5_reading_store_missing")
    rows = _keyed(db, "reading_position", "book")
    for key in rows:
        if key[0] != b"text" or not _text(key):
            restore.fail("invalid_reading_book_key")
    return rows


def _startup(before, after, before_rows, after_rows, explicit, report):
    evidence = {"fresh_report": False, "selection": None,
                "saved_display_chapter_matches": False,
                "zero_audio_activations_at_report": False,
                "captions_runtime_proven": False,
                "restored_anchor_in_report": False}
    report["startup_evidence"] = evidence
    value = after["plists"].get(STARTUP)
    if value is None:
        _issue(report, "startup_report_missing", path=STARTUP)
        return None
    startup = value[0]
    try:
        run_id = startup["runID"]
        if not isinstance(run_id, str):
            raise ValueError()
        uuid.UUID(run_id)
        started = startup["startedAt"]
        chapter = startup["chapter"]
        if not isinstance(started, datetime.datetime) or not isinstance(chapter, str) or not chapter:
            raise ValueError()
        for key in ("layoutLines", "renderedCharacters", "pageCount"):
            if type(startup.get(key)) is not int or startup[key] <= 0:
                raise ValueError()
        ready = startup.get("readySeconds")
        if type(ready) not in (int, float) or not math.isfinite(ready) or ready < 0:
            raise ValueError()
    except (KeyError, ValueError, TypeError, AttributeError):
        _issue(report, "startup_report_invalid", path=STARTUP)
        return None
    prior = before["plists"].get(STARTUP)
    if prior:
        old = prior[0]
        if old.get("runID") == run_id:
            _issue(report, "startup_report_not_fresh", path=STARTUP)
            return None
        old_started = old.get("startedAt")
        if isinstance(old_started, datetime.datetime):
            try:
                if started < old_started:
                    _issue(report, "startup_report_time_reversed", path=STARTUP)
                    return None
            except TypeError:
                _issue(report, "startup_report_time_incompatible", path=STARTUP)
                return None
    evidence["fresh_report"] = True
    evidence["run_id_sha256"] = hashlib.sha256(run_id.encode()).hexdigest()
    if startup.get("textOnly") is True:
        evidence["audio_evidence"] = "text_only_readiness"
    else:
        session = startup.get("diagnostics", {}).get("audioSession", {}) \
            if isinstance(startup.get("diagnostics"), dict) else {}
        if (startup.get("backend") == "AVAudioPlayer" and isinstance(session, dict) and
                type(session.get("activationAttempts")) is int and session["activationAttempts"] == 0 and
                type(session.get("activationSuccesses")) is int and session["activationSuccesses"] == 0 and
                session.get("ownsActivation") is False):
            evidence["zero_audio_activations_at_report"] = True
            evidence["audio_evidence"] = "unactivated_at_report_capture_only"
        else:
            _issue(report, "startup_paused_audio_evidence_missing", path=STARTUP)
            return None
    candidates = [key for key, (_, row) in before_rows.items()
                  if _display_chapter(row) == chapter]
    if explicit is not None:
        if not isinstance(explicit, str) or not explicit:
            restore.fail("invalid_private_reopened_book")
        chosen = (b"text", explicit.encode("utf-8"))
        if chosen not in candidates:
            _issue(report, "explicit_reopened_book_not_confirmed", path=NATIVE)
            return None
        evidence["selection"] = "explicit_private_key"
    elif len(candidates) == 1:
        chosen = candidates[0]
        evidence["selection"] = "unambiguous_saved_display_chapter"
    else:
        _issue(report, "reopened_book_ambiguous" if candidates else "reopened_book_not_found",
               path=NATIVE, matching_rows=len(candidates))
        return None
    if chosen not in after_rows or _display_chapter(after_rows[chosen][1]) != chapter:
        _issue(report, "reopened_book_after_chapter_mismatch", path=NATIVE)
        return None
    evidence["saved_display_chapter_matches"] = True
    return chosen


def _timestamp_window(after):
    started = after["plists"][STARTUP][0]["startedAt"]
    # plist dates represent UTC even when plistlib returns a naive datetime.
    if started.tzinfo is None:
        started = started.replace(tzinfo=datetime.timezone.utc)
    lower = started.timestamp()
    entries = []
    for name in (NATIVE, NATIVE + "-wal"):
        if name not in after["records"]:
            continue
        value = after["manifest"]["tree_metadata"].get(name, {}).get("st_mtime")
        if not isinstance(value, str):
            return None
        match = re.fullmatch(
            r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.(\d{1,6}))?(?:Z|[+-]\d{2}:\d{2})",
            value)
        if not match:
            return None
        try:
            modified = datetime.datetime.fromisoformat(value.replace("Z", "+00:00"))
            seconds = modified.timestamp()
        except (ValueError, OverflowError, OSError):
            return None
        fraction = match.group(1)
        precision = 10.0 ** -len(fraction) if fraction else 1.0
        # reader_backup serializes datetime with six fractional digits. On the
        # classic iOS 6 filesystem the observed AFC times can still be whole
        # seconds, so all-zero fractions permit at most that one-second quantum.
        if after["manifest"]["os"].startswith("6.") and modified.microsecond == 0:
            precision = 1.0
        entries.append((seconds + precision, precision, name))
    if not entries:
        return None
    upper, precision, _ = max(entries)
    if not math.isfinite(lower) or not math.isfinite(upper) or upper < lower:
        return None
    return lower, upper, precision, [entry[2] for entry in entries]


def _positions(before_rows, after_rows, chosen, after, report):
    if before_rows.keys() != after_rows.keys():
        _issue(report, "reading_position_keys_changed", path=NATIVE,
               removed=len(before_rows.keys() - after_rows.keys()),
               added=len(after_rows.keys() - before_rows.keys()))
    changed_rows, columns = 0, set()
    for key in before_rows.keys() & after_rows.keys():
        old_id, old = before_rows[key]
        new_id, new = after_rows[key]
        changed = {column for column in POSITION_COLUMNS if old[column] != new[column]}
        identity_changed = old_id != new_id
        if key == chosen:
            if "updated" in changed:
                old_time, new_time = _number(old["updated"]), _number(new["updated"])
                window = _timestamp_window(after)
                if window is None:
                    _issue(report, "reopened_timestamp_window_unavailable", path=NATIVE,
                           reason="missing_or_ambiguous_device_mtime")
                elif (old["updated"][0] == new["updated"][0] and
                      math.isfinite(old_time) and math.isfinite(new_time) and
                      new_time >= old_time and window[0] <= new_time <= window[1]):
                    changed.remove("updated")
                    _allowed(report, "reopened_position_timestamp", path=NATIVE,
                             table="reading_position",
                             bounds="fresh_startup_to_post_snapshot_native_mtime",
                             upper_precision_seconds=window[2], metadata_files=window[3])
                else:
                    _issue(report, "reopened_timestamp_outside_startup_window", path=NATIVE)
            if identity_changed:
                identity_changed = False
                _allowed(report, "reopened_position_implicit_rowid", path=NATIVE, table="reading_position")
        if identity_changed:
            changed.add("<implicit-rowid>")
        if changed:
            changed_rows += 1
            columns.update(changed)
    if changed_rows:
        _issue(report, "reading_positions_changed", path=NATIVE, table="reading_position",
               changed_rows=changed_rows, changed_columns=sorted(columns))


def _intent(db):
    if db["columns"].get("reading_intent", (None,))[0] != ("book", "format", "data"):
        restore.fail("unexpected_catalog_intent_columns")
    result = {}
    for key, (_, row) in _keyed(db, "reading_intent", "book").items():
        if key[0] != b"text" or row["format"] != (b"text", b"v1") or row["data"][0] != b"blob":
            restore.fail("unexpected_catalog_intent_type")
        _, semantic = _plist_bytes(row["data"][1], "invalid_catalog_intent_plist")
        result[key] = (row["book"], row["format"], b"blob", semantic)
    return result


def _databases(before, after, before_rows, after_rows, chosen, report):
    old, new = before["databases"], after["databases"]
    if old.keys() != new.keys():
        _issue(report, "database_inventory_changed",
               removed=sorted(old.keys() - new.keys()), added=sorted(new.keys() - old.keys()))
    passed = set()
    for name in sorted(old.keys() & new.keys()):
        previous_issues = len(report["differences"])
        a, b = old[name], new[name]
        if _schema(a) != _schema(b):
            _issue(report, "database_schema_changed", path=name)
            continue
        if name == NATIVE:
            _positions(before_rows, after_rows, chosen, after, report)
        if name == CATALOG:
            if "reading_intent" not in a["tables"]:
                _issue(report, "catalog_intent_table_missing", path=name)
            else:
                if _intent(a) != _intent(b):
                    _issue(report, "catalog_reading_intent_changed", path=name, table="reading_intent")
                elif a["rows"]["reading_intent"] != b["rows"]["reading_intent"]:
                    _allowed(report, "catalog_intent_serialization_or_rowid", path=name, table="reading_intent")
        for table in a["tables"]:
            if (name == NATIVE and table == "reading_position") or (name == CATALOG and table == "reading_intent"):
                continue
            if a["rows"][table] == b["rows"][table]:
                continue
            if name == CATALOG and table in DERIVED_COLUMNS and a["columns"][table][0] == DERIVED_COLUMNS[table]:
                _allowed(report, "catalog_derived_table_rows", path=name, table=table,
                         before_rows=sum(a["rows"][table].values()),
                         after_rows=sum(b["rows"][table].values()))
            else:
                _issue(report, "database_rows_changed", path=name, table=table,
                       removed_rows=sum((a["rows"][table] - b["rows"][table]).values()),
                       added_rows=sum((b["rows"][table] - a["rows"][table]).values()))
        if len(report["differences"]) == previous_issues:
            passed.add(name)
    return passed


def _database_owner(name, databases):
    if name in databases:
        return name
    for suffix in restore.SIDECARS:
        if name.endswith(suffix) and name[:-len(suffix)] in databases:
            return name[:-len(suffix)]
    return None


def _files(before, after, passed_databases, report):
    old, new = before["records"], after["records"]
    databases = before["databases"].keys() | after["databases"].keys()
    for name in sorted(old.keys() | new.keys()):
        a, b = old.get(name), new.get(name)
        if a and b and (a["size"], a["sha256"]) == (b["size"], b["sha256"]):
            continue
        reason = "unapproved_file_change"
        owner = _database_owner(name, databases)
        if owner in APPROVED_DATABASES and owner in passed_databases:
            reason = "verified_sqlite_semantics"
        elif name == STARTUP and b and report["startup_evidence"]["saved_display_chapter_matches"]:
            reason = "generated_normal_startup_report"
        elif a and b and name in before["plists"] and name in after["plists"] and name != STARTUP:
            if before["plists"][name][1] == after["plists"][name][1]:
                reason = "typed_preferences_semantics"
                _allowed(report, "preferences_serialization_only", path=name)
            else:
                reason = "preferences_values_changed"
        accepted = reason in ("verified_sqlite_semantics", "generated_normal_startup_report",
                              "typed_preferences_semantics")
        report["changed_files"].append({
            "path": name,
            "before": {key: a[key] for key in ("size", "sha256")} if a else None,
            "after": {key: b[key] for key in ("size", "sha256")} if b else None,
            "accepted": accepted, "reason": reason})
        if not accepted:
            _issue(report, reason, path=name)


def compare(before_snapshot, after_snapshot, *, reopened_book=None):
    """Return a private report; only status='complete' and preserved=True pass.

    reopened_book is an optional private exact book key, never placed in the
    report. It must still match a fresh startup chapter and both saved rows.
    'complete' verifies preservation under the listed narrow exceptions; the
    ordinary startup report cannot prove displayed anchors/captions or continued
    paused playback after capture, and this function makes no such claim.
    """
    before_path = restore._safe_host_path(before_snapshot)
    after_path = restore._safe_host_path(after_snapshot)
    if before_path == after_path or restore._inside(before_path, after_path) or restore._inside(after_path, before_path):
        restore.fail("comparison_snapshots_overlap")
    report = {"schema": 1, "scope": "host-only-postlaunch-comparison",
              "status": "different", "preserved": False,
              "differences": [], "allowed_changes": [], "changed_files": [],
              "device_operations": 0}
    try:
        with tempfile.TemporaryDirectory(prefix="minstrel-preservation-") as directory:
            work = Path(directory)
            os.chmod(work, 0o700)
            first, second = work / "before", work / "after"
            first.mkdir(mode=0o700)
            second.mkdir(mode=0o700)
            verified_before = restore.verify_snapshot(before_path)
            verified_after = restore.verify_snapshot(after_path)
            before = _load(before_path, first, verified_before)
            after = _load(after_path, second, verified_after)
            report["before_manifest_sha256"] = before["digest"]
            report["after_manifest_sha256"] = after["digest"]
            for key in ("bundle", "model", "os", "device_udid_sha256"):
                if before["manifest"][key] != after["manifest"][key]:
                    _issue(report, "snapshot_identity_changed", field=key)
            old_roots = {item["path"]: item["present"] for item in before["manifest"]["roots"]}
            new_roots = {item["path"]: item["present"] for item in after["manifest"]["roots"]}
            if old_roots != new_roots:
                _issue(report, "snapshot_roots_changed")
            old_links = {item["path"]: item["target"] for item in before["manifest"].get("links", [])}
            new_links = {item["path"]: item["target"] for item in after["manifest"].get("links", [])}
            if old_links != new_links:
                _issue(report, "system_preference_link_references_changed")
            old_dirs, new_dirs = set(before["manifest"]["directories"]), set(after["manifest"]["directories"])
            if old_dirs != new_dirs:
                _issue(report, "directory_inventory_changed",
                       removed=sorted(old_dirs - new_dirs), added=sorted(new_dirs - old_dirs))
            before_rows, after_rows = _native_rows(before), _native_rows(after)
            chosen = _startup(before, after, before_rows, after_rows, reopened_book, report)
            passed = _databases(before, after, before_rows, after_rows, chosen, report)
            _files(before, after, passed, report)
            # Detect any concurrent or accidental change of originals, including
            # manifests and sidecars, before publishing any successful result.
            for path, state in ((before_path, before), (after_path, after)):
                if restore.verify_snapshot(path)[1] != state["digest"]:
                    restore.fail("comparison_snapshot_changed")
            report["complete_file_verification"] = True
            report["sqlite_databases_compared"] = len(before["databases"].keys() & after["databases"].keys())
            report["preferences_compared"] = len((before["plists"].keys() & after["plists"].keys()) - {STARTUP})
            report["preserved"] = not report["differences"]
            if report["preserved"]:
                report["status"] = "complete"
            return report
    except PreservationError:
        raise
    except (sqlite3.Error, OSError, ValueError, TypeError, KeyError, UnicodeError):
        raise PreservationError("host_preservation_comparison_failure") from None


def _publish_report(output, report):
    output = restore._safe_host_path(output, existing=False)
    pending = restore._safe_host_path(
        output.with_name("." + output.name + ".pending"), existing=False)
    if output.exists() or pending.exists():
        restore.fail("comparison_report_already_exists")
    data = (json.dumps(report, sort_keys=True, indent=2) + "\n").encode()
    owns_pending = False
    publication_attempted = False
    try:
        # Exclusive creation establishes ownership before cleanup is permitted.
        flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_BINARY", 0)
        descriptor = os.open(pending, flags, 0o600)
        owns_pending = True
        with os.fdopen(descriptor, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        if output.exists():
            restore.fail("comparison_report_already_exists")
        # A complete marker appears only after every byte has been flushed and
        # fsynced. An uncertain rename must remove the newly published file too.
        publication_attempted = True
        pending.replace(output)
    except Exception:
        clean = True
        for path, owned in ((pending, owns_pending), (output, publication_attempted)):
            if not owned:
                continue
            try:
                path.unlink()
            except FileNotFoundError:
                pass
            except OSError:
                clean = False
        if not clean:
            raise PreservationError("comparison_report_cleanup_failure") from None
        raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("--report", type=Path, required=True, help="New private JSON report file")
    parser.add_argument("--reopened-book-file", type=Path,
                        help="Private JSON string containing exact book key; never put the key on a command line")
    args = parser.parse_args()
    try:
        output = restore._safe_host_path(args.report, existing=False)
        if output.exists() or any(restore._inside(output, restore._safe_host_path(p)) for p in (args.before, args.after)):
            restore.fail("invalid_comparison_report_path")
        key = None
        if args.reopened_book_file:
            private = restore._safe_host_path(args.reopened_book_file)
            size, _, _, data = restore._hash_file(private, collect=True)
            if size > 4096:
                restore.fail("private_book_key_file_too_large")
            key = restore._json_bytes(data)
            if not isinstance(key, str) or not key:
                restore.fail("invalid_private_reopened_book")
        report = compare(args.before, args.after, reopened_book=key)
        _publish_report(output, report)
    except (PreservationError, OSError):
        print("Host preservation comparison could not complete; no device operation occurred.", file=sys.stderr)
        return 2
    print("Host preservation comparison %s: %d differences, %d changed files, %d SQLite databases. Device operations: 0."
          % ("passed" if report["preserved"] else "requires review", len(report["differences"]),
             len(report["changed_files"]), report["sqlite_databases_compared"]))
    return 0 if report["preserved"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
