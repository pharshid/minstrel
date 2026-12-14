#include "../RBStorytellerJournal.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifndef _WIN32
#include <sys/wait.h>
#include <unistd.h>
#else
#include <io.h>
#endif

static const int64_t action=INT64_C(1796817600123);
static void makeHash(char *out,unsigned index) {
    // Opaque synthetic digests, not account identifiers or actual hashes.
    snprintf(out,65,"%064x",index);
}
static RBSTJournalRecord record(unsigned index) {
    RBSTJournalRecord r={0};
    makeHash(r.scope,index+1000);makeHash(r.edition,2);makeHash(r.intent,index+2000);
    snprintf(r.operation,sizeof(r.operation),"00000000-0000-4000-8000-%012x",index+1);
    r.anchor=RBSTJournalReading;r.timestamp=action;
    strcpy(r.href,"Book/Chapter%20%C3%A9.xhtml");strcpy(r.fragment,"s-\xc3\xa9");
    r.reviewedState=RBSTRemotePresent;r.reviewedTimestamp=action-10;
    makeHash(r.reviewedLocator,3);r.phase=RBSTJournalStaged;return r;
}
static void sql(sqlite3 *db,const char *command) {
    assert(sqlite3_exec(db,command,NULL,NULL,NULL)==SQLITE_OK);
}
static int scalar(sqlite3 *db,const char *command) {
    sqlite3_stmt *s=NULL;
    assert(sqlite3_prepare_v2(db,command,-1,&s,NULL)==SQLITE_OK);
    assert(sqlite3_step(s)==SQLITE_ROW);
    int result=sqlite3_column_int(s,0);
    assert(sqlite3_step(s)==SQLITE_DONE);assert(sqlite3_finalize(s)==SQLITE_OK);return result;
}
static sqlite3 *openDB(const char *path) {
    sqlite3 *db=NULL;assert(sqlite3_open_v2(path,&db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE,NULL)==SQLITE_OK);
    return db;
}
static sqlite3 *openJournal(const char *path) {
    sqlite3 *db=openDB(path);
    assert(RBSTJournalInitialize(db)==RBSTJournalOK);
    assert(scalar(db,"PRAGMA synchronous")==2);return db;
}
static void closeDB(sqlite3 *db) {assert(sqlite3_close(db)==SQLITE_OK);}
static void assertRecord(sqlite3 *db,RBSTJournalRecord r,RBSTJournalPhase phase) {
    RBSTJournalRecord actual;
    r.phase=phase;
    assert(RBSTJournalLoad(db,r.scope,&actual)==RBSTJournalOK);
    assert(!strcmp(r.scope,actual.scope)&&!strcmp(r.operation,actual.operation)&&
        !strcmp(r.edition,actual.edition)&&!strcmp(r.intent,actual.intent)&&
        r.timestamp==actual.timestamp&&r.anchor==actual.anchor&&
        !strcmp(r.href,actual.href)&&!strcmp(r.fragment,actual.fragment)&&
        r.reviewedState==actual.reviewedState&&r.reviewedTimestamp==actual.reviewedTimestamp&&
        !strcmp(r.reviewedLocator,actual.reviewedLocator)&&r.phase==actual.phase);
}
static void invalidInputs(sqlite3 *db) {
    RBSTJournalRecord r=record(10),bad=r;
    bad.timestamp=1796817600;
    assert(RBSTJournalStage(db,&bad)==RBSTJournalInvalid);
    bad=r;strcpy(bad.href,"Book/%63hapter.xhtml");
    assert(RBSTJournalStage(db,&bad)==RBSTJournalInvalid);
    bad=r;strcpy(bad.href,"Book/../chapter.xhtml");
    assert(RBSTJournalStage(db,&bad)==RBSTJournalInvalid);
    bad=r;memset(bad.href,'a',sizeof(bad.href));
    assert(RBSTJournalStage(db,&bad)==RBSTJournalInvalid);
    bad=r;memset(bad.fragment,'a',sizeof(bad.fragment));
    assert(RBSTJournalStage(db,&bad)==RBSTJournalInvalid);
    bad=r;strcpy(bad.fragment,"bad\xc0\xaf");
    assert(RBSTJournalStage(db,&bad)==RBSTJournalInvalid);
    bad=r;strcpy(bad.fragment,"bad\n");
    assert(RBSTJournalStage(db,&bad)==RBSTJournalInvalid);
    bad=r;bad.scope[0]='A';
    assert(RBSTJournalStage(db,&bad)==RBSTJournalInvalid);
    bad=r;strcpy(bad.operation,"not-a-uuid");
    assert(RBSTJournalStage(db,&bad)==RBSTJournalInvalid);
    bad=r;bad.anchor=0;
    assert(RBSTJournalStage(db,&bad)==RBSTJournalInvalid);
    bad=r;bad.reviewedState=RBSTRemoteUnknown;
    assert(RBSTJournalStage(db,&bad)==RBSTJournalInvalid);
    bad=r;bad.reviewedTimestamp=r.timestamp;
    assert(RBSTJournalStage(db,&bad)==RBSTJournalInvalid);
    bad=r;bad.reviewedState=RBSTRemoteMissing;
    assert(RBSTJournalStage(db,&bad)==RBSTJournalInvalid);
    bad=r;bad.phase=RBSTJournalMayHaveSent;
    assert(RBSTJournalStage(db,&bad)==RBSTJournalInvalid);
    assert(scalar(db,"SELECT count(*) FROM pending_position")==0);
}
static void schemaRefusal(const char *path) {
    sqlite3 *db=openDB(path);
    sql(db,"CREATE TABLE reading_position(book TEXT)");
    sql(db,"INSERT INTO reading_position VALUES('untouched')");
    assert(RBSTJournalInitialize(db)==RBSTJournalInvalid);
    assert(scalar(db,"SELECT count(*) FROM reading_position")==1);
    assert(scalar(db,"PRAGMA user_version")==0);
    sql(db,"DROP TABLE reading_position");
    sql(db,"CREATE TABLE sqliteXunrelated(value TEXT)");
    assert(RBSTJournalInitialize(db)==RBSTJournalInvalid);
    sql(db,"DROP TABLE sqliteXunrelated");
    sql(db,"PRAGMA user_version=9");
    assert(RBSTJournalInitialize(db)==RBSTJournalInvalid);
    sql(db,"PRAGMA user_version=0");
    closeDB(db);
}
#ifndef _WIN32
static void childWait(pid_t pid) {
    int status=0;assert(waitpid(pid,&status,0)==pid&&WIFEXITED(status)&&WEXITSTATUS(status)==0);
}
// Simulate actual host process termination without close/finalizers.
static void interrupted(const char *path,RBSTJournalRecord r) {
    pid_t pid=fork();assert(pid>=0);
    if(!pid){
        sqlite3 *db=openJournal(path);
        assert(RBSTJournalStage(db,&r)==RBSTJournalOK);
        _exit(0);
    }
    childWait(pid);
    sqlite3 *db=openJournal(path);assertRecord(db,r,RBSTJournalStaged);closeDB(db);
    pid=fork();assert(pid>=0);
    if(!pid){
        sqlite3 *db=openJournal(path);
        sql(db,"BEGIN IMMEDIATE");
        sql(db,"UPDATE pending_position SET phase=1");
        // Force pages to rollback journal before process termination.
        assert(sqlite3_db_cacheflush(db)==SQLITE_OK);
        _exit(0);
    }
    childWait(pid);
    db=openJournal(path);assertRecord(db,r,RBSTJournalStaged);closeDB(db);
    pid=fork();assert(pid>=0);
    if(!pid){
        sqlite3 *db=openJournal(path);
        assert(RBSTJournalMarkDispatch(db,&r)==RBSTJournalOK);
        _exit(0);
    }
    childWait(pid);
    db=openJournal(path);assertRecord(db,r,RBSTJournalMayHaveSent);closeDB(db);
    pid=fork();assert(pid>=0);
    if(!pid){
        sqlite3 *db=openJournal(path);
        sql(db,"BEGIN IMMEDIATE");sql(db,"DELETE FROM pending_position");
        assert(sqlite3_db_cacheflush(db)==SQLITE_OK);_exit(0);
    }
    childWait(pid);
    db=openJournal(path);assertRecord(db,r,RBSTJournalMayHaveSent);
    assert(RBSTJournalLoad(db,r.scope,&r)==RBSTJournalOK);
    assert(RBSTJournalFinish(db,&r,true,false)==RBSTJournalOK);
    closeDB(db);
}
#endif
static void roundTrip(const char *path) {
    sqlite3 *db=openJournal(path);
    RBSTJournalRecord r=record(1),out;
    invalidInputs(db);
    memset(&out,0xff,sizeof(out));
    assert(RBSTJournalLoad(db,r.scope,&out)==RBSTJournalMissing&&out.scope[0]==0&&out.href[0]==0);
    assert(RBSTJournalStage(db,&r)==RBSTJournalOK);
    assert(RBSTJournalStage(db,&r)==RBSTJournalUnchanged);
    assertRecord(db,r,RBSTJournalStaged);
    RBSTJournalRecord changed=r;
    changed.timestamp++;
    assert(RBSTJournalStage(db,&changed)==RBSTJournalConflict);
    makeHash(changed.edition,4);changed.timestamp=r.timestamp;
    assert(RBSTJournalStage(db,&changed)==RBSTJournalConflict);
    changed=r;makeHash(changed.scope,901);
    assert(RBSTJournalStage(db,&changed)==RBSTJournalConflict);
    changed=r;changed.anchor=RBSTJournalListening;
    assert(RBSTJournalMarkDispatch(db,&changed)==RBSTJournalConflict);
    assert(RBSTJournalFinish(db,&r,true,false)==RBSTJournalConflict);
    assert(RBSTJournalFinish(db,&r,false,false)==RBSTJournalInvalid);
    assert(RBSTJournalFinish(db,&r,true,true)==RBSTJournalInvalid);
    assertRecord(db,r,RBSTJournalStaged);
    // A competing connection holding a write transaction cannot be bypassed.
    sqlite3 *other=openJournal(path);
    sql(other,"BEGIN IMMEDIATE");
    assert(RBSTJournalMarkDispatch(db,&r)==RBSTJournalError);
    assertRecord(db,r,RBSTJournalStaged);
    sql(other,"ROLLBACK");closeDB(other);
    closeDB(db);
    db=openJournal(path);assertRecord(db,r,RBSTJournalStaged);
    assert(RBSTJournalMarkDispatch(db,&r)==RBSTJournalOK);
    assert(RBSTJournalMarkDispatch(db,&r)==RBSTJournalUnchanged);
    assert(RBSTJournalStage(db,&r)==RBSTJournalUnchanged);
    assert(RBSTJournalFinish(db,&r,false,true)==RBSTJournalConflict);
    closeDB(db);
    db=openJournal(path);assertRecord(db,r,RBSTJournalMayHaveSent);
    assert(RBSTJournalLoad(db,r.scope,&out)==RBSTJournalOK);
    // Reloading the same record is safe even when its scope aliases output.
    assert(RBSTJournalLoad(db,out.scope,&out)==RBSTJournalOK);
    // A verified, exact remote acknowledgement can clear a dispatched record.
    RBSTRemoteStamp base={r.reviewedState,(double)r.reviewedTimestamp};
    RBSTRemoteStamp observed={RBSTRemotePresent,(double)r.timestamp};
    assert(RBSTReconcilePendingPosition((double)r.timestamp,base,observed,true,false,true,false)==RBSTPendingAcknowledged);
    assert(RBSTJournalFinish(db,&out,true,false)==RBSTJournalOK);
    assert(RBSTJournalLoad(db,r.scope,&out)==RBSTJournalMissing);
    RBSTJournalRecord next=record(2);memcpy(next.scope,r.scope,sizeof(next.scope));
    next.anchor=RBSTJournalListening;next.reviewedState=RBSTRemoteMissing;next.reviewedTimestamp=0;next.reviewedLocator[0]=0;
    assert(RBSTJournalStage(db,&next)==RBSTJournalOK);
    // A stale callback must not remove or dispatch a new operation in this scope.
    r.phase=RBSTJournalMayHaveSent;
    assert(RBSTJournalFinish(db,&r,true,false)==RBSTJournalConflict);
    assert(RBSTJournalMarkDispatch(db,&r)==RBSTJournalConflict);
    assertRecord(db,next,RBSTJournalStaged);
    assert(RBSTJournalFinish(db,&next,false,true)==RBSTJournalOK);
    closeDB(db);
}
static void limitsAndFailure(const char *path) {
    sqlite3 *db=openJournal(path);
    // A full SQLite database must preserve an earlier committed operation.
    RBSTJournalRecord r=record(10000),large=record(10001),out;
    assert(RBSTJournalStage(db,&r)==RBSTJournalOK);
    int pages=scalar(db,"PRAGMA page_count");
    char command[128];snprintf(command,sizeof(command),"PRAGMA max_page_count=%d",pages);
    sql(db,command);
    memset(large.href,'x',RBSTMemberLimit);large.href[RBSTMemberLimit]=0;
    memset(large.fragment,'z',RBSTJournalFragmentLimit);large.fragment[RBSTJournalFragmentLimit]=0;
    assert(RBSTJournalStage(db,&large)==RBSTJournalError);
    assertRecord(db,r,RBSTJournalStaged);
    assert(RBSTJournalLoad(db,large.scope,&out)==RBSTJournalMissing);
    sql(db,"PRAGMA max_page_count=1073741823");
    assert(RBSTJournalFinish(db,&r,false,true)==RBSTJournalOK);
    for(unsigned i=0;i<RBSTJournalMaxPending;i++){
        RBSTJournalRecord item=record(i);
        assert(RBSTJournalStage(db,&item)==RBSTJournalOK);
    }
    assert(RBSTJournalStage(db,&large)==RBSTJournalFull);
    assert(scalar(db,"SELECT count(*) FROM pending_position")==RBSTJournalMaxPending);
    r=record(0);
    assert(RBSTJournalStage(db,&r)==RBSTJournalUnchanged);
    assertRecord(db,r,RBSTJournalStaged);
    // Deliberately corrupt a syntactically valid SQL field; never return it as a valid operation.
    sql(db,"UPDATE pending_position SET edition='gggggggggggggggggggggggggggggggggggggggggggggggggggggggggggggggg' WHERE operation='00000000-0000-4000-8000-000000000001'");
    memset(&out,0xff,sizeof(out));
    assert(RBSTJournalLoad(db,r.scope,&out)==RBSTJournalInvalid&&out.scope[0]==0);
    assert(RBSTJournalStage(db,&r)==RBSTJournalInvalid);
    closeDB(db);
}
int main(int argc,char **argv) {
    // Runner passes a private, unique disk-backed test path; no production DB.
    assert(argc==2);
    const char *path=argv[1];
    schemaRefusal(path);roundTrip(path);
#ifndef _WIN32
    interrupted(path,record(3));
#endif
    limitsAndFailure(path);
    assert(remove(path)==0);
    puts("Storyteller journal: schema isolation, immutable stage, committed dispatch, restart, conflict, capacity, full-database rollback and corruption checks passed");
    return 0;
}
