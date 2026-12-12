#pragma once
// Companion study schema and statements shared with the host SQLite checks.
#define RB_STUDY_CREATE "BEGIN IMMEDIATE;CREATE TABLE study(book TEXT NOT NULL,identifier TEXT NOT NULL,kind TEXT NOT NULL," \
    "payload BLOB NOT NULL,PRIMARY KEY(book,identifier));PRAGMA user_version=1;COMMIT;"
#define RB_STUDY_NEW_WORD "INSERT OR REPLACE INTO study(book,identifier,kind,payload) SELECT ?1,?2,?3,?4 WHERE " \
    "(SELECT count(*) FROM study WHERE book=?1 AND kind='word')<1000 " \
    "AND NOT EXISTS(SELECT 1 FROM study WHERE book=?1 AND identifier=?2 AND kind!='deleted')"
#define RB_STUDY_PUT "INSERT OR REPLACE INTO study(book,identifier,kind,payload) VALUES(?,?,?,?)"
#define RB_STUDY_REMOVE "DELETE FROM study WHERE book=? AND identifier=?"
#define RB_STUDY_LIST "SELECT identifier,kind,payload FROM study WHERE book=? ORDER BY rowid DESC"
#define RB_STUDY_DELETE_WORD "UPDATE study SET kind='deleted',payload=? WHERE book=? AND identifier=? AND kind='word'"
#define RB_STUDY_DELETED "SELECT identifier FROM study WHERE book=? AND kind IN ('deleted','deleting') ORDER BY identifier"
