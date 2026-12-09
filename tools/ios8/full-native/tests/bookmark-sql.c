// cc tests/bookmark-sql.c -lsqlite3 -o /tmp/bookmark-sql && /tmp/bookmark-sql
#include "../RBBookmarkSQL.h"
#include "../RBAnnotationSQL.h"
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
static int add_annotation(sqlite3 *db,const char *book,int start) {
    sqlite3_stmt *stmt=NULL;
    assert(sqlite3_prepare_v2(db,RB_ANNOTATION_INSERT,-1,&stmt,NULL)==SQLITE_OK);
    assert(sqlite3_bind_text(stmt,1,book,-1,SQLITE_STATIC)==SQLITE_OK);
    assert(sqlite3_bind_text(stmt,2,"c",-1,SQLITE_STATIC)==SQLITE_OK);
    assert(sqlite3_bind_int(stmt,3,start)==SQLITE_OK);
    assert(sqlite3_bind_int(stmt,4,2)==SQLITE_OK);
    assert(sqlite3_bind_text(stmt,5,"😀",-1,SQLITE_STATIC)==SQLITE_OK);
    assert(sqlite3_bind_text(stmt,6,"first",-1,SQLITE_STATIC)==SQLITE_OK);
    assert(sqlite3_bind_text(stmt,7,"5a9acec308bfd1307b1d85a98f04cc46b3feb5f466534c02df93550dc900d1cd",-1,SQLITE_STATIC)==SQLITE_OK);
    int rc=sqlite3_step(stmt);sqlite3_finalize(stmt);return rc;
}
static int change_annotation(sqlite3 *db,const char *sql,const char *book,int identifier) {
    sqlite3_stmt *stmt=NULL;
    assert(sqlite3_prepare_v2(db,sql,-1,&stmt,NULL)==SQLITE_OK);
    assert(sqlite3_bind_text(stmt,1,book,-1,SQLITE_STATIC)==SQLITE_OK);
    assert(sqlite3_bind_int(stmt,2,identifier)==SQLITE_OK);
    if(sqlite3_bind_parameter_count(stmt)==3)assert(sqlite3_bind_text(stmt,3,"edited",-1,SQLITE_STATIC)==SQLITE_OK);
    assert(sqlite3_step(stmt)==SQLITE_DONE);sqlite3_finalize(stmt);return sqlite3_changes(db);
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
    run(db,"CREATE TABLE reading_position(book TEXT PRIMARY KEY,text_anchor INTEGER,listening_chapter TEXT,cue INTEGER,offset REAL);"
           "INSERT INTO reading_position VALUES('A',123,'narration',7,1.25);CREATE TABLE annotation_list(dummy)");
    assert(sqlite3_exec(db,RB_ANNOTATION_MIGRATION,NULL,NULL,NULL)==SQLITE_ERROR);
    run(db,"ROLLBACK");
    assert(scalar(db,"PRAGMA user_version")==4);
    assert(!scalar(db,"SELECT count(*) FROM sqlite_master WHERE name='annotation'"));
    run(db,"DROP TABLE annotation_list");
    run(other,"BEGIN IMMEDIATE");
    assert(sqlite3_exec(db,RB_ANNOTATION_MIGRATION,NULL,NULL,NULL)==SQLITE_BUSY);
    assert(scalar(db,"PRAGMA user_version")==4);
    run(other,"ROLLBACK");
    run(db,RB_ANNOTATION_MIGRATION);
    assert(add_annotation(db,"A",1)==SQLITE_DONE && sqlite3_changes(db)==1);
    assert(add_annotation(db,"A",1)==SQLITE_CONSTRAINT);
    assert(add_annotation(db,"A",-1)==SQLITE_CONSTRAINT);
    sqlite3_close(db);
    assert(sqlite3_open(path,&db)==SQLITE_OK);
    assert(scalar(db,"PRAGMA user_version")==5);
    assert(scalar(db,"SELECT count(*) FROM annotation WHERE start=1 AND span=2 AND quote='😀' AND note='first' AND length(fingerprint)=64")==1);
    int identifier=scalar(db,"SELECT id FROM annotation WHERE book='A'");
    assert(change_annotation(db,RB_ANNOTATION_UPDATE,"B",identifier)==0);
    assert(change_annotation(db,RB_ANNOTATION_UPDATE,"A",identifier)==1);
    assert(scalar(db,"SELECT count(*) FROM annotation WHERE book='A' AND note='edited'")==1);
    assert(change_annotation(db,RB_ANNOTATION_DELETE,"B",identifier)==0);
    assert(add_annotation(db,"B",1)==SQLITE_DONE && sqlite3_changes(db)==1);
    run(db,"BEGIN IMMEDIATE");
    for(int start=2;start<=1000;start++)assert(add_annotation(db,"A",start)==SQLITE_DONE && sqlite3_changes(db)==1);
    assert(add_annotation(db,"A",1001)==SQLITE_DONE && sqlite3_changes(db)==0);
    assert(scalar(db,"SELECT count(*) FROM annotation WHERE book='A'")==1000);
    assert(change_annotation(db,RB_ANNOTATION_DELETE,"A",identifier)==1);
    assert(add_annotation(db,"A",1001)==SQLITE_DONE && sqlite3_changes(db)==1);
    run(db,"COMMIT");
    assert(scalar(db,"SELECT count(*) FROM annotation WHERE book='B'")==1);
    assert(scalar(db,"SELECT text_anchor FROM reading_position WHERE book='A'")==123);
    assert(scalar(db,"SELECT count(*) FROM reading_position WHERE listening_chapter='narration' AND cue=7 AND offset=1.25")==1);
    assert(scalar(db,"SELECT count(*) FROM bookmark")==2);
    sqlite3_close(db);
    sqlite3_close(other);
    unlink(path);
}
