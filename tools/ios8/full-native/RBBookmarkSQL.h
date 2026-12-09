// SQLite statements shared by the native store and isolated host checks.
#define RB_BOOKMARK_MIGRATION "BEGIN IMMEDIATE;" \
    "CREATE TABLE bookmark(id INTEGER PRIMARY KEY,book TEXT NOT NULL,chapter TEXT NOT NULL," \
    "text_anchor INTEGER NOT NULL CHECK(text_anchor>=0),excerpt TEXT NOT NULL,created REAL NOT NULL," \
    "UNIQUE(book,chapter,text_anchor));" \
    "CREATE INDEX bookmark_list ON bookmark(book,created DESC,id DESC);" \
    "PRAGMA user_version=4;COMMIT;"
#define RB_BOOKMARK_FIELDS "id,chapter,text_anchor,excerpt,created"
#define RB_BOOKMARK_LOCATION "book=? AND chapter=? AND text_anchor=?"
#define RB_BOOKMARK_FIND "SELECT " RB_BOOKMARK_FIELDS " FROM bookmark WHERE " RB_BOOKMARK_LOCATION
#define RB_BOOKMARK_LIST "SELECT " RB_BOOKMARK_FIELDS " FROM bookmark WHERE book=? ORDER BY created DESC,id DESC"
#define RB_BOOKMARK_INSERT "INSERT INTO bookmark(book,chapter,text_anchor,excerpt,created) VALUES(?,?,?,?,?)"
#define RB_BOOKMARK_DELETE "DELETE FROM bookmark WHERE " RB_BOOKMARK_LOCATION
