#import "RBStudyStore.h"
#import "RBStudySQL.h"
#import "RBAnnotationUI.h"
#import "RBLocalization.h"
#import <sqlite3.h>
#import <math.h>

static void RBStudyError(NSError **error,NSString *message) {
    if(error)*error=[NSError errorWithDomain:@"Minstrel.Study" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
}
static BOOL RBStringOK(id value,NSUInteger limit,BOOL optional) {
    return [value isKindOfClass:[NSString class]]&&([value length]||optional)&&[value length]<=limit&&
        [value UTF8String]&&strlen([value UTF8String])==[value lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
}
static BOOL RBIntegerOK(id value,double max) {
    if(![value isKindOfClass:[NSNumber class]]||CFGetTypeID((__bridge CFTypeRef)value)==CFBooleanGetTypeID())return NO;
    double x=[value doubleValue];
    return isfinite(x)&&x>=0&&x<=max&&x==floor(x);
}
static NSString *RBPrimaryLanguage(NSString *language) {
    NSString *code=[[[language componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"_-"]] firstObject] lowercaseString];
    if(code.length<2||code.length>3)return @"en";
    for(NSUInteger i=0;i<code.length;i++)if([code characterAtIndex:i]<'a'||[code characterAtIndex:i]>'z')return @"en";
    return code;
}
NSURL *RBStudyQuery(NSString *term,BOOL wikipedia,NSString *language) {
    if(!RBStringOK(term,128,NO))return nil;
    NSString *prefix=wikipedia?[NSString stringWithFormat:@"https://%@.wikipedia.org/wiki/Special:Search?search=",RBPrimaryLanguage(language)]:
        @"https://www.google.com/search?q=";
    NSData *utf8=[term dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *p=utf8.bytes;
    NSMutableString *encoded=[prefix mutableCopy];
    for(NSUInteger n=0;n<utf8.length;n++){
        unsigned char c=p[n];
        if((c>='a'&&c<='z')||(c>='A'&&c<='Z')||(c>='0'&&c<='9')||strchr("-._~",c))
            [encoded appendFormat:@"%c",c];
        else [encoded appendFormat:@"%%%02X",(unsigned)c];
    }
    return [NSURL URLWithString:encoded];
}
// Stable across SQLite row renumbering and changes to a personal note or label.
// Length-prefix both variable text fields instead of using a separator that
// may occur in a valid path or quote. IDs are always recomputed at import.
NSString *RBStudyID(NSDictionary *record) {
    NSString *chapter=record[@"chapter"],*quote=record[@"quote"];
    return RBAnnotationFingerprint([NSString stringWithFormat:@"%@/%lu/%@/%lu/%@/%@/%@",
        record[@"kind"],(unsigned long)chapter.length,chapter,(unsigned long)quote.length,quote,record[@"start"],record[@"fingerprint"]?:@""]);
}
static NSDictionary *RBStudyRecord(NSDictionary *source,BOOL legacy) {
    if(![source isKindOfClass:[NSDictionary class]])return nil;
    NSString *kind=legacy?@"highlight":source[@"kind"];
    BOOL word=[kind isEqual:@"word"],bookmark=[kind isEqual:@"bookmark"];
    if(!word&&!bookmark&&![kind isEqual:@"highlight"])return nil;
    NSDictionary *location=legacy?source[@"location"]:source;
    if(![location isKindOfClass:[NSDictionary class]])return nil;
    NSString *chapter=source[@"chapter"],*quote=source[@"quote"],*label=source[@"label"]?:@"";
    NSNumber *start=location[@"start"];
    if(!RBStringOK(chapter,4096,NO)||!RBStringOK(quote,RBAnnotationTextLimit,NO)||!RBStringOK(label,80,YES)||
       !RBIntegerOK(start,INT32_MAX-quote.length))return nil;
    if(legacy&&(![location[@"encoding"] isEqual:@"UTF-16LE"]||!RBIntegerOK(location[@"length"],RBAnnotationTextLimit)||
        [location[@"length"] unsignedIntegerValue]!=quote.length))return nil;
    NSMutableDictionary *r=[@{@"kind":kind,@"chapter":chapter,@"quote":quote,@"start":@([start unsignedIntegerValue]),@"label":label} mutableCopy];
    if(!bookmark){
        NSString *fingerprint=legacy?location[@"chapterTextSHA256"]:source[@"fingerprint"];
        if(!RBStringOK(fingerprint,64,NO)||fingerprint.length!=64||
           strspn(fingerprint.UTF8String,"0123456789abcdef")!=64||!RBStringOK(source[@"note"],RBAnnotationNoteLimit,YES))return nil;
        r[@"fingerprint"]=fingerprint;r[@"note"]=source[@"note"];
    }
    if(word){
        if(!RBStringOK(source[@"term"],128,NO)||!RBStringOK(source[@"language"],32,NO)||
           !RBStringOK(source[@"context"],1024,NO)||!RBIntegerOK(source[@"reviewed"],32503680000.))return nil;
        for(NSString *key in @[@"term",@"language",@"context",@"reviewed"])r[key]=source[key];
    }
    r[@"id"]=RBStudyID(r);
    return r;
}
NSArray *RBStudyParse(NSDictionary *snapshot,NSError **error) {
    if(![snapshot isKindOfClass:[NSDictionary class]])snapshot=nil;
    BOOL legacy=[snapshot[@"format"] isEqual:@"Minstrel Text annotations"]&&[snapshot[@"version"] isEqual:@1];
    BOOL current=[snapshot[@"format"] isEqual:@"Minstrel Text study"]&&[snapshot[@"version"] isEqual:@2];
    NSArray *rows=snapshot[legacy?@"annotations":@"records"];
    if((legacy||current)&&RBIntegerOK(snapshot[@"version"],2)&&[rows isKindOfClass:[NSArray class]]&&rows.count<=RBStudyEntryLimit){
        NSMutableArray *out=[NSMutableArray array];
        for(id value in rows){
            NSDictionary *r=RBStudyRecord(value,legacy);
            if(!r)break;
            [out addObject:r];
        }
        if(out.count==rows.count)return out;
    }
    RBStudyError(error,RBL(@"Invalid study file. Use a Minstrel Text export with up to 3,000 records."));
    return nil;
}
NSDictionary *RBStudyWord(NSString *term,NSString *language,NSString *chapter,NSString *text,NSRange range) {
    if(!term||!chapter||![RBLookupTerm(text,range) isEqual:term])return nil;
    NSUInteger start=range.location-MIN(range.location,(NSUInteger)100);
    NSUInteger end=NSMaxRange(range)+MIN(text.length-NSMaxRange(range),(NSUInteger)100);
    NSString *context=[text substringWithRange:[text rangeOfComposedCharacterSequencesForRange:NSMakeRange(start,end-start)]];
    return RBStudyRecord(@{@"kind":@"word",@"term":term,@"language":language?:@"und",@"context":context,@"chapter":chapter,
        @"quote":[text substringWithRange:range],@"start":@(range.location),@"fingerprint":RBAnnotationFingerprint(text),
        @"note":@"",@"reviewed":@0},NO);
}
BOOL RBStudyLocated(NSDictionary *record,NSDictionary *chapter) {
    NSUInteger start=[record[@"start"] unsignedIntegerValue];
    NSString *quote=record[@"quote"];
    if([record[@"kind"] isEqual:@"bookmark"]){
        NSString *text=[chapter[@"text"] string];
        if(start>=text.length)return NO;
        NSRange actual=[text rangeOfComposedCharacterSequencesForRange:NSMakeRange(start,MIN((NSUInteger)80,text.length-start))];
        return actual.location==start&&RBAnnotationMatches(text,actual,quote);
    }
    NSString *text=chapter[@"studyText"]?:RBAnnotationText(chapter);
    return RBAnnotationMatches(text,NSMakeRange(start,quote.length),quote)&&
        [(chapter[@"studySHA"]?:RBAnnotationFingerprint(text)) isEqual:record[@"fingerprint"]];
}
NSString *RBStudyParagraph(NSDictionary *item) {
    NSMutableArray *lines=[NSMutableArray array];
    if(item[@"term"]){
        [lines addObject:[NSString stringWithFormat:@"%@ (%@)",item[@"term"],item[@"language"]]];
        [lines addObject:item[@"context"]];
        if([item[@"reviewed"] doubleValue]>0)[lines addObject:[NSString stringWithFormat:@"%@ %@",RBL(@"Reviewed"),
            [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:[item[@"reviewed"] doubleValue]]
               dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterNoStyle]]];
    }else [lines addObject:item[@"quote"]];
    if([item[@"note"] length])[lines addObject:item[@"note"]];
    if([item[@"label"] length])[lines addObject:[@"# " stringByAppendingString:item[@"label"]]];
    [lines addObject:[NSString stringWithFormat:@"%@ · %@ + %@",item[@"kind"],item[@"chapter"],item[@"start"]]];
    return [lines componentsJoinedByString:@"\n"];
}
NSString *RBStudyText(NSDictionary *snapshot) {
    NSMutableArray *lines=[NSMutableArray arrayWithObject:snapshot[@"book"][@"title"]?:@""];
    for(NSDictionary *item in snapshot[@"records"])[lines addObject:RBStudyParagraph(item)];
    return [lines componentsJoinedByString:@"\n\n"];
}

// The v5 store remains authoritative for marks. Only labels and words are
// durable here. A pending label is an intent, never a copy of a legacy note.
// Recovery promotes it iff the matching immutable mark exists in v5.
@implementation RBStudyStore {
    sqlite3 *_db;
}
+ (instancetype)open {
    NSString *dir=[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,NSUserDomainMask,YES) firstObject];
    if(!dir||![[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil])return nil;
    return [[self alloc] initWithPath:[dir stringByAppendingPathComponent:@"MinstrelStudy-v1.sqlite"]];
}
- (instancetype)initWithPath:(NSString *)path {
    if((self=[super init])){
        if(sqlite3_open_v2(path.fileSystemRepresentation,&_db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE,NULL)!=SQLITE_OK)return nil;
        sqlite3_stmt *s=NULL;
        int version=-1;
        if(sqlite3_prepare_v2(_db,"PRAGMA user_version",-1,&s,NULL)==SQLITE_OK&&sqlite3_step(s)==SQLITE_ROW)
            version=sqlite3_column_int(s,0);
        sqlite3_finalize(s);
        if(version==0){
            if(sqlite3_exec(_db,RB_STUDY_CREATE,NULL,NULL,NULL)!=SQLITE_OK)return nil;
        }else if(version!=1)return nil;
    }
    return self;
}
- (void)dealloc {if(_db)sqlite3_close(_db);}
- (BOOL)put:(NSDictionary *)record kind:(NSString *)kind book:(NSString *)book {
    NSString *identifier=record[@"id"];
    if(!book.length||identifier.length!=64)return NO;
    NSData *data=[NSJSONSerialization dataWithJSONObject:record options:0 error:nil];
    if(!data.length||data.length>64*1024)return NO;
    sqlite3_stmt *s=NULL;
    BOOL add=[kind isEqual:@"newWord"];
    const char *sql=add?RB_STUDY_NEW_WORD:
        RB_STUDY_PUT;
    if(add)kind=@"word";
    BOOL ok=sqlite3_prepare_v2(_db,sql,-1,&s,NULL)==SQLITE_OK&&
        sqlite3_bind_text(s,1,book.UTF8String,-1,SQLITE_TRANSIENT)==SQLITE_OK&&
        sqlite3_bind_text(s,2,identifier.UTF8String,-1,SQLITE_TRANSIENT)==SQLITE_OK&&
        sqlite3_bind_text(s,3,kind.UTF8String,-1,SQLITE_TRANSIENT)==SQLITE_OK&&
        sqlite3_bind_blob(s,4,data.bytes,(int)data.length,SQLITE_TRANSIENT)==SQLITE_OK&&sqlite3_step(s)==SQLITE_DONE&&sqlite3_changes(_db)==1;
    sqlite3_finalize(s);
    return ok;
}
- (BOOL)remove:(NSString *)identifier book:(NSString *)book {
    sqlite3_stmt *s=NULL;
    BOOL ok=sqlite3_prepare_v2(_db,RB_STUDY_REMOVE,-1,&s,NULL)==SQLITE_OK&&
        sqlite3_bind_text(s,1,book.UTF8String,-1,SQLITE_TRANSIENT)==SQLITE_OK&&
        sqlite3_bind_text(s,2,identifier.UTF8String,-1,SQLITE_TRANSIENT)==SQLITE_OK&&sqlite3_step(s)==SQLITE_DONE;
    sqlite3_finalize(s);
    return ok;
}
- (NSDictionary *)snapshot:(RBReadingStore *)store book:(NSString *)book title:(NSString *)title error:(NSError **)error {
    NSArray *annotations=[store annotationsForBook:book error:error];
    if(!annotations)return nil;
    NSArray *bookmarks=[store bookmarksForBook:book error:error];
    if(!bookmarks)return nil;
    NSMutableArray *records=[NSMutableArray array];
    NSMutableDictionary *marks=[NSMutableDictionary dictionary];
    for(NSDictionary *item in [annotations arrayByAddingObjectsFromArray:bookmarks]){
        BOOL bookmark=item[@"excerpt"]!=nil;
        NSMutableDictionary *r=[item mutableCopy];
        r[@"kind"]=bookmark?@"bookmark":@"highlight";r[@"label"]=@"";
        if(bookmark){
            r[@"start"]=item[@"textAnchor"];r[@"quote"]=item[@"excerpt"];
            [r removeObjectsForKeys:@[@"textAnchor",@"excerpt",@"created"]];
        }else [r removeObjectForKey:@"span"];
        r[@"id"]=RBStudyID(r);marks[r[@"id"]]=r;
        [records addObject:r];
    }
    NSMutableArray *recover=[NSMutableArray array],*deleting=[NSMutableArray array],*restored=[NSMutableArray array];
    sqlite3_stmt *s=NULL;
    BOOL ok=sqlite3_prepare_v2(_db,RB_STUDY_LIST,-1,&s,NULL)==SQLITE_OK&&
        sqlite3_bind_text(s,1,book.UTF8String,-1,SQLITE_TRANSIENT)==SQLITE_OK;
    int rc=SQLITE_ERROR;
    while(ok&&(rc=sqlite3_step(s))==SQLITE_ROW){
        @autoreleasepool {
            NSString *key=[NSString stringWithUTF8String:(const char *)sqlite3_column_text(s,0)];
            NSString *kind=[NSString stringWithUTF8String:(const char *)sqlite3_column_text(s,1)];
            int size=sqlite3_column_bytes(s,2);
            if(!key||!kind||size<1||size>64*1024){ok=NO;break;}
            NSData *data=[NSData dataWithBytes:sqlite3_column_blob(s,2) length:(NSUInteger)size];
            NSDictionary *r=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if(![r isKindOfClass:[NSDictionary class]]||![r[@"id"] isEqual:key]){ok=NO;break;}
            if([kind isEqual:@"word"]){
                NSDictionary *word=RBStudyRecord(r,NO);
                if(![word[@"kind"] isEqual:@"word"]||![word[@"id"] isEqual:key]){ok=NO;break;}
                [records addObject:word];
            }else{
                if(!RBStringOK(r[@"label"],80,YES)){ok=NO;break;}
                if(marks[key])marks[key][@"label"]=r[@"label"];
                if([kind isEqual:@"pending"])[recover addObject:r];
                if([kind isEqual:@"deleting"])[deleting addObject:r];
                if([kind isEqual:@"deleted"]&&marks[key])[restored addObject:key];
            }
        }
    }
    sqlite3_finalize(s);
    if(!ok||rc!=SQLITE_DONE){RBStudyError(error,RBL(@"Could not read the study database."));return nil;}
    for(NSDictionary *r in recover){
        if(marks[r[@"id"]])[self put:r kind:@"label" book:book];
        else [self remove:r[@"id"] book:book];
    }
    for(NSDictionary *r in deleting){
        if(marks[r[@"id"]])[self put:r kind:@"label" book:book];
        else [self put:@{@"id":r[@"id"],@"label":@""} kind:@"deleted" book:book];
    }
    for(NSString *key in restored)[self remove:key book:book];
    return @{@"format":@"Minstrel Text study",@"version":@2,@"book":@{@"title":title?:@""},@"records":records};
}
- (BOOL)deleteWord:(NSString *)identifier book:(NSString *)book {
    // Replace the word and its private context with an ID in one commit.
    if(!book.length||identifier.length!=64)return NO;
    NSData *payload=[NSJSONSerialization dataWithJSONObject:@{@"id":identifier,@"label":@""} options:0 error:nil];
    sqlite3_stmt *s=NULL;
    BOOL ok=payload&&sqlite3_prepare_v2(_db,RB_STUDY_DELETE_WORD,-1,&s,NULL)==SQLITE_OK&&
        sqlite3_bind_blob(s,1,payload.bytes,(int)payload.length,SQLITE_TRANSIENT)==SQLITE_OK&&
        sqlite3_bind_text(s,2,book.UTF8String,-1,SQLITE_TRANSIENT)==SQLITE_OK&&
        sqlite3_bind_text(s,3,identifier.UTF8String,-1,SQLITE_TRANSIENT)==SQLITE_OK&&sqlite3_step(s)==SQLITE_DONE&&sqlite3_changes(_db)==1;
    sqlite3_finalize(s);return ok;
}
- (NSArray *)deletedForBook:(NSString *)book snapshot:(NSDictionary *)study {
    if(!book.length||![study[@"records"] isKindOfClass:[NSArray class]])return nil;
    NSSet *live=[NSSet setWithArray:[study[@"records"] valueForKey:@"id"]];
    NSMutableArray *deleted=[NSMutableArray array];
    sqlite3_stmt *s=NULL;
    BOOL ok=sqlite3_prepare_v2(_db,RB_STUDY_DELETED,-1,&s,NULL)==SQLITE_OK&&
        sqlite3_bind_text(s,1,book.UTF8String,-1,SQLITE_TRANSIENT)==SQLITE_OK;
    int rc=SQLITE_ERROR;
    while(ok&&(rc=sqlite3_step(s))==SQLITE_ROW){
        NSString *identifier=[NSString stringWithUTF8String:(const char *)sqlite3_column_text(s,0)];
        if(identifier.length!=64){ok=NO;break;}
        if(![live containsObject:identifier])[deleted addObject:identifier];
    }
    sqlite3_finalize(s);
    return ok&&rc==SQLITE_DONE?deleted:nil;
}
- (BOOL)deleteMark:(NSDictionary *)legacy store:(RBReadingStore *)store book:(NSString *)book error:(NSError **)error {
    BOOL bookmark=legacy[@"excerpt"]!=nil;
    NSDictionary *snapshot=[self snapshot:store book:book title:@"" error:error];
    if(!snapshot)return NO;
    NSMutableDictionary *r=[legacy mutableCopy];
    r[@"kind"]=bookmark?@"bookmark":@"highlight";
    if(bookmark){r[@"start"]=legacy[@"textAnchor"];r[@"quote"]=legacy[@"excerpt"];}
    NSString *key=RBStudyID(r);
    NSDictionary *match=nil;
    for(NSDictionary *mark in snapshot[@"records"])if([mark[@"id"] isEqual:key]){match=mark;break;}
    if(!match){RBStudyError(error,RBL(@"The saved passage has changed. Reopen the list."));return NO;}
    NSDictionary *intent=@{@"id":key,@"label":match[@"label"]};
    if(![self put:intent kind:@"deleting" book:book]){
        RBStudyError(error,RBL(@"Could not record this deletion. The saved passage was kept."));return NO;
    }
    BOOL ok=bookmark?[store deleteBookmarkForBook:book chapter:legacy[@"chapter"] anchor:[legacy[@"textAnchor"] integerValue] error:error]:
        [store changeAnnotation:legacy[@"id"] book:book note:nil error:error];
    if(ok)[self put:@{@"id":key,@"label":@""} kind:@"deleted" book:book];
    else [self put:intent kind:@"label" book:book];
    return ok;
}
- (BOOL)insertVerified:(NSDictionary *)record rendered:(NSDictionary *)chapter book:(NSString *)book
                 store:(RBReadingStore *)store error:(NSError **)error {
    if(!RBStudyLocated(record,chapter))return NO;
    if([record[@"kind"] isEqual:@"word"])return [self put:record kind:@"newWord" book:book];
    NSString *path=record[@"chapter"],*quote=record[@"quote"];
    NSUInteger start=[record[@"start"] unsignedIntegerValue];
    NSDictionary *intent=@{@"id":record[@"id"],@"label":record[@"label"]};
    if(![self put:intent kind:@"pending" book:book])return NO;
    BOOL inserted;
    if([record[@"kind"] isEqual:@"bookmark"])
        inserted=[store addBookmarkForBook:book chapter:path anchor:(NSInteger)start excerpt:quote error:error]!=nil;
    else inserted=[store addAnnotationForBook:book chapter:path text:(chapter[@"studyText"]?:RBAnnotationText(chapter)) range:NSMakeRange(start,quote.length)
        quote:quote note:record[@"note"] error:error];
    if(inserted)[self put:intent kind:@"label" book:book];
    else [self remove:record[@"id"] book:book];
    return inserted;
}
@end

NSDictionary *RBStudySnapshot(RBReadingStore *store,NSString *book,NSString *title,NSError **error) {
    RBStudyStore *db=[RBStudyStore open];
    if(!db)RBStudyError(error,RBL(@"Could not open the study database."));
    return [db snapshot:store book:book title:title error:error];
}
BOOL RBStudyDeleteMark(RBReadingStore *store,NSString *book,NSDictionary *legacyRecord,NSError **error) {
    RBStudyStore *db=[RBStudyStore open];
    if(!db)RBStudyError(error,RBL(@"Could not open the study database."));
    return [db deleteMark:legacyRecord store:store book:book error:error];
}
NSArray *RBStudyDeleted(NSString *book,NSDictionary *study) {
    return [[RBStudyStore open] deletedForBook:book snapshot:study];
}
