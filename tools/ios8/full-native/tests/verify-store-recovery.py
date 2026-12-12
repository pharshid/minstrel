#!/usr/bin/env python3
"""Exercise SQLite restore in temporary storage, never in the app's directory.

Run without arguments for synthetic coverage. --backup adds a closed, standalone
schema-5 backup. Only aggregate counts are reported. This host test does not
exercise UIKit launch, playback, preferences or the user's publication files.
"""
import argparse
from contextlib import closing
import hashlib
from pathlib import Path
import shutil
import sqlite3
import tempfile


# Frozen schema-5 fixture from RBReadingStore.m, RBBookmarkSQL.h and RBAnnotationSQL.h.
SCHEMA = """
CREATE TABLE reading_position (
    book TEXT PRIMARY KEY NOT NULL, chapter TEXT NOT NULL, fragment TEXT NOT NULL,
    resource TEXT NOT NULL, cue INTEGER NOT NULL, offset REAL NOT NULL,
    text_anchor INTEGER NOT NULL, updated REAL NOT NULL,
    listening_chapter TEXT NOT NULL DEFAULT '', listening_text_anchor INTEGER NOT NULL DEFAULT 0,
    follow_playback INTEGER NOT NULL DEFAULT 1, resume_mode TEXT NOT NULL DEFAULT 'reading');
CREATE TABLE bookmark (
    id INTEGER PRIMARY KEY, book TEXT NOT NULL, chapter TEXT NOT NULL,
    text_anchor INTEGER NOT NULL CHECK(text_anchor>=0), excerpt TEXT NOT NULL,
    created REAL NOT NULL, UNIQUE(book,chapter,text_anchor));
CREATE INDEX bookmark_list ON bookmark(book,created DESC,id DESC);
CREATE TABLE annotation (
    id INTEGER PRIMARY KEY AUTOINCREMENT, book TEXT NOT NULL, chapter TEXT NOT NULL,
    start INTEGER NOT NULL CHECK(start>=0), span INTEGER NOT NULL CHECK(span>0),
    quote TEXT NOT NULL CHECK(length(quote)>0), note TEXT NOT NULL,
    fingerprint TEXT NOT NULL CHECK(length(fingerprint)=64),
    UNIQUE(book,chapter,start,span,quote,fingerprint));
CREATE INDEX annotation_list ON annotation(book,id DESC);
PRAGMA user_version=5;
"""
TABLES = ("reading_position", "bookmark", "annotation", "sqlite_sequence")


def seed(path):
    with closing(sqlite3.connect(path)) as db:
        db.executescript(SCHEMA)
        db.executemany("INSERT INTO reading_position VALUES (?,?,?,?,?,?,?,?,?,?,?,?)", [
            ("A", "one", "cue-3", "a.mp3", 3, 1.25, 4, 101, "two", 17, 0, "reading"),
            ("B", "two", "cue-5", "b.mp3", 5, 0.75, 0, 102, "one", 9, 1, "listening"),
            ("C", "one", "", "", 0, 0, 12, 103, "", 0, 0, "reading"),
        ])
        db.execute("INSERT INTO bookmark VALUES (7,'A','one',4,'Café 📚',104)")
        fingerprint = hashlib.sha256("abc 📚 café".encode("utf-16le")).hexdigest()
        db.executemany("INSERT INTO annotation VALUES (?,?,?,?,?,?,?,?)", [
            (8, "A", "one", 4, 2, "📚", "یادداشت\nCafé", fingerprint),
            (9, "A", "one", 7, 4, "café", "", fingerprint),
        ])
        db.commit()


def copy_closed_backup(source, destination):
    # Never open the supplied path with SQLite, even for read-only inspection.
    source = source.resolve(strict=True)
    if not source.is_file():
        raise ValueError("Expected a regular SQLite backup file.")

    def check_standalone():
        if any(Path(str(source) + suffix).exists() for suffix in ("-wal", "-shm", "-journal")):
            raise ValueError("Supply a closed backup without SQLite sidecars.")
        info = source.stat()
        return info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns

    before = check_standalone()
    shutil.copyfile(source, destination)
    if check_standalone() != before:
        raise ValueError("Backup changed during copy.")


