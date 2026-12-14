#import "RBRemotePublication.h"
#include "RBParallelRanges.h"

#ifdef RB_VALIDATION_MAILBOX
#import "RBRangeClient.h"
#import "RBLocalLibrary.h"
#import "RBLibraryCatalog.h"
#import "RBRenderedFind.h"
#import "RBTextAudit.h"
#import "RBOnlineReadingWindow.h"
#import "RBStorytellerLogin.h"
#import "RBStorytellerAcquisition.h"
#import "RBStorytellerPosition.h"
#import <CommonCrypto/CommonDigest.h>
#import "RBArchiveService.h"
#import "RBRemoteZIP.h"
#import <dispatch/dispatch.h>
#include <unistd.h>
#include <zlib.h>

// Small in-memory ZIP32, with a record between each pair of chapters to
// exercise lazy loading. A trailing image keeps the 65,557-byte directory
// probe clear of the narration, so even one unsolicited audio byte is visible.
static void U16(NSMutableData *d,uint16_t n) {
    uint8_t bytes[]={(uint8_t)n,(uint8_t)(n>>8)};
    [d appendBytes:bytes length:2];
}
static void U32(NSMutableData *d,uint32_t n) {
    U16(d,(uint16_t)n);U16(d,(uint16_t)(n>>16));
}
static NSData *UTF8(NSString *s) {return [s dataUsingEncoding:NSUTF8StringEncoding];}
static NSData *Chapter(NSUInteger i) {
    NSString *image=i==5?@"<img src='cover5.png' alt='Cover'/>":@"";
    return UTF8([NSString stringWithFormat:@"<html xmlns='http://www.w3.org/1999/xhtml'><head><title>Test</title></head><body><p>Chapter %lu.</p>%@</body></html>",(unsigned long)i,image]);
}
static NSString *const Sound=@"Text/sound.m4a";
static NSString *const Package=@"Text/book.opf";
static NSString *ChapterName(NSUInteger i) {
    return [NSString stringWithFormat:@"Text/%lu.xhtml",(unsigned long)i];
}
static NSData *DeflatedFixtureData(NSData *body) {
    NSMutableData *data=[NSMutableData dataWithLength:compressBound((uLong)body.length)];
    z_stream stream={0};
    stream.next_in=(Bytef *)body.bytes;stream.avail_in=(uInt)body.length;
    stream.next_out=data.mutableBytes;stream.avail_out=(uInt)data.length;
    if(deflateInit2(&stream,Z_DEFAULT_COMPRESSION,Z_DEFLATED,-MAX_WBITS,8,Z_DEFAULT_STRATEGY)!=Z_OK)return nil;
    int status=deflate(&stream,Z_FINISH);
    NSUInteger count=(NSUInteger)stream.total_out;
    deflateEnd(&stream);
    if(status!=Z_STREAM_END)return nil;
    data.length=count;return data;
}
static NSData *Fixture(NSRange *audio,NSUInteger *bootstrap,BOOL compact,BOOL expanded,BOOL adaptive) {
    NSMutableData *archive=[NSMutableData data],*directory=[NSMutableData data];
    __block uint16_t entries=0;
    __block BOOL valid=YES;
    void (^append)(NSString *,NSData *)=^(NSString *name,NSData *body){
        BOOL compressed=expanded&&[name.pathExtension isEqual:@"xhtml"];
        NSData *stored=compressed?DeflatedFixtureData(body):body;
        if(!stored){valid=NO;return;}
        NSData *path=UTF8(name);
        uint32_t offset=(uint32_t)archive.length;
        uint32_t crc=(uint32_t)crc32(0,body.bytes,(uInt)body.length);
        for(NSMutableData *out in @[archive,directory]){
            BOOL central=out==directory;
            U32(out,central?0x02014b50:0x04034b50);
            if(central)U16(out,20);
            U16(out,20);U16(out,0);U16(out,compressed?8:0);U16(out,0);U16(out,33);
            U32(out,crc);U32(out,(uint32_t)stored.length);U32(out,(uint32_t)body.length);
            U16(out,(uint16_t)path.length);U16(out,0);
            if(central){U16(out,0);U16(out,0);U16(out,0);U32(out,0);U32(out,offset);}
            [out appendData:path];
        }
        [archive appendData:stored];entries++;
    };
    append(@"mimetype",UTF8(@"application/epub+zip"));
    append(@"META-INF/container.xml",UTF8(@"<container xmlns='urn:oasis:names:tc:opendocument:xmlns:container' version='1.0'><rootfiles><rootfile full-path='Text/book.opf' media-type='application/oebps-package+xml'/></rootfiles></container>"));
    NSMutableString *manifest=[NSMutableString string],*spine=[NSMutableString string];
    unsigned chapters=expanded?12:7;
    for(unsigned i=0;i<chapters;i++){
        [manifest appendFormat:@"<item id='c%u' href='%u.xhtml' media-type='application/xhtml+xml'/>",i,i];
        [spine appendFormat:@"<itemref idref='c%u'/>",i];
    }
    append(Package,UTF8([NSString stringWithFormat:@"<package xmlns='http://www.idpf.org/2007/opf' version='3.0'><metadata/><manifest>%@<item id='sound' href='sound.m4a' media-type='audio/mp4'/></manifest><spine>%@</spine></package>",manifest,spine]));
    append(@"Text/style.css",UTF8(@"p { color: black; }"));
    if(adaptive)append(@"Text/adaptive.css",[NSMutableData dataWithLength:12*1024*1024]);
    *bootstrap=archive.length;
    // Synthetic media payload for transport and CRC checks only.
    append(Sound,[NSMutableData dataWithLength:192*1024]);
    *audio=NSMakeRange(*bootstrap,archive.length-*bootstrap);
    NSString *padding=expanded?[@"" stringByPaddingToLength:208*1024 withString:@"Fixture paragraph. " startingAtIndex:0]:nil;
    for(unsigned i=0;i<chapters;i++){
        NSData *body=expanded&&i?UTF8([NSString stringWithFormat:@"<html xmlns='http://www.w3.org/1999/xhtml'><head><title>Test</title></head><body><p>Chapter %u. %@</p></body></html>",i,padding]):Chapter(i);
        append(ChapterName(i),body);
        // More than eight interleaved core records make a non-coalesced
        // unattended preview exceed its request budget.
        if(expanded)append([NSString stringWithFormat:@"Text/preview%u.css",i],UTF8(@"p { line-height: 1.4; }"));
        if(!compact)append([NSString stringWithFormat:@"Text/cover%u.png",i],[NSMutableData dataWithLength:i+1==chapters?66*1024:8]);
    }
    if(compact)for(unsigned i=0;i<chapters;i++)
        append([NSString stringWithFormat:@"Text/cover%u.png",i],[NSMutableData dataWithLength:i+1==chapters?66*1024:8]);
    uint32_t start=(uint32_t)archive.length;
    [archive appendData:directory];
    U32(archive,0x06054b50);U16(archive,0);U16(archive,0);U16(archive,entries);U16(archive,entries);
    U32(archive,(uint32_t)directory.length);U32(archive,start);U16(archive,0);
    return valid?archive:nil;
}

