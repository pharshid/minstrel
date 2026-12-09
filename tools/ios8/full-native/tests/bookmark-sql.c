// cc tests/bookmark-sql.c -lsqlite3 -o /tmp/bookmark-sql && /tmp/bookmark-sql
#include "../RBBookmarkSQL.h"
#include <sqlite3.h>
#include <assert.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>

static void run(sqlite3 *db,const char *sql) {
    assert(sqlite3_exec(db,sql,NULL,NULL,NULL)==SQLITE_OK);
}
static int scalar(sqlite3 *db,const char *sql) {
    sqlite3_stmt *stmt;
    assert(sqlite3_prepare_v2(db,sql,-1,&stmt,NULL)==SQLITE_OK);
    assert(sqlite3_step(stmt)==SQLITE_ROW);
    int result=sqlite3_column_int(stmt,0);
    assert(sqlite3_finalize(stmt)==SQLITE_OK);
    return result;
}
int main(void) {
    char path[]="/tmp/bookmark-test-XXXXXX";
    int fd=mkstemp(path);
    assert(fd>=0);
    close(fd);
    sqlite3 *db,*other;
    assert(sqlite3_open(path,&db)==SQLITE_OK);
    assert(sqlite3_open(path,&other)==SQLITE_OK);
    run(db,"PRAGMA user_version=3; CREATE TABLE bookmark_list(dummy)");
    assert(sqlite3_exec(db,RB_BOOKMARK_MIGRATION,NULL,NULL,NULL)==SQLITE_ERROR);
    run(db,"ROLLBACK");
    assert(scalar(db,"PRAGMA user_version")==3);
    assert(!scalar(db,"SELECT count(*) FROM sqlite_master WHERE name='bookmark'"));
    run(db,"DROP TABLE bookmark_list");
    run(other,"BEGIN IMMEDIATE");
    assert(sqlite3_exec(db,RB_BOOKMARK_MIGRATION,NULL,NULL,NULL)==SQLITE_BUSY);
    run(other,"ROLLBACK");
    run(db,RB_BOOKMARK_MIGRATION);
    run(db,"INSERT INTO bookmark VALUES(1,'A','c',0,'it''s 😀é',1),(2,'A','c',1,'x',1),(3,'B','c',0,'y',1)");
    assert(sqlite3_exec(db,"INSERT INTO bookmark SELECT NULL,book,chapter,text_anchor,excerpt,created FROM bookmark",NULL,NULL,NULL)==SQLITE_CONSTRAINT);
    sqlite3_close(db);
    assert(sqlite3_open(path,&db)==SQLITE_OK);
    assert(scalar(db,"PRAGMA user_version")==4);
    sqlite3_stmt *stmt;
    assert(sqlite3_prepare_v2(db,RB_BOOKMARK_LIST,-1,&stmt,NULL)==SQLITE_OK);
    assert(sqlite3_bind_text(stmt,1,"A",-1,SQLITE_STATIC)==SQLITE_OK);
    assert(sqlite3_step(stmt)==SQLITE_ROW && sqlite3_column_int(stmt,0)==2);
    assert(sqlite3_step(stmt)==SQLITE_ROW && !strcmp((const char *)sqlite3_column_text(stmt,3),"it's 😀é"));
    assert(sqlite3_step(stmt)==SQLITE_DONE);
    sqlite3_finalize(stmt);
    assert(sqlite3_prepare_v2(db,RB_BOOKMARK_DELETE,-1,&stmt,NULL)==SQLITE_OK);
    assert(sqlite3_bind_text(stmt,1,"A",-1,SQLITE_STATIC)==SQLITE_OK);
    assert(sqlite3_bind_text(stmt,2,"c",-1,SQLITE_STATIC)==SQLITE_OK);
    assert(sqlite3_bind_int(stmt,3,0)==SQLITE_OK);
    run(other,"BEGIN IMMEDIATE");
    assert(sqlite3_step(stmt)==SQLITE_BUSY);
    run(other,"ROLLBACK");
    assert(sqlite3_step(stmt)==SQLITE_DONE);
    assert(sqlite3_reset(stmt)==SQLITE_OK && sqlite3_step(stmt)==SQLITE_DONE);
    sqlite3_finalize(stmt);
    assert(scalar(db,"SELECT count(*) FROM bookmark")==2);
    sqlite3_close(db);
    sqlite3_close(other);
    unlink(path);
}
