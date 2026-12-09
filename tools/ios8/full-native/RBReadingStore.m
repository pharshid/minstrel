#import "RBReadingStore.h"
#import "RBBookIdentity.h"
#import "RBReadingPositionCoordinator.h"
#import <sqlite3.h>
#import <math.h>
#import "RBBookmarkSQL.h"
#import "RBAnnotationSQL.h"
#import <CommonCrypto/CommonDigest.h>

NSString * const RBAnnotationsDidChangeNotification=@"RBAnnotationsDidChange";

static NSError *RBDBError(sqlite3 *db,NSString *operation) {
    const char *reason=db?sqlite3_errmsg(db):"database unavailable";
    return [NSError errorWithDomain:@"Minstrel.ReadingStore" code:db?sqlite3_errcode(db):SQLITE_ERROR userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"%@: %s",operation,reason]}];
}
static BOOL RBDBBind(sqlite3_stmt *stmt,int index,NSString *value) {
    return [value isKindOfClass:[NSString class]]&&sqlite3_bind_text(stmt,index,value.UTF8String,-1,SQLITE_TRANSIENT)==SQLITE_OK;
}
static NSString *RBDBText(sqlite3_stmt *stmt,int column) {
    const unsigned char *value=sqlite3_column_text(stmt,column);
    return value?([[NSString alloc] initWithUTF8String:(const char *)value]?:@""):@"";
}
static BOOL RBDBMigratePositions(sqlite3 *db,NSError **error) {
    NSMutableSet *columns=[NSMutableSet set];sqlite3_stmt *stmt=NULL;
    int rc=sqlite3_prepare_v2(db,"PRAGMA table_info(reading_position)",-1,&stmt,NULL);
    if(rc==SQLITE_OK)while((rc=sqlite3_step(stmt))==SQLITE_ROW)[columns addObject:RBDBText(stmt,1)];
    sqlite3_finalize(stmt);
    if(rc!=SQLITE_DONE){if(error)*error=RBDBError(db,@"Inspect reading database");return NO;}
    BOOL addChapter=![columns containsObject:@"listening_chapter"],addAnchor=![columns containsObject:@"listening_text_anchor"];
    BOOL addFollow=![columns containsObject:@"follow_playback"],addMode=![columns containsObject:@"resume_mode"];
    if(!addChapter&&!addAnchor&&!addFollow&&!addMode)return YES;
    if(sqlite3_exec(db,"BEGIN IMMEDIATE",NULL,NULL,NULL)!=SQLITE_OK){if(error)*error=RBDBError(db,@"Begin reading database migration");return NO;}
    BOOL ok=YES;
    if(addChapter)ok=sqlite3_exec(db,"ALTER TABLE reading_position ADD COLUMN listening_chapter TEXT NOT NULL DEFAULT ''",NULL,NULL,NULL)==SQLITE_OK;
    if(ok&&addAnchor)ok=sqlite3_exec(db,"ALTER TABLE reading_position ADD COLUMN listening_text_anchor INTEGER NOT NULL DEFAULT 0",NULL,NULL,NULL)==SQLITE_OK;
    if(ok&&addFollow)ok=sqlite3_exec(db,"ALTER TABLE reading_position ADD COLUMN follow_playback INTEGER NOT NULL DEFAULT 1",NULL,NULL,NULL)==SQLITE_OK;
    if(ok&&addMode)ok=sqlite3_exec(db,"ALTER TABLE reading_position ADD COLUMN resume_mode TEXT NOT NULL DEFAULT 'reading'",NULL,NULL,NULL)==SQLITE_OK;
    // Populate each new column only once. Reopening must never copy the reading
    // chapter over a subsequently independent listening chapter.
    if(ok&&addChapter)ok=sqlite3_exec(db,"UPDATE reading_position SET listening_chapter=chapter WHERE resource<>''",NULL,NULL,NULL)==SQLITE_OK;
    if(ok&&addAnchor)ok=sqlite3_exec(db,"UPDATE reading_position SET listening_text_anchor=text_anchor WHERE resource<>''",NULL,NULL,NULL)==SQLITE_OK;
    if(ok)ok=sqlite3_exec(db,"PRAGMA user_version=2",NULL,NULL,NULL)==SQLITE_OK;
    if(ok)ok=sqlite3_exec(db,"COMMIT",NULL,NULL,NULL)==SQLITE_OK;
    if(!ok){NSError *failure=RBDBError(db,@"Migrate independent reading positions");sqlite3_exec(db,"ROLLBACK",NULL,NULL,NULL);if(error)*error=failure;}
    return ok;
}
// Migrate the durable key only, retaining the original rows for recovery.
static BOOL RBDBMigrateStableKeys(sqlite3 *db,NSError **error) {
    sqlite3_stmt *version=NULL;
    int rc=sqlite3_prepare_v2(db,"PRAGMA user_version",-1,&version,NULL);
    if(rc==SQLITE_OK)rc=sqlite3_step(version);
    int current=rc==SQLITE_ROW?sqlite3_column_int(version,0):-1;
    sqlite3_finalize(version);
    if(current<0){if(error)*error=RBDBError(db,@"Read identity schema version");return NO;}
    if(current>=3)return YES;
    if(sqlite3_exec(db,"BEGIN IMMEDIATE",NULL,NULL,NULL)!=SQLITE_OK){
        if(error)*error=RBDBError(db,@"Begin durable identity migration");return NO;
    }
    NSMutableDictionary *sources=[NSMutableDictionary dictionary];
    sqlite3_stmt *scan=NULL;
    rc=sqlite3_prepare_v2(db,"SELECT book FROM reading_position ORDER BY updated DESC, book ASC",-1,&scan,NULL);
    if(rc==SQLITE_OK)while((rc=sqlite3_step(scan))==SQLITE_ROW){
        NSString *old=RBDBText(scan,0),*stable=RBStableBookKey(old);
        if(![stable isEqual:old]&&!sources[stable])sources[stable]=old;
    }
    sqlite3_finalize(scan);BOOL ok=rc==SQLITE_DONE;
    // Keep an existing durable record, otherwise copy the most recent
    // legacy snapshot without changing its saved timestamp or offsets.
    const char *sql="INSERT OR IGNORE INTO reading_position(book,chapter,fragment,resource,cue,offset,text_anchor,updated,listening_chapter,listening_text_anchor,follow_playback,resume_mode) SELECT ?,chapter,fragment,resource,cue,offset,text_anchor,updated,listening_chapter,listening_text_anchor,follow_playback,resume_mode FROM reading_position WHERE book=?";
    sqlite3_stmt *copy=NULL;
    if(ok)ok=sqlite3_prepare_v2(db,sql,-1,&copy,NULL)==SQLITE_OK;
    for(NSString *stable in sources){
        if(!ok)break;
        sqlite3_reset(copy);sqlite3_clear_bindings(copy);
        ok=RBDBBind(copy,1,stable)&&RBDBBind(copy,2,sources[stable])&&sqlite3_step(copy)==SQLITE_DONE;
    }
    sqlite3_finalize(copy);
    if(ok)ok=sqlite3_exec(db,"PRAGMA user_version=3",NULL,NULL,NULL)==SQLITE_OK;
    if(ok)ok=sqlite3_exec(db,"COMMIT",NULL,NULL,NULL)==SQLITE_OK;
    if(!ok){NSError *failure=RBDBError(db,@"Migrate durable book identities");sqlite3_exec(db,"ROLLBACK",NULL,NULL,NULL);if(error)*error=failure;}
    return ok;
}
static BOOL RBBookmarkString(NSString *value) {
    return [value isKindOfClass:[NSString class]] && value.length &&
        strlen(value.UTF8String ?: "") == [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
}
static BOOL RBBookmarkInvalid(NSError **error) {
    if(error)*error=[NSError errorWithDomain:@"Minstrel.ReadingStore" code:SQLITE_MISUSE
        userInfo:@{NSLocalizedDescriptionKey:@"Invalid bookmark location or text"}];
    return NO;
}
static NSDictionary *RBBookmarkRow(sqlite3_stmt *stmt) {
    return @{@"id":@(sqlite3_column_int64(stmt,0)), @"chapter":RBDBText(stmt,1),
        @"textAnchor":@(sqlite3_column_int64(stmt,2)), @"excerpt":RBDBText(stmt,3),
        @"created":@(sqlite3_column_double(stmt,4))};
}
static BOOL RBBookmarkLocation(sqlite3_stmt *stmt,NSString *book,NSString *chapter,NSInteger anchor) {
    return RBDBBind(stmt,1,book) && RBDBBind(stmt,2,chapter) && sqlite3_bind_int64(stmt,3,anchor)==SQLITE_OK;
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
    sqlite3_stmt *version=NULL;
    int rc=sqlite3_prepare_v2(_db,"PRAGMA user_version",-1,&version,NULL);
    if(rc==SQLITE_OK)rc=sqlite3_step(version);
    int current=rc==SQLITE_ROW?sqlite3_column_int(version,0):-1;
    sqlite3_finalize(version);
    if(current<0 || current>5){
        if(error)*error=[NSError errorWithDomain:@"Minstrel.ReadingStore" code:SQLITE_SCHEMA
            userInfo:@{NSLocalizedDescriptionKey:@"Unreadable or unsupported reading database version"}];
        return nil;
    }
    const char *schema="PRAGMA journal_mode=DELETE; PRAGMA synchronous=FULL;"
      "CREATE TABLE IF NOT EXISTS reading_position ("
      "book TEXT PRIMARY KEY NOT NULL, chapter TEXT NOT NULL,"
      "fragment TEXT NOT NULL, resource TEXT NOT NULL, cue INTEGER NOT NULL,"
      "offset REAL NOT NULL, text_anchor INTEGER NOT NULL, updated REAL NOT NULL);";
    if(sqlite3_exec(_db,schema,NULL,NULL,NULL)!=SQLITE_OK){
        if(error)*error=RBDBError(_db,@"Initialize reading database");return nil;
    }
    if(!RBDBMigratePositions(_db,error)||!RBDBMigrateStableKeys(_db,error))return nil;
    if(current<4 && sqlite3_exec(_db,RB_BOOKMARK_MIGRATION,NULL,NULL,NULL)!=SQLITE_OK){
        NSError *failure=RBDBError(_db,@"Migrate bookmarks");
        if(!sqlite3_get_autocommit(_db))sqlite3_exec(_db,"ROLLBACK",NULL,NULL,NULL);
        if(error)*error=failure;
        return nil;
    }
    if(current<5 && sqlite3_exec(_db,RB_ANNOTATION_MIGRATION,NULL,NULL,NULL)!=SQLITE_OK){
        if(error)*error=RBDBError(_db,@"Migrate user annotations");
        if(!sqlite3_get_autocommit(_db))sqlite3_exec(_db,"ROLLBACK",NULL,NULL,NULL);
        return nil;
    }
    return self;
}
- (void)dealloc { if(_db)sqlite3_close(_db); }
- (NSDictionary *)positionForBook:(NSString *)book error:(NSError **)error {
    sqlite3_stmt *stmt=NULL;NSDictionary *position=nil;
    const char *sql="SELECT chapter, fragment, resource, cue, offset, text_anchor, listening_chapter, listening_text_anchor, follow_playback, resume_mode FROM reading_position WHERE book=?";
    int rc=sqlite3_prepare_v2(_db,sql,-1,&stmt,NULL);
    if(rc==SQLITE_OK&&RBDBBind(stmt,1,book)){
        rc=sqlite3_step(stmt);
        if(rc==SQLITE_ROW)position=RBValidatedReadingPosition(@{@"chapter":RBDBText(stmt,0),@"fragment":RBDBText(stmt,1),@"resource":RBDBText(stmt,2),@"cue":@(sqlite3_column_int64(stmt,3)),@"offset":@(sqlite3_column_double(stmt,4)),@"textAnchor":@(sqlite3_column_int64(stmt,5)),@"listeningChapter":RBDBText(stmt,6),@"listeningTextAnchor":@(sqlite3_column_int64(stmt,7)),@"followPlayback":@(sqlite3_column_int(stmt,8)!=0),@"resumeMode":RBDBText(stmt,9)},error);
    }else if(rc==SQLITE_OK)rc=SQLITE_MISUSE;
    if(rc!=SQLITE_ROW&&rc!=SQLITE_DONE&&error)*error=RBDBError(_db,@"Read position");
    sqlite3_finalize(stmt);return position;
}
- (NSDictionary *)libraryActivitiesForBooks:(NSArray *)books error:(NSError **)error {
    // One prepared indexed lookup per discovered identity, with no writes to the
    // ordinary database. Unknown or invalid positions are not progress claims.
    NSMutableDictionary *result=[NSMutableDictionary dictionary];
    sqlite3_stmt *stmt=NULL;
    const char *sql="SELECT chapter, fragment, resource, cue, offset, text_anchor, listening_chapter, listening_text_anchor, follow_playback, resume_mode, updated FROM reading_position WHERE book=?";
    int rc=sqlite3_prepare_v2(_db,sql,-1,&stmt,NULL);
    if(rc!=SQLITE_OK){if(error)*error=RBDBError(_db,@"Read catalog activities");return nil;}
    BOOL ok=YES;
    for(NSString *book in books){
        sqlite3_reset(stmt);sqlite3_clear_bindings(stmt);
        if(!RBDBBind(stmt,1,book)){ok=NO;break;}
        rc=sqlite3_step(stmt);
        if(rc==SQLITE_ROW){
            NSDictionary *p=RBValidatedReadingPosition(@{@"chapter":RBDBText(stmt,0),@"fragment":RBDBText(stmt,1),@"resource":RBDBText(stmt,2),@"cue":@(sqlite3_column_int64(stmt,3)),@"offset":@(sqlite3_column_double(stmt,4)),@"textAnchor":@(sqlite3_column_int64(stmt,5)),@"listeningChapter":RBDBText(stmt,6),@"listeningTextAnchor":@(sqlite3_column_int64(stmt,7)),@"followPlayback":@(sqlite3_column_int(stmt,8)!=0),@"resumeMode":RBDBText(stmt,9)},nil);
            double updated=sqlite3_column_double(stmt,10);
            if(p)result[book]=@{@"position":p,@"updated":@(isfinite(updated)?updated:0)};
        }else if(rc!=SQLITE_DONE){ok=NO;break;}
    }
    if(!ok&&error)*error=RBDBError(_db,@"Read catalog activities");
    sqlite3_finalize(stmt);return ok?result:nil;
}
- (BOOL)savePosition:(NSDictionary *)position forBook:(NSString *)book error:(NSError **)error {
    NSDictionary *p=RBValidatedReadingPosition(position,error);
    if(!p)return NO;
    double offset=[p[@"offset"] doubleValue];
    long long cue=[p[@"cue"] longLongValue],anchor=[p[@"textAnchor"] longLongValue];
    if(![book isKindOfClass:[NSString class]]||!book.length||![p[@"chapter"] length]){
        if(error)*error=[NSError errorWithDomain:@"Minstrel.ReadingStore" code:SQLITE_MISUSE userInfo:@{NSLocalizedDescriptionKey:@"Invalid position"}];
        return NO;
    }
    // A single replacement inside an explicit transaction works with iOS 8 SQLite.
    if(sqlite3_exec(_db,"BEGIN IMMEDIATE",NULL,NULL,NULL)!=SQLITE_OK){
        if(error)*error=RBDBError(_db,@"Begin position transaction");return NO;
    }
    const char *sql="INSERT OR REPLACE INTO reading_position(book,chapter,fragment,resource,cue,offset,text_anchor,updated,listening_chapter,listening_text_anchor,follow_playback,resume_mode) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)";
    sqlite3_stmt *stmt=NULL;
    int rc=sqlite3_prepare_v2(_db,sql,-1,&stmt,NULL);
    BOOL bound=rc==SQLITE_OK&&RBDBBind(stmt,1,book)&&RBDBBind(stmt,2,p[@"chapter"])&&RBDBBind(stmt,3,p[@"fragment"])&&RBDBBind(stmt,4,p[@"resource"])&&
        sqlite3_bind_int64(stmt,5,cue)==SQLITE_OK&&sqlite3_bind_double(stmt,6,offset)==SQLITE_OK&&sqlite3_bind_int64(stmt,7,anchor)==SQLITE_OK&&sqlite3_bind_double(stmt,8,[NSDate date].timeIntervalSince1970)==SQLITE_OK&&
        RBDBBind(stmt,9,p[@"listeningChapter"])&&sqlite3_bind_int64(stmt,10,[p[@"listeningTextAnchor"] longLongValue])==SQLITE_OK&&sqlite3_bind_int(stmt,11,[p[@"followPlayback"] boolValue]?1:0)==SQLITE_OK&&RBDBBind(stmt,12,p[@"resumeMode"]);
    BOOL ok=bound&&sqlite3_step(stmt)==SQLITE_DONE;
    NSError *failure=ok?nil:RBDBError(_db,@"Write reading position");
    sqlite3_finalize(stmt);
    if(ok&&sqlite3_exec(_db,"COMMIT",NULL,NULL,NULL)!=SQLITE_OK){ok=NO;failure=RBDBError(_db,@"Commit position");}
    if(!ok){sqlite3_exec(_db,"ROLLBACK",NULL,NULL,NULL);if(error)*error=failure;}
    return ok;
}
- (NSArray *)bookmarksForBook:(NSString *)book error:(NSError **)error {
    if(!RBBookmarkString(book)){RBBookmarkInvalid(error);return nil;}
    NSMutableArray *rows=[NSMutableArray array];
    sqlite3_stmt *stmt=NULL;
    int rc=sqlite3_prepare_v2(_db,RB_BOOKMARK_LIST,-1,&stmt,NULL);
    if(rc==SQLITE_OK && RBDBBind(stmt,1,book))
        while((rc=sqlite3_step(stmt))==SQLITE_ROW)[rows addObject:RBBookmarkRow(stmt)];
    if(rc!=SQLITE_DONE && error)*error=RBDBError(_db,@"List bookmarks");
    sqlite3_finalize(stmt);
    return rc==SQLITE_DONE?rows:nil;
}
- (NSDictionary *)addBookmarkForBook:(NSString *)book chapter:(NSString *)chapter anchor:(NSInteger)anchor excerpt:(NSString *)excerpt error:(NSError **)error {
    if(!RBBookmarkString(book)||!RBBookmarkString(chapter)||!RBBookmarkString(excerpt)||anchor<0){
        RBBookmarkInvalid(error);return nil;
    }
    if(sqlite3_exec(_db,"BEGIN IMMEDIATE",NULL,NULL,NULL)!=SQLITE_OK){
        if(error)*error=RBDBError(_db,@"Begin bookmark save");return nil;
    }
    sqlite3_stmt *find=NULL,*insert=NULL;
    int rc=sqlite3_prepare_v2(_db,RB_BOOKMARK_FIND,-1,&find,NULL);
    if(rc==SQLITE_OK && RBBookmarkLocation(find,book,chapter,anchor))rc=sqlite3_step(find);
    if(rc==SQLITE_DONE){
        rc=sqlite3_prepare_v2(_db,RB_BOOKMARK_INSERT,-1,&insert,NULL);
        if(rc==SQLITE_OK && RBBookmarkLocation(insert,book,chapter,anchor) && RBDBBind(insert,4,excerpt)
            && sqlite3_bind_double(insert,5,[NSDate date].timeIntervalSince1970)==SQLITE_OK)rc=sqlite3_step(insert);
        if(rc==SQLITE_DONE && sqlite3_reset(find)==SQLITE_OK)rc=sqlite3_step(find);
    }
    NSDictionary *row=rc==SQLITE_ROW?RBBookmarkRow(find):nil;
    NSError *failure=row?nil:RBDBError(_db,@"Save bookmark");
    sqlite3_finalize(find);
    sqlite3_finalize(insert);
    if(row && sqlite3_exec(_db,"COMMIT",NULL,NULL,NULL)!=SQLITE_OK)failure=RBDBError(_db,@"Commit bookmark");
    if(failure){
        sqlite3_exec(_db,"ROLLBACK",NULL,NULL,NULL);
        if(error)*error=failure;
        return nil;
    }
    return row;
}
- (BOOL)deleteBookmarkForBook:(NSString *)book chapter:(NSString *)chapter anchor:(NSInteger)anchor error:(NSError **)error {
    if(!RBBookmarkString(book)||!RBBookmarkString(chapter)||anchor<0)return RBBookmarkInvalid(error);
    sqlite3_stmt *stmt=NULL;
    BOOL ok=sqlite3_prepare_v2(_db,RB_BOOKMARK_DELETE,-1,&stmt,NULL)==SQLITE_OK &&
        RBBookmarkLocation(stmt,book,chapter,anchor) && sqlite3_step(stmt)==SQLITE_DONE;
    if(!ok && error)*error=RBDBError(_db,@"Delete bookmark");
    sqlite3_finalize(stmt);
    return ok;
}
BOOL RBAnnotationMatches(NSString *text, NSRange range, NSString *quote) {
    if(![text isKindOfClass:[NSString class]] || ![quote isKindOfClass:[NSString class]] || !range.length || range.location>text.length || range.length>text.length-range.location ||
       quote.length!=range.length)return NO;
    return NSEqualRanges(range,[text rangeOfComposedCharacterSequencesForRange:range]) &&
        [text compare:quote options:NSLiteralSearch range:range]==NSOrderedSame;
}
NSString *RBAnnotationFingerprint(NSString *text) {
    if(![text isKindOfClass:[NSString class]])return nil;
    CC_SHA256_CTX ctx;CC_SHA256_Init(&ctx);
    // Explicit little-endian UTF-16 bytes make the persisted value portable.
    unichar units[512];unsigned char bytes[1024];
    for(NSUInteger pos=0;pos<text.length;){
        NSUInteger count=MIN(text.length-pos,(NSUInteger)512);
        [text getCharacters:units range:NSMakeRange(pos,count)];
        for(NSUInteger i=0;i<count;i++){bytes[2*i]=(unsigned char)(units[i]&255);bytes[2*i+1]=(unsigned char)(units[i]>>8);}
        CC_SHA256_Update(&ctx,bytes,(CC_LONG)(count*2));pos+=count;
    }
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256_Final(digest,&ctx);
    char hex[CC_SHA256_DIGEST_LENGTH*2+1];const char *digits="0123456789abcdef";
    for(NSUInteger i=0;i<sizeof(digest);i++){hex[2*i]=digits[digest[i]>>4];hex[2*i+1]=digits[digest[i]&15];}
    hex[sizeof(hex)-1]=0;return [NSString stringWithUTF8String:hex];
}
NSRange RBStoredAnnotationRange(NSDictionary *record) {
    NSNumber *start=record[@"start"],*span=record[@"span"];
    if(![start isKindOfClass:[NSNumber class]] || ![span isKindOfClass:[NSNumber class]] ||
       start.longLongValue<0 || span.longLongValue<=0 || start.unsignedLongLongValue>NSUIntegerMax ||
       span.unsignedLongLongValue>NSUIntegerMax)return NSMakeRange(NSNotFound,0);
    return NSMakeRange(start.unsignedIntegerValue,span.unsignedIntegerValue);
}
static BOOL RBAnnotationInvalid(NSError **error) {
    if(error)*error=[NSError errorWithDomain:@"Minstrel.ReadingStore" code:SQLITE_MISUSE
        userInfo:@{NSLocalizedDescriptionKey:@"Invalid annotation text or location"}];
    return NO;
}
- (NSArray *)annotationsForBook:(NSString *)book error:(NSError **)error {
    sqlite3_stmt *stmt=NULL;
    if(!RBBookmarkString(book)){RBAnnotationInvalid(error);return nil;}
    int rc=sqlite3_prepare_v2(_db,RB_ANNOTATION_LIST,-1,&stmt,NULL);
    NSMutableArray *rows=[NSMutableArray array];
    if(rc==SQLITE_OK && RBDBBind(stmt,1,book)){
        while((rc=sqlite3_step(stmt))==SQLITE_ROW){
            [rows addObject:@{@"id":@(sqlite3_column_int64(stmt,0)),@"chapter":RBDBText(stmt,1),
                @"start":@(sqlite3_column_int64(stmt,2)),@"span":@(sqlite3_column_int64(stmt,3)),
                @"quote":RBDBText(stmt,4),@"note":RBDBText(stmt,5),@"fingerprint":RBDBText(stmt,6)}];
        }
    }
    if(rc!=SQLITE_DONE && error)*error=RBDBError(_db,@"List user annotations");
    sqlite3_finalize(stmt);
    return rc==SQLITE_DONE?rows:nil;
}
- (BOOL)addAnnotationForBook:(NSString *)book chapter:(NSString *)chapter text:(NSString *)text range:(NSRange)range quote:(NSString *)quote note:(NSString *)note error:(NSError **)error {
    if(!RBBookmarkString(book)||!RBBookmarkString(chapter)||!RBBookmarkString(quote)||quote.length>RBAnnotationTextLimit||
       (!RBBookmarkString(note)&&![note isEqual:@""])||note.length>RBAnnotationNoteLimit||!RBAnnotationMatches(text,range,quote))return RBAnnotationInvalid(error);
    sqlite3_stmt *stmt=NULL;
    BOOL executed=sqlite3_prepare_v2(_db,RB_ANNOTATION_INSERT,-1,&stmt,NULL)==SQLITE_OK &&
        RBDBBind(stmt,1,book)&&RBDBBind(stmt,2,chapter)&&sqlite3_bind_int64(stmt,3,range.location)==SQLITE_OK &&
        sqlite3_bind_int64(stmt,4,range.length)==SQLITE_OK && RBDBBind(stmt,5,quote)&&RBDBBind(stmt,6,note)&&
        RBDBBind(stmt,7,RBAnnotationFingerprint(text))&&sqlite3_step(stmt)==SQLITE_DONE;
    BOOL ok=executed&&sqlite3_changes(_db)==1;
    if(!ok && error){
        if(executed)*error=[NSError errorWithDomain:@"Minstrel.ReadingStore" code:SQLITE_FULL
            userInfo:@{NSLocalizedDescriptionKey:@"This book has 1,000 highlights. Delete one before adding another."}];
        else if(sqlite3_errcode(_db)==SQLITE_CONSTRAINT)*error=[NSError errorWithDomain:@"Minstrel.ReadingStore" code:SQLITE_CONSTRAINT
            userInfo:@{NSLocalizedDescriptionKey:@"This selection already has a highlight. Open it in Notes & Highlights to edit."}];
        else *error=RBDBError(_db,@"Save annotation");
    }
    sqlite3_finalize(stmt);
    if(ok)[[NSNotificationCenter defaultCenter] postNotificationName:RBAnnotationsDidChangeNotification object:self userInfo:@{@"book":book}];
    return ok;
}
- (BOOL)changeAnnotation:(NSNumber *)identifier book:(NSString *)book note:(NSString *)note error:(NSError **)error {
    if(![identifier isKindOfClass:[NSNumber class]]||identifier.longLongValue<=0||!RBBookmarkString(book)||
       (note&&![note isKindOfClass:[NSString class]])||note.length>RBAnnotationNoteLimit||
       (note.length&&!RBBookmarkString(note)))return RBAnnotationInvalid(error);
    sqlite3_stmt *stmt=NULL;
    const char *sql=note?RB_ANNOTATION_UPDATE:RB_ANNOTATION_DELETE;
    BOOL executed=sqlite3_prepare_v2(_db,sql,-1,&stmt,NULL)==SQLITE_OK && RBDBBind(stmt,1,book) &&
        sqlite3_bind_int64(stmt,2,identifier.longLongValue)==SQLITE_OK && (!note||RBDBBind(stmt,3,note)) &&
        sqlite3_step(stmt)==SQLITE_DONE;
    BOOL ok=executed&&sqlite3_changes(_db)==1;
    if(!ok && error)*error=executed?[NSError errorWithDomain:@"Minstrel.ReadingStore" code:SQLITE_NOTFOUND
        userInfo:@{NSLocalizedDescriptionKey:@"This highlight is no longer available for this book"}]:RBDBError(_db,@"Change annotation");
    sqlite3_finalize(stmt);
    if(ok)[[NSNotificationCenter defaultCenter] postNotificationName:RBAnnotationsDidChangeNotification object:self userInfo:@{@"book":book}];
    return ok;
}
@end