def open_copy(path):
    return sqlite3.connect(path.resolve().as_uri() + "?mode=ro&immutable=1", uri=True)


def snapshot(path, expected_columns):
    with closing(open_copy(path)) as db:
        db.execute("PRAGMA trusted_schema=OFF")
        if db.execute("PRAGMA user_version").fetchone() != (5,):
            raise ValueError("Expected a schema-5 reading store.")
        if db.execute("PRAGMA integrity_check").fetchall() != [("ok",)] or \
                db.execute("PRAGMA foreign_key_check").fetchone():
            raise ValueError("SQLite integrity check failed.")
        schema = db.execute("SELECT type,name,tbl_name,sql FROM sqlite_master ORDER BY type,name").fetchall()
        tables = {name for kind, name, _, _ in schema if kind == "table"}
        if tables != set(TABLES):
            raise ValueError("Unexpected schema-5 tables.")
        rows = {}
        for table in TABLES:
            result = db.execute("SELECT * FROM " + table + " ORDER BY 1")
            if {column[0] for column in result.description} != expected_columns[table]:
                raise ValueError("Unexpected reading store columns.")
            rows[table] = result.fetchall()
        audio = db.execute("SELECT count(*) FROM reading_position "
                           "WHERE resource<>'' AND listening_chapter<>''").fetchone()[0]
        notes = db.execute("SELECT count(*) FROM annotation WHERE note<>''").fetchone()[0]
        return schema, rows, audio, notes


def backup(source, destination):
    with closing(open_copy(source)) as src, closing(sqlite3.connect(destination)) as dst:
        src.backup(dst)


def exercise(directory, supplied=None):
    with closing(sqlite3.connect(":memory:")) as model:
        model.executescript(SCHEMA)
        columns = {t: {r[1] for r in model.execute("PRAGMA table_info(" + t + ")")} for t in TABLES}

    original = directory / "original.sqlite"
    saved = directory / "backup.sqlite"
    target = directory / "restored.sqlite"
    if supplied is None:
        seed(original)
    else:
        copy_closed_backup(supplied, original)
    baseline = snapshot(original, columns)
    backup(original, saved)
    if snapshot(saved, columns) != baseline:
        raise ValueError("Backup differed from input.")

    # Simulate an unusable upgraded store. Never mutate the supplied schema.
    seed(target)
    with closing(sqlite3.connect(target)) as db:
        db.executescript("BEGIN; DELETE FROM reading_position; DELETE FROM bookmark;"
                         "DELETE FROM annotation; PRAGMA user_version=6; COMMIT;")
    backup(saved, target)
    for _ in range(2):
        if snapshot(target, columns) != baseline:
            raise ValueError("Restored schema or rows differed after reopen.")

    _, rows, audio, notes = baseline
    counts = len(rows["reading_position"]), audio, len(rows["bookmark"]), len(rows["annotation"]), notes
    if supplied is None and counts != (3, 2, 1, 2, 1):
        raise ValueError("Synthetic recovery fixture is incomplete.")
    label = "Synthetic" if supplied is None else "Supplied"
    print(f"{label} SQLite restore passed (schema 5, integrity, exact rows, two reopens). "
          "Positions %d, listening %d, bookmarks %d, highlights %d, with notes %d." % counts)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--backup", type=Path, help="Closed standalone schema-5 backup to copy and verify")
    args = parser.parse_args()
    for source in [None] + ([args.backup] if args.backup else []):
        try:
            with tempfile.TemporaryDirectory(prefix="minstrel-restore-") as directory:
                exercise(Path(directory), source)
        except (OSError, sqlite3.Error, UnicodeError) as error:
            # sqlite3 can include fragments of stored text in diagnostics.
            raise SystemExit("Recovery failed during file or SQLite operation (" +
                             type(error).__name__ + ").") from None
        except ValueError as error:
            raise SystemExit(str(error)) from None


if __name__ == "__main__":
    main()
