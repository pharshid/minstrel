#include "../RBStudySQL.h"
#include <sqlite3.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>

static void run(sqlite3 *db,const char *sql) {
    assert(sqlite3_exec(db,sql,NULL,NULL,NULL)==SQLITE_OK);
}
static int write_row(sqlite3 *db,const char *sql,const char *book,const char *id,
                     const char *kind,const char *payload) {
    sqlite3_stmt *s=NULL;
    assert(sqlite3_prepare_v2(db,sql,-1,&s,NULL)==SQLITE_OK);
    assert(sqlite3_bind_text(s,1,book,-1,SQLITE_STATIC)==SQLITE_OK);
    assert(sqlite3_bind_text(s,2,id,-1,SQLITE_STATIC)==SQLITE_OK);
    assert(sqlite3_bind_text(s,3,kind,-1,SQLITE_STATIC)==SQLITE_OK);
    assert(sqlite3_bind_blob(s,4,payload,(int)strlen(payload),SQLITE_STATIC)==SQLITE_OK);
    assert(sqlite3_step(s)==SQLITE_DONE);
    assert(sqlite3_finalize(s)==SQLITE_OK);
    return sqlite3_changes(db);
}
static int add(sqlite3 *db,const char *book,const char *id,const char *payload) {
    return write_row(db,RB_STUDY_NEW_WORD,book,id,"word",payload);
}
static int delete_word(sqlite3 *db,const char *id) {
    sqlite3_stmt *s=NULL;
    assert(sqlite3_prepare_v2(db,RB_STUDY_DELETE_WORD,-1,&s,NULL)==SQLITE_OK);
    assert(sqlite3_bind_blob(s,1,"{}",2,SQLITE_STATIC)==SQLITE_OK);
    assert(sqlite3_bind_text(s,2,"A",-1,SQLITE_STATIC)==SQLITE_OK);
    assert(sqlite3_bind_text(s,3,id,-1,SQLITE_STATIC)==SQLITE_OK);
    assert(sqlite3_step(s)==SQLITE_DONE);
    assert(sqlite3_finalize(s)==SQLITE_OK);
    return sqlite3_changes(db);
}
static int count(sqlite3 *db,const char *sql,const char *book,const char *first) {
    sqlite3_stmt *s=NULL;
    assert(sqlite3_prepare_v2(db,sql,-1,&s,NULL)==SQLITE_OK);
    assert(sqlite3_bind_text(s,1,book,-1,SQLITE_STATIC)==SQLITE_OK);
    int rc,n=0;
    while((rc=sqlite3_step(s))==SQLITE_ROW) {
        if(!n&&first){
            assert(sqlite3_column_bytes(s,2)==(int)strlen(first));
            assert(!memcmp(sqlite3_column_blob(s,2),first,strlen(first)));
        }
        n++;
    }
    assert(rc==SQLITE_DONE&&sqlite3_finalize(s)==SQLITE_OK);
    return n;
}
int main(void) {
    sqlite3 *db=NULL;
    assert(sqlite3_open(":memory:",&db)==SQLITE_OK);
    run(db,RB_STUDY_CREATE);
    assert(add(db,"A","x","café 😀")==1&&add(db,"A","x","duplicate")==0);
    assert(add(db,"B","x","other book")==1);
    assert(count(db,RB_STUDY_LIST,"A","café 😀")==1);
    assert(write_row(db,RB_STUDY_PUT,"A","x","word","personal note")==1);
    assert(add(db,"A","x","import")==0);
    assert(count(db,RB_STUDY_LIST,"A","personal note")==1);
    run(db,"BEGIN");
    assert(delete_word(db,"x")==1&&delete_word(db,"x")==0);
    assert(count(db,RB_STUDY_DELETED,"A",NULL)==1);
    run(db,"ROLLBACK");
    assert(count(db,RB_STUDY_LIST,"A","personal note")==1);
    assert(delete_word(db,"x")==1);
    assert(count(db,RB_STUDY_LIST,"A","{}")==1);
    assert(count(db,RB_STUDY_DELETED,"B",NULL)==0);
    assert(count(db,RB_STUDY_LIST,"B","other book")==1);
    assert(add(db,"A","x","saved again")==1&&count(db,RB_STUDY_DELETED,"A",NULL)==0);
    assert(write_row(db,RB_STUDY_PUT,"A","mark","pending","label")==1);
    assert(delete_word(db,"mark")==0&&count(db,RB_STUDY_DELETED,"A",NULL)==0);
    assert(write_row(db,RB_STUDY_PUT,"A","mark","deleting","label")==1);
    assert(count(db,RB_STUDY_DELETED,"A",NULL)==1);
    for(int i=1;i<1000;i++){
        char id[16];
        snprintf(id,sizeof(id),"w%d",i);
        assert(add(db,"A",id,"context")==1);
    }
    assert(add(db,"A","over","context")==0);
    assert(add(db,"B","over","context")==1);
    assert(delete_word(db,"x")==1&&add(db,"A","over","context")==1);
    assert(sqlite3_close(db)==SQLITE_OK);
    puts("Study SQLite checks passed");
    return 0;
}
