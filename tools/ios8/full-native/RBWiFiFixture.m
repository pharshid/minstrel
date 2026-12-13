// Explicit, validation-bundle-only live range exercise. No account or real book.
// The synthetic fixture uses the same range and timestamp contract as Storyteller.
#ifdef RB_VALIDATION_MAILBOX
#import "RBRemotePublication.h"
#import "RBValidationMailbox.h"
#import "RBTextAudit.h"
#import "RBParallelDownload.h"
#import "RBStorytellerLogin.h"
#import <CommonCrypto/CommonDigest.h>
#include <unistd.h>
#include <stdio.h>
static const char *const FixtureSHA="e5425ea89f705f4da906edd30a5f9c4ef7c54582e727756f8a70924f3dd164fe";
enum {FixtureBytes=84094247};
static NSString *Digest(CC_SHA256_CTX *context) {
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];CC_SHA256_Final(hash,context);
    NSMutableString *hex=[NSMutableString string];
    for(unsigned i=0;i<sizeof(hash);i++)[hex appendFormat:@"%02x",hash[i]];
    return hex;
}

@interface RBWiFiFixture : NSObject <RBParallelSink> {
    CC_SHA256_CTX _hash;
    FILE *_file;
}
@property(nonatomic,strong) NSURL *url;
@property(nonatomic,strong) RBParallelDownload *downloader;
@property(nonatomic,strong) NSMutableDictionary *report;
@property(nonatomic,strong) NSCondition *state;
@property(nonatomic) BOOL done;
@property(nonatomic) uint64_t count;
@property(nonatomic,copy) NSString *checksum;
@property(nonatomic,copy) NSString *failure;
@property(nonatomic) NSUInteger requests;
@end
@implementation RBWiFiFixture
- (void)dealloc { if(_file)fclose(_file); }
- (NSMutableURLRequest *)parallelRequest {
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:self.url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20];
    request.HTTPShouldHandleCookies=NO;
    [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    self.requests++;return request;
}
- (BOOL)parallelOpen:(NSDictionary *)metadata {
    self.checksum=metadata[@"sha256"];
    if(strcmp(self.checksum.UTF8String?:"",FixtureSHA))return NO;
    NSString *path=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSDictionary *fs=[NSFileManager.defaultManager attributesOfFileSystemForPath:NSTemporaryDirectory() error:nil];
    if([fs[NSFileSystemFreeSize] unsignedLongLongValue]<FixtureBytes+64*1024*1024)return NO;
    _file=fopen(path.fileSystemRepresentation,"w+b");
    if(!_file)return NO;
    // The test can only use an anonymous temporary file, even if terminated.
    return unlink(path.fileSystemRepresentation)==0;
}
- (BOOL)parallelWrite:(NSData *)data {
    if(!_file||self.count+data.length>FixtureBytes||fwrite(data.bytes,1,data.length,_file)!=data.length)return NO;
    self.count+=data.length;CC_SHA256_Update(&_hash,data.bytes,(CC_LONG)data.length);return YES;
}
- (void)parallelProgress:(uint64_t)received retrying:(BOOL)retry {}
- (void)parallelUnauthorized {}
- (void)parallelComplete:(NSError *)error fallback:(BOOL)fallback {
    [self.state lock];self.failure=fallback?@"Serial fallback":error.localizedDescription;
    self.done=YES;[self.state signal];[self.state unlock];
}
- (void)run {
    double start=[NSProcessInfo processInfo].systemUptime;
    NSError *issue=nil;
    RBTextAudit *publication=[RBTextAudit new];
    RBRemotePublication *book=[[RBRemotePublication alloc] initWithURL:self.url session:nil];
    // Isolate each cold-open measurement from previous fixture runs.
    [book setValue:NSUUID.UUID.UUIDString forKey:@"source"];
    publication.online=book;
    BOOL loaded=[book prepare:&issue];
    self.report[@"metadataSeconds"]=@([NSProcessInfo processInfo].systemUptime-start);
    if(!loaded||![publication prepareBookAtPath:book.structurePath error:&issue]){
        self.report[@"error"]=issue.localizedDescription?:@"Cannot open the fixture";return;
    }
    self.report[@"indexSeconds"]=@([NSProcessInfo processInfo].systemUptime-start);
    self.report[@"warm"]=@(publication.indexCacheHit);
    NSString *first=publication.chapterPaths.firstObject;
    NSDictionary *rendered=first?[publication renderChapter:first error:&issue]:nil;
    if(![rendered[@"text"] length]){self.report[@"error"]=issue.localizedDescription?:@"Missing first section";return;}
    self.report[@"firstRenderSeconds"]=@([NSProcessInfo processInfo].systemUptime-start);
    self.report[@"chapters"]=@(publication.chapterPaths.count);
    self.report[@"structureBytes"]=[NSFileManager.defaultManager attributesOfItemAtPath:book.structurePath error:nil][NSFileSize]?:@0;
    [publication warmAroundChapter:0];
    NSString *member=[publication.cuesByChapter[first] firstObject][@"audio"];
    if(!member||![publication extractAudio:member error:&issue]){
        self.report[@"error"]=issue.localizedDescription?:@"No audio for this chapter";return;
    }
    self.report[@"firstAudioSeconds"]=@([NSProcessInfo processInfo].systemUptime-start);
    [book cancel];
    RBRemotePublication *preview=[[RBRemotePublication alloc] initWithURL:self.url session:nil];
    [preview setValue:NSUUID.UUID.UUIDString forKey:@"source"];
    [preview beginPreview];
    NSCondition *gate=[preview valueForKey:@"gate"];
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:45];
    [gate lock];while([[preview valueForKey:@"preparing"] boolValue]&&[gate waitUntilDate:deadline]){}
    BOOL indexed=[preview valueForKey:@"preparedIndex"]!=nil;
    [gate unlock];
    double tap=[NSProcessInfo processInfo].systemUptime;
    RBTextAudit *ready=[preview openForReading:&issue];
    NSDictionary *page=ready?[ready renderChapter:ready.chapterPaths.firstObject error:&issue]:nil;
    self.report[@"primedRenderSeconds"]=@(NSProcessInfo.processInfo.systemUptime-tap);
    self.report[@"browseIndexed"]=@(indexed);
    if(!indexed||![page[@"text"] length]){self.report[@"error"]=issue.localizedDescription?:@"Cannot render primed section";return;}
    [preview cancel];
    self.state=[NSCondition new];
    CC_SHA256_Init(&_hash);
    NSDictionary *details=@{@"origin":@"https://192.168.137.1:18445",@"userID":@"11111111-1111-4111-8111-111111111111",
        @"bookUUID":@"22222222-2222-4222-8222-222222222222",@"formatUUID":@"33333333-3333-4333-8333-333333333333",
        @"format":@"readaloud",@"fingerprint":@"f:84094247:1767225600",@"size":@(FixtureBytes)};
    self.downloader=[[RBParallelDownload alloc] initWithDetails:details offset:0 metadata:nil sink:self];
    start=[NSProcessInfo processInfo].systemUptime;
    [RBTransferQueue() addOperationWithBlock:^{[self.downloader start];}];
    NSDate *transferDeadline=[NSDate dateWithTimeIntervalSinceNow:90];
    [self.state lock];while(!self.done&&[self.state waitUntilDate:transferDeadline]){}
    BOOL done=self.done;[self.state unlock];
    if(!done){
        [RBTransferQueue() addOperationWithBlock:^{[self.downloader cancel];}];
        self.report[@"error"]=@"Range run timed out";return;
    }
    double elapsed=[NSProcessInfo processInfo].systemUptime-start;
    self.report[@"bytes"]=@(self.count);
    self.report[@"requests"]=@(self.requests);
    [self.report addEntriesFromDictionary:self.downloader.laneSummary];
    self.report[@"totalMbps"]=@(8.*self.count/1e6/MAX(0.001,elapsed));
    BOOL ok=!self.failure&&self.requests>=21&&self.count==FixtureBytes&&[Digest(&_hash) isEqual:self.checksum]&&
        [self.report[@"sampled"] boolValue]&&[self.report[@"Mbps1"] doubleValue]>0&&
        [self.report[@"Mbps2"] doubleValue]>0&&[self.report[@"Mbps3"] doubleValue]>0;
    double verify=NSProcessInfo.processInfo.systemUptime;
    if(ok&&_file&&fflush(_file)==0&&fsync(fileno(_file))==0&&fseek(_file,0,SEEK_SET)==0){
        CC_SHA256_Init(&_hash);
        unsigned char buffer[32768];size_t n;uint64_t total=0;
        while((n=fread(buffer,1,sizeof(buffer),_file))>0){
            total+=n;CC_SHA256_Update(&_hash,buffer,(CC_LONG)n);
        }
        ok=!ferror(_file)&&total==FixtureBytes&&[Digest(&_hash) isEqual:self.checksum];
    }else ok=NO;
    self.report[@"diskVerifySeconds"]=@(NSProcessInfo.processInfo.systemUptime-verify);
    self.report[@"ok"]=@(ok);
    if(!ok)self.report[@"error"]=self.failure?:@"Offline verification failed";
}
@end

