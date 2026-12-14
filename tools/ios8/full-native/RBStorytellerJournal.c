#include "RBStorytellerJournal.h"
#include <string.h>

static int exec(sqlite3 *db,const char *sql) {
    return sqlite3_exec(db,sql,NULL,NULL,NULL);
}
static bool ready(sqlite3 *db) {
    return db&&sqlite3_get_autocommit(db);
}
static bool hex(const char *s,size_t size) {
    if(!s||strnlen(s,size)!=64)return false;
    for(size_t i=0;i<64;i++)
        if(!((s[i]>='0'&&s[i]<='9')||(s[i]>='a'&&s[i]<='f')))return false;
    return true;
}
static bool uuid(const char *s) {
    if(strnlen(s,37)!=36)return false;
    for(size_t i=0;i<36;i++){
        if(i==8||i==13||i==18||i==23){if(s[i]!='-')return false;}
        else if(!((s[i]>='0'&&s[i]<='9')||(s[i]>='a'&&s[i]<='f')))return false;
    }
    return strcmp(s,"00000000-0000-0000-0000-000000000000")!=0;
}
static bool fragment(const char *s) {
    size_t n=strnlen(s,RBSTJournalFragmentLimit+1),i=0;
    if(!n||n>RBSTJournalFragmentLimit)return false;
    while(i<n){
        unsigned c=(unsigned char)s[i++],more=0,min=0,code=0;
        if(c<0x80){if(c<32||c==127)return false;continue;}
        if(c>=0xc2&&c<=0xdf){more=1;min=0x80;code=c&0x1f;}
        else if(c>=0xe0&&c<=0xef){more=2;min=0x800;code=c&0xf;}
        else if(c>=0xf0&&c<=0xf4){more=3;min=0x10000;code=c&7;}
        else return false;
        if(more>n-i)return false;
        while(more--){unsigned b=(unsigned char)s[i++];if((b&0xc0)!=0x80)return false;code=(code<<6)|(b&0x3f);}
        if(code<min||code>0x10ffff||(code>=0xd800&&code<=0xdfff)||(code>=0x80&&code<=0x9f))return false;
    }
    return true;
}
static bool stamp(int64_t value) {
    return value>=INT64_C(1000000000000)&&value<=INT64_C(9007199254740991);
}
static bool valid(const RBSTJournalRecord *r) {
    if(!r||!hex(r->scope,sizeof(r->scope))||!hex(r->edition,sizeof(r->edition))||
       !hex(r->intent,sizeof(r->intent))||!uuid(r->operation)||
       (r->anchor!=RBSTJournalReading&&r->anchor!=RBSTJournalListening)||
       !stamp(r->timestamp)||!fragment(r->fragment)||
       (r->phase!=RBSTJournalStaged&&r->phase!=RBSTJournalMayHaveSent))return false;
    char member[RBSTMemberLimit+1],canonical[RBSTHrefLimit+1];
    if(!RBSTDecodeMember(r->href,member,sizeof(member))||
       !RBSTEncodeMember(member,canonical,sizeof(canonical))||strcmp(canonical,r->href))return false;
    if(r->reviewedState==RBSTRemoteMissing)return r->reviewedTimestamp==0&&r->reviewedLocator[0]==0;
    // Do not stage a proposal whose original timestamp is not newer than the
    // reviewed remote timestamp. Exact already-accepted writes are reconciled
    // by the read-only policy, not staged again.
    return r->reviewedState==RBSTRemotePresent&&stamp(r->reviewedTimestamp)&&
           r->timestamp>r->reviewedTimestamp&&hex(r->reviewedLocator,sizeof(r->reviewedLocator));
}
static bool same(const RBSTJournalRecord *a,const RBSTJournalRecord *b) {
    return !strcmp(a->scope,b->scope)&&!strcmp(a->edition,b->edition)&&
        !strcmp(a->intent,b->intent)&&!strcmp(a->operation,b->operation)&&
        a->anchor==b->anchor&&a->timestamp==b->timestamp&&
        !strcmp(a->href,b->href)&&!strcmp(a->fragment,b->fragment)&&
        a->reviewedState==b->reviewedState&&a->reviewedTimestamp==b->reviewedTimestamp&&
        !strcmp(a->reviewedLocator,b->reviewedLocator);
}
static bool scalar(sqlite3 *db,const char *sql,int *value) {
    sqlite3_stmt *s=NULL;
    bool ok=sqlite3_prepare_v2(db,sql,-1,&s,NULL)==SQLITE_OK;
    if(ok)ok=sqlite3_step(s)==SQLITE_ROW&&sqlite3_column_type(s,0)==SQLITE_INTEGER;
    if(ok){*value=sqlite3_column_int(s,0);ok=sqlite3_step(s)==SQLITE_DONE;}
    return sqlite3_finalize(s)==SQLITE_OK&&ok;
}
static RBSTJournalResult end(sqlite3 *db,RBSTJournalResult result) {
    if(result==RBSTJournalOK){
        if(exec(db,"COMMIT")==SQLITE_OK)return result;
        result=RBSTJournalError;
    }
    if(exec(db,"ROLLBACK")!=SQLITE_OK&&!sqlite3_get_autocommit(db))return RBSTJournalError;
    return result;
}
static const char schema[]=
    "CREATE TABLE pending_position("
    "scope TEXT PRIMARY KEY NOT NULL,edition TEXT NOT NULL,intent TEXT NOT NULL,"
    "operation TEXT NOT NULL UNIQUE,anchor INTEGER NOT NULL,stamp INTEGER NOT NULL,"
    "href TEXT NOT NULL,fragment TEXT NOT NULL,reviewed_state INTEGER NOT NULL,"
    "reviewed_stamp INTEGER NOT NULL,reviewed_locator TEXT NOT NULL,phase INTEGER NOT NULL,"
    "CHECK(length(scope)=64 AND length(edition)=64 AND length(intent)=64),"
    "CHECK(length(operation)=36 AND anchor IN(1,2) AND phase IN(0,1)),"
    "CHECK(stamp BETWEEN 1000000000000 AND 9007199254740991),"
    "CHECK(length(CAST(href AS BLOB)) BETWEEN 1 AND 12288),"
    "CHECK(length(CAST(fragment AS BLOB)) BETWEEN 1 AND 4096),"
    "CHECK((reviewed_state=1 AND reviewed_stamp=0 AND reviewed_locator='') OR "
    "(reviewed_state=2 AND reviewed_stamp>=1000000000000 AND reviewed_stamp<stamp AND length(reviewed_locator)=64)));";