@interface RBFixtureRanges : RBRangeClient
@property(nonatomic,strong) NSData *bytes;
@property(nonatomic,copy) NSString *fixtureHash;
@property(nonatomic,copy) void (^duringRead)(void);
@property(nonatomic) NSRange audio;
@property(nonatomic) NSUInteger sent,soundBytes,requests,activeReads,peakReads,delayUsec;
@property(nonatomic) BOOL shortRead,stopped;
@end
@implementation RBFixtureRanges
- (uint64_t)size {return self.bytes.length;}
- (NSString *)validator {return @"\"0123456789abcdef0123456789abcdef\"";}
- (NSString *)sha256 {return self.fixtureHash;}
- (BOOL)probe:(NSError **)error {return !self.stopped;}
- (void)cancel {@synchronized(self){self.stopped=YES;}}
- (NSData *)readFrom:(uint64_t)offset length:(NSUInteger)count error:(NSError **)error {
    __block void (^callback)(void)=nil;NSData *result=nil;
    @synchronized(self){
        if(self.stopped||offset>=self.size||!count||count>self.size-offset)return nil;
        NSRange range=NSMakeRange((NSUInteger)offset,count);
        self.requests++;self.sent+=count;self.soundBytes+=NSIntersectionRange(range,self.audio).length;
        self.activeReads++;self.peakReads=MAX(self.peakReads,self.activeReads);
        callback=self.duringRead;self.duringRead=nil;
        if(self.shortRead)range.length--;
        result=[self.bytes subdataWithRange:range];
    }
    if(callback)callback();
    if(self.delayUsec)usleep((useconds_t)self.delayUsec);
    @synchronized(self){if(self.activeReads)self.activeReads--;}
    return result;
}
@end

// Keep the validation app's other fixtures out of this check's eviction policy.
@interface RBRemotePublication (CacheBudgetValidation)
- (void)trimAudioKeeping:(NSString *)path;
@end
@interface RBFixturePublication : RBRemotePublication @end
@implementation RBFixturePublication
- (void)trim:(NSString *)base {}
@end

// A lease remains held until the actual background warmup releases its cache.
@interface RBFixtureLease : NSObject
@property(nonatomic,copy) void (^released)(void);
@end
@implementation RBFixtureLease
- (void)dealloc {if(_released)_released();}
@end

static BOOL Warm(RBRemotePublication *book,NSString *folder) {
    NSCondition *gate=[NSCondition new];
    __block BOOL done=NO;
    RBFixtureLease *lease=[RBFixtureLease new];
    lease.released=^{[gate lock];done=YES;[gate signal];[gate unlock];};
    [book warmChapters:@[ChapterName(0),ChapterName(2)] audio:@[Sound] inFolder:folder lease:lease];
    lease=nil;
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:2];
    [gate lock];while(!done&&[gate waitUntilDate:deadline]){}
    BOOL completed=done;[gate unlock];
    return completed;
}

static NSDictionary *CompactPreviewFirstPage(NSString *baseFolder) {
    NSMutableDictionary *report=[NSMutableDictionary dictionary];
    NSRange audio;NSUInteger bootstrap;
    NSData *fixture=Fixture(&audio,&bootstrap,YES,NO,NO);
    NSURL *url=[NSURL URLWithString:[NSString stringWithFormat:@"https://fixture.invalid/%@.epub",[NSUUID UUID].UUIDString]];
    RBFixtureRanges *client=[[RBFixtureRanges alloc] initWithURL:url session:nil];
    client.bytes=fixture;client.audio=audio;
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];CC_SHA256(fixture.bytes,(CC_LONG)fixture.length,hash);
    NSMutableString *digest=[NSMutableString string];
    for(unsigned i=0;i<sizeof(hash);i++)[digest appendFormat:@"%02x",hash[i]];
    client.fixtureHash=digest;
    RBFixturePublication *book=[[RBFixturePublication alloc] initWithURL:url session:nil];
    [book setValue:client forKey:@"client"];
    NSString *folder=[baseFolder stringByAppendingPathComponent:@"compact-first-page"];
    NSFileManager *fm=[NSFileManager defaultManager];
    @try {
        BOOL created=[fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
        [book beginPreview];
        BOOL ready=created&&[book prepare:nil];
        RBTextAudit *reader=ready?[book openForReading:nil]:nil;
        NSArray *core=reader?[[RBArchiveService new] entriesForArchive:book.structurePath error:nil]:nil;
        BOOL compactTextIncluded=[core containsObject:ChapterName(0)]&&[core containsObject:ChapterName(1)];
        BOOL indexReady=reader.chapterPaths.count==7;
        BOOL firstCached=reader&&[book hasCachedChapter:ChapterName(0) inFolder:reader.cache];
        BOOL nextCached=reader&&[book hasCachedChapter:ChapterName(1) inFolder:reader.cache];
        uint64_t compactRecords=0;
        for(NSString *member in core){uint64_t record=0;[book chapter:member expandedBytes:NULL recordBytes:&record];compactRecords+=record;}
        NSUInteger requests=client.requests;
        uint64_t expected=(uint64_t)MIN((uint64_t)client.size,65557ULL)+bootstrap+compactRecords;
        NSDictionary *page=reader?[reader renderChapter:ChapterName(0) error:nil]:nil;
        NSString *text=page[@"selectableText"]?:page[@"text"];
        report[@"compactPreviewIncludesCompactTextInCoalescedRange"]=@(compactTextIncluded);
        report[@"compactPreviewPreparesIndex"]=@(indexReady);
        report[@"compactPreviewCachesFirstChapter"]=@(firstCached);
        report[@"compactPreviewCachesAdjacentTextForCompactEdition"]=@(nextCached);
        report[@"compactPreviewUsesThreeBoundedRequests"]=@(requests==3);
        report[@"compactPreviewUsesSingleRangeLaneForSmallSelection"]=@([book.rangeSummary[@"selected"] isEqual:@1]&&![book.rangeSummary[@"sampled"] boolValue]);
        report[@"compactPreviewTransfersOnlyStructureAndCompactText"]=@(client.sent==expected);
        report[@"compactPreviewDoesNotFetchNarration"]=@(!client.soundBytes);
        report[@"compactPreviewRendersFirstPageFromCache"]=@(page&&[text containsString:@"Chapter 0."]&&client.requests==requests);
        BOOL ok=YES;for(NSNumber *value in report.allValues)ok=ok&&value.boolValue;
        report[@"ok"]=@(ok);
    }@finally {
        [book cancel];
        NSString *root=[book valueForKey:@"root"];
        if(root.lastPathComponent.length==64&&[root.stringByDeletingLastPathComponent.lastPathComponent isEqual:@"MinstrelOnline-v1"])
            [fm removeItemAtPath:root error:nil];
        [fm removeItemAtPath:folder error:nil];
    }
    return report;
}

