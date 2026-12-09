#ifndef RB_ANNOTATION_SQL_H
#define RB_ANNOTATION_SQL_H

// Locations refer to exact selectable UTF-16 text, fingerprinted before reopening.
#define RB_ANNOTATION_MIGRATION "BEGIN IMMEDIATE;" \
    "CREATE TABLE annotation(id INTEGER PRIMARY KEY AUTOINCREMENT,book TEXT NOT NULL,chapter TEXT NOT NULL," \
    "start INTEGER NOT NULL CHECK(start>=0),span INTEGER NOT NULL CHECK(span>0)," \
    "quote TEXT NOT NULL CHECK(length(quote)>0),note TEXT NOT NULL," \
    "fingerprint TEXT NOT NULL CHECK(length(fingerprint)=64)," \
    "UNIQUE(book,chapter,start,span,quote,fingerprint));" \
    "CREATE INDEX annotation_list ON annotation(book,id DESC);" \
    "PRAGMA user_version=5;COMMIT;"
#define RB_ANNOTATION_INSERT "INSERT INTO annotation(book,chapter,start,span,quote,note,fingerprint) " \
    "SELECT ?1,?2,?3,?4,?5,?6,?7 WHERE (SELECT count(*) FROM annotation WHERE book=?1)<1000"
#define RB_ANNOTATION_LIST "SELECT id,chapter,start,span,quote,note,fingerprint FROM annotation WHERE book=? ORDER BY id DESC LIMIT 1000"
#define RB_ANNOTATION_UPDATE "UPDATE annotation SET note=?3 WHERE book=?1 AND id=?2"
#define RB_ANNOTATION_DELETE "DELETE FROM annotation WHERE book=?1 AND id=?2"

#endif
