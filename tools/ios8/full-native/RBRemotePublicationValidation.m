#import "RBRemotePublication.h"

#ifdef RB_VALIDATION_MAILBOX
#import "RBRangeClient.h"
#import "RBArchiveService.h"
#import <dispatch/dispatch.h>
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
    return UTF8([NSString stringWithFormat:@"<html xmlns='http://www.w3.org/1999/xhtml'><head><title>Test</title></head><body><p>Chapter %lu.</p></body></html>",(unsigned long)i]);
}
static NSString *const Sound=@"Text/sound.m4a";
static NSString *const Package=@"Text/book.opf";
static NSString *ChapterName(NSUInteger i) {
    return [NSString stringWithFormat:@"Text/%lu.xhtml",(unsigned long)i];
}
static NSData *Fixture(NSRange *audio,NSUInteger *bootstrap) {
    NSMutableData *archive=[NSMutableData data],*directory=[NSMutableData data];
    __block uint16_t entries=0;
    void (^append)(NSString *,NSData *)=^(NSString *name,NSData *body){
        NSData *path=UTF8(name);
        uint32_t offset=(uint32_t)archive.length;
        uint32_t crc=(uint32_t)crc32(0,body.bytes,(uInt)body.length);
        for(NSMutableData *out in @[archive,directory]){
            BOOL central=out==directory;
            U32(out,central?0x02014b50:0x04034b50);
            if(central)U16(out,20);
            U16(out,20);U16(out,0);U16(out,0);U16(out,0);U16(out,33);
            U32(out,crc);U32(out,(uint32_t)body.length);U32(out,(uint32_t)body.length);
            U16(out,(uint16_t)path.length);U16(out,0);
            if(central){U16(out,0);U16(out,0);U16(out,0);U32(out,0);U32(out,offset);}
            [out appendData:path];
        }
        [archive appendData:body];entries++;
    };
    append(@"mimetype",UTF8(@"application/epub+zip"));
    append(@"META-INF/container.xml",UTF8(@"<container xmlns='urn:oasis:names:tc:opendocument:xmlns:container' version='1.0'><rootfiles><rootfile full-path='Text/book.opf' media-type='application/oebps-package+xml'/></rootfiles></container>"));
    NSMutableString *manifest=[NSMutableString string],*spine=[NSMutableString string];
    for(unsigned i=0;i<7;i++){
        [manifest appendFormat:@"<item id='c%u' href='%u.xhtml' media-type='application/xhtml+xml'/>",i,i];
        [spine appendFormat:@"<itemref idref='c%u'/>",i];
    }
    append(Package,UTF8([NSString stringWithFormat:@"<package xmlns='http://www.idpf.org/2007/opf' version='3.0'><metadata/><manifest>%@<item id='sound' href='sound.m4a' media-type='audio/mp4'/></manifest><spine>%@</spine></package>",manifest,spine]));
    *bootstrap=archive.length;
    // Synthetic media payload for transport and CRC checks only.
    append(Sound,[NSMutableData dataWithLength:192*1024]);
    *audio=NSMakeRange(*bootstrap,archive.length-*bootstrap);
    for(unsigned i=0;i<7;i++){
        append(ChapterName(i),Chapter(i));
        append([NSString stringWithFormat:@"Text/cover%u.png",i],[NSMutableData dataWithLength:i==6?66*1024:8]);
    }
    uint32_t start=(uint32_t)archive.length;
    [archive appendData:directory];
    U32(archive,0x06054b50);U16(archive,0);U16(archive,0);U16(archive,entries);U16(archive,entries);
    U32(archive,(uint32_t)directory.length);U32(archive,start);U16(archive,0);
    return archive;
}

@interface RBFixtureRanges : RBRangeClient
@property(nonatomic,strong) NSData *bytes;
@property(nonatomic) NSRange audio;
@property(nonatomic) NSUInteger sent,soundBytes,requests;
@property(nonatomic) BOOL shortRead,stopped;
@end
@implementation RBFixtureRanges
- (uint64_t)size {return self.bytes.length;}
- (NSString *)validator {return @"\"fixture-v1\"";}
- (BOOL)probe:(NSError **)error {return !self.stopped;}
- (void)cancel {@synchronized(self){self.stopped=YES;}}
- (NSData *)readFrom:(uint64_t)offset length:(NSUInteger)count error:(NSError **)error {
    @synchronized(self){
        if(self.stopped||offset>=self.size||!count||count>self.size-offset)return nil;
        NSRange range=NSMakeRange((NSUInteger)offset,count);
        self.requests++;self.sent+=count;self.soundBytes+=NSIntersectionRange(range,self.audio).length;
        if(self.shortRead)range.length--;
        return [self.bytes subdataWithRange:range];
    }
}
@end

// Keep the validation app's other fixtures out of this check's eviction policy.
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

static NSDictionary *Exercise(void) {
    NSMutableDictionary *checks=[NSMutableDictionary dictionary];
    NSURL *url=[NSURL URLWithString:[NSString stringWithFormat:@"https://fixture.invalid/%@.epub",[NSUUID UUID].UUIDString]];
    NSRange audio;NSUInteger prefix;
    RBFixtureRanges *client=[[RBFixtureRanges alloc] initWithURL:url session:nil];
    client.bytes=Fixture(&audio,&prefix);client.audio=audio;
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
        checks[@"onlineBootstrapSkipsNarration"]=@(core.count==3&&[core containsObject:Package]&&
            [book.members containsObject:Sound]&&![core containsObject:Sound]&&
            ![core containsObject:ChapterName(1)]&&client.requests==2&&client.sent==prefix+65557&&!client.soundBytes);
        BOOL (^correct)(NSUInteger)=^BOOL(NSUInteger i){
            NSData *stored=[NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:ChapterName(i)]];
            return [stored isEqual:Chapter(i)];
        };
        checks[@"onlineReadBeforeAudio"]=@([book materialize:ChapterName(1) inFolder:folder error:nil]&&
            correct(1)&&!correct(0)&&!correct(2)&&!client.soundBytes&&client.requests==3);
        BOOL warmed=Warm(book,folder);
        checks[@"onlineAdjacentBackgroundReads"]=@(warmed&&correct(0)&&correct(1)&&correct(2)&&
            !correct(3)&&client.requests==6&&client.soundBytes==audio.length);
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
