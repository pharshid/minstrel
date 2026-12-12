#import "RBTransferRecord.h"
#import "RBTransferCore.h"
#import "RBTransferTask.h"
#import "RBParallelDownload.h"
#import <CommonCrypto/CommonDigest.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>

NSString *RBTransferHeader(NSHTTPURLResponse *response,NSString *name) {
    for(NSString *field in response.allHeaderFields)
        if([field caseInsensitiveCompare:name]==NSOrderedSame)return [response.allHeaderFields[field] description];
    return nil;
}
static NSString *Digest(CC_SHA256_CTX hash) {
    unsigned char result[CC_SHA256_DIGEST_LENGTH];CC_SHA256_Final(result,&hash);
    NSMutableString *hex=[NSMutableString string];
    for(size_t i=0;i<sizeof result;i++)[hex appendFormat:@"%02x",result[i]];
    return hex;
}
NSString *RBTransferIdentity(NSString *text) {
    NSData *utf8=[text dataUsingEncoding:NSUTF8StringEncoding];if(!utf8.length)return nil;
    CC_SHA256_CTX hash;CC_SHA256_Init(&hash);CC_SHA256_Update(&hash,utf8.bytes,(CC_LONG)utf8.length);
    return Digest(hash);
}
BOOL RBTransferPublicURL(NSURL *url) {
    return url&&!url.query&&!url.fragment&&!url.user&&!url.password&&!url.parameterString&&
           [url.absoluteString rangeOfString:@"?"].location==NSNotFound&&RBOPDSURL(url.absoluteString,nil)!=nil;
}
static NSString *Folder(void) {
    NSString *base=NSSearchPathForDirectoriesInDomains(NSLibraryDirectory,NSUserDomainMask,YES).firstObject;
    return [base stringByAppendingPathComponent:@"MinstrelTransfers"];
}
static BOOL EnsureFolder(NSString *folder) {
    if(!folder.length)return NO;
    struct stat s;
    if(lstat(folder.fileSystemRepresentation,&s)==0)return S_ISDIR(s.st_mode);
    if(errno!=ENOENT||mkdir(folder.fileSystemRepresentation,0700))return NO;
    [[NSURL fileURLWithPath:folder] setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    return YES;
}
static BOOL HashFile(NSString *path,uint64_t size,BOOL allowExcess,CC_SHA256_CTX *hash,BOOL (^cancel)(void)) {
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_NONBLOCK);
    if(fd<0)return NO;
    struct stat s;
    BOOL ok=!fstat(fd,&s)&&S_ISREG(s.st_mode)&&s.st_size>=0&&
        (allowExcess?(uint64_t)s.st_size>=size:(uint64_t)s.st_size==size);
    CC_SHA256_Init(hash);
    unsigned char buffer[32768];
    while(ok&&size){
        if(cancel&&cancel()){ok=NO;break;}
        ssize_t n=read(fd,buffer,(size_t)MIN(size,sizeof buffer));
        if(n<0&&errno==EINTR)continue;
        if(n<=0){ok=NO;break;}
        CC_SHA256_Update(hash,buffer,(CC_LONG)n);size-=(uint64_t)n;
    }
    close(fd);return ok;
}
@interface RBTransferRecord () {
    CC_SHA256_CTX _hash;
}
@property(nonatomic,readwrite,copy) NSURL *source;
@property(nonatomic,readwrite,copy) NSString *title,*partial,*etag;
@property(nonatomic,copy) NSString *manifest,*digest;
@property(nonatomic,readwrite) RBOPDSKind kind;
@property(nonatomic,readwrite) uint64_t bytes,total;
@property(nonatomic,readwrite) BOOL persistent;
@end
@implementation RBTransferRecord
- (instancetype)initWithURL:(NSURL *)url kind:(RBOPDSKind)kind title:(NSString *)title sessionOnly:(BOOL)sessionOnly {
    if((self=[super init])){
        _source=[url copy];_title=[title copy];_kind=kind;
        _persistent=!sessionOnly&&RBTransferPublicURL(url);
        [self useBase:[Folder() stringByAppendingPathComponent:[NSUUID UUID].UUIDString]];
        CC_SHA256_Init(&_hash);
    }return self;
}
- (void)useBase:(NSString *)base {
    self.partial=[base stringByAppendingPathExtension:@"part"];
    self.manifest=[base stringByAppendingPathExtension:@"plist"];
}
- (BOOL)save:(NSString *)publishing {
    if(!self.persistent)return YES;
    NSMutableDictionary *record=[@{@"address":self.source.absoluteString,@"title":self.title,@"kind":@(self.kind),
        @"bytes":@(self.bytes),@"total":@(self.total),@"etag":self.etag?:@"",@"sha256":self.digest?:@""} mutableCopy];
    if(publishing)record[@"publishing"]=publishing;
    return [record writeToFile:self.manifest atomically:YES];
}
+ (NSArray *)restoreRecords {return [self restoreFolder:Folder()];}
+ (NSArray *)restoreFolder:(NSString *)folder {
    if(!EnsureFolder(folder))return @[];
    NSFileManager *files=[NSFileManager defaultManager];
    NSArray *names=[files contentsOfDirectoryAtPath:folder error:nil];
    NSMutableArray *jobs=[NSMutableArray array];NSMutableSet *owned=[NSMutableSet set];
    for(NSString *name in names){
        NSString *uuid=name.stringByDeletingPathExtension;
        if(![name.pathExtension isEqual:@"plist"]||![[NSUUID alloc] initWithUUIDString:uuid])continue;
        NSString *path=[folder stringByAppendingPathComponent:name];
        struct stat s;
        if(lstat(path.fileSystemRepresentation,&s)||!S_ISREG(s.st_mode)||s.st_size>65536)continue;
        NSDictionary *row=[NSDictionary dictionaryWithContentsOfFile:path];BOOL valid=row!=nil;
        for(NSString *field in @[@"address",@"title",@"etag",@"sha256"])if(![row[field] isKindOfClass:NSString.class])valid=NO;
        for(NSString *field in @[@"kind",@"bytes",@"total"])if(![row[field] isKindOfClass:NSNumber.class])valid=NO;
        if(!valid)continue;
        NSURL *url=RBOPDSURL(row[@"address"],nil);
        RBOPDSKind kind=[row[@"kind"] unsignedIntValue];
        if(!RBTransferPublicURL(url)||!RBOPDSFileExtension(kind)||[row[@"title"] length]>4096)continue;
        RBTransferRecord *job=[[self alloc] initWithURL:url kind:kind title:row[@"title"] sessionOnly:NO];
        [job useBase:[folder stringByAppendingPathComponent:uuid]];
        job.bytes=[row[@"bytes"] unsignedLongLongValue];job.total=[row[@"total"] unsignedLongLongValue];
        job.etag=row[@"etag"];job.digest=row[@"sha256"];
        // A crash may land between durable publication and manifest cleanup.
        NSString *published=row[@"publishing"];
        if([published isKindOfClass:NSString.class]&&[published.lastPathComponent isEqual:published]&&
           [published.pathExtension isEqual:RBOPDSFileExtension(kind)]&&job.bytes>0&&job.bytes<=RBOPDSDownloadLimit){
            NSString *docs=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
            CC_SHA256_CTX hash;
            if(HashFile([docs stringByAppendingPathComponent:published],job.bytes,NO,&hash,nil)&&[Digest(hash) isEqual:job.digest]){
                [job discard];continue;
            }
        }
        [owned addObject:job.partial.lastPathComponent];[jobs addObject:job];
    }
    // Never delete a part while an unreadable manifest may still own it.
    NSSet *all=[NSSet setWithArray:names];
    for(NSString *name in names){
        NSString *uuid=name.stringByDeletingPathExtension;
        if([name.pathExtension isEqual:@"part"]&&[[NSUUID alloc] initWithUUIDString:uuid]&&
           ![owned containsObject:name]&&![all containsObject:[uuid stringByAppendingPathExtension:@"plist"]])
            unlink([folder stringByAppendingPathComponent:name].fileSystemRepresentation);
    }
    return jobs;
}
- (BOOL)canResumeVerification {
    return !self.persistent&&self.kind==RBOPDSEPUB&&self.bytes&&self.bytes==self.total&&
        self.total<=RBOPDSDownloadLimit&&RBTransferStrongTag(self.etag.UTF8String)&&
        [self.etag isEqual:self.boundMetadata[@"etag"]]&&[self.digest isEqual:self.boundMetadata[@"sha256"]];
}
- (void)invalidateVerification {
    // Drop the eligibility marker, keeping the private file until a checked
    // replacement response arrives or the user explicitly cancels.
    if(self.bytes==self.total)self.digest=nil;
}
- (BOOL)hasPrefix {
    return self.bytes&&self.bytes<self.total&&self.total<=RBOPDSDownloadLimit&&
        RBTransferStrongTag(self.etag.UTF8String)&&self.digest.length;
}
- (BOOL)applyPrefix:(const CC_SHA256_CTX *)hash {
    if(hash)_hash=*hash;
    else {self.bytes=0;self.total=0;self.etag=nil;self.digest=nil;self.boundMetadata=nil;CC_SHA256_Init(&_hash);}
    return [self save:nil];
}
- (BOOL)prepareWithCancellation:(BOOL (^)(void))cancel {
    if(!EnsureFolder(self.partial.stringByDeletingLastPathComponent))return NO;
    if(self.canResumeVerification)return !(cancel&&cancel());
    CC_SHA256_CTX hash;
    BOOL usable=[self hasPrefix]&&HashFile(self.partial,self.bytes,YES,&hash,cancel)&&
        [Digest(hash) isEqual:self.digest];
    if(cancel&&cancel())return NO;
    return [self applyPrefix:usable?&hash:NULL];
}
- (void)prepareForTransfer:(BOOL (^)(void))cancel completion:(void (^)(BOOL))completion {
    if(![self hasPrefix]){completion([self prepareWithCancellation:cancel]);return;}
    if(!EnsureFolder(self.partial.stringByDeletingLastPathComponent)){completion(NO);return;}
    // A large paused prefix must not stall the other download or catalog.
    // The old task's cancellation flag also covers a pause/resume race.
    NSString *path=self.partial,*digest=self.digest;
    uint64_t bytes=self.bytes;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
        CC_SHA256_CTX hash={0};
        BOOL usable=HashFile(path,bytes,YES,&hash,cancel)&&[Digest(hash) isEqual:digest];
        [RBTransferQueue() addOperationWithBlock:^{
            if((cancel&&cancel())||self.bytes!=bytes||![self.partial isEqual:path]||![self.digest isEqual:digest]){
                completion(NO);return;
            }
            completion([self applyPrefix:usable?&hash:NULL]);
        }];
    }});
}
- (void)applyRange:(NSMutableURLRequest *)request {
    if(!self.bytes||self.bytes>=self.total||![request.URL.absoluteString isEqual:self.source.absoluteString])return;
    [request setValue:[NSString stringWithFormat:@"bytes=%llu-",self.bytes] forHTTPHeaderField:@"Range"];
    [request setValue:self.etag forHTTPHeaderField:@"If-Range"];
}
- (BOOL)acceptsPartial:(NSHTTPURLResponse *)response {
    return response.statusCode==206&&[self.source.absoluteString isEqual:response.URL.absoluteString]&&
        RBTransferMatchesRange(RBTransferHeader(response,@"Content-Range").UTF8String,self.bytes,self.total,
        response.expectedContentLength,self.etag.UTF8String,RBTransferHeader(response,@"ETag").UTF8String);
}
- (int)openPrefix:(BOOL)append total:(uint64_t)total tag:(NSString *)tag {
    if(!append){
        self.bytes=0;self.total=total;self.boundMetadata=nil;
        self.etag=tag;
        self.digest=nil;CC_SHA256_Init(&_hash);
        if(![self save:nil])return -1;
        if(unlink(self.partial.fileSystemRepresentation)&&errno!=ENOENT)return -1;
    }
    int fd=open(self.partial.fileSystemRepresentation,O_WRONLY|O_NOFOLLOW|(append?0:(O_CREAT|O_EXCL)),0600);
    if(fd<0)return -1;
    struct stat st;
    if(fstat(fd,&st)||!S_ISREG(st.st_mode)||st.st_nlink!=1||(uint64_t)st.st_size<self.bytes||
       ftruncate(fd,(off_t)self.bytes)||lseek(fd,(off_t)self.bytes,SEEK_SET)!=(off_t)self.bytes){
        close(fd);return -1;
    }return fd;
}
- (int)openForResponse:(NSHTTPURLResponse *)response {
    BOOL append=[self acceptsPartial:response];
    if(!append&&response.statusCode!=200)return -1;
    NSString *tag=RBTransferHeader(response,@"ETag");
    if(![response.URL.absoluteString isEqual:self.source.absoluteString]||!RBTransferStrongTag(tag.UTF8String))tag=nil;
    return [self openPrefix:append total:response.expectedContentLength>0?(uint64_t)response.expectedContentLength:0 tag:tag];
}
- (int)openForSegments:(NSDictionary *)metadata total:(uint64_t)total {
    NSString *tag=metadata[@"etag"];
    if(self.persistent||self.kind!=RBOPDSEPUB||!RBTransferStrongTag(tag.UTF8String)||
       total>RBOPDSDownloadLimit||self.bytes>=total)return -1;
    if(self.bytes&&(self.total!=total||![self.etag isEqual:tag]||
        ![self.boundMetadata isEqual:metadata]))return -1;
    int fd=[self openPrefix:self.bytes!=0 total:total tag:tag];
    if(fd>=0)self.boundMetadata=metadata;
    return fd;
}
- (BOOL)matchesStreamDigest:(NSString *)sha256 {
    return self.bytes==self.total&&self.bytes&&[Digest(_hash) isEqual:sha256];
}
- (void)append:(const void *)bytes length:(NSUInteger)length {
    CC_SHA256_Update(&_hash,bytes,(CC_LONG)length);self.bytes+=length;
}
- (BOOL)checkpoint:(int)fd {
    if(fd<0||fsync(fd))return NO;
    self.digest=Digest(_hash);return [self save:nil];
}
- (BOOL)verifyWithCancellation:(BOOL (^)(void))cancel {
    CC_SHA256_CTX actual;
    return HashFile(self.partial,self.bytes,NO,&actual,cancel)&&[Digest(actual) isEqual:Digest(_hash)];
}
- (void)verifyForTransfer:(BOOL (^)(void))cancel completion:(void (^)(BOOL))completion {
    NSString *path=self.partial,*digest=Digest(_hash);
    uint64_t size=self.bytes;
    struct stat before;
    if(!size||size>RBOPDSDownloadLimit||!path.length||lstat(path.fileSystemRepresentation,&before)||
       !S_ISREG(before.st_mode)||before.st_nlink!=1||(uint64_t)before.st_size!=size){completion(NO);return;}
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW,0),^{@autoreleasepool{
        CC_SHA256_CTX hash;
        BOOL ok=HashFile(path,size,NO,&hash,cancel)&&[Digest(hash) isEqual:digest];
        [RBTransferQueue() addOperationWithBlock:^{
            // A successful hash of an unlinked file is not proof of the file
            // now visible at its old path, even if the new copy is the same size.
            struct stat after;
            BOOL unchanged=ok&&!(cancel&&cancel())&&self.bytes==size&&[self.partial isEqual:path]&&
                [Digest(self->_hash) isEqual:digest]&&!lstat(path.fileSystemRepresentation,&after)&&
                S_ISREG(after.st_mode)&&after.st_nlink==1&&before.st_dev==after.st_dev&&before.st_ino==after.st_ino&&
                before.st_size==after.st_size&&before.st_mtimespec.tv_sec==after.st_mtimespec.tv_sec&&
                before.st_mtimespec.tv_nsec==after.st_mtimespec.tv_nsec&&before.st_ctimespec.tv_sec==after.st_ctimespec.tv_sec&&
                before.st_ctimespec.tv_nsec==after.st_ctimespec.tv_nsec;
            completion(unchanged);
        }];
    }});
}
- (BOOL)willPublish:(NSString *)name {self.digest=Digest(_hash);return [self save:name];}
- (void)discard {
    unlink(self.partial.fileSystemRepresentation);
    if(self.persistent)unlink(self.manifest.fileSystemRepresentation);
    self.bytes=0;self.total=0;self.etag=nil;self.digest=nil;self.boundMetadata=nil;
}
@end