static NSDictionary *ExpandedCompactPreview(void) {
    NSRange audio;NSUInteger bootstrap;
    NSData *fixture=Fixture(&audio,&bootstrap,YES,YES,NO);
    if(!fixture)return @{@"expandedPreviewFixtureCreated":@NO,@"ok":@NO};
    NSMutableDictionary *report=[NSMutableDictionary dictionary];
    NSURL *url=[NSURL URLWithString:[NSString stringWithFormat:@"https://fixture.invalid/%@.epub",[NSUUID UUID].UUIDString]];
    RBFixtureRanges *client=[[RBFixtureRanges alloc] initWithURL:url session:nil];
    client.bytes=fixture;client.audio=audio;
    RBFixturePublication *book=[[RBFixturePublication alloc] initWithURL:url session:nil];
    [book setValue:client forKey:@"client"];
    NSCondition *gate=[book valueForKey:@"gate"];
    @try {
        [book beginPreview];
        // Do not call prepare: until the speculative work has finished.
        // Foreground adoption clears previewOnly and would hide the budget
        // regression caused by splitting this compact transfer into 13 jobs.
        NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:15];
        [gate lock];
        while([[book valueForKey:@"preparing"] boolValue]&&[gate waitUntilDate:deadline]){}
        BOOL completed=![[book valueForKey:@"preparing"] boolValue];
        BOOL previewOnly=[[book valueForKey:@"previewOnly"] boolValue];
        RBTextAudit *index=completed?[book valueForKey:@"preparedIndex"]:nil;
        [gate unlock];
        uint64_t expanded=0,records=0;
        if(completed)for(NSUInteger i=0;i<12;i++){
            uint64_t size=0,record=0;
            [book chapter:ChapterName(i) expandedBytes:&size recordBytes:&record];
            expanded+=size;records+=record;
        }
        NSArray *core=index?[[RBArchiveService new] entriesForArchive:book.structurePath error:nil]:nil;
        NSUInteger styles=0;
        for(NSString *member in core)if([member.lastPathComponent hasPrefix:@"preview"]&&[member.pathExtension isEqual:@"css"])styles++;
        BOOL firstCached=index&&[book hasCachedChapter:ChapterName(0) inFolder:index.cache];
        NSUInteger requests=client.requests;
        uint64_t sent=client.sent;
        // A failed preview must remain a failed test; never rescue it with
        // a foreground open before inspecting the background result.
        RBTextAudit *reader=index?[book openForReading:nil]:nil;
        NSDictionary *page=reader?[reader renderChapter:ChapterName(0) error:nil]:nil;
        NSString *text=page[@"selectableText"]?:page[@"text"];
        report[@"expandedPreviewCompletedWithoutForegroundAdoption"]=@(completed&&previewOnly);
        report[@"expandedPreviewCoversOverTwoMiBExpandedText"]=@(expanded>2*1024*1024ULL&&expanded<12*1024*1024ULL&&records<2*1024*1024ULL);
        report[@"expandedPreviewCoalescesTwelveInterleavedCoreRecords"]=@(styles==12&&[core containsObject:ChapterName(11)]);
        report[@"expandedPreviewPreparesIndexInBackground"]=@(index.chapterPaths.count==12&&reader==index);
        report[@"expandedPreviewCachesFirstChapter"]=@(firstCached);
        report[@"expandedPreviewUsesThreeBoundedRequests"]=@(requests==3&&sent<=65557ULL+2*1024*1024ULL);
        report[@"expandedPreviewDoesNotFetchNarration"]=@(!client.soundBytes);
        report[@"expandedPreviewRendersFirstPageFromCache"]=@(page&&[text containsString:@"Chapter 0."]&&client.requests==requests&&client.sent==sent);
        BOOL ok=YES;for(NSNumber *value in report.allValues)ok=ok&&value.boolValue;
        report[@"ok"]=@(ok);
    }@finally {
        [book cancel];
        NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:5];
        [gate lock];
        while([[book valueForKey:@"preparing"] boolValue]&&[gate waitUntilDate:deadline]){}
        BOOL idle=![[book valueForKey:@"preparing"] boolValue];
        [gate unlock];
        NSString *root=idle?[book valueForKey:@"root"]:nil;
        if(idle&&root.lastPathComponent.length==64&&[root.stringByDeletingLastPathComponent.lastPathComponent isEqual:@"MinstrelOnline-v1"])
            [[NSFileManager defaultManager] removeItemAtPath:root error:nil];
    }
    return report;
}

