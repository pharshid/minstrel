#import "RBPortableLocation.h"
#import "RBAnnotationUI.h"
#import "RBPublicationModel.h"
#import "RBReadingStore.h"
#import "RBReadingPositionCoordinator.h"
#import "RBArchiveService.h"
#import "RBTextAudit.h"
#import "RBSourceAnchor.h"
#import <CommonCrypto/CommonDigest.h>
#import <sqlite3.h>
#import <math.h>

NSString *RBEditionDigest(NSString *path,NSString *identity) {
    if(!identity||![identity isEqual:RBPublicationFileIdentity(path)])return nil;
    NSInputStream *stream=[NSInputStream inputStreamWithFileAtPath:path];if(!stream)return nil;
    unsigned char bytes[32768],digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256_CTX hash;
    CC_SHA256_Init(&hash);[stream open];NSInteger n;
    while((n=[stream read:bytes maxLength:sizeof(bytes)])>0)CC_SHA256_Update(&hash,bytes,(CC_LONG)n);
    [stream close];
    if(n<0||![identity isEqual:RBPublicationFileIdentity(path)])return nil;
    CC_SHA256_Final(digest,&hash);
    NSMutableString *hex=[NSMutableString string];
    for(NSUInteger i=0;i<sizeof(digest);i++)[hex appendFormat:@"%02x",digest[i]];
    return hex;
}
static NSDictionary *RBPortableText(NSString *text,NSUInteger offset,NSDictionary *ranges) {
    if(!text.length||offset>text.length)return nil;
    NSUInteger a=offset>32?offset-32:0,b=MIN(text.length,offset+48);
    NSRange context=[text rangeOfComposedCharacterSequencesForRange:NSMakeRange(a,b-a)];
    NSString *fragment=@"";NSUInteger length=NSNotFound,delta=0;
    for(NSString *key in ranges){
        NSRange range=[ranges[key] rangeValue];
        if(NSLocationInRange(offset,range)&&(range.length<length||
           (range.length==length&&[key compare:fragment options:NSLiteralSearch]==NSOrderedAscending))){
            length=range.length;fragment=key;delta=offset-range.location;
        }
    }
    return @{@"offset":@(offset),@"encoding":@"UTF-16LE",@"context":[text substringWithRange:context],
        @"contextOffset":@(offset-context.location),@"fragment":fragment,@"fragmentOffset":@(delta),
        @"fingerprint":RBAnnotationFingerprint(text)};
}
NSDictionary *RBPortableLocations(RBTextAudit *publication,RBPublicationModel *model,NSDictionary *position,NSDictionary *rendered) {
    NSDictionary *p=RBValidatedReadingPosition(position,nil);
    if(!p||![model.rootfile isEqual:publication.packagePath])return nil;
    NSString *chapter=p[@"chapter"];
    NSUInteger index=[model occurrenceOfPath:chapter];
    if(index==NSNotFound||[p[@"textAnchor"] unsignedLongLongValue]>NSUIntegerMax)return nil;
    NSUInteger offset=[p[@"textAnchor"] unsignedIntegerValue];
    NSDictionary *text=RBPortableText(RBAnnotationText(rendered),offset,rendered[@"ranges"]);
    if(!text)return nil;
    NSMutableDictionary *reading=[@{@"type":@"text",@"href":chapter,@"occurrence":@(index),@"text":text} mutableCopy];
    NSDictionary *source=RBSourceAnchor(publication,chapter,rendered,offset);
    if(source)reading[@"source"]=source;
    NSMutableDictionary *locators=[@{@"version":@1,@"package":model.rootfile,@"reading":reading} mutableCopy];
    if([p[@"resource"] length]){
        NSString *listening=p[@"listeningChapter"];NSUInteger occurrence=[model occurrenceOfPath:listening];
        NSArray *cues=publication.cuesByChapter[listening];
        if(occurrence==NSNotFound||[p[@"cue"] unsignedLongLongValue]>=cues.count)return nil;
        NSDictionary *cue=cues[[p[@"cue"] unsignedIntegerValue]];
        double begin=[cue[@"begin"] doubleValue],end=[cue[@"end"] doubleValue],offsetSeconds=[p[@"offset"] doubleValue];
        if(![cue[@"audio"] isEqual:p[@"resource"]]||![cue[@"fragment"] isEqual:p[@"fragment"]]||
           !isfinite(begin)||!isfinite(end)||begin<0||end<begin||offsetSeconds>end-begin+.00001)return nil;
        // A zero text anchor is valid for a cue that has not been displayed.
        // Any other value must be the rendered start of this exact fragment.
        unsigned long long audioAnchor=[p[@"listeningTextAnchor"] unsignedLongLongValue];
        if(audioAnchor){
            if(audioAnchor>NSUIntegerMax)return nil;
            NSDictionary *audioChapter=[listening isEqual:chapter]?rendered:[publication renderChapter:listening error:nil];
            NSValue *range=audioChapter[@"ranges"][cue[@"fragment"]];
            if(!range||range.rangeValue.location!=audioAnchor||audioAnchor>=[audioChapter[@"text"] length])return nil;
        }
        locators[@"listening"]=@{@"type":@"audio",@"href":listening,@"occurrence":@(occurrence),@"textAnchor":@(audioAnchor),
            @"resource":p[@"resource"],@"fragment":p[@"fragment"],@"sourceSeconds":@(begin+offsetSeconds)};
    }
    return locators;
}
BOOL RBEquivalentLocations(NSDictionary *a,NSDictionary *b) {
    if(!a||![b isKindOfClass:[NSDictionary class]]||![a[@"reading"] isKindOfClass:[NSDictionary class]]||
       ![b[@"reading"] isKindOfClass:[NSDictionary class]])return NO;
    NSMutableDictionary *la=[a mutableCopy],*lb=[b mutableCopy];
    if(la[@"listening"]||lb[@"listening"]){
        if(![la[@"listening"] isKindOfClass:[NSDictionary class]]||![lb[@"listening"] isKindOfClass:[NSDictionary class]])return NO;
        NSMutableDictionary *x=[la[@"listening"] mutableCopy],*y=[lb[@"listening"] mutableCopy];
        if(![y[@"sourceSeconds"] isKindOfClass:[NSNumber class]]||
           !(fabs([x[@"sourceSeconds"] doubleValue]-[y[@"sourceSeconds"] doubleValue])<.00001))return NO;
        [x removeObjectForKey:@"sourceSeconds"];[y removeObjectForKey:@"sourceSeconds"];
        if(![x isEqual:y])return NO;
        [la removeObjectForKey:@"listening"];[lb removeObjectForKey:@"listening"];
    }
    return [la isEqual:lb];
}
NSDictionary *RBRestoreOneAnchor(NSDictionary *current,NSDictionary *incoming,BOOL audio) {
    if(!RBValidatedReadingPosition(current,nil)||!RBValidatedReadingPosition(incoming,nil))return nil;
    NSMutableDictionary *next=[current mutableCopy];
    if(audio&&![incoming[@"resource"] length])return nil;
    NSArray *keys=audio?@[@"listeningChapter",@"listeningTextAnchor",@"resource",@"fragment",@"offset",@"cue"]:@[@"chapter",@"textAnchor"];
    for(NSString *key in keys)next[key]=incoming[key];
    if(!audio){next[@"followPlayback"]=@NO;next[@"resumeMode"]=@"reading";}
    return RBValidatedReadingPosition(next,nil);
}