// Exercise both sides of each worker handoff with only a tiny private file.
// No run-loop pumping or network requests are needed by the fixture.
static BOOL CheckFileWorker(RBTransferRecord *record,BOOL full,BOOL interrupt,NSData *replacement) {
    if(!record.bytes||![NSThread isMainThread])return NO;
    uint64_t before=record.bytes;
    NSString *path=record.partial;
    NSCondition *gate=[NSCondition new];
    __block BOOL done=NO,observedWorker=NO,replaced=NO,passed=NO;
    [gate lock];
    [RBTransferQueue() addOperationWithBlock:^{
        BOOL (^cancel)(void)=^BOOL{
            if([NSOperationQueue currentQueue]!=RBTransferQueue()){
                observedWorker=YES;
                if(replacement&&!replaced)replaced=[replacement writeToFile:path atomically:YES];
            }
            return interrupt;
        };
        void (^completion)(BOOL)=^(BOOL ok){
            [gate lock];
            passed=observedWorker&&(!replacement||replaced)&&ok==(!interrupt&&!replacement)&&
                record.bytes==before&&[NSOperationQueue currentQueue]==RBTransferQueue();
            done=YES;[gate signal];[gate unlock];
        };
        if(full)[record verifyForTransfer:cancel completion:completion];
        else [record prepareForTransfer:cancel completion:completion];
    }];
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:3];
    while(!done&&[gate waitUntilDate:deadline]){}
    BOOL result=done&&passed;
    [gate unlock];return result;
}
NSDictionary *RBTransferRecordValidation(void) {
    NSString *folder=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    NSURL *url=[NSURL URLWithString:@"https://catalog.example/audio.mp3"];
    RBTransferRecord *record=[[RBTransferRecord alloc] initWithURL:url kind:RBOPDSMP3 title:@"Fixture" sessionOnly:NO];
    [record useBase:[folder stringByAppendingPathComponent:[NSUUID UUID].UUIDString]];
    NSHTTPURLResponse *(^response)(NSInteger,NSString *)=^NSHTTPURLResponse *(NSInteger status,NSString *tag){
        return [[NSHTTPURLResponse alloc] initWithURL:url statusCode:status HTTPVersion:@"HTTP/1.1"
            headerFields:@{@"ETag":tag,@"Content-Length":status==200?@"8":@"4",@"Content-Range":@"bytes 4-7/8"}];
    };
    NSString *tag=@"\"edition\"";
    BOOL ok=[record prepareWithCancellation:nil];
    int fd=ok?[record openForResponse:response(200,tag)]:-1;
    ok=fd>=0&&write(fd,"abcd",4)==4;[record append:"abcd" length:4];
    ok=ok&&[record checkpoint:fd]&&write(fd,"x",1)==1;if(fd>=0)close(fd);
    RBTransferRecord *restored=[RBTransferRecord restoreFolder:folder].firstObject;
    ok=ok&&[restored prepareWithCancellation:nil]&&restored.bytes==4;
    BOOL interrupted=ok&&CheckFileWorker(restored,NO,YES,nil);
    BOOL worker=ok&&CheckFileWorker(restored,NO,NO,nil);
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:url];[restored applyRange:request];
    BOOL range=ok&&[[request valueForHTTPHeaderField:@"If-Range"] isEqual:tag]&&
        [[request valueForHTTPHeaderField:@"Range"] isEqual:@"bytes=4-"]&&[restored acceptsPartial:response(206,tag)]&&
        ![restored acceptsPartial:response(206,@"\"changed\"")];
    fd=range?[restored openForResponse:response(206,tag)]:-1;
    BOOL complete=fd>=0&&write(fd,"efgh",4)==4;if(fd>=0)close(fd);
    [restored append:"efgh" length:4];
    complete=complete&&[restored verifyWithCancellation:nil]&&![restored verifyWithCancellation:^BOOL{return YES;}];
    BOOL asyncHash=complete&&CheckFileWorker(restored,YES,NO,nil);
    BOOL cancelledHash=complete&&CheckFileWorker(restored,YES,YES,nil);
    BOOL replacedHash=complete&&CheckFileWorker(restored,YES,NO,[@"abcdefgh" dataUsingEncoding:NSUTF8StringEncoding]);
    BOOL changed=ok&&[@"badbytes" writeToFile:record.partial atomically:YES encoding:NSUTF8StringEncoding error:nil]&&
        ![restored verifyWithCancellation:nil]&&[record prepareWithCancellation:nil]&&!record.bytes;
    [record discard];
    RBTransferRecord *bound=[[RBTransferRecord alloc] initWithURL:[NSURL URLWithString:@"https://story.example/file"]
        kind:RBOPDSEPUB title:@"Range fixture" sessionOnly:YES];
    [bound useBase:[folder stringByAppendingPathComponent:[NSUUID UUID].UUIDString]];
    NSDictionary *meta=@{@"etag":tag,@"sha256":@"9c56cc51b374c3ba189210d5b6d4bf57790d351c96c47c02190ecf1e430635ab"};
    fd=[bound prepareWithCancellation:nil]?[bound openForSegments:meta total:8]:-1;
    BOOL saved=fd>=0&&write(fd,"abcd",4)==4;
    if(saved){[bound append:"abcd" length:4];saved=[bound checkpoint:fd];}
    if(fd>=0)close(fd);
    saved=saved&&[bound prepareWithCancellation:nil]&&bound.bytes==4&&[bound.boundMetadata isEqual:meta]&&
        ![[NSFileManager defaultManager] fileExistsAtPath:bound.manifest];
    int mismatch=[bound openForSegments:@{@"etag":tag,@"sha256":@"changed"} total:8];
    if(mismatch>=0)close(mismatch);
    fd=saved?[bound openForSegments:meta total:8]:-1;
    BOOL joined=fd>=0&&write(fd,"efgh",4)==4;
    if(joined){[bound append:"efgh" length:4];joined=[bound checkpoint:fd];}
    if(fd>=0)close(fd);
    joined=joined&&[bound matchesStreamDigest:meta[@"sha256"]]&&![bound matchesStreamDigest:@"changed"]&&
        [bound verifyWithCancellation:nil];
    NSMutableURLRequest *whole=[NSMutableURLRequest requestWithURL:bound.source];
    [bound applyRange:whole];
    BOOL wholeKept=joined&&bound.canResumeVerification&&[bound prepareWithCancellation:nil]&&bound.bytes==8&&
        ![whole valueForHTTPHeaderField:@"Range"]&&![whole valueForHTTPHeaderField:@"If-Range"];
    [bound invalidateVerification];
    BOOL invalidated=!bound.canResumeVerification&&[bound prepareWithCancellation:nil]&&!bound.bytes;
    [bound discard];[[NSFileManager defaultManager] removeItemAtPath:folder error:nil];
    NSMutableDictionary *results=[RBParallelDownloadValidation() mutableCopy];
    results[@"parallelSessionBoundPrefixResume"]=@(saved&&mismatch<0&&joined&&!bound.boundMetadata);
    results[@"transferFullFileHashOutsideSerialQueue"]=@(asyncHash);
    results[@"transferFullFileHashHonorsCancellation"]=@(cancelledHash);
    results[@"transferFullFileHashRejectsReplacedInode"]=@(replacedHash);
    results[@"transferCancelledPrefixCanResume"]=@(interrupted&&complete);
    results[@"transferResumeHashesOutsideSerialQueue"]=@(worker&&complete);
    results[@"transferCompleteCheckpointNeverRequestsPastEOF"]=@(wholeKept&&invalidated);
    [results addEntriesFromDictionary:@{@"transferRestoreExactRange":@(range),@"transferFullDigestAndCancellation":@(complete),
        @"transferCorruptPrefixRestarts":@(changed),@"transferSignedURLNotStored":@(!RBTransferPublicURL([NSURL URLWithString:@"https://catalog.example/f?key=private"]))}];
    return results;
}