static NSDictionary *AdaptiveReadRanges(NSString *baseFolder) {
    NSMutableDictionary *report=[NSMutableDictionary dictionary];
    NSRange audio;NSUInteger bootstrap;
    NSData *fixture=Fixture(&audio,&bootstrap,YES,NO,YES);
    if(!fixture)return @{@"adaptiveReadFixtureCreated":@NO,@"ok":@NO};
    NSURL *url=[NSURL URLWithString:[NSString stringWithFormat:@"https://fixture.invalid/%@.epub",[NSUUID UUID].UUIDString]];
    RBFixtureRanges *client=[[RBFixtureRanges alloc] initWithURL:url session:nil];
    client.bytes=fixture;client.audio=audio;client.delayUsec=50000;
    RBFixturePublication *book=[[RBFixturePublication alloc] initWithURL:url session:nil];
    [book setValue:client forKey:@"client"];
    NSString *folder=[baseFolder stringByAppendingPathComponent:@"adaptive-read-ranges"];
    NSFileManager *fm=[NSFileManager defaultManager];
    @try {
        BOOL created=[fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
        BOOL prepared=created&&[book prepare:nil];
        NSDictionary *summary=book.rangeSummary?:@{};
        NSUInteger preparedRequests=client.requests;uint64_t preparedSent=client.sent;
        RBTextAudit *reader=prepared?[book openForReading:nil]:nil;
        NSDictionary *page=reader?[reader renderChapter:ChapterName(0) error:nil]:nil;
        NSString *text=page[@"selectableText"]?:page[@"text"];
        BOOL firstCached=reader&&[book hasCachedChapter:ChapterName(0) inFolder:reader.cache];
        unsigned selected=[summary[@"selected"] unsignedIntValue];
        unsigned peak=[summary[@"peak"] unsignedIntValue];
        BOOL sampled=[summary[@"sampled"] boolValue];
        report[@"adaptiveReadPreparesLargeCoreSelection"]=@(prepared&&reader.chapterPaths.count==7);
        double one=[summary[@"Mbps1"] doubleValue],two=[summary[@"Mbps2"] doubleValue],three=[summary[@"Mbps3"] doubleValue];
        unsigned expected=RBParallelTarget(one,two,three);
        report[@"adaptiveReadSamplesOneTwoThreeLanes"]=@(sampled&&[summary[@"rounds"] unsignedIntegerValue]==1&&one>0&&two>0&&three>0);
        NSUInteger tailLength=(NSUInteger)MIN((uint64_t)client.bytes.length,65557ULL);
        uint64_t tailOffset=client.size-tailLength;
        NSData *tail=[client.bytes subdataWithRange:NSMakeRange((NSUInteger)tailOffset,tailLength)];
        RBZIPDirectory directory={0};
        BOOL located=RBZIPLocate(tail.bytes,tail.length,client.size,&directory);
        NSUInteger centralBytes=located&&directory.offset<tailOffset?directory.length:0;
        NSUInteger extraRequests=1+(centralBytes?1:0);
        uint64_t extraBytes=tailLength+centralBytes;
        report[@"adaptiveReadSelectsMeasuredBestLane"]=@(selected==expected&&peak==3&&client.peakReads>=2&&client.peakReads<=3);
        report[@"adaptiveReadNeverExceedsThreeConcurrentRanges"]=@(client.peakReads>=1&&client.peakReads<=3);
        report[@"adaptiveReadTransfersExactBytesOnce"]=@(located&&[summary[@"bytes"] unsignedLongLongValue]>12ULL*1024*1024&&
            preparedSent==[summary[@"bytes"] unsignedLongLongValue]+extraBytes&&
            preparedRequests==[summary[@"requests"] unsignedIntegerValue]+extraRequests);
        report[@"adaptiveReadRendersFirstChapterFromPreparedStructure"]=@(page&&[text containsString:@"Chapter 0."]&&
            firstCached&&client.sent==preparedSent&&client.requests==preparedRequests);
        BOOL ok=YES;for(NSString *key in report)ok=ok&&[report[key] boolValue];
        report[@"ok"]=@(ok);
    }@finally {
        [book cancel];
        NSString *root=[book valueForKey:@"root"];
        if(root.lastPathComponent.length==64&&[root.stringByDeletingLastPathComponent.lastPathComponent isEqual:@"MinstrelOnline-v1"])
            [fm removeItemAtPath:root error:nil];
        [fm removeItemAtPath:folder error:nil];
    }
    return report;
}

static BOOL MaterializedCacheBudget(NSString *baseFolder) {
    NSRange audio;NSUInteger bootstrap;
    NSData *fixture=Fixture(&audio,&bootstrap,NO,NO,NO);
    NSURL *url=[NSURL URLWithString:[NSString stringWithFormat:@"https://fixture.invalid/%@.epub",[NSUUID UUID].UUIDString]];
    RBFixtureRanges *client=[[RBFixtureRanges alloc] initWithURL:url session:nil];
    client.bytes=fixture;client.audio=audio;
    RBFixturePublication *book=[[RBFixturePublication alloc] initWithURL:url session:nil];
    [book setValue:client forKey:@"client"];
    NSString *folder=[baseFolder stringByAppendingPathComponent:@"materialized-cache-budget"];
    NSFileManager *fm=[NSFileManager defaultManager];
    BOOL ok=NO;
    @try {
        BOOL created=[fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
        BOOL prepared=created&&[book prepare:nil];
        RBTextAudit *reader=prepared?[book openForReading:nil]:nil;
        NSString *cache=reader.cache;
        NSMutableData *oneMiB=[NSMutableData dataWithLength:1024*1024];
        NSMutableData *twoMiB=[NSMutableData dataWithLength:2*1024*1024];
        for(unsigned i=0;i<6&&cache.length;i++){
            NSString *member=ChapterName(i),*path=[cache stringByAppendingPathComponent:member];
            [fm createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
            [oneMiB writeToFile:path atomically:YES];
            [fm setAttributes:@{NSFileModificationDate:[NSDate dateWithTimeIntervalSince1970:(i==5?100:(i==4?101:102+i))]} ofItemAtPath:path error:nil];
        }
        NSString *style=[cache stringByAppendingPathComponent:@"Text/style.css"];
        [twoMiB writeToFile:style atomically:YES];
        NSString *unknown=[cache stringByAppendingPathComponent:@"unknown.tmp"];
        [oneMiB writeToFile:unknown atomically:YES];
        [book setVisibleChapter:ChapterName(5)];
        BOOL trimmed=reader&&[book trimMaterializedInFolder:cache keeping:ChapterName(4)
            maximumBytes:3ULL*1024*1024 maximumFiles:3];
        BOOL oldestRemoved=YES,retainedRecent=YES;
        for(unsigned i=0;i<3;i++)
            oldestRemoved=oldestRemoved&&![fm fileExistsAtPath:[cache stringByAppendingPathComponent:ChapterName(i)]];
        for(unsigned i=3;i<6;i++)
            retainedRecent=retainedRecent&&[fm fileExistsAtPath:[cache stringByAppendingPathComponent:ChapterName(i)]];
        NSDictionary *styleAttributes=[fm attributesOfItemAtPath:style error:nil];
        NSDictionary *unknownAttributes=[fm attributesOfItemAtPath:unknown error:nil];
        ok=trimmed&&oldestRemoved&&retainedRecent&&
            [styleAttributes[NSFileSize] unsignedLongLongValue]==2ULL*1024*1024&&
            [unknownAttributes[NSFileSize] unsignedLongLongValue]==1024*1024;
    }@finally {
        [book cancel];
        NSString *root=[book valueForKey:@"root"];
        if(root.lastPathComponent.length==64&&[root.stringByDeletingLastPathComponent.lastPathComponent isEqual:@"MinstrelOnline-v1"])
            [fm removeItemAtPath:root error:nil];
        [fm removeItemAtPath:folder error:nil];
    }
    return ok;
}

static BOOL AudioCacheBudget(void) {
    NSRange audio;NSUInteger bootstrap;
    NSData *fixture=Fixture(&audio,&bootstrap,NO,NO,NO);
    NSURL *url=[NSURL URLWithString:[NSString stringWithFormat:@"https://fixture.invalid/%@.epub",[NSUUID UUID].UUIDString]];
    RBFixtureRanges *client=[[RBFixtureRanges alloc] initWithURL:url session:nil];client.bytes=fixture;client.audio=audio;
    RBFixturePublication *book=[[RBFixturePublication alloc] initWithURL:url session:nil];[book setValue:client forKey:@"client"];
    NSFileManager *fm=[NSFileManager defaultManager];BOOL ok=NO;
    @try {
        if(![book prepare:nil])return NO;
        NSString *root=[book valueForKey:@"root"];
        NSDictionary *ordinals=[book valueForKey:@"ordinals"];
        NSArray *members=@[Sound,ChapterName(0),ChapterName(1),ChapterName(2)];
        NSMutableDictionary *paths=[NSMutableDictionary dictionary];
        NSMutableData *archive=[NSMutableData dataWithLength:1024*1024];
        NSUInteger ordinal=0;
        for(NSString *member in members){
            NSNumber *index=ordinals[member];if(!index)return NO;
            NSString *path=[root stringByAppendingPathComponent:[NSString stringWithFormat:@"member-%lu.zip",(unsigned long)index.unsignedIntegerValue]];
            if(![archive writeToFile:path atomically:YES])return NO;
            [fm setAttributes:@{NSFileModificationDate:[NSDate dateWithTimeIntervalSince1970:100+ordinal++]} ofItemAtPath:path error:nil];
            paths[member]=path;
        }
        book.activeAudioMembers=[NSSet setWithObject:Sound];
        NSString *current=paths[ChapterName(0)];[book trimAudioKeeping:current];
        NSUInteger retained=0;
        for(NSString *path in paths.allValues)if([fm fileExistsAtPath:path])retained++;
        ok=retained==2&&[fm fileExistsAtPath:paths[Sound]]&&[fm fileExistsAtPath:current]&&
            ![fm fileExistsAtPath:paths[ChapterName(1)]]&&![fm fileExistsAtPath:paths[ChapterName(2)]];
    }@finally {
        [book cancel];NSString *root=[book valueForKey:@"root"];
        if(root.lastPathComponent.length==64&&[root.stringByDeletingLastPathComponent.lastPathComponent isEqual:@"MinstrelOnline-v1"])
            [fm removeItemAtPath:root error:nil];
    }
    return ok;
}

static BOOL WarmCancelled(RBRemotePublication *book,RBFixtureRanges *client,NSString *folder) {
    NSCondition *gate=[NSCondition new];
    __block BOOL done=NO;
    RBFixtureLease *lease=[RBFixtureLease new];
    lease.released=^{[gate lock];done=YES;[gate signal];[gate unlock];};
    client.duringRead=^{[book cancelWarmup];};
    [book warmChapters:@[ChapterName(0),ChapterName(2)] audio:@[Sound] inFolder:folder lease:lease];
    lease=nil;
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:2];
    [gate lock];while(!done&&[gate waitUntilDate:deadline]){}
    BOOL completed=done;[gate unlock];
    client.duringRead=nil;
    NSString *first=[folder stringByAppendingPathComponent:ChapterName(0)];
    NSString *second=[folder stringByAppendingPathComponent:ChapterName(2)];
    return completed&&[[NSData dataWithContentsOfFile:first] isEqual:Chapter(0)]&&
        ![NSFileManager.defaultManager fileExistsAtPath:second]&&!client.soundBytes;
}

// The only credential here is the test double's boolean validity flag. A
// random book ID and filename isolate every run in the validation sandbox.
@interface RBOnlineTestAccount : RBStorytellerSession
@end
@implementation RBOnlineTestAccount
- (BOOL)isValid {return YES;}
- (NSString *)userID {return @"A1111111-1111-4111-8111-11111111111B";}
- (NSURL *)origin {return [NSURL URLWithString:@"https://fixture.invalid"];}
@end

static BOOL Damage(NSString *path,NSUInteger offset) {
    if(!path.length)return NO;
    NSMutableData *archive=[NSMutableData dataWithContentsOfFile:path];
    if(archive.length<=offset)return NO;
    ((uint8_t *)archive.mutableBytes)[offset]^=1;
    return [archive writeToFile:path atomically:YES];
}
static void CheckOfflineHandoff(NSMutableDictionary *checks,NSData *fixture,NSRange audio,NSString *folder) {
    RBOnlineTestAccount *account=[RBOnlineTestAccount new];
    NSString *uuid=[NSUUID UUID].UUIDString.lowercaseString;
    // The catalog and the saved binding may spell the same identifiers differently.
    NSURL *url=[NSURL URLWithString:[NSString stringWithFormat:@"https://FIXTURE.invalid:443/api/v2/books/%@/files?format=readaloud",uuid.uppercaseString]];
    RBFixtureRanges *client=[[RBFixtureRanges alloc] initWithURL:url session:account];
    client.bytes=fixture;client.audio=audio;
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];CC_SHA256(fixture.bytes,(CC_LONG)fixture.length,hash);
    NSMutableString *digest=[NSMutableString string];
    for(unsigned i=0;i<sizeof(hash);i++)[digest appendFormat:@"%02x",hash[i]];
    client.fixtureHash=digest;
    RBFixturePublication *book=[[RBFixturePublication alloc] initWithURL:url session:account];
    [book setValue:client forKey:@"client"];
    NSString *docs=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    NSString *name=[uuid stringByAppendingPathExtension:@"epub"];
    NSString *file=[docs stringByAppendingPathComponent:name];
    NSString *bindings=RBSTBindingDirectory();
    NSDictionary *metadata=@{@"origin":account.origin.absoluteString,@"userID":account.userID.lowercaseString,
        @"bookUUID":uuid,@"formatUUID":@"33333333-3333-4333-8333-333333333333",
        @"format":@"readaloud",@"fingerprint":[NSString stringWithFormat:@"f:%llu:1767225600",client.size],
        @"etag":client.validator,@"sha256":digest};
    NSFileManager *fm=[NSFileManager defaultManager];
    BOOL created=NO;NSString *mapping=nil,*historical=nil;
    @try {
        created=[fixture writeToFile:file options:NSDataWritingWithoutOverwriting error:nil];
        BOOL verified=created&&[book prepare:nil]&&[RBStorytellerEdition verifyLocalPath:file metadata:metadata cancelled:nil]&&
            RBSTSaveAcquiredBinding(bindings,name,metadata);
        checks[@"onlineHandoffFixtureVerified"]=@(verified);
        if(!verified)return;
        NSString *key=book.readingKey;
        checks[@"onlineHandoffRejectsHistoricalReceipt"]=@(![book adoptVerifiedOfflinePath:file]&&!book.offlinePath);
        NSString *source=[RBRemotePublication catalogKeyForURL:url session:account];
        NSURL *known=[NSURL URLWithString:@"https://FIXTURE.invalid:443/api/v2/books/AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA/files?format=readaloud"];
        checks[@"onlineCanonicalSourcePreservesReadingKey"]=@([source isEqual:[RBRemotePublication catalogKeyForBinding:metadata]]&&
            [key isEqual:[RBRemotePublication readingKeyForBinding:metadata]]&&[url isEqual:book.fileURL]&&
            [[RBRemotePublication catalogKeyForURL:known session:account] isEqual:@"fee0a907ff0cf9901893238f7423f66b34faebf1f049619a6f73d992116e2bc9"]);
        NSMutableDictionary *otherPort=[metadata mutableCopy];otherPort[@"origin"]=@"https://fixture.invalid:8443";
        NSString *distinct=[RBRemotePublication catalogKeyForBinding:otherPort];
        NSURL *wrongPort=[NSURL URLWithString:@"https://fixture.invalid:8443/api/v2/books/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/files?format=readaloud"];
        NSURL *extra=[NSURL URLWithString:[known.absoluteString stringByAppendingString:@"&x=1"]];
        checks[@"onlineCanonicalSourceRejectsUnrelatedURLs"]=@(distinct&&![source isEqual:distinct]&&
            ![RBRemotePublication catalogKeyForURL:wrongPort session:account]&&
            ![RBRemotePublication catalogKeyForURL:extra session:account]&&
            ![RBRemotePublication catalogKeyForURL:url session:nil]);
        NSString *identity=RBPublicationFileIdentity(file);
        NSString *unlinked=[RBLocalLibrary readingKeyForPath:file identity:identity];
        if(![unlinked hasPrefix:@"publication|renderer-v1|v2:"]){checks[@"onlinePrivateIdentity"]=@NO;return;}
        mapping=[@"RBVerifiedReadAlong.v1." stringByAppendingString:unlinked];
        RBLibraryCatalog *catalog=[[RBLibraryCatalog alloc] initWithPath:[folder stringByAppendingPathComponent:@"handoff.sqlite"] error:nil];
        NSDictionary *last=@{@"chapter":ChapterName(6),@"textAnchor":@5};
        BOOL finished=[catalog recordOnlineReadingPosition:last readingKey:key options:@{} nonlinear:[NSSet set] complete:YES error:nil];
        BOOL linked=[RBLocalLibrary linkPublishedFile:file identity:identity toReadingKey:key];
        NSString *offline=[RBLocalLibrary readingKeyForPath:file identity:identity];
        NSMutableArray *fields=[[identity componentsSeparatedByString:@":"] mutableCopy];
        fields[1]=[fields[1] isEqual:@"42"]?@"43":@"42";
        NSString *remounted=[RBLocalLibrary readingKeyForPath:file identity:[fields componentsJoinedByString:@":"]];
        checks[@"onlineStudyIdentitySurvivesHandoffAndRemount"]=@(linked&&[offline isEqual:key]&&[remounted isEqual:key]&&
            ![RBLocalLibrary linkPublishedFile:file identity:identity toReadingKey:@"online|bad"]);
        NSDictionary *item=@{@"path":file,@"identity":identity,@"title":@"Fixture",@"bytes":@(fixture.length)};
        NSArray *records=[catalog scanInventory:@[item] statistics:nil error:nil];
        NSDictionary *selected=[RBCatalogRows(records,@{key:@{@"position":last}},file) firstObject];
        checks[@"onlineFinishedBeforeHandoffInLibrary"]=@(finished&&[selected[@"selected"] boolValue]&&
            [selected[@"readingComplete"] boolValue]&&[selected[@"readingProgress"] doubleValue]==1.0);
        [RBRemotePublication registerVerifiedOfflinePath:file metadata:metadata];
        NSMutableDictionary *changed=[metadata mutableCopy];
        changed[@"userID"]=@"44444444-4444-4444-8444-444444444444";
        BOOL wrongUser=RBSTSaveAcquiredBinding(bindings,name,changed)&&![book adoptVerifiedOfflinePath:file];
        checks[@"onlineStudyIdentityCannotBeRebound"]=@(![RBLocalLibrary linkPublishedFile:file identity:identity
            toReadingKey:[RBRemotePublication readingKeyForBinding:changed]]&&
            [[RBLocalLibrary readingKeyForPath:file identity:identity] isEqual:key]);
        changed=[metadata mutableCopy];changed[@"etag"]=@"\"abcdefabcdefabcdefabcdefabcdefab\"";
        BOOL wrongEdition=RBSTSaveAcquiredBinding(bindings,name,changed)&&![book adoptVerifiedOfflinePath:file];
        checks[@"onlineHandoffRejectsOtherAccountOrEdition"]=@(wrongUser&&wrongEdition&&!book.offlinePath);
        BOOL restored=RBSTSaveAcquiredBinding(bindings,name,metadata);
        NSString *target=[folder stringByAppendingPathComponent:@"saved"];
        NSUInteger before=client.requests;
        __block BOOL switched=NO;
        client.shortRead=YES;
        client.duringRead=^{switched=[book adoptVerifiedOfflinePath:file];};
        BOOL completed=[book materialize:ChapterName(0) inFolder:target error:nil];
        client.duringRead=nil;
        checks[@"onlineHandoffMatchesPublication"]=@(restored&&switched&&[book.offlinePath isEqual:file]&&
            [key isEqual:book.readingKey]&&[key isEqual:[RBRemotePublication readingKeyForBinding:metadata]]);
        checks[@"onlineHandoffCompletesInterruptedRequest"]=@(completed&&client.requests==before+1&&
            [[NSData dataWithContentsOfFile:[target stringByAppendingPathComponent:ChapterName(0)]] isEqual:Chapter(0)]);
        if(!switched)return;
        before=client.requests;
        BOOL text=[book materialize:ChapterName(6) inFolder:target error:nil]&&
            [[NSData dataWithContentsOfFile:[target stringByAppendingPathComponent:ChapterName(6)]] isEqual:Chapter(6)];
        BOOL narration=[book extractAudio:Sound inFolder:target maximumBytes:192*1024 error:nil]&&
            [[NSData dataWithContentsOfFile:[target stringByAppendingPathComponent:Sound]] isEqual:[NSMutableData dataWithLength:192*1024]];
        checks[@"onlineHandoffReadsTextAndAudioWithoutNetwork"]=@(text&&narration&&client.requests==before);
        // Same path, same size, new inode. The cached pin must stop working
        // even though the old binding file is still present.
        client.shortRead=NO;
        BOOL replaced=Damage(file,audio.location+80);
        checks[@"onlineReplacementDoesNotInheritNotes"]=@(replaced&&
            ![[RBLocalLibrary readingKeyForPath:file identity:RBPublicationFileIdentity(file)] isEqual:key]&&
            ![RBLocalLibrary linkPublishedFile:file identity:identity toReadingKey:key]);
        BOOL fetched=[book materialize:ChapterName(4) inFolder:target error:nil]&&
            [[NSData dataWithContentsOfFile:[target stringByAppendingPathComponent:ChapterName(4)]] isEqual:Chapter(4)];
        checks[@"onlineHandoffRollsBackOnReplacement"]=@(replaced&&fetched&&client.requests==before+1&&
            !book.offlinePath&&![book adoptVerifiedOfflinePath:file]);
        NSString *other=RBPublicationFileIdentity(file);
        checks[@"onlineStaleFilenameReceiptRejected"]=@(replaced&&
            ![RBLocalLibrary verifyHistoricalPath:file identity:other binding:metadata cancelled:nil]&&
            ![RBLocalLibrary verifiedOnlineKeyForPath:file identity:other]);
        if(![fixture writeToFile:file atomically:YES]){checks[@"onlineRestoreFixture"]=@NO;return;}
        NSString *prior=RBPublicationFileIdentity(file);
        NSString *original=[RBLocalLibrary readingKeyForPath:file identity:prior];
        if(![original hasPrefix:@"publication|renderer-v1|v2:"]){checks[@"onlineLegacyLocalIdentity"]=@NO;return;}
        historical=[@"RBHistoricalReadAlong.v1." stringByAppendingString:original];
        checks[@"onlineLegacyFileNeedsFullProof"]=@(
            ![RBLocalLibrary verifyHistoricalPath:file identity:prior binding:metadata cancelled:^BOOL{return YES;}]&&
            ![RBLocalLibrary verifiedOnlineKeyForPath:file identity:prior]&&
            [RBLocalLibrary verifyHistoricalPath:file identity:prior binding:metadata cancelled:nil]&&
            [[RBLocalLibrary verifiedOnlineKeyForPath:file identity:prior] isEqual:key]&&
            ![RBLocalLibrary linkPublishedFile:file identity:prior toReadingKey:key]&&
            [[RBLocalLibrary readingKeyForPath:file identity:prior] isEqual:original]);
    }@finally{
        [book cancel];
        if(mapping)[NSUserDefaults.standardUserDefaults removeObjectForKey:mapping];
        if(historical)[NSUserDefaults.standardUserDefaults removeObjectForKey:historical];
        if(created){
            [fm removeItemAtPath:file error:nil];
            [fm removeItemAtPath:[bindings stringByAppendingPathComponent:[name stringByAppendingString:@".binding.json"]] error:nil];
        }
        NSString *root=[book valueForKey:@"root"];
        if(root.lastPathComponent.length==64&&[root.stringByDeletingLastPathComponent.lastPathComponent isEqual:@"MinstrelOnline-v1"])
            [fm removeItemAtPath:root error:nil];
    }
}

static NSDictionary *Exercise(void) {
    NSMutableDictionary *checks=[NSMutableDictionary dictionary];
    NSURL *url=[NSURL URLWithString:[NSString stringWithFormat:@"https://fixture.invalid/%@.epub",[NSUUID UUID].UUIDString]];
    NSRange audio;NSUInteger prefix;
    RBFixtureRanges *client=[[RBFixtureRanges alloc] initWithURL:url session:nil];
    client.bytes=Fixture(&audio,&prefix,NO,NO,NO);client.audio=audio;
    RBFixturePublication *book=[[RBFixturePublication alloc] initWithURL:url session:nil];
    [book setValue:client forKey:@"client"];
    NSFileManager *fm=[NSFileManager defaultManager];
    NSString *folder=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    @try {
        BOOL ok=[fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil]&&[book prepare:nil];
        checks[@"onlineFixturePrepared"]=@(ok);
        if(!ok)return checks;
        RBArchiveService *service=[RBArchiveService new];
        NSArray *core=[service entriesForArchive:book.structurePath error:nil];
        checks[@"onlineBootstrapSkipsNarration"]=@(core.count==4&&[core containsObject:Package]&&
            [book.members containsObject:Sound]&&![core containsObject:Sound]&&
            ![core containsObject:ChapterName(1)]&&client.requests==2&&client.sent==prefix+65557&&!client.soundBytes);
        NSDictionary *compact=CompactPreviewFirstPage(folder);
        checks[@"onlineCompactPreviewPrioritizesFirstVisibleChapter"]=compact[@"ok"]?:@NO;
        for(NSString *key in compact)if(![key isEqual:@"ok"])
            checks[[NSString stringWithFormat:@"onlineCompactPreview.%@",key]]=compact[key];
        NSDictionary *expandedPreview=ExpandedCompactPreview();
        checks[@"onlineExpandedCompactPreviewPreparedInBackground"]=expandedPreview[@"ok"]?:@NO;
        for(NSString *key in expandedPreview)if(![key isEqual:@"ok"])
            checks[[NSString stringWithFormat:@"onlineExpandedCompactPreview.%@",key]]=expandedPreview[key];
        NSDictionary *adaptive=AdaptiveReadRanges(folder);
        checks[@"onlineAdaptiveReadRanges"]=adaptive[@"ok"]?:@NO;
        for(NSString *key in adaptive)if(![key isEqual:@"ok"])
            checks[[NSString stringWithFormat:@"onlineAdaptiveReadRanges.%@",key]]=adaptive[key];
        NSString *style=[folder stringByAppendingPathComponent:@"Text/style.css"];
        checks[@"onlineCompactRepairAvoidsNetwork"]=@([book materialize:@"Text/style.css" inFolder:folder error:nil]&&
            Damage(style,4)&&[book materialize:@"Text/style.css" inFolder:folder error:nil]&&
            [[NSData dataWithContentsOfFile:style] isEqual:UTF8(@"p { color: black; }")]&&client.requests==2);
        BOOL (^correct)(NSUInteger)=^BOOL(NSUInteger i){
            NSData *stored=[NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:ChapterName(i)]];
            return [stored isEqual:Chapter(i)];
        };
        checks[@"onlineReadBeforeAudio"]=@([book materialize:ChapterName(1) inFolder:folder error:nil]&&
            correct(1)&&!correct(0)&&!correct(2)&&!client.soundBytes&&client.requests==3);
        BOOL warmed=Warm(book,folder);
        checks[@"onlineAdjacentBackgroundReads"]=@(warmed&&correct(0)&&correct(1)&&correct(2)&&
            !correct(3)&&client.requests==6&&client.soundBytes==audio.length);
        NSURL *cancelURL=[NSURL URLWithString:[NSString stringWithFormat:@"https://fixture.invalid/%@.epub",[NSUUID UUID].UUIDString]];
        RBFixtureRanges *cancelClient=[[RBFixtureRanges alloc] initWithURL:cancelURL session:nil];
        cancelClient.bytes=client.bytes;cancelClient.audio=audio;cancelClient.fixtureHash=client.fixtureHash;
        RBFixturePublication *cancelBook=[[RBFixturePublication alloc] initWithURL:cancelURL session:nil];
        [cancelBook setValue:cancelClient forKey:@"client"];
        NSString *cancelFolder=[folder stringByAppendingPathComponent:@"cancelled-warmup"];
        BOOL cancelPrepared=[fm createDirectoryAtPath:cancelFolder withIntermediateDirectories:YES attributes:nil error:nil]&&
            [cancelBook prepare:nil];
        BOOL cancelled=cancelPrepared&&WarmCancelled(cancelBook,cancelClient,cancelFolder);
        checks[@"onlineMemoryPressureCancelsQueuedWarmup"]=@(cancelled);
        checks[@"onlineMaterializedCacheBudget"]=@(MaterializedCacheBudget(folder));
        checks[@"onlineAudioCachePreservesActiveAndCurrent"]=@(AudioCacheBudget());
        [cancelBook cancel];
        if(!warmed)return checks;
        NSUInteger sent=client.sent;
        NSString *soundPath=[book audioArchive:Sound error:nil];
        NSData *payload=soundPath?[service dataForMember:Sound archive:soundPath maximumBytes:192*1024 error:nil]:nil;
        checks[@"onlineAudioSeparateAndReusable"]=@([payload isEqual:[NSMutableData dataWithLength:192*1024]]&&
            [service entriesForArchive:soundPath error:nil].count==1&&client.sent==sent);
        checks[@"onlineWarmCacheReused"]=@([book materialize:ChapterName(2) inFolder:folder error:nil]&&
            [book materialize:ChapterName(0) inFolder:folder error:nil]&&client.sent==sent);
        checks[@"onlineMemberTypesEnforced"]=@(![book materialize:Sound inFolder:folder error:nil]&&
            ![book audioArchive:ChapterName(0) error:nil]&&![book materialize:@"../escape.xhtml" inFolder:folder error:nil]&&client.sent==sent);
        RBFixturePublication *again=[[RBFixturePublication alloc] initWithURL:url session:nil];
        [again setValue:client forKey:@"client"];
        checks[@"onlineReopenUsesSameEdition"]=@([again prepare:nil]&&[again.readingKey isEqual:book.readingKey]&&
            [again.structurePath isEqual:book.structurePath]&&[[again audioArchive:Sound error:nil] isEqual:soundPath]&&
            client.sent==sent+65557&&client.soundBytes==audio.length);
        client.shortRead=YES;
        BOOL incomplete=![book materialize:ChapterName(3) inFolder:folder error:nil]&&
            ![fm fileExistsAtPath:[folder stringByAppendingPathComponent:ChapterName(3)]];
        client.shortRead=NO;
        checks[@"onlineIncompleteMemberRetry"]=@(incomplete&&[book materialize:ChapterName(3) inFolder:folder error:nil]&&correct(3));
        NSUInteger beforeFind=client.requests;
        [checks addEntriesFromDictionary:RBRemoteFindValidation(book)];
        checks[@"onlineFindFetchesOnlyOneChapter"]=@(client.requests==beforeFind+1&&client.soundBytes==audio.length);
        uint64_t expanded=0,record=0;
        checks[@"onlineDirectorySizesWithoutNetwork"]=@([book chapter:ChapterName(3) expandedBytes:&expanded recordBytes:&record]&&
            expanded==Chapter(3).length&&record>expanded&&![book chapter:Sound expandedBytes:NULL recordBytes:NULL]&&
            ![book chapter:@"unknown.html" expandedBytes:NULL recordBytes:NULL]&&client.requests==beforeFind+1);
        NSString *third=[folder stringByAppendingPathComponent:ChapterName(3)];
        NSUInteger before=client.requests;
        checks[@"onlineRejectsAndRepairsCorruptText"]=@(Damage(third,4)&&![book hasCachedChapter:ChapterName(3) inFolder:folder]&&
            [book materialize:ChapterName(3) inFolder:folder error:nil]&&correct(3)&&client.requests==before+1);
        before=client.requests;
        checks[@"onlineAudioRepairHonorsLimit"]=@(Damage(soundPath,100)&&
            ![book extractAudio:Sound inFolder:folder maximumBytes:1 error:nil]&&client.requests==before);
        checks[@"onlineRepairsCorruptNarrationOnce"]=@([book extractAudio:Sound inFolder:folder maximumBytes:192*1024 error:nil]&&
            [[NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:Sound]] isEqual:payload]&&client.requests==before+1);
        before=client.requests;
        RBTextAudit *reader=Damage(again.structurePath,38)?[again openForReading:nil]:nil;
        checks[@"onlineRepairsCorruptStructureOnce"]=@(reader.chapterPaths.count==7&&client.requests==before+1);
        NSDictionary *options=@{@"fontSize":@22,@"customCSS":@"p { margin-bottom: 12pt; }"};
        RBOnlineReadingWindow *window=[[RBOnlineReadingWindow alloc] initWithReader:reader options:options];
        checks[@"pagedWindowMatchesOnlyThisReaderAndStyle"]=@(window&&[window matchesReader:reader options:options]&&
            ![window matchesReader:reader options:@{@"fontSize":@22}]&&![window matchesReader:[RBTextAudit new] options:options]&&
            ![[RBOnlineReadingWindow alloc] initWithReader:reader options:@{@"continuousReading":@YES}]&&
            ![[RBOnlineReadingWindow alloc] initWithReader:reader options:@{@"findTextOnly":@YES}]);
        NSString *first=ChapterName(0),*second=ChapterName(1),*art=ChapterName(5);
        // Keep this separate from the byte-count assertions above. The new
        // publication has its own cache lease and chapter 6 is never fetched.
        BOOL seeded=[again materialize:first inFolder:reader.cache error:nil]&&
            [again materialize:second inFolder:reader.cache error:nil]&&
            [again materialize:art inFolder:reader.cache error:nil];
        before=client.requests;
        NSDictionary *page=[window displayChapter:first error:nil];
        BOOL ahead=[window prepareIfCached:second];
        NSDictionary *other=[window displayChapter:second error:nil];
        checks[@"pagedWarmAndReturnWithoutRequests"]=@(seeded&&page&&other&&ahead&&page!=other&&
            [window displayChapter:first error:nil]==page&&client.requests==before&&window.reusedChapterCount==2);
        checks[@"pagedSkipsUncachedAndIllustrated"]=@(![window prepareIfCached:art]&&
            ![window prepareIfCached:ChapterName(6)]&&client.requests==before);
        NSString *onDisk=[reader.cache stringByAppendingPathComponent:first];
        BOOL damaged=Damage(onDisk,4);
        NSDictionary *repaired=[window displayChapter:first error:nil];
        checks[@"pagedCorruptionRefetchesSource"]=@(damaged&&page!=repaired&&
            [page[@"selectableText"] isEqual:repaired[@"selectableText"]]&&client.requests==before+1&&
            [again hasCachedChapter:first inFolder:reader.cache]&&window.reusedChapterCount==2);
        [window invalidate];
        checks[@"pagedDiscardStopsPreparation"]=@(![window matchesReader:reader options:options]&&
            ![window prepareIfCached:second]&&client.requests==before+1);
        CheckOfflineHandoff(checks,client.bytes,audio,folder);
        sent=client.sent;[book cancel];
        checks[@"onlineCancellationStopsRequests"]=@(book.cancelled&&client.stopped&&
            ![book materialize:ChapterName(4) inFolder:folder error:nil]&&![book audioArchive:Sound error:nil]&&
            !correct(4)&&client.sent==sent);
    }@finally{
        [book cancel];
        [fm removeItemAtPath:folder error:nil];
        NSString *root=[book valueForKey:@"root"];
        if(root.lastPathComponent.length==64&&[root.stringByDeletingLastPathComponent.lastPathComponent isEqual:@"MinstrelOnline-v1"])
            [fm removeItemAtPath:root error:nil];
    }
    return checks;
}
#endif

NSDictionary *RBRemotePublicationValidation(void) {
#ifdef RB_VALIDATION_MAILBOX
    if([NSBundle.mainBundle.bundleIdentifier isEqual:@"local.dev.minstreltext.validation"]){
        // This synchronous fixture hook can run on main. Keep all actual
        // publication reads on workers and bound the test window.
        __block NSDictionary *result=nil;
        dispatch_group_t group=dispatch_group_create();
        dispatch_group_async(group,dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{
            @autoreleasepool {result=Exercise();}
        });
        if(dispatch_group_wait(group,dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC))!=0)
            return @{@"onlineFixtureDeadline":@NO};
        return result?:@{@"onlineFixtureRan":@NO};
    }
#endif
    return @{};
}