static const char columns[]=
    "scope,edition,intent,operation,anchor,stamp,href,fragment,reviewed_state,reviewed_stamp,reviewed_locator,phase";
static bool mode(sqlite3 *db) {
    sqlite3_stmt *s=NULL;
    bool ok=sqlite3_prepare_v2(db,"PRAGMA journal_mode=DELETE",-1,&s,NULL)==SQLITE_OK;
    if(ok)ok=sqlite3_step(s)==SQLITE_ROW&&sqlite3_column_type(s,0)==SQLITE_TEXT;
    if(ok){const char *name=(const char *)sqlite3_column_text(s,0);ok=name&&!strcmp(name,"delete")&&sqlite3_step(s)==SQLITE_DONE;}
    return sqlite3_finalize(s)==SQLITE_OK&&ok;
}
RBSTJournalResult RBSTJournalInitialize(sqlite3 *db) {
    if(!ready(db))return RBSTJournalInvalid;
    // Check ownership before setting any persistent SQLite mode. Never
    // migrate a reading-store or unknown database by accident.
    int version=-1,count=-1;
    if(!scalar(db,"PRAGMA user_version",&version)||
       !scalar(db,"SELECT count(*) FROM sqlite_master WHERE name NOT GLOB 'sqlite_*'",&count))
        return RBSTJournalError;
    if(version!=0&&version!=1)return RBSTJournalInvalid;
    if((version==0&&count!=0)||(version==1&&count!=1))return RBSTJournalInvalid;
    if(version==1){
        sqlite3_stmt *s=NULL;
        bool ok=sqlite3_prepare_v2(db,"SELECT sql FROM sqlite_master WHERE type='table' AND name='pending_position'",-1,&s,NULL)==SQLITE_OK;
        if(ok)ok=sqlite3_step(s)==SQLITE_ROW&&sqlite3_column_type(s,0)==SQLITE_TEXT;
        if(ok){
            const char *sql=(const char *)sqlite3_column_text(s,0);
            // SQLite stores the CREATE statement without its final semicolon.
            ok=sql&&strlen(sql)==sizeof(schema)-2&&!memcmp(sql,schema,sizeof(schema)-2);
        }
        if(ok)ok=sqlite3_step(s)==SQLITE_DONE;
        if(sqlite3_finalize(s)!=SQLITE_OK||!ok)return RBSTJournalInvalid;
    }
    int synchronous=-1;
    if(!mode(db)||exec(db,"PRAGMA synchronous=FULL")!=SQLITE_OK||
       !scalar(db,"PRAGMA synchronous",&synchronous)||synchronous<2)return RBSTJournalError;
    if(version==1)return RBSTJournalOK;
    if(exec(db,"BEGIN IMMEDIATE")!=SQLITE_OK)return RBSTJournalError;
    // Two initializers cannot replace one another's schema.
    if(!scalar(db,"PRAGMA user_version",&version)||version!=0||
       !scalar(db,"SELECT count(*) FROM sqlite_master WHERE name NOT GLOB 'sqlite_*'",&count)||count!=0)
        return end(db,RBSTJournalConflict);
    bool ok=exec(db,schema)==SQLITE_OK&&exec(db,"PRAGMA user_version=1")==SQLITE_OK;
    return end(db,ok?RBSTJournalOK:RBSTJournalError);
}
static bool bindText(sqlite3_stmt *s,int i,const char *text) {
    return sqlite3_bind_text(s,i,text,-1,SQLITE_TRANSIENT)==SQLITE_OK;
}
static bool bindInt(sqlite3_stmt *s,int i,int64_t n) {
    return sqlite3_bind_int64(s,i,n)==SQLITE_OK;
}
static bool readText(sqlite3_stmt *s,int i,char *out,size_t cap) {
    if(sqlite3_column_type(s,i)!=SQLITE_TEXT)return false;
    const unsigned char *p=sqlite3_column_text(s,i);
    int n=sqlite3_column_bytes(s,i);
    if(!p||n<0||(size_t)n>=cap||memchr(p,0,(size_t)n))return false;
    memcpy(out,p,(size_t)n);out[n]=0;return true;
}
static bool readInt(sqlite3_stmt *s,int i,int64_t *n) {
    if(sqlite3_column_type(s,i)!=SQLITE_INTEGER)return false;
    *n=sqlite3_column_int64(s,i);return true;
}
static RBSTJournalResult load(sqlite3 *db,const char *scope,RBSTJournalRecord *out) {
    // All reads start from a cleared output, including an invalid/corrupt row.
    memset(out,0,sizeof(*out));
    sqlite3_stmt *s=NULL;
    char sql[512];
    sqlite3_snprintf(sizeof(sql),sql,"SELECT %s FROM pending_position WHERE scope=?",columns);
    if(sqlite3_prepare_v2(db,sql,-1,&s,NULL)!=SQLITE_OK){sqlite3_finalize(s);return RBSTJournalError;}
    int rc=bindText(s,1,scope)?sqlite3_step(s):SQLITE_ERROR;
    RBSTJournalResult result=rc==SQLITE_DONE?RBSTJournalMissing:RBSTJournalError;
    if(rc==SQLITE_ROW){
        int64_t anchor=0,reviewed=0,phase=0;
        bool ok=readText(s,0,out->scope,sizeof(out->scope))&&
            readText(s,1,out->edition,sizeof(out->edition))&&readText(s,2,out->intent,sizeof(out->intent))&&
            readText(s,3,out->operation,sizeof(out->operation))&&readInt(s,4,&anchor)&&readInt(s,5,&out->timestamp)&&
            readText(s,6,out->href,sizeof(out->href))&&readText(s,7,out->fragment,sizeof(out->fragment))&&
            readInt(s,8,&reviewed)&&readInt(s,9,&out->reviewedTimestamp)&&
            readText(s,10,out->reviewedLocator,sizeof(out->reviewedLocator))&&readInt(s,11,&phase);
        if(ok&&(anchor==1||anchor==2)&&(reviewed==1||reviewed==2)&&(phase==0||phase==1)){
            out->anchor=(RBSTJournalAnchor)anchor;out->reviewedState=(RBSTRemoteState)reviewed;out->phase=(RBSTJournalPhase)phase;
            ok=valid(out)&&!strcmp(scope,out->scope);
        }else ok=false;
        result=ok&&sqlite3_step(s)==SQLITE_DONE?RBSTJournalOK:RBSTJournalInvalid;
    }
    if(sqlite3_finalize(s)!=SQLITE_OK)result=RBSTJournalError;
    if(result!=RBSTJournalOK)memset(out,0,sizeof(*out));
    return result;
}
RBSTJournalResult RBSTJournalLoad(sqlite3 *db,const char *scope,RBSTJournalRecord *out) {
    if(!out)return RBSTJournalInvalid;
    if(!ready(db)||!hex(scope,65)){memset(out,0,sizeof(*out));return RBSTJournalInvalid;}
    // Copy first to allow reloading a previously loaded record in place.
    char key[65];memcpy(key,scope,sizeof(key));
    return load(db,key,out);
}
RBSTJournalResult RBSTJournalStage(sqlite3 *db,const RBSTJournalRecord *r) {
    if(!ready(db)||!valid(r)||r->phase!=RBSTJournalStaged)return RBSTJournalInvalid;
    if(exec(db,"BEGIN IMMEDIATE")!=SQLITE_OK)return RBSTJournalError;
    RBSTJournalRecord previous;
    RBSTJournalResult found=load(db,r->scope,&previous);
    if(found==RBSTJournalOK)return end(db,same(r,&previous)?RBSTJournalUnchanged:RBSTJournalConflict);
    if(found!=RBSTJournalMissing)return end(db,found);
    int count=-1;
    if(!scalar(db,"SELECT count(*) FROM pending_position",&count)||count<0)return end(db,RBSTJournalError);
    if(count>=RBSTJournalMaxPending)return end(db,RBSTJournalFull);
    sqlite3_stmt *s=NULL;
    char sql[512];
    sqlite3_snprintf(sizeof(sql),sql,"INSERT INTO pending_position(%s) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",columns);
    bool ok=sqlite3_prepare_v2(db,sql,-1,&s,NULL)==SQLITE_OK&&
        bindText(s,1,r->scope)&&bindText(s,2,r->edition)&&bindText(s,3,r->intent)&&bindText(s,4,r->operation)&&
        bindInt(s,5,r->anchor)&&bindInt(s,6,r->timestamp)&&bindText(s,7,r->href)&&bindText(s,8,r->fragment)&&
        bindInt(s,9,r->reviewedState)&&bindInt(s,10,r->reviewedTimestamp)&&bindText(s,11,r->reviewedLocator)&&bindInt(s,12,r->phase);
    int rc=ok?sqlite3_step(s):SQLITE_ERROR;
    int finalized=sqlite3_finalize(s);
    if(rc==SQLITE_CONSTRAINT)return end(db,RBSTJournalConflict);
    return end(db,rc==SQLITE_DONE&&finalized==SQLITE_OK?RBSTJournalOK:RBSTJournalError);
}
static RBSTJournalResult mutate(sqlite3 *db,const RBSTJournalRecord *r,bool finish,bool ack) {
    if(!ready(db)||!valid(r))return RBSTJournalInvalid;
    if(exec(db,"BEGIN IMMEDIATE")!=SQLITE_OK)return RBSTJournalError;
    RBSTJournalRecord current;
    RBSTJournalResult found=load(db,r->scope,&current);
    if(found!=RBSTJournalOK)return end(db,found);
    if(!same(r,&current))return end(db,RBSTJournalConflict);
    if(!finish&&current.phase==RBSTJournalMayHaveSent)return end(db,RBSTJournalUnchanged);
    if(r->phase!=current.phase)return end(db,RBSTJournalConflict);
    if(finish&&ack&&current.phase!=RBSTJournalMayHaveSent)return end(db,RBSTJournalConflict);
    sqlite3_stmt *s=NULL;
    bool ok=sqlite3_prepare_v2(db,finish?"DELETE FROM pending_position WHERE scope=? AND operation=?":
        "UPDATE pending_position SET phase=1 WHERE scope=? AND operation=? AND phase=0",-1,&s,NULL)==SQLITE_OK&&
        bindText(s,1,r->scope)&&bindText(s,2,r->operation)&&sqlite3_step(s)==SQLITE_DONE&&sqlite3_changes(db)==1;
    int finalized=sqlite3_finalize(s);
    return end(db,ok&&finalized==SQLITE_OK?RBSTJournalOK:RBSTJournalError);
}
RBSTJournalResult RBSTJournalMarkDispatch(sqlite3 *db,const RBSTJournalRecord *r) {
    return mutate(db,r,false,false);
}
RBSTJournalResult RBSTJournalFinish(sqlite3 *db,const RBSTJournalRecord *r,bool ack,bool abandon) {
    if(ack==abandon)return RBSTJournalInvalid;
    return mutate(db,r,true,ack);
}
