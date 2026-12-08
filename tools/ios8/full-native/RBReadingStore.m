#import "RBReadingStore.h"
#import <sqlite3.h>
#import <math.h>

static NSError *RBDBError(sqlite3 *db,NSString *operation) {
    const char *reason=db?sqlite3_errmsg(db):"database unavailable";
    return [NSError errorWithDomain:@"Minstrel.ReadingStore" code:db?sqlite3_errcode(db):SQLITE_ERROR userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"%@: %s",operation,reason]}];
}
static BOOL RBDBBind(sqlite3_stmt *stmt,int index,NSString *value) {
    return [value isKindOfClass:[NSString class]]&&sqlite3_bind_text(stmt,index,value.UTF8String,-1,SQLITE_TRANSIENT)==SQLITE_OK;
}
static NSString *RBDBText(sqlite3_stmt *stmt,int column) {
    const unsigned char *value=sqlite3_column_text(stmt,column);
    return value?[[NSString alloc] initWithUTF8String:(const char *)value]:@"";
}
@implementation RBReadingStore {
    sqlite3 *_db;
}
- (instancetype)initWithPath:(NSString *)path error:(NSError **)error {
    if(!(self=[super init]))return nil;
    if(sqlite3_open_v2(path.fileSystemRepresentation,&_db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE,NULL)!=SQLITE_OK){
        if(error)*error=RBDBError(_db,@"Open reading database");return nil;
    }
    sqlite3_busy_timeout(_db,1000);
    const char *schema="PRAGMA journal_mode=DELETE; PRAGMA synchronous=FULL;"
      "CREATE TABLE IF NOT EXISTS reading_position ("
      "book TEXT PRIMARY KEY NOT NULL, chapter TEXT NOT NULL,"
      "fragment TEXT NOT NULL, resource TEXT NOT NULL, cue INTEGER NOT NULL,"
      "offset REAL NOT NULL, text_anchor INTEGER NOT NULL, updated REAL NOT NULL);";
    if(sqlite3_exec(_db,schema,NULL,NULL,NULL)!=SQLITE_OK){
        if(error)*error=RBDBError(_db,@"Initialize reading database");return nil;
    }
    return self;
}
- (void)dealloc { if(_db)sqlite3_close(_db); }
- (NSDictionary *)positionForBook:(NSString *)book error:(NSError **)error {
    sqlite3_stmt *stmt=NULL;NSDictionary *position=nil;
    const char *sql="SELECT chapter, fragment, resource, cue, offset, text_anchor FROM reading_position WHERE book=?";
    int rc=sqlite3_prepare_v2(_db,sql,-1,&stmt,NULL);
    if(rc==SQLITE_OK&&RBDBBind(stmt,1,book)){
        rc=sqlite3_step(stmt);
        if(rc==SQLITE_ROW)position=@{@"chapter":RBDBText(stmt,0),@"fragment":RBDBText(stmt,1),@"resource":RBDBText(stmt,2),@"cue":@(sqlite3_column_int64(stmt,3)),@"offset":@(sqlite3_column_double(stmt,4)),@"textAnchor":@(sqlite3_column_int64(stmt,5))};
    }else if(rc==SQLITE_OK)rc=SQLITE_MISUSE;
    if(rc!=SQLITE_ROW&&rc!=SQLITE_DONE&&error)*error=RBDBError(_db,@"Read position");
    sqlite3_finalize(stmt);return position;
}
- (BOOL)savePosition:(NSDictionary *)p forBook:(NSString *)book error:(NSError **)error {
    double offset=[p[@"offset"] doubleValue];
    long long cue=[p[@"cue"] longLongValue],anchor=[p[@"textAnchor"] longLongValue];
    if(!book.length||!isfinite(offset)||offset<0||cue<0||anchor<0){
        if(error)*error=[NSError errorWithDomain:@"Minstrel.ReadingStore" code:SQLITE_MISUSE userInfo:@{NSLocalizedDescriptionKey:@"Invalid position"}];
        return NO;
    }
    // A single replacement inside an explicit transaction works with iOS 8 SQLite.
    if(sqlite3_exec(_db,"BEGIN IMMEDIATE",NULL,NULL,NULL)!=SQLITE_OK){
        if(error)*error=RBDBError(_db,@"Begin position transaction");return NO;
    }
    const char *sql="INSERT OR REPLACE INTO reading_position(book,chapter,fragment,resource,cue,offset,text_anchor,updated) VALUES(?,?,?,?,?,?,?,?)";
    sqlite3_stmt *stmt=NULL;
    int rc=sqlite3_prepare_v2(_db,sql,-1,&stmt,NULL);
    BOOL bound=rc==SQLITE_OK&&RBDBBind(stmt,1,book)&&RBDBBind(stmt,2,p[@"chapter"])&&RBDBBind(stmt,3,p[@"fragment"])&&RBDBBind(stmt,4,p[@"resource"])&&
        sqlite3_bind_int64(stmt,5,cue)==SQLITE_OK&&sqlite3_bind_double(stmt,6,offset)==SQLITE_OK&&sqlite3_bind_int64(stmt,7,anchor)==SQLITE_OK&&sqlite3_bind_double(stmt,8,[NSDate date].timeIntervalSince1970)==SQLITE_OK;
    BOOL ok=bound&&sqlite3_step(stmt)==SQLITE_DONE;
    NSError *failure=ok?nil:RBDBError(_db,@"Write reading position");
    sqlite3_finalize(stmt);
    if(ok&&sqlite3_exec(_db,"COMMIT",NULL,NULL,NULL)!=SQLITE_OK){ok=NO;failure=RBDBError(_db,@"Commit position");}
    if(!ok){sqlite3_exec(_db,"ROLLBACK",NULL,NULL,NULL);if(error)*error=failure;}
    return ok;
}
@end