BOOL RBRunWiFiFixture(NSArray *arguments,UIViewController *controller){
    if(![NSBundle.mainBundle.bundleIdentifier isEqual:@"local.dev.minstreltext.validation"]||
       ![arguments containsObject:@"--verify-online-fixture"])return NO;
    RBWiFiFixture *test=[RBWiFiFixture new];
    test.url=[NSURL URLWithString:@"https://192.168.137.1:18445/api/v2/books/22222222-2222-4222-8222-222222222222/files?format=readaloud"];
    test.report=[@{@"ok":@NO,@"startedAt":[NSDate date]} mutableCopy];
    UILabel *label=[[UILabel alloc] initWithFrame:controller.view.bounds];
    label.backgroundColor=UIColor.whiteColor;label.textColor=UIColor.darkGrayColor;label.textAlignment=NSTextAlignmentCenter;
    label.text=@"Opening a synthetic EPUB over Wi-Fi…";[controller.view addSubview:label];
    [UIApplication sharedApplication].idleTimerDisabled=YES;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
        [test run];test.report[@"finishedAt"]=[NSDate date];
        NSString *docs=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
        BOOL saved=[test.report writeToFile:[docs stringByAppendingPathComponent:@"native-online-fixture.plist"] atomically:YES];
        dispatch_async(dispatch_get_main_queue(),^{
            [UIApplication sharedApplication].idleTimerDisabled=NO;
            label.text=!saved?@"Could not save the test results.":[test.report[@"ok"] boolValue]?@"Online reading and parallel transfers verified.":@"Online fixture check failed.";
            if(saved)RBFinishStandaloneMeasurement();
        });
    }});
    return YES;
}
#endif