// The old SQLite database remains authoritative. The companion retains an
// intent across process death. Reconciliation never writes the main store.
static sqlite3 *RBJournalOpen(NSString *file) {
    sqlite3 *db=NULL;
    if(sqlite3_open_v2(file.fileSystemRepresentation,&db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE,NULL)!=SQLITE_OK||
       sqlite3_exec(db,"CREATE TABLE IF NOT EXISTS restores_v1 (book TEXT PRIMARY KEY, target BLOB NOT NULL, locator BLOB NOT NULL, committed INTEGER NOT NULL)",NULL,NULL,NULL)!=SQLITE_OK){
        if(db)sqlite3_close(db);return NULL;
    }
    return db;
}
static NSString *RBJournalPath(void) {
    NSString *directory=NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,NSUserDomainMask,YES).firstObject;
    if(!directory||![[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil])return nil;
    return [directory stringByAppendingPathComponent:@"PortableLocations-v1.sqlite"];
}
static BOOL RBJournalStage(sqlite3 *db,NSString *key,NSDictionary *target,NSDictionary *location) {
    NSData *value=[NSPropertyListSerialization dataWithPropertyList:target format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    NSData *record=[NSPropertyListSerialization dataWithPropertyList:location format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    sqlite3_stmt *s=NULL;
    BOOL ok=value.length&&record.length&&sqlite3_prepare_v2(db,"INSERT OR REPLACE INTO restores_v1 VALUES (?,?,?,0)",-1,&s,NULL)==SQLITE_OK&&
        sqlite3_bind_text(s,1,key.UTF8String,-1,SQLITE_TRANSIENT)==SQLITE_OK&&sqlite3_bind_blob(s,2,value.bytes,(int)value.length,SQLITE_TRANSIENT)==SQLITE_OK&&
        sqlite3_bind_blob(s,3,record.bytes,(int)record.length,SQLITE_TRANSIENT)==SQLITE_OK&&sqlite3_step(s)==SQLITE_DONE;
    sqlite3_finalize(s);return ok;
}
static BOOL RBReconcile(sqlite3 *db,NSString *book,NSDictionary *current) {
    sqlite3_stmt *s=NULL;NSDictionary *target=nil;
    if(sqlite3_prepare_v2(db,"SELECT target FROM restores_v1 WHERE book=? AND committed=0",-1,&s,NULL)==SQLITE_OK&&
       sqlite3_bind_text(s,1,book.UTF8String,-1,SQLITE_TRANSIENT)==SQLITE_OK&&sqlite3_step(s)==SQLITE_ROW){
        NSData *bytes=[NSData dataWithBytes:sqlite3_column_blob(s,0) length:sqlite3_column_bytes(s,0)];
        target=[NSPropertyListSerialization propertyListWithData:bytes options:0 format:NULL error:nil];
    }
    sqlite3_finalize(s);s=NULL;if(!target)return NO;
    BOOL match=[target isEqual:current];
    const char *sql=match?"UPDATE restores_v1 SET committed=1 WHERE book=?":"DELETE FROM restores_v1 WHERE book=?";
    BOOL ok=sqlite3_prepare_v2(db,sql,-1,&s,NULL)==SQLITE_OK&&sqlite3_bind_text(s,1,book.UTF8String,-1,SQLITE_TRANSIENT)==SQLITE_OK&&sqlite3_step(s)==SQLITE_DONE;
    sqlite3_finalize(s);return ok&&match;
}
BOOL RBStageRestore(NSString *book,NSDictionary *target,NSDictionary *locator) {
    NSString *path=RBJournalPath();sqlite3 *db=path?RBJournalOpen(path):NULL;if(!db)return NO;
    BOOL ok=RBJournalStage(db,book,target,locator);sqlite3_close(db);return ok;
}
void RBReconcileRestore(NSString *book,NSDictionary *current) {
    NSString *path=RBJournalPath();if(!book||![[NSFileManager defaultManager] fileExistsAtPath:path])return;
    sqlite3 *db=RBJournalOpen(path);if(!db)return;
    RBReconcile(db,book,current);sqlite3_close(db);
}
NSDictionary *RBPortableValidation(void) {
    NSString *duplicate=@"Fish 🐟 fish. Fish 🐟 fish.";
    NSDictionary *loc=RBPortableText(duplicate,16,@{@"second":[NSValue valueWithRange:NSMakeRange(14,12)]});
    NSDictionary *old=RBValidatedReadingPosition(@{@"chapter":@"a",@"textAnchor":@4,@"resource":@"voice",@"listeningChapter":@"a",@"cue":@1},nil);
    NSDictionary *incoming=RBValidatedReadingPosition(@{@"chapter":@"b",@"textAnchor":@8,@"resource":@"new",@"listeningChapter":@"c",@"cue":@2},nil);
    NSDictionary *text=RBRestoreOneAnchor(old,incoming,NO),*audio=RBRestoreOneAnchor(old,incoming,YES);
    sqlite3 *db=RBJournalOpen(@":memory:");
    BOOL recover=db&&RBJournalStage(db,@"book",text,loc)&&!RBReconcile(db,@"book",old)&&!RBReconcile(db,@"book",text)&&
        RBJournalStage(db,@"book",audio,loc)&&RBReconcile(db,@"book",audio)&&!RBReconcile(db,@"book",audio);
    if(db)sqlite3_close(db);
    NSDictionary *proof=@{@"reading":loc,@"listening":@{@"sourceSeconds":@1,@"textAnchor":@1}};
    NSDictionary *changed=@{@"reading":loc,@"listening":@{@"sourceSeconds":@1,@"textAnchor":@4294967296LL}};
    BOOL independent=!RBEquivalentLocations(proof,changed)&&[text[@"resource"] isEqual:@"voice"]&&[text[@"chapter"] isEqual:@"b"]&&[audio[@"resource"] isEqual:@"new"]&&[audio[@"chapter"] isEqual:@"a"];
    BOOL exact=[loc[@"fragment"] isEqual:@"second"]&&[loc[@"fragmentOffset"] isEqual:@2]&&!RBPortableText(duplicate,999,nil);
    return @{@"ok":@(recover&&independent&&exact),@"independent":@(independent),@"journal":@(recover),@"exact":@(exact)};
}
