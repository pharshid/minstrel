#import "RBOPDSController.h"
#import "RBTransferTask.h"
#import "RBTransferRecord.h"
#import "RBTransferCore.h"
#import "RBParallelDownload.h"
#import "RBParallelRanges.h"
#import <CommonCrypto/CommonDigest.h>
#import "RBReaderStyle.h"
#import <math.h>
#import "RBOPDSCatalog.h"
#import "RBStorytellerLogin.h"
#import "RBStorytellerAcquisition.h"
#import "RBStorytellerPosition.h"
#import "RBArchiveService.h"
#import "RBRemotePublication.h"
#import "RBLocalLibrary.h"
#import <fcntl.h>
#import <unistd.h>
#import <sys/stat.h>
#import <errno.h>
#import <dirent.h>

// Delegate callbacks, writes and ownership sets share one serial queue.
// A closed Storyteller partial can be hashed from a read-only worker.
// Cancellation/commit flags have a short lock; that lock never covers file I/O.
static NSMutableSet *ActivePartials,*ActiveTransfers;
static BOOL CleanedPartials,OfflineFixtureWindow;
NSOperationQueue *RBTransferQueue(void) {
    static NSOperationQueue *queue;static dispatch_once_t once;
    dispatch_once(&once,^{queue=[NSOperationQueue new];queue.maxConcurrentOperationCount=1;queue.name=@"Minstrel.OPDSTransfer";});
    return queue;
}
static BOOL OnTransferQueue(void) {
    return [NSOperationQueue currentQueue]==RBTransferQueue()||([NSThread isMainThread]&&OfflineFixtureWindow);
}
static void OnMain(void (^work)(void)) {
    if([NSThread isMainThread])work();else dispatch_async(dispatch_get_main_queue(),work);
}
static void RemoveOrphanedPartials(NSString *folder) {
    if(CleanedPartials)return;CleanedPartials=YES;
    DIR *directory=opendir(folder.fileSystemRepresentation);if(!directory)return;
    struct dirent *entry;NSUInteger examined=0;
    while(examined++<512&&(entry=readdir(directory))){
        NSString *name=[NSString stringWithUTF8String:entry->d_name];
        if(![name.pathExtension isEqual:@"part"]||![[NSUUID alloc] initWithUUIDString:name.stringByDeletingPathExtension])continue;
        NSString *path=[folder stringByAppendingPathComponent:name];
        struct stat status;
        if(![ActivePartials containsObject:path]&&lstat(path.fileSystemRepresentation,&status)==0&&S_ISREG(status.st_mode))
            unlink(path.fileSystemRepresentation);
    }
    closedir(directory);
}

static NSError *TransferError(NSString *message) {
    return [NSError errorWithDomain:@"Minstrel.OPDSTransfer" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
}
static NSString *SafeFilename(NSString *title) {
    NSMutableString *name=[NSMutableString string];
    NSMutableCharacterSet *allowed=[[NSCharacterSet alphanumericCharacterSet] mutableCopy];
    [allowed addCharactersInString:@" -_."];
    [title enumerateSubstringsInRange:NSMakeRange(0,title.length) options:NSStringEnumerationByComposedCharacterSequences
        usingBlock:^(NSString *part,NSRange range,NSRange enclosing,BOOL *stop){
            if(name.length+part.length>80){*stop=YES;return;}
            [name appendString:[part rangeOfCharacterFromSet:allowed.invertedSet].location==NSNotFound?part:@"-"];
        }];
    NSString *trimmed=[name stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" .-"]];
    return trimmed.length?trimmed:@"Publication";
}
@interface RBOPDSTransfer () <NSURLSessionDataDelegate,NSURLSessionTaskDelegate,RBParallelSink>
@property(nonatomic) BOOL parallelAllowed;
@property(nonatomic,strong) RBParallelDownload *parallel;
@property(nonatomic) BOOL pauseRequested,restarted;
// Only exact Storyteller readaloud URLs enter the bound acquisition path.
@property(nonatomic,copy) NSString *storytellerBookUUID;
@property(nonatomic,strong) NSDictionary *editionDetails,*editionMetadata;
@property(nonatomic,strong) RBStorytellerEdition *verifiedEdition;
@property(nonatomic,strong) NSMutableData *detailData;
@property(nonatomic,strong) NSURL *detailURL;
@property(nonatomic) NSUInteger detailStage; // 1 before file, 2 after verified file
@property(nonatomic) BOOL detailResponseSeen,verifyingEdition;
@property(nonatomic) BOOL checkingSavedEdition,probeByteReceived,editionRetryPending;
@property(nonatomic) unsigned editionRetries;
@property(nonatomic,copy) NSString *bindingDirectory;
@property(nonatomic,copy) NSString *temporary;
@property(nonatomic,strong) NSMutableData *feed;
@property(atomic,strong) NSURLSession *session;
@property(atomic,strong) NSURLSessionDataTask *task;
@property(nonatomic) int descriptor;
@property(nonatomic) uint64_t bytes,nextDiskCheck;
@property(nonatomic) int64_t expected;
@property(nonatomic) double lastProgress;
@property(nonatomic) NSUInteger redirects;
@property(nonatomic) BOOL finished,receivedResponse,started;
@property(nonatomic) BOOL cancellationIntent,committed;
- (BOOL)claimPublication;
- (void)appendBody:(NSData *)data;
- (void)completeFile:(NSError *)error;
- (void)validateClosedFile:(BOOL)digestOK;
- (void)startPrepared;
- (void)requestSavedEditionCheck;
@end
@implementation RBOPDSTransfer (ParallelQueue)
- (BOOL)allowsParallelRanges {return self.parallelAllowed;}
- (void)setAllowsParallelRanges:(BOOL)value {self.parallelAllowed=value;}
@end
static bool CommitTransfer(void *context) {return [(__bridge RBOPDSTransfer *)context claimPublication];}
@implementation RBOPDSTransfer
- (instancetype)init {
    if((self=[super init])){_descriptor=-1;_expected=-1;_nextDiskCheck=8ULL*1024*1024;}
    return self;
}
- (NSMutableURLRequest *)requestForURL:(NSURL *)url {
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:45];
    request.HTTPMethod=@"GET";request.HTTPShouldHandleCookies=NO;
    [request setValue:self.kind==RBOPDSCatalog?@"application/opds+json, application/atom+xml, application/opds-publication+json":@"application/epub+zip, audio/mpeg, audio/mp4, application/octet-stream" forHTTPHeaderField:@"Accept"];
    [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    if(self.storytellerSession){
        NSString *authorization=[self.storytellerSession authorizationForURL:url];
        if(!authorization)return nil;
        [request setValue:authorization forHTTPHeaderField:@"Authorization"];
    }
    if(!self.restarted)[self.record applyRange:request];
    return request;
}
- (BOOL)cancellationRequested {@synchronized(self){return _cancellationIntent;}}
- (BOOL)terminalOrCancelled {@synchronized(self){return _finished||_cancellationIntent;}}
- (BOOL)claimPublication {
    if(self.storytellerSession&&!self.storytellerSession.isValid)return NO;
    @synchronized(self){if(_finished||_cancellationIntent)return NO;_committed=YES;return YES;}
}
- (BOOL)stopIfCancelled {
    if(![self cancellationRequested])return NO;
    [self finish:nil error:TransferError(@"Cancelled. No unfinished file was added.")];return YES;
}
- (void)notifyProgress:(uint64_t)bytes expected:(int64_t)expected {
    void (^progress)(uint64_t,int64_t)=[self.progress copy];if(!progress)return;
    __weak RBOPDSTransfer *weakSelf=self;
    OnMain(^{RBOPDSTransfer *item=weakSelf;if(item&&![item terminalOrCancelled])progress(bytes,expected);});
}
- (void)start {[RBTransferQueue() addOperationWithBlock:^{[self startOnWork];}];}
- (void)startOnWork {
    if(self.finished||[self stopIfCancelled]||self.started)return;self.started=YES;
    if(!ActiveTransfers)ActiveTransfers=[NSMutableSet set];[ActiveTransfers addObject:self];
    self.URL=RBOPDSURL(self.URL.absoluteString,nil);
    if(!self.URL){[self finish:nil error:TransferError(@"Enter a complete HTTP or HTTPS address without a username or password.")];return;}
    if(!self.record){[self startPrepared];return;}
    if(self.record.bytes)[self notifyProgress:self.record.bytes
        expected:self.record.canResumeVerification?RBTransferVerifying:RBTransferCheckingPrefix];
    __weak RBOPDSTransfer *weakSelf=self;
    [self.record prepareForTransfer:^BOOL{
        RBOPDSTransfer *item=weakSelf;return !item||[item terminalOrCancelled];
    } completion:^(BOOL ok){
        RBOPDSTransfer *item=weakSelf;
        if(!item||item.finished||[item stopIfCancelled])return;
        if(!ok){[item finish:nil error:TransferError(@"Could not prepare the download. Check free space and retry.")];return;}
        [item startPrepared];
    }];
}
- (void)startPrepared {
    if(self.finished||[self stopIfCancelled])return;
    NSURLSessionConfiguration *configuration=[NSURLSessionConfiguration ephemeralSessionConfiguration];
    configuration.HTTPCookieStorage=nil;configuration.HTTPShouldSetCookies=NO;
    configuration.URLCredentialStorage=nil;configuration.URLCache=nil;
    configuration.timeoutIntervalForResource=60*60;
    NSMutableURLRequest *request=[self requestForURL:self.URL];
    if(!request){[self finish:nil error:TransferError(@"Sign in again or open an address on the same HTTPS Storyteller server.")];return;}
    self.session=[NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:RBTransferQueue()];
    if(self.storytellerSession&&self.kind==RBOPDSEPUB){
        self.storytellerBookUUID=RBSTReadaloudBookUUID(self.storytellerSession.origin,self.URL);
        if(self.storytellerBookUUID){
            self.bindingDirectory=RBSTBindingDirectory();
            [self requestEditionDetails:1];return;
        }
    }
    [self beginFileRequest:request];
}
- (void)beginFileRequest:(NSURLRequest *)request {
    if(!request||self.finished||[self stopIfCancelled])return;
    self.task=[self.session dataTaskWithRequest:request];
    if([self stopIfCancelled])return;
    if(!self.task){[self finish:nil error:TransferError(@"Could not start the download. Tap Retry.")];return;}
    [self.task resume];
}
// Delay only idempotent edition checks. The bytes, proof and session stay
// attached to this task. A pause or cancel retires the scheduled retry.
- (void)resumeEditionRetry {
    if(!self.editionRetryPending||self.finished||[self stopIfCancelled])return;
    self.editionRetryPending=NO;
    if(self.record.canResumeVerification)[self notifyProgress:self.record.bytes expected:RBTransferVerifying];
    if(self.checkingSavedEdition){
        self.receivedResponse=NO;self.editionMetadata=nil;
        [self requestSavedEditionCheck];
    }else [self requestEditionDetails:self.detailStage];
}
- (void)deferEditionForSeconds:(unsigned)seconds {
    __weak RBOPDSTransfer *item=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)seconds*NSEC_PER_SEC),
                   dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{
        [RBTransferQueue() addOperationWithBlock:^{[item resumeEditionRetry];}];
    });
}
- (BOOL)retryEditionError:(NSError *)error response:(NSHTTPURLResponse *)response {
    if(!self.record||(!self.checkingSavedEdition&&!self.detailStage)||self.editionRetryPending||
       !self.storytellerSession.isValid||[self terminalOrCancelled])return NO;
    if(response){
        if(!RBParallelRetryStatus((int)response.statusCode))return NO;
    }else{
        if(![error.domain isEqual:NSURLErrorDomain])return NO;
        switch(error.code){
            case NSURLErrorTimedOut:case NSURLErrorCannotConnectToHost:
            case NSURLErrorCannotFindHost:case NSURLErrorDNSLookupFailed:
            case NSURLErrorNetworkConnectionLost:case NSURLErrorNotConnectedToInternet:break;
            default:return NO;
        }
    }
    NSString *after=RBTransferHeader(response,@"Retry-After");
    unsigned seconds=RBTransferCheckDelay(self.editionRetries,after.UTF8String);
    if(!seconds)return NO;
    self.editionRetries++;self.editionRetryPending=YES;
    [self.task cancel];[self notifyProgress:self.record.bytes expected:RBTransferRetrying];
    [self deferEditionForSeconds:seconds];return YES;
}
- (void)requestEditionDetails:(NSUInteger)stage {
    if(self.finished||[self stopIfCancelled])return;
    NSURL *url=[NSURL URLWithString:[NSString stringWithFormat:@"/api/v2/books/%@",self.storytellerBookUUID] relativeToURL:self.storytellerSession.origin].absoluteURL;
    NSMutableURLRequest *request=[self requestForURL:url];
    if(!request){[self finish:nil error:TransferError(@"The Storyteller session is no longer valid.")];return;}
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    request.timeoutInterval=30;
    self.detailStage=stage;self.detailURL=url;self.detailResponseSeen=NO;self.detailData=[NSMutableData data];
    [self beginFileRequest:request];
}
- (BOOL)savedSourceMatchesDetails {
    if(![self.record.source.absoluteString isEqual:self.URL.absoluteString])return NO;
    NSDictionary *prior=self.record.boundMetadata;
    for(NSString *key in @[@"origin",@"userID",@"bookUUID",@"format"])
        if(![prior[key] isEqual:self.editionDetails[key]])return NO;
    return YES;
}
- (BOOL)savedEditionMatchesDetails {
    NSDictionary *prior=self.record.boundMetadata;
    return self.record.total==[self.editionDetails[@"size"] unsignedLongLongValue]&&
        [prior[@"formatUUID"] isEqual:self.editionDetails[@"formatUUID"]]&&
        [prior[@"fingerprint"] isEqual:self.editionDetails[@"fingerprint"]];
}
- (void)completeEditionDetails:(NSError *)error {
    NSUInteger stage=self.detailStage;
    NSDictionary *detail=error||!self.detailResponseSeen?nil:RBSTReadaloudDetails(self.storytellerSession.origin,self.storytellerSession.userID,self.storytellerBookUUID,RBSTParseBoundedBookDetail(self.detailData));
    self.detailData=nil;self.detailURL=nil;self.detailStage=0;
    if(!detail||!self.storytellerSession.isValid){
        [self finish:nil error:TransferError(@"Could not verify the read-aloud edition on the server. No unfinished file was added.")];return;
    }
    self.editionRetries=0;
    if(stage==1){
        self.editionDetails=detail;
        if(self.record.canResumeVerification){[self requestSavedEditionCheck];return;}
        if(self.record.bytes){
            if(![self savedSourceMatchesDetails]){
                [self finish:nil error:TransferError(@"The account or book changed. Start a new download from its catalog.")];return;
            }
            // An edition can be replaced without changing the file's ETag.
            // Never retry the old offset against a new edition. Preserve the
            // prefix until a validated 200 opens the replacement file.
            self.restarted=![self savedEditionMatchesDetails];
        }
        uint64_t total=[detail[@"size"] unsignedLongLongValue];
        if(!self.restarted&&self.allowsParallelRanges&&self.record&&!self.record.persistent&&
           total>RBParallelSpan&&self.record.bytes<total){
            self.parallel=[[RBParallelDownload alloc] initWithDetails:detail offset:self.record.bytes
                metadata:self.record.boundMetadata sink:self];
            [self.parallel start];return;
        }
        NSMutableURLRequest *request=[self requestForURL:self.URL];
        if(!request){[self finish:nil error:TransferError(@"The Storyteller session is no longer valid.")];return;}
        [self beginFileRequest:request];
    }else if(![self.editionDetails isEqual:detail]||![self.verifiedEdition matchesLocalFileAndMetadata:self.editionMetadata]){
        [self.record invalidateVerification];
        [self finish:nil error:TransferError(@"The read-aloud edition changed while downloading. Reopen its catalog and retry.")];
    }else [self publishDownload];
}
- (void)requestSavedEditionCheck {
    // An interrupted final hash or metadata request leaves the complete
    // stream in this session. Never send an unsatisfiable range past EOF.
    if(![self savedSourceMatchesDetails]||![self savedEditionMatchesDetails]){
        [self.record invalidateVerification];
        [self finish:nil error:TransferError(@"The read-aloud edition changed. Retry to download the new edition.")];return;
    }
    NSMutableURLRequest *request=[self requestForURL:self.URL];
    if(!request){[self finish:nil error:TransferError(@"The Storyteller session is no longer valid.")];return;}
    [request setValue:@"bytes=0-0" forHTTPHeaderField:@"Range"];
    [request setValue:self.record.etag forHTTPHeaderField:@"If-Range"];
    self.checkingSavedEdition=YES;self.probeByteReceived=NO;
    [self beginFileRequest:request];
}
- (void)verifySavedEdition {
    self.checkingSavedEdition=NO;self.editionRetries=0;
    self.bytes=self.record.bytes;self.expected=(int64_t)self.record.total;
    self.temporary=self.record.partial;
    // This repeats EPUB admission and a full independent disk hash before
    // the final metadata check. The one-byte probe never enters the file.
    [self completeFile:nil];
}
- (void)checkSavedResponse:(NSHTTPURLResponse *)http task:(NSURLSessionDataTask *)task
    completion:(void (^)(NSURLSessionResponseDisposition))completion {
    BOOL same=[self.URL.absoluteString isEqual:http.URL.absoluteString]&&
        RBStorytellerSameOrigin(self.storytellerSession.origin,http.URL);
    if(same&&[self retryEditionError:nil response:http]){completion(NSURLSessionResponseCancel);return;}
    BOOL full=http.statusCode==200;
    NSDictionary *current=full?RBSTAcquisitionMetadata(self.editionDetails,http):RBSTRangeMetadata(self.editionDetails,http);
    NSString *type=http.MIMEType.lowercaseString;
    BOOL format=!type.length||RBOPDSKindForType(type.UTF8String)==RBOPDSEPUB||
        [@[@"application/octet-stream",@"binary/octet-stream",@"application/zip"] containsObject:type];
    if(!same||!format||self.receivedResponse||!self.storytellerSession.isValid||
       !self.record.canResumeVerification||![current isEqual:self.record.boundMetadata]){
        completion(NSURLSessionResponseCancel);
        NSString *message=@"Could not confirm the saved edition. Check the connection and retry.";
        if(same&&http.statusCode==401){
            [self.storytellerSession forgetAndInvalidate];message=@"The Storyteller session was rejected. Sign in again.";
        }else if(same&&http.statusCode==403)message=@"The account cannot read this publication.";
        else if(same&&current&&![current isEqual:self.record.boundMetadata]){
            [self.record invalidateVerification];
            message=@"The read-aloud edition changed. Retry to download the new edition.";
        }
        [self finish:nil error:TransferError(message)];return;
    }
    self.editionMetadata=current;self.receivedResponse=YES;
    if(full){
        // A server may ignore Range. Matching full-response metadata binds
        // the same file, so stop the body and verify the private copy.
        [task cancel];completion(NSURLSessionResponseCancel);[self verifySavedEdition];return;
    }
    completion(NSURLSessionResponseAllow);
}
- (void)finish:(NSDictionary *)result error:(NSError *)error {
    @synchronized(self){
        if(_finished)return;_finished=YES;
        if(_cancellationIntent&&!_committed){
            result=nil;
            // Preserve a concrete write/publication error if cancellation races
            // it. In particular, failed rollback must not be reported as clean.
            if(!error)error=TransferError(@"Cancelled. No unfinished file was added.");
        }
    }
    [self.parallel cancel];self.parallel=nil;
    [self.task cancel];[self.session invalidateAndCancel];
    if(self.record){
        // A foreground pause never commits. Save the verified prefix for retry.
        BOOL discard=result!=nil||([self cancellationRequested]&&!self.pauseRequested);
        if(!discard&&self.descriptor>=0&&![self.record checkpoint:self.descriptor])
            error=[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:
                @{NSLocalizedDescriptionKey:@"Could not save download progress. Check storage and retry."}];
        if(self.descriptor>=0){close(self.descriptor);self.descriptor=-1;}
        if(discard)[self.record discard];
        self.temporary=nil;
    }
    if(self.descriptor>=0){close(self.descriptor);self.descriptor=-1;}
    if(self.temporary){
        BOOL removed=unlink(self.temporary.fileSystemRepresentation)==0;
        BOOL cleaned=removed||errno==ENOENT;
        if(removed){
            int directory=open(self.temporary.stringByDeletingLastPathComponent.fileSystemRepresentation,O_RDONLY|O_DIRECTORY|O_NOFOLLOW);
            if(directory<0)cleaned=NO;else{cleaned=fsync(directory)==0;close(directory);}
        }
        if(!cleaned)error=TransferError(@"The transfer stopped, but temporary-file cleanup could not be confirmed. Reopen Minstrel to retry cleanup.");
        [ActivePartials removeObject:self.temporary];self.temporary=nil;
    }
    self.task=nil;self.session=nil;self.storytellerSession=nil;self.detailData=nil;self.detailURL=nil;self.verifiedEdition=nil;
    [ActiveTransfers removeObject:self];
    void(^completion)(NSDictionary *,NSError *)=[self.completion copy];
    self.completion=nil;self.progress=nil;self.feed=nil;
    if(completion)OnMain(^{completion(result,error);});
}
- (void)pause {[self stopPreservingPartial:YES];}
- (void)cancel {[self stopPreservingPartial:NO];}
- (void)stopPreservingPartial:(BOOL)preserve {
    @synchronized(self){if(_finished||_committed||_cancellationIntent)return;_pauseRequested=preserve;_cancellationIntent=YES;}
    [self.task cancel];[self.session invalidateAndCancel];
    void (^cleanup)(void)=^{[self stopIfCancelled];};
    if(OnTransferQueue())cleanup();else [RBTransferQueue() addOperationWithBlock:cleanup];
}
- (BOOL)spaceAvailable {
    NSDictionary *attributes=[[NSFileManager defaultManager] attributesOfFileSystemForPath:self.directory error:nil];
    if(!attributes)return YES; // Write errors still stop and remove the temporary file.
    uint64_t available=[attributes[NSFileSystemFreeSize] unsignedLongLongValue],reserve=64ULL*1024*1024;
    uint64_t remaining=self.expected>0&&(uint64_t)self.expected>self.bytes?(uint64_t)self.expected-self.bytes:1;
    return available>reserve&&remaining<=available-reserve;
}
- (BOOL)prepareTemporary {
    NSString *folder=[self.directory stringByAppendingPathComponent:@".opds-partials"];
    struct stat status;
    if(lstat(folder.fileSystemRepresentation,&status)!=0){
        if(errno!=ENOENT||mkdir(folder.fileSystemRepresentation,0700)!=0)return NO;
    }else if(!S_ISDIR(status.st_mode))return NO;
    if(!ActivePartials)ActivePartials=[NSMutableSet set];
    RemoveOrphanedPartials(folder);
    NSString *name=[[[NSUUID UUID] UUIDString] stringByAppendingPathExtension:@"part"];
    self.temporary=[folder stringByAppendingPathComponent:name];
    self.descriptor=open(self.temporary.fileSystemRepresentation,O_CREAT|O_EXCL|O_WRONLY|O_NOFOLLOW,0600);
    if(self.descriptor>=0)[ActivePartials addObject:self.temporary];
    else self.temporary=nil; // An O_EXCL collision is not a file we own.
    return self.descriptor>=0;
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))completionHandler {
    if(task&&self.task&&task!=self.task){completionHandler(nil);return;}
    NSURL *url=RBOPDSURL(request.URL.absoluteString,nil);
    // Bound edition requests must target exactly the documented endpoints.
    BOOL allowed=!self.finished&&![self cancellationRequested]&&!self.storytellerBookUUID&&url&&RBOPDSRedirectAllowed(self.URL.absoluteString.UTF8String,url.absoluteString.UTF8String,(unsigned)self.redirects);
    // Build a fresh request, including only a same-origin bearer when signed in.
    // An authenticated transfer never follows an external redirect, even anonymously.
    NSMutableURLRequest *next=allowed?[self requestForURL:url]:nil;
    if(!next){
        completionHandler(nil);
        if(!self.finished&&![self stopIfCancelled])[self finish:nil error:TransferError(@"The catalog redirected outside its permitted HTTPS origin or exceeded the redirect limit.")];
        return;
    }
    self.redirects++;self.URL=url;completionHandler(next);
}
- (void)handleAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge completion:(void (^)(NSURLSessionAuthChallengeDisposition,NSURLCredential *))completion {
    if(self.finished||[self cancellationRequested]){completion(NSURLSessionAuthChallengeCancelAuthenticationChallenge,nil);return;}
    if([challenge.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust]){
        completion(NSURLSessionAuthChallengePerformDefaultHandling,nil);return;
    }
    completion(NSURLSessionAuthChallengeCancelAuthenticationChallenge,nil);
    NSHTTPURLResponse *http=[challenge.failureResponse isKindOfClass:[NSHTTPURLResponse class]]?(NSHTTPURLResponse *)challenge.failureResponse:nil;
    if(self.storytellerSession&&http.statusCode==401&&RBStorytellerSameOrigin(self.storytellerSession.origin,http.URL)){
        BOOL removed=[self.storytellerSession forgetAndInvalidate];[self finish:nil error:TransferError(removed?@"The Storyteller session expired or was rejected. Sign in again.":@"Session rejected. Saved-account removal failed; forget the account before signing in again.")];
    }
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition,NSURLCredential *))completionHandler {
    [self handleAuthenticationChallenge:challenge completion:completionHandler];
}
- (void)URLSession:(NSURLSession *)session didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition,NSURLCredential *))completionHandler {
    [self handleAuthenticationChallenge:challenge completion:completionHandler];
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
    didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    NSHTTPURLResponse *http=[response isKindOfClass:[NSHTTPURLResponse class]]?(NSHTTPURLResponse *)response:nil;
    NSURL *url=RBOPDSURL(response.URL.absoluteString,nil);
    NSString *failure=nil;
    if(self.finished||self.editionRetryPending||[self cancellationRequested]||(task&&self.task&&task!=self.task)){
        completionHandler(NSURLSessionResponseCancel);[self stopIfCancelled];return;
    }
    if(self.detailStage){
        BOOL same=RBStorytellerSameOrigin(self.storytellerSession.origin,response.URL)&&[self.detailURL.absoluteString isEqual:response.URL.absoluteString];
        if(same&&[self retryEditionError:nil response:http]){completionHandler(NSURLSessionResponseCancel);return;}
        BOOL forgotten=YES;
        if(same&&http.statusCode==401)forgotten=[self.storytellerSession forgetAndInvalidate];
        BOOL accepted=same&&http.statusCode==200&&!self.detailResponseSeen&&response.expectedContentLength<=RBSTBookDetailLimit;
        if(!accepted){
            completionHandler(NSURLSessionResponseCancel);
            [self finish:nil error:TransferError(http.statusCode==401?(forgotten?@"The Storyteller session was rejected. Sign in again.":@"Session rejected. Saved-account removal failed; forget the account before signing in again."):http.statusCode==403?@"The account cannot read this publication.":@"The server did not return valid, bounded edition details.")];return;
        }
        self.detailResponseSeen=YES;completionHandler(NSURLSessionResponseAllow);return;
    }
    if(self.checkingSavedEdition){[self checkSavedResponse:http task:task completion:completionHandler];return;}
    BOOL append=!self.restarted&&self.record&&[self.record acceptsPartial:http];
    if(self.record.bytes&&!self.restarted&&!self.receivedResponse&&
       (http.statusCode==416||(http.statusCode==206&&!append))){
        // Reject this response before writing. A single unconditional GET can
        // recover a changed entity or a server that implements Range incorrectly.
        // Retain the checkpoint until the replacement 200 passes admission.
        self.restarted=YES;self.URL=self.record.source;
        // The classic session may start another request only once the old
        // task has stopped. Its callbacks are ignored after cancellation.
        [task cancel];completionHandler(NSURLSessionResponseCancel);
        NSMutableURLRequest *fresh=[self requestForURL:self.URL];
        if(!fresh){
            [self finish:nil error:TransferError(@"Reopen the original source to start a new download.")];return;
        }
        [self beginFileRequest:fresh];return;
    }
    if(!http||!url||self.receivedResponse)failure=@"The server did not return a supported HTTP response.";
    else if(self.storytellerSession&&!RBStorytellerSameOrigin(self.storytellerSession.origin,response.URL))failure=@"The response came from outside the signed-in HTTPS server.";
    else if(http.statusCode==401){
        if(self.storytellerSession){BOOL removed=[self.storytellerSession forgetAndInvalidate];failure=removed?@"The Storyteller session expired or was rejected. Sign in again.":@"Session rejected. Saved-account removal failed; forget the account before signing in again.";}
        else failure=@"This catalog requires authentication. For Storyteller, use its Sign In action.";
    }else if(http.statusCode==403)failure=@"The account does not have permission for this catalog or publication.";
    else if(http.statusCode!=200&&!append)failure=[NSString stringWithFormat:@"The server returned HTTP %ld.",(long)http.statusCode];
    if(!failure&&self.storytellerBookUUID){
        self.editionMetadata=append?RBSTResumedMetadata(self.editionDetails,http,self.record.bytes):RBSTAcquisitionMetadata(self.editionDetails,http);
        if(!self.editionMetadata||(append&&self.record.boundMetadata&&![self.record.boundMetadata isEqual:self.editionMetadata]))
            failure=@"The server file, hash or edition details do not agree. Reopen the catalog and retry.";
    }
    uint64_t limit=self.kind==RBOPDSCatalog?RBOPDSFeedLimit:RBOPDSDownloadLimit;
    self.expected=response.expectedContentLength;
    // NSURLSession may decode a response even though identity was requested.
    // In that case Content-Length is encoded size; streaming limits still
    // count every delivered byte, and only unknown-length progress is shown.
    for(NSString *field in http.allHeaderFields)
        if([field caseInsensitiveCompare:@"Content-Encoding"]==NSOrderedSame&&
           ![[[http.allHeaderFields[field] description] lowercaseString] isEqual:@"identity"])
            self.expected=-1;
    if(self.record){
        NSString *encoding=RBTransferHeader(http,@"Content-Encoding");
        if(encoding.length&&![encoding.lowercaseString isEqual:@"identity"])
            failure=@"The server must return uncompressed file bytes to support safe downloads.";
        if(http.statusCode==200&&RBTransferHeader(http,@"Content-Range"))
            failure=@"The server mixed a full response with a partial range. Retry from the original address.";
        if(append){self.bytes=self.record.bytes;self.expected=(int64_t)self.record.total;}
    }
    if(!failure&&self.expected>0&&(uint64_t)self.expected>limit)
        failure=self.kind==RBOPDSCatalog?@"Catalog is larger than 256 KiB. Choose a smaller or paginated feed.":@"Download is larger than the 2 GiB limit.";
    if(!failure&&self.kind!=RBOPDSCatalog){
        NSString *mime=response.MIMEType.lowercaseString;
        RBOPDSKind returned=RBOPDSKindForType(mime.UTF8String);
        BOOL generic=!mime.length||[@[@"application/octet-stream",@"binary/octet-stream",@"application/zip"] containsObject:mime];
        if(!generic&&returned!=self.kind)failure=@"The download response has a different file format than the catalog advertised.";
        else if(![self spaceAvailable])failure=@"There is not enough free storage for this download.";
        else if(self.record){
            self.descriptor=[self.record openForResponse:http];self.temporary=self.record.partial;
            if(self.descriptor<0)failure=@"Could not open the private download file.";
            else if(self.storytellerBookUUID)self.record.boundMetadata=self.editionMetadata;
            self.nextDiskCheck=self.bytes+4ULL*1024*1024;
        }else if(![self prepareTemporary])failure=@"Could not create a temporary download file.";
    }else if(!failure)self.feed=[NSMutableData data];
    if(failure){completionHandler(NSURLSessionResponseCancel);[self finish:nil error:TransferError(failure)];return;}
    if([self cancellationRequested]){completionHandler(NSURLSessionResponseCancel);[self stopIfCancelled];return;}
    self.receivedResponse=YES;self.URL=url;
    completionHandler(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if(self.finished||[self stopIfCancelled]||self.editionRetryPending||(task&&self.task&&task!=self.task))return;
    if(self.detailStage){
        if(!self.detailResponseSeen||!RBOPDSBytesFit(self.detailData.length,data.length,RBSTBookDetailLimit)){
            [self finish:nil error:TransferError(@"The book details exceeded the supported size limit.")];return;
        }
        [self.detailData appendData:data];return;
    }
    if(self.checkingSavedEdition){
        if(!data.length)return;
        if(!self.receivedResponse||self.probeByteReceived||data.length!=1){
            [self finish:nil error:TransferError(@"Could not confirm the saved edition. Retry verification.")];return;
        }
        self.probeByteReceived=YES;return;
    }
    [self appendBody:data];
}
- (void)appendBody:(NSData *)data {
    uint64_t limit=self.kind==RBOPDSCatalog?RBOPDSFeedLimit:RBOPDSDownloadLimit;
    if(self.record&&self.expected>=0&&!RBOPDSBytesFit(self.bytes,data.length,(uint64_t)self.expected)){
        [self finish:nil error:TransferError(@"Received more bytes than promised. Retry the download.")];return;
    }
    if(!self.receivedResponse||!RBOPDSBytesFit(self.bytes,data.length,limit)){
        [self finish:nil error:TransferError(self.kind==RBOPDSCatalog?@"Catalog exceeded the 256 KiB limit.":@"Download exceeded the 2 GiB limit.")];return;
    }
    if(self.kind==RBOPDSCatalog){[self.feed appendData:data];self.bytes+=data.length;}
    else{
        const unsigned char *cursor=data.bytes;NSUInteger remaining=data.length;
        while(remaining){
            if([self stopIfCancelled])return;
            ssize_t count=write(self.descriptor,cursor,MIN(remaining,(NSUInteger)(64*1024)));
            if(count<0&&errno==EINTR)continue;
            if(count<=0){[self finish:nil error:TransferError(@"Could not write the download. Check free storage.")];return;}
            [self.record append:cursor length:(NSUInteger)count];
            cursor+=count;remaining-=(NSUInteger)count;self.bytes+=(uint64_t)count;
            if(self.bytes>=self.nextDiskCheck){
                self.nextDiskCheck=self.bytes+4ULL*1024*1024;
                if(![self spaceAvailable]||(self.record&&![self.record checkpoint:self.descriptor])){
                    [self finish:nil error:TransferError(@"Free storage became too low. Make space and retry.")];return;
                }
            }
        }
    }
    double now=[NSDate timeIntervalSinceReferenceDate];
    if(!self.parallel&&self.progress&&now-self.lastProgress>=0.15){self.lastProgress=now;[self notifyProgress:self.bytes expected:self.expected];}
}
- (NSMutableURLRequest *)parallelRequest {
    if(self.finished||[self stopIfCancelled]||!self.storytellerSession.isValid)return nil;
    return [self requestForURL:self.URL];
}
- (BOOL)parallelOpen:(NSDictionary *)metadata {
    if(self.finished||[self stopIfCancelled]||!self.storytellerSession.isValid)return NO;
    self.expected=[self.editionDetails[@"size"] longLongValue];self.bytes=self.record.bytes;
    if(![self spaceAvailable])return NO;
    self.descriptor=[self.record openForSegments:metadata total:(uint64_t)self.expected];
    if(self.descriptor<0)return NO;
    self.temporary=self.record.partial;self.nextDiskCheck=self.bytes+4ULL*1024*1024;
    self.editionMetadata=metadata;self.receivedResponse=YES;
    return YES;
}
- (BOOL)parallelWrite:(NSData *)data {
    if(self.finished||[self stopIfCancelled]||!self.storytellerSession.isValid)return NO;
    [self appendBody:data];
    return !self.finished;
}
- (void)parallelProgress:(uint64_t)received retrying:(BOOL)retry {
    double now=[NSDate timeIntervalSinceReferenceDate];
    if(self.progress&&(retry||now-self.lastProgress>=0.15)){
        self.lastProgress=now;[self notifyProgress:received expected:retry?-3:self.expected];
    }
}
- (void)parallelUnauthorized {[self.storytellerSession forgetAndInvalidate];}
- (void)parallelComplete:(NSError *)error fallback:(BOOL)fallback {
    self.parallel=nil;
    if(self.finished||[self stopIfCancelled])return;
    if(error){[self finish:nil error:error];return;}
    if(fallback){
        // Keep the previous prefix until the replacement 200 passes all
        // response checks. No serial GET may silently concatenate editions.
        NSMutableURLRequest *full=[self requestForURL:self.URL];
        if(!full){[self finish:nil error:TransferError(@"The Storyteller session is no longer valid.")];return;}
        self.restarted=YES;
        [full setValue:nil forHTTPHeaderField:@"Range"];
        [full setValue:nil forHTTPHeaderField:@"If-Range"];
        [self beginFileRequest:full];return;
    }
    [self completeFile:nil];
}
- (void)publishDownload {
    NSString *base=SafeFilename(self.title?:@"Publication"),*extension=RBOPDSFileExtension(self.kind);
    for(NSUInteger i=0;i<1000;i++){
        if([self stopIfCancelled])return;
        NSString *name=i?[NSString stringWithFormat:@"%@ (%lu).%@",base,(unsigned long)i+1,extension]:[base stringByAppendingPathExtension:extension];
        NSString *destination=[self.directory stringByAppendingPathComponent:name];
        if(self.record&&![self.record willPublish:name])break;
        NSString *verifiedID=RBPublicationFileIdentity(self.temporary);
        int result=RBOPDSPublishChecked(self.temporary.fileSystemRepresentation,destination.fileSystemRepresentation,CommitTransfer,(__bridge void *)self);
        if(!result){
            [ActivePartials removeObject:self.temporary];self.temporary=nil;
            NSMutableDictionary *saved=[@{@"path":destination,@"kind":@(self.kind)} mutableCopy];
            if(verifiedID)saved[@"fileIdentity"]=verifiedID;
            if(self.storytellerBookUUID){
                BOOL bound=[verifiedID isEqual:RBPublicationFileIdentity(destination)]&&
                    RBSTSaveAcquiredBinding(self.bindingDirectory,destination.lastPathComponent,self.editionMetadata);
                if(bound){
                    [RBRemotePublication registerVerifiedOfflinePath:destination metadata:self.editionMetadata];
                    [RBLocalLibrary linkPublishedFile:destination identity:verifiedID
                        toReadingKey:[RBRemotePublication readingKeyForBinding:self.editionMetadata]];
                }
                saved[@"editionVerified"]=@YES;saved[@"bindingSaved"]=@(bound);
            }
            [self finish:saved error:nil];return;
        }
        // ECANCELED means the helper completed rollback. Any other failure
        // must remain visible even if cancellation raced the filesystem error.
        if(result==ECANCELED||result==EEXIST){if([self stopIfCancelled])return;}
        if(result!=EEXIST)break;
    }
    [self finish:nil error:TransferError(@"Could not confirm a durable save of the completed file. Check storage and retry. Existing books were kept.")];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if(self.finished||[self stopIfCancelled]||self.editionRetryPending||(task&&self.task&&task!=self.task))return;
    if(error&&[self retryEditionError:error response:nil])return;
    if(self.detailStage){[self completeEditionDetails:error];return;}
    if(self.checkingSavedEdition){
        if(error||!self.probeByteReceived){[self finish:nil error:TransferError(@"Could not confirm the saved edition. Retry verification.")];return;}
        [self verifySavedEdition];return;
    }
    [self completeFile:error];
}
- (void)verifyClosedEdition {
    // All mutable transfer state stays on RBTransferQueue. The worker takes
    // immutable inputs and observes only the synchronized cancellation flag.
    self.verifyingEdition=YES;
    NSString *path=[self.temporary copy];
    NSDictionary *metadata=[self.editionMetadata copy],*details=[self.editionDetails copy];
    NSURLSessionDataTask *task=self.task;
    __weak RBStorytellerSession *account=self.storytellerSession;
    __weak RBOPDSTransfer *weakSelf=self;
    BOOL synchronous=[NSThread isMainThread]&&OfflineFixtureWindow;
    void (^verify)(void)=^{
        @autoreleasepool {
            RBStorytellerEdition *proof=[RBStorytellerEdition verifyLocalPath:path metadata:metadata cancelled:^BOOL{
                RBOPDSTransfer *item=weakSelf;
                return !item||[item terminalOrCancelled];
            }];
            void (^accept)(void)=^{
                RBOPDSTransfer *item=weakSelf;
                if(!item||item.finished||[item stopIfCancelled])return;
                if(item.task!=task||item.detailStage||!item.verifyingEdition)return;
                item.verifyingEdition=NO;
                if(item.storytellerSession!=account||!item.storytellerSession.isValid||
                   ![item.editionDetails isEqual:details]||![item.editionMetadata isEqual:metadata]||
                   ![item.temporary isEqual:path]){
                    [item finish:nil error:TransferError(@"The account or read-aloud edition changed. Reopen its catalog and retry.")];return;
                }
                if(!proof||![proof matchesLocalFileAndMetadata:item.editionMetadata]){
                    [item.record invalidateVerification];
                    [item finish:nil error:TransferError(@"The downloaded EPUB did not match the server's full-file SHA-256. No unfinished file was added.")];return;
                }
                item.verifiedEdition=proof;
                [item requestEditionDetails:2];
            };
            // The exclusive synthetic fixture suspends the transfer queue.
            if(synchronous)accept();else [RBTransferQueue() addOperationWithBlock:accept];
        }
    };
    if(synchronous)verify();
    else dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW,0),verify);
}
- (void)completeFile:(NSError *)error {
    if(self.verifyingEdition)return;
    if(error){[self finish:nil error:TransferError(@"The transfer failed. Check the connection and the catalog address. No unfinished file was added.")];return;}
    if(!self.receivedResponse||!self.bytes){[self finish:nil error:TransferError(@"The server returned an empty file.")];return;}
    if(self.expected>=0&&self.bytes!=(uint64_t)self.expected){[self finish:nil error:TransferError(@"The transfer ended before the complete file arrived.")];return;}
    if(self.descriptor>=0){
        // Keep a full signed stream eligible for verification if iOS pauses
        // us during the disk hash or the final authenticated detail request.
        BOOL durable=self.storytellerBookUUID&&self.record?[self.record checkpoint:self.descriptor]:fsync(self.descriptor)==0;
        int closed=close(self.descriptor);self.descriptor=-1;
        if(!durable||closed){
            [self.record invalidateVerification];
            [self finish:nil error:[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:
                @{NSLocalizedDescriptionKey:@"Could not finish saving the download."}]];return;
        }
        if([self stopIfCancelled])return;
    }
    [self notifyProgress:self.bytes expected:RBTransferVerifying];
    // A signed read-along gets its independent disk proof after EPUB
    // validation. Ordinary files also hash off the serial delegate queue.
    if(!self.record||self.storytellerBookUUID){
        [self validateClosedFile:!self.record||[self.record matchesStreamDigest:self.editionMetadata[@"sha256"]]];
        return;
    }
    if([NSThread isMainThread]&&OfflineFixtureWindow){
        // The exclusive delegate fixture explicitly suspends the work queue.
        [self validateClosedFile:[self.record verifyWithCancellation:^BOOL{return [self cancellationRequested];}]];
        return;
    }
    self.verifyingEdition=YES;
    __weak RBOPDSTransfer *weakSelf=self;
    RBTransferRecord *record=self.record;
    NSURLSessionDataTask *task=self.task;
    [record verifyForTransfer:^BOOL{
        RBOPDSTransfer *item=weakSelf;return !item||[item terminalOrCancelled];
    } completion:^(BOOL ok){
        RBOPDSTransfer *item=weakSelf;
        if(!item||item.finished||[item stopIfCancelled])return;
        if(item.task!=task||!item.verifyingEdition||item.record!=record)return;
        item.verifyingEdition=NO;
        if(item.storytellerSession&&!item.storytellerSession.isValid){
            [item finish:nil error:TransferError(@"The Storyteller session is no longer valid.")];return;
        }
        [item validateClosedFile:ok&&item.bytes==record.bytes&&[item.temporary isEqual:record.partial]];
    }];
}
- (void)validateClosedFile:(BOOL)digestOK {
    if(self.finished||[self stopIfCancelled])return;
    if(!digestOK){
        [self.record invalidateVerification];
        [self finish:nil error:TransferError(@"The downloaded bytes changed. Retry to start a clean copy.")];return;
    }
    @autoreleasepool {
        NSError *failure=nil;NSDictionary *catalog=nil;BOOL valid=NO;
        if(self.kind==RBOPDSCatalog){catalog=RBOPDSParseCatalog(self.feed,self.URL,&failure);valid=catalog!=nil;}
        else valid=RBOPDSValidateDownload(self.temporary,self.kind,&failure);
        if([self stopIfCancelled])return;
        if(!valid){
            [self.record invalidateVerification];
            [self finish:nil error:failure?:TransferError(@"The completed file could not be validated.")];
        }
        else if(self.kind==RBOPDSCatalog)[self finish:catalog error:nil];
        else if(self.storytellerBookUUID)[self verifyClosedEdition];
        else [self publishDownload];
    }
}
@end

id RBSTValidationTransfer(RBStorytellerSession *session,NSURL *url,BOOL catalog,NSString *title,void (^completion)(NSDictionary *,NSError *)){
    if(![[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"]||
       !session.isValid||!RBStorytellerSameOrigin(session.origin,url)||!completion)return nil;
    if(catalog){
        if(![url.path isEqual:@"/opds/v2/books"]||url.query)return nil;
    }else if(!RBSTReadaloudBookUUID(session.origin,url))return nil;
    RBOPDSTransfer *item=[RBOPDSTransfer new];item.URL=url;item.kind=catalog?RBOPDSCatalog:RBOPDSEPUB;item.title=title;
    item.storytellerSession=session;
    item.directory=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    item.completion=completion;[item start];return item;
}
void RBSTCancelValidationTransfer(id transfer){
    if([[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"]&&[transfer isKindOfClass:[RBOPDSTransfer class]])[transfer cancel];
}

#import "RBOnlineOpen.h"
#import "RBLocalization.h"

// Keep queue identifiers in English. Localize only the visible actions.
static NSString *RBDownloadCaption(NSString *state) {
    if(!state)return RBL(@"Download");
    if([state isEqual:@"Saved"])return RBL(@"Saved");
    if([state isEqual:@"Checking"])return RBL(@"Checking…");
    if([state isEqual:@"Queued"])return RBL(@"Queued");
    if([state isEqual:@"Downloading"])return RBL(@"Downloading");
    if([state isEqual:@"Verifying"])return RBL(@"Verifying");
    if([state isEqual:@"Stopping"])return RBL(@"Stopping");
    if([state isEqual:@"Paused"])return RBL(@"Paused");
    if([state isEqual:@"Retry"])return RBL(@"Retry");
    return state;
}

static NSString *const SavedFeedsKey=@"RBOPDSSavedCatalogs";
static NSArray *SavedFeeds(void) {
    NSArray *rows=[NSUserDefaults.standardUserDefaults arrayForKey:SavedFeedsKey];
    NSMutableArray *safe=[NSMutableArray array];
    for(NSDictionary *item in rows){
        if(![item isKindOfClass:NSDictionary.class]||![item[@"title"] isKindOfClass:NSString.class]||
           ![item[@"address"] isKindOfClass:NSString.class]||!RBTransferPublicURL(RBOPDSURL(item[@"address"],nil)))continue;
        [safe addObject:item];if(safe.count>=32)break;
    }
    return safe;
}
@interface RBOPDSController ()
- (void)readBook:(UIButton *)sender;
- (void)offlineBook:(UIButton *)sender;
@end

// Two independent targets let VoiceOver users read or save a title on
// classic UIKit, which otherwise groups the whole row into one element.
@interface RBOnlineBookCell : UITableViewCell
@property(nonatomic,strong) UIButton *readButton,*offlineButton;
@property(nonatomic,copy) NSString *downloadState;
@property(nonatomic) BOOL hasOfflineCopy;
@end
@implementation RBOnlineBookCell
- (instancetype)initWithOwner:(id)owner {
    if((self=[super initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"onlineEPUB"])){
        self.isAccessibilityElement=NO;
        self.imageView.isAccessibilityElement=NO;self.textLabel.isAccessibilityElement=NO;
        self.detailTextLabel.isAccessibilityElement=NO;
        self.selectionStyle=UITableViewCellSelectionStyleNone;
        self.textLabel.numberOfLines=2;
        self.imageView.image=RBReaderIcon(@"library",24);
        _readButton=[UIButton buttonWithType:UIButtonTypeCustom];
        RBStyleInsetButton(_readButton,RBReaderButtonQuiet,nil);
        _readButton.isAccessibilityElement=YES;_readButton.exclusiveTouch=YES;
        [_readButton addTarget:owner action:@selector(readBook:) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:_readButton];
        _offlineButton=[UIButton buttonWithType:UIButtonTypeCustom];
        _offlineButton.frame=CGRectMake(0,0,156,52);
        [_offlineButton addTarget:owner action:@selector(offlineBook:) forControlEvents:UIControlEventTouchUpInside];
        self.accessoryView=_offlineButton;
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.readButton.frame=self.contentView.bounds;
    [self.contentView bringSubviewToFront:self.readButton];
}
- (NSInteger)accessibilityElementCount {return 2;}
- (id)accessibilityElementAtIndex:(NSInteger)index {return index==0?self.readButton:index==1?self.offlineButton:nil;}
- (NSInteger)indexOfAccessibilityElement:(id)element {
    return element==self.readButton?0:element==self.offlineButton?1:NSNotFound;
}
- (void)showDownloadState:(NSString *)status {
    NSString *state=status?:@"";
    if([self.downloadState isEqual:state])return;
    self.downloadState=state;
    NSString *icon=!status?@"download":[status isEqual:@"Saved"]?@"check":nil;
    BOOL local=self.hasOfflineCopy&&[status isEqual:@"Saved"];
    NSString *caption=RBDownloadCaption(status);
    BOOL checking=[status isEqual:@"Checking"];
    NSString *label=checking?[NSString stringWithFormat:RBL(@"Checking the saved copy of %@"),self.textLabel.text]:
        local?[NSString stringWithFormat:RBL(@"Read saved copy of %@"),self.textLabel.text]:
        status?[NSString stringWithFormat:RBL(@"%@, %@. Open downloads"),self.textLabel.text,caption]:
        [NSString stringWithFormat:RBL(@"Download %@ for offline reading"),self.textLabel.text];
    RBStyleActionButton(self.offlineButton,icon,caption,label);
    RBStyleInsetButton(self.offlineButton,RBReaderButtonChip,nil);
    self.offlineButton.enabled=!checking;
    self.offlineButton.accessibilityHint=checking?RBL(@"You can read now while this copy is verified."):
        local?RBL(@"Opens the copy on this iPad."):status?RBL(@"Shows the download queue."):RBL(@"Saves a complete copy on this iPad.");
}
@end

@interface RBOPDSController () <UISearchBarDelegate>
@property(nonatomic,strong) UISearchBar *catalogSearch;
@property(nonatomic,strong) NSDictionary *searchLink;
@property(nonatomic,strong) NSMutableDictionary *previews;
@property(nonatomic,strong) NSDictionary *catalog;
@property(nonatomic,strong) NSURL *initialURL,*loginOrigin,*retryURL;
@property(nonatomic) BOOL connectOnAppear,opensAllBooks,stopRequested,restartOnActive;
@property(nonatomic) NSTimeInterval lastReadTime,lastDownloadTime;
@property(nonatomic) NSInteger lastDownloadRow;
@property(nonatomic,strong) RBOPDSTransfer *transfer;
@property(nonatomic,strong) UILabel *messageLabel;
@property(nonatomic,strong) UIView *statusFooter;
@property(nonatomic,strong) UIProgressView *progressView;
@property(nonatomic,strong) UIActivityIndicatorView *activity;
@property(nonatomic,copy) void(^importCompletion)(NSString *);
@property(nonatomic,strong) RBStorytellerSession *storytellerSession;
@end
@implementation RBOPDSController
- (instancetype)init {return [self initWithImportCompletion:nil];}
- (instancetype)initWithImportCompletion:(void (^)(NSString *))completion {
    if((self=[super initWithStyle:UITableViewStylePlain]))self.importCompletion=completion;
    return self;
}
- (void)useReaderSession:(RBStorytellerSession *)session {
    if(self.transfer||self.storytellerSession||!session.isValid)return;
    self.storytellerSession=session;
    self.initialURL=[NSURL URLWithString:@"/opds/v2" relativeToURL:session.origin].absoluteURL;
}
- (void)openAllBooksWithSession:(RBStorytellerSession *)session {
    if(self.transfer||self.storytellerSession||!session.isValid)return;
    self.storytellerSession=session;self.opensAllBooks=YES;
    self.initialURL=[NSURL URLWithString:@"/opds/v2/books" relativeToURL:session.origin].absoluteURL;
}
- (void)connectStorytellerAtOrigin:(NSURL *)origin {
    if(self.transfer||self.storytellerSession||self.catalog)return;
    self.loginOrigin=RBStorytellerOrigin(origin.absoluteString);
    self.opensAllBooks=YES;self.connectOnAppear=YES;
}
- (void)viewDidLoad {
    [super viewDidLoad];self.title=@"Catalogs";RBStyleTableView(self.tableView);RBStyleNavigationController(self.navigationController);
    self.tableView.rowHeight=MAX((CGFloat)76,[UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight*2+[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote].lineHeight+20);
    self.statusFooter=[UIView new];self.messageLabel=[UILabel new];self.messageLabel.numberOfLines=0;
    self.messageLabel.textAlignment=NSTextAlignmentCenter;self.messageLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    self.messageLabel.textColor=RBReaderSecondary(nil);self.messageLabel.text=@"Read from a catalog or download a book for offline reading.";
    self.progressView=[[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];self.progressView.tintColor=RBReaderAccent(nil);self.progressView.hidden=YES;
    self.progressView.accessibilityLabel=@"Download progress";self.activity=[[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    self.activity.hidesWhenStopped=YES;
    for(UIView *view in @[self.messageLabel,self.progressView,self.activity])[self.statusFooter addSubview:view];
    self.tableView.tableFooterView=self.statusFooter;
    [self updateButton];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(backgrounded:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(activated:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(typeSizeChanged:) name:UIContentSizeCategoryDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(queueChanged:) name:RBTransferQueueChangedNotification object:nil];
}
- (void)typeSizeChanged:(NSNotification *)note {
    self.tableView.rowHeight=MAX((CGFloat)76,[UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight*2+[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote].lineHeight+20);
    self.messageLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];[self.tableView reloadData];[self.view setNeedsLayout];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];CGFloat width=self.tableView.bounds.size.width,textWidth=MAX(1,width-40);
    CGFloat textHeight=ceil([self.messageLabel sizeThatFits:CGSizeMake(textWidth,CGFLOAT_MAX)].height);
    self.messageLabel.frame=CGRectMake(20,16,textWidth,textHeight);
    self.progressView.frame=CGRectMake(20,textHeight+28,textWidth,2);self.activity.center=CGPointMake(width/2,textHeight+44);
    CGFloat height=textHeight+(self.transfer?64:32);
    if(fabs(self.statusFooter.bounds.size.width-width)>.5||fabs(self.statusFooter.bounds.size.height-height)>.5){
        self.statusFooter.frame=CGRectMake(0,0,width,height);self.tableView.tableFooterView=self.statusFooter;
    }
}
- (void)setFooterMessage:(NSString *)message {self.messageLabel.text=message;[self.view setNeedsLayout];}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.lastReadTime=self.lastDownloadTime=0;
    // Do not show the old account's rows during the return animation.
    if(![self handleExpiredSession]&&!self.catalog)[self.tableView reloadData];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self handleExpiredSession];
    if(self.connectOnAppear&&!self.transfer&&!self.storytellerSession){
        self.connectOnAppear=NO;
        NSURL *origin=self.loginOrigin;
        if(origin)[self signInToStorytellerOrigin:origin];else [self enterStoryteller];
        return;
    }
    NSURL *pending=self.initialURL;self.initialURL=nil;
    if(pending&&!self.transfer)[self loadCatalog:pending];
    else [self activated:nil];
    [self updateButton];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];[self stopPreviews];[self.catalogSearch resignFirstResponder];
    if(self.isMovingFromParentViewController||self.isBeingDismissed||self.navigationController.isBeingDismissed)[self.transfer cancel];
}
- (void)dealloc {[[NSNotificationCenter defaultCenter] removeObserver:self];_catalogSearch.delegate=nil;[self stopPreviews];[self.transfer cancel];}
- (void)backgrounded:(NSNotification *)note {
    [self stopPreviews];
    if(self.transfer&&!self.stopRequested){
        self.restartOnActive=YES;
        [self.transfer cancel];
    }
}
- (void)activated:(NSNotification *)note {
    if(self.navigationController.topViewController!=self||!self.view.window||
       UIApplication.sharedApplication.applicationState!=UIApplicationStateActive||[self handleExpiredSession])return;
    if(self.restartOnActive&&self.retryURL&&!self.transfer)[self loadCatalog:self.retryURL];
    else [self queueChanged:nil];
}
- (void)stopPreviews {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(primeVisibleBooks) object:nil];
    for(RBRemotePublication *item in self.previews.allValues)[item cancel];
    [self.previews removeAllObjects];
}
- (void)schedulePreviews {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(primeVisibleBooks) object:nil];
    if(self.storytellerSession.isValid&&self.catalog&&self.readOnline&&!self.transfer&&
       UIApplication.sharedApplication.applicationState==UIApplicationStateActive)
        [self performSelector:@selector(primeVisibleBooks) withObject:nil afterDelay:0.35];
}
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {[self.catalogSearch resignFirstResponder];}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {[self schedulePreviews];}
- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {if(!decelerate)[self schedulePreviews];}
- (BOOL)canPreviewURL:(NSURL *)url {
    return self.storytellerSession.isValid&&RBSTReadaloudBookUUID(self.storytellerSession.origin,url)&&
        ![self hasOfflineCopy:url]&&![[RBTransferManager sharedManager] statusForURL:url session:self.storytellerSession];
}
- (void)primeVisibleBooks {
    if(self.transfer||self.navigationController.topViewController!=self||!self.view.window||
       UIApplication.sharedApplication.applicationState!=UIApplicationStateActive||[self handleExpiredSession]||
       !self.storytellerSession.isValid)return;
    NSMutableArray *wanted=[NSMutableArray array];
    NSArray *rows=self.catalog[@"rows"];
    for(NSIndexPath *index in self.tableView.indexPathsForVisibleRows){
        if(index.row>=rows.count)continue;
        NSDictionary *row=rows[index.row];NSURL *url=row[@"URL"];
        // Only the known authenticated read-along route is eligible. Never
        // follow an arbitrary public acquisition, purchase or action link.
        if(![self canReadOnline:row]||![self canPreviewURL:url]||[wanted containsObject:url])continue;
        [wanted addObject:url];if(wanted.count==2)break;
    }
    if(!self.previews)self.previews=[NSMutableDictionary dictionary];
    for(NSURL *url in self.previews.allKeys)if(![wanted containsObject:url]){
        [self.previews[url] cancel];[self.previews removeObjectForKey:url];
    }
    for(NSURL *url in wanted)if(!self.previews[url]){
        RBRemotePublication *preview=[[RBRemotePublication alloc] initWithURL:url session:self.storytellerSession];
        self.previews[url]=preview;[preview beginPreview];
    }
}
- (RBRemotePublication *)takePreviewForURL:(NSURL *)url {
    RBRemotePublication *preview=self.previews[url];
    [self.previews removeObjectForKey:url];
    if(preview&&(preview.cancelled||preview.account!=self.storytellerSession||![self canPreviewURL:url])){
        [preview cancel];return nil;
    }
    return preview;
}
- (void)reconnectOnReturnForSession:(RBStorytellerSession *)session {
    if(session&&session==self.storytellerSession&&!session.isValid)self.connectOnAppear=YES;
}
- (BOOL)handleExpiredSession {
    if(!self.storytellerSession||self.storytellerSession.isValid)return NO;
    // Discard protected rows before they can be handled as public links.
    // Wait for an in-flight catalog request to finish with its own error.
    [self stopPreviews];
    if(self.transfer)return YES;
    NSURL *origin=self.storytellerSession.origin;
    BOOL reconnect=self.connectOnAppear;
    [self clearStorytellerCatalog];
    self.loginOrigin=origin;self.connectOnAppear=reconnect;
    self.navigationItem.prompt=@"Sign in again to open your Storyteller library.";
    [self setFooterMessage:nil];[self.tableView reloadData];
    return YES;
}
- (void)clearStorytellerCatalog {
    self.loginOrigin=self.retryURL=nil;self.stopRequested=self.restartOnActive=self.connectOnAppear=NO;
    [self stopPreviews];self.storytellerSession=nil;[self installCatalog:nil];self.initialURL=nil;self.title=@"Catalogs";
    self.navigationItem.prompt=nil;[self setFooterMessage:@"Read from a catalog or download a book for offline reading."];
    [self.tableView reloadData];[self updateButton];
}
- (void)signOutStoryteller {
    if(self.transfer||!self.storytellerSession)return;
    RBStorytellerSession *session=self.storytellerSession;
    [[RBTransferManager sharedManager] forgetSession:session];
    BOOL removed=[session forgetAndInvalidate];
    RBOPDSController *root=nil;
    for(UIViewController *controller in self.navigationController.viewControllers){
        if(![controller isKindOfClass:[RBOPDSController class]])continue;
        RBOPDSController *catalog=(RBOPDSController *)controller;
        if(catalog.storytellerSession==session){
            if(!root)root=catalog;
            [catalog clearStorytellerCatalog];
        }
    }
    if(self.storytellerSessionChanged)self.storytellerSessionChanged(nil);
    if(root&&root!=self)[self.navigationController popToViewController:root animated:YES];
    if(!removed)[(root?:self) showMessage:@"The active session was cleared, but its saved account could not be removed. Use Forget remembered account on the sign-in screen." title:@"Sign Out"];
}
- (void)updateButton {
    if(self.transfer){
        self.navigationItem.rightBarButtonItems=@[[[UIBarButtonItem alloc] initWithTitle:@"Stop" style:UIBarButtonItemStylePlain target:self action:@selector(stop)]];
    }else if(self.storytellerSession){
        self.navigationItem.rightBarButtonItems=@[[[UIBarButtonItem alloc] initWithTitle:@"Sign Out" style:UIBarButtonItemStylePlain target:self action:@selector(signOutStoryteller)]];
    }else if(self.catalog){
        UIBarButtonItem *add=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(addSource:)];
        add.accessibilityLabel=@"Open another catalog";
        NSString *address=[self.catalog[@"URL"] absoluteString];
        BOOL saved=[[SavedFeeds() valueForKey:@"address"] containsObject:address];
        UIBarButtonItem *save=[[UIBarButtonItem alloc] initWithTitle:saved?@"Unsave":@"Save" style:UIBarButtonItemStylePlain target:self action:@selector(toggleCatalog)];
        save.accessibilityLabel=saved?@"Remove saved catalog":@"Save catalog address";
        self.navigationItem.rightBarButtonItems=@[add,save];
    }else self.navigationItem.rightBarButtonItems=nil;
    if(!self.transfer&&self.catalog&&self.readOnline){
        UIBarButtonItem *downloads=[[UIBarButtonItem alloc] initWithTitle:@"Downloads" style:UIBarButtonItemStylePlain target:self action:@selector(showDownloads)];
        downloads.accessibilityLabel=@"Open download queue";
        self.navigationItem.rightBarButtonItems=[(self.navigationItem.rightBarButtonItems?:@[]) arrayByAddingObject:downloads];
    }
    if(self.transfer)[self.activity startAnimating];else{[self.activity stopAnimating];self.progressView.hidden=YES;}
    [self.view setNeedsLayout];
}
- (void)toggleCatalog {
    NSURL *url=self.catalog[@"URL"];
    if(self.transfer||self.storytellerSession)return;
    if(!RBTransferPublicURL(url)){
        [self showMessage:@"Save a public feed without query parameters. Search and signed addresses stay in memory." title:@"Catalog privacy"];return;
    }
    NSMutableArray *rows=[SavedFeeds() mutableCopy];
    NSUInteger index=[[rows valueForKey:@"address"] indexOfObject:url.absoluteString];
    if(index!=NSNotFound)[rows removeObjectAtIndex:index];
    else if(rows.count<32)[rows addObject:@{@"title":self.catalog[@"title"],@"address":url.absoluteString}];
    else{[self showMessage:@"Remove a saved catalog before adding another." title:@"32 saved catalogs"];return;}
    [NSUserDefaults.standardUserDefaults setObject:rows forKey:SavedFeedsKey];[self updateButton];
}
- (void)openPage:(NSURL *)url {
    if(!url||self.transfer)return;
    for(UIViewController *controller in self.navigationController.viewControllers){
        if(![controller isKindOfClass:RBOPDSController.class])continue;
        RBOPDSController *prior=(RBOPDSController *)controller;
        if(prior.storytellerSession==self.storytellerSession&&[[prior.catalog[@"URL"] absoluteString] isEqual:url.absoluteString]){
            if(prior==self)[self setFooterMessage:@"This link returns to the current page."];
            else [self.navigationController popToViewController:prior animated:YES];
            return;
        }
    }
    if(self.navigationController.viewControllers.count>=12){[self showMessage:@"Return to an earlier catalog before opening another level." title:@"Catalog depth limit"];return;}
    RBOPDSController *next=[[RBOPDSController alloc] initWithImportCompletion:self.importCompletion];
    next.initialURL=url;next.storytellerSession=self.storytellerSession;next.storytellerSessionChanged=self.storytellerSessionChanged;
    next.readOnline=self.readOnline;next.offlinePath=self.offlinePath;
    [self.navigationController pushViewController:next animated:YES];
}
// A single search link belongs above the books, including on long feeds.
// Keep separately named search feeds as rows so the user can choose one.
- (void)installCatalog:(NSDictionary *)catalog {
    self.catalogSearch.delegate=nil;self.catalogSearch=nil;self.searchLink=nil;
    self.catalog=catalog;self.tableView.tableHeaderView=nil;
    NSArray *rows=catalog[@"rows"];
    NSDictionary *search=nil;
    for(NSDictionary *row in rows)if(row[@"searchTemplate"]){
        if(search)return;
        search=row;
    }
    if(!search||rows.count<2)return;
    NSMutableArray *books=[rows mutableCopy];[books removeObjectIdenticalTo:search];
    NSMutableDictionary *display=[catalog mutableCopy];display[@"rows"]=[books copy];
    self.catalog=[display copy];self.searchLink=search;
    UISearchBar *bar=[[UISearchBar alloc] initWithFrame:CGRectMake(0,0,self.tableView.bounds.size.width,44)];
    bar.autoresizingMask=UIViewAutoresizingFlexibleWidth;
    bar.placeholder=self.storytellerSession?RBL(@"Search Storyteller"):RBL(@"Search catalog");
    bar.accessibilityLabel=bar.placeholder;
    bar.autocorrectionType=UITextAutocorrectionTypeNo;bar.delegate=self;
    self.catalogSearch=bar;self.tableView.tableHeaderView=bar;
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {
    if(bar!=self.catalogSearch||self.transfer||[self handleExpiredSession])return;
    [bar resignFirstResponder];
    NSString *terms=[bar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSURL *url=RBOPDSExpandSearch(self.searchLink[@"searchTemplate"],self.searchLink[@"URL"],terms);
    if(url)[self openPage:url];
    else [self showMessage:RBL(@"Use between 1 and 256 characters for this search.") title:RBL(@"Search catalog")];
}
- (void)searchRow:(NSDictionary *)row {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Search catalog" message:[row[@"URL"] host] preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field){field.placeholder=@"Search terms";field.autocorrectionType=UITextAutocorrectionTypeNo;}];
    UITextField *terms=alert.textFields.firstObject;
    [alert addAction:[UIAlertAction actionWithTitle:@"Search" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSURL *url=RBOPDSExpandSearch(row[@"searchTemplate"],row[@"URL"],[terms.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]);
        if(url)[self openPage:url];else [self setFooterMessage:@"Use between 1 and 256 characters for this search."];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)addSource:(UIBarButtonItem *)sender {
    if(self.presentedViewController||self.transfer)return;
    UIAlertController *menu=[UIAlertController alertControllerWithTitle:@"Add source" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak UIAlertController *weakMenu=menu;
    void (^open)(BOOL)=^(BOOL storyteller){
        void (^next)(void)=^{if(storyteller)[self enterStoryteller];else [self enterURL];};
        UIAlertController *presented=weakMenu;
        if(presented.presentingViewController)[presented dismissViewControllerAnimated:YES completion:next];else next();
    };
    [menu addAction:[UIAlertAction actionWithTitle:@"OPDS catalog" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){open(NO);}]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Storyteller" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){open(YES);}]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
#ifndef RB_IOS6
    menu.popoverPresentationController.barButtonItem=sender;
#endif
    [self presentViewController:menu animated:YES completion:nil];
}
- (void)enterStoryteller {
    if(self.transfer||self.storytellerSession||self.navigationController.viewControllers.count>=12)return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Storyteller Sign In" message:@"Enter your server’s HTTPS address. You’ll approve this iPad in your browser." preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field){
        field.placeholder=@"https://storyteller.example";field.keyboardType=UIKeyboardTypeURL;
        field.autocapitalizationType=UITextAutocapitalizationTypeNone;field.autocorrectionType=UITextAutocorrectionTypeNo;
    }];
    UITextField *field=alert.textFields.firstObject;__weak RBOPDSController *weakSelf=self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Continue" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        RBOPDSController *owner=weakSelf;if(!owner||owner.transfer||owner.storytellerSession)return;
        NSURL *origin=RBStorytellerOrigin([field.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]);
        if(!origin){[owner showMessage:@"Enter an HTTPS origin without a path, query, username or password." title:@"Storyteller address"];return;}
        [owner signInToStorytellerOrigin:origin];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)signInToStorytellerOrigin:(NSURL *)origin {
    NSURL *canonical=RBStorytellerOrigin(origin.absoluteString);
    if(!canonical||self.transfer||self.storytellerSession||!self.navigationController||
       self.navigationController.topViewController!=self||self.navigationController.viewControllers.count>=12)return;
    __weak RBOPDSController *weakSelf=self;
    RBStorytellerLoginController *login=[[RBStorytellerLoginController alloc] initWithOrigin:canonical completion:^(RBStorytellerSession *session){
            RBOPDSController *catalog=weakSelf;
            if(!catalog||![catalog.navigationController.viewControllers containsObject:catalog]){[session invalidate];return;}
            NSURL *rootURL=[NSURL URLWithString:catalog.opensAllBooks?@"/opds/v2/books":@"/opds/v2" relativeToURL:session.origin].absoluteURL;
            for(UIViewController *controller in catalog.navigationController.viewControllers){
                if(![controller isKindOfClass:[RBOPDSController class]])continue;
                RBOPDSController *page=(RBOPDSController *)controller;
                [page stopPreviews];page.loginOrigin=page.retryURL=nil;page.connectOnAppear=page.restartOnActive=NO;
                page.storytellerSession=session;page.catalog=nil;page.initialURL=rootURL;
            }
            if(catalog.storytellerSessionChanged)catalog.storytellerSessionChanged(session);
            [catalog.navigationController popToViewController:catalog animated:YES];
        }];
    [self.navigationController pushViewController:login animated:YES];
}
- (void)stop {
    if(!self.transfer)return;
    self.stopRequested=YES;self.restartOnActive=NO;
    self.navigationItem.prompt=@"Stopping…";
    [self setFooterMessage:RBL(@"Stopping the catalog request…")];
    [self.transfer cancel];
}
- (void)enterURL {
    if(self.transfer||self.storytellerSession)return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Open OPDS Catalog" message:@"Paste the OPDS address provided by your library or book service." preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field){
        field.placeholder=@"https://example.org/catalog";field.keyboardType=UIKeyboardTypeURL;
        field.autocapitalizationType=UITextAutocapitalizationTypeNone;field.autocorrectionType=UITextAutocorrectionTypeNo;
    }];
    UITextField *addressField=alert.textFields.firstObject;
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Open" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSString *text=[addressField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSURL *url=RBOPDSURL(text,nil);
        if(url)[self openPage:url];else [self showMessage:@"Enter a complete HTTP or HTTPS address without a username or password." title:@"Catalog address"];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)showMessage:(NSString *)message title:(NSString *)title {
    self.navigationItem.prompt=title;[self setFooterMessage:message];
    if(!self.view.window||self.presentedViewController||self.isMovingFromParentViewController||
       self.isBeingDismissed||self.navigationController.isBeingDismissed||
       [UIApplication sharedApplication].applicationState!=UIApplicationStateActive)return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)beginURL:(NSURL *)url kind:(RBOPDSKind)kind title:(NSString *)title {
    if(self.transfer)return;
    if(self.storytellerSession&&![self.storytellerSession authorizationForURL:url]){
        [self showMessage:@"Sign-in credentials cannot be sent outside the selected HTTPS server. Sign out to browse another catalog anonymously." title:@"Storyteller origin"];return;
    }
    if(kind!=RBOPDSCatalog){
        RBTransferController *queue=[[RBTransferController alloc] initWithImportCompletion:self.importCompletion];
        [queue enqueueURL:url kind:kind title:title session:self.storytellerSession];
        [self.navigationController pushViewController:queue animated:YES];return;
    }
    RBOPDSTransfer *transfer=[RBOPDSTransfer new];transfer.URL=url;transfer.kind=kind;transfer.title=title;
    transfer.storytellerSession=self.storytellerSession;
    transfer.directory=[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject];
    __weak RBOPDSController *weakSelf=self;__weak RBOPDSTransfer *weakTransfer=transfer;
    transfer.progress=^(uint64_t bytes,int64_t expected){
        RBOPDSController *owner=weakSelf;
        if(owner.transfer!=weakTransfer)return;
        owner.progressView.hidden=expected<=0;owner.progressView.progress=expected>0?MIN(1,(double)bytes/(double)expected):0;
        if(expected==-2)owner.navigationItem.prompt=@"Reading catalog…";
        else owner.navigationItem.prompt=[NSString stringWithFormat:@"Loading %@%@",
            [NSByteCountFormatter stringFromByteCount:(long long)bytes countStyle:NSByteCountFormatterCountStyleFile],
            expected>0?[NSString stringWithFormat:@" / %@",[NSByteCountFormatter stringFromByteCount:expected countStyle:NSByteCountFormatterCountStyleFile]]:@""];
    };
    transfer.completion=^(NSDictionary *result,NSError *error){
        RBOPDSController *owner=weakSelf;
        if(!owner||owner.transfer!=weakTransfer)return;
        owner.transfer=nil;
        if([owner handleExpiredSession]){
            if(error)[owner setFooterMessage:error.localizedDescription];
            return;
        }
        [owner updateButton];[owner.tableView reloadData];
        if(error){
            if(owner.stopRequested||owner.restartOnActive){
                owner.navigationItem.prompt=nil;
                [owner setFooterMessage:owner.stopRequested?RBL(@"Catalog stopped. Tap Try again to reload."):RBL(@"Waiting to reload the catalog…")];
                if(owner.restartOnActive)[owner activated:nil];
            }else [owner showMessage:error.localizedDescription title:@"Cannot load catalog"];
            return;
        }
        owner.retryURL=nil;owner.restartOnActive=NO;
        [owner installCatalog:result];owner.title=result[@"title"];
        NSUInteger count=[result[@"rows"] count];
        owner.navigationItem.prompt=[result[@"partial"] boolValue]?@"Some items could not be shown":nil;
        [owner setFooterMessage:[result[@"restricted"] boolValue]?@"Purchases, loans and protected formats require another app.":count?nil:@"No readable books or catalogs are available here."];
        [owner updateButton];[owner.tableView reloadData];[owner schedulePreviews];
    };
    [self stopPreviews];self.stopRequested=self.restartOnActive=NO;self.retryURL=url;
    NSString *message=@"Loading books and catalogs…";
    [self setFooterMessage:message];self.progressView.progress=0;self.progressView.hidden=YES;
    self.transfer=transfer;self.navigationItem.prompt=@"Loading catalog…";
    [self updateButton];[self.tableView reloadData];[transfer start];
}
- (BOOL)canReadOnline:(NSDictionary *)row {
    NSURL *url=row[@"URL"];
    return self.readOnline&&!row[@"searchTemplate"]&&[row[@"kind"] unsignedIntegerValue]==RBOPDSEPUB&&
        [url.scheme.lowercaseString isEqual:@"https"]&&(!self.storytellerSession||
            (self.storytellerSession.isValid&&RBStorytellerSameOrigin(self.storytellerSession.origin,url)));
}
- (void)showDownloads {
    if(self.transfer||self.navigationController.topViewController!=self)return;
    RBTransferController *queue=[[RBTransferController alloc] initWithImportCompletion:self.importCompletion];
    [self.navigationController pushViewController:queue animated:YES];
}
- (BOOL)hasOfflineCopy:(NSURL *)url {
    return self.offlinePath&&self.offlinePath(url,self.storytellerSession).length>0;
}
- (void)updateOnlineCell:(RBOnlineBookCell *)cell row:(NSDictionary *)row {
    NSURL *url=row[@"URL"];
    BOOL local=[self hasOfflineCopy:url];
    if(cell.hasOfflineCopy!=local||!cell.downloadState){
        cell.hasOfflineCopy=local;cell.downloadState=nil;
        cell.detailTextLabel.text=[NSString stringWithFormat:@"%@  ·  %@",local?RBL(@"Read offline"):RBL(@"Read now"),url.host];
        cell.readButton.accessibilityLabel=[NSString stringWithFormat:local?RBL(@"Read offline %@, %@"):RBL(@"Read %@, %@"),row[@"title"],url.host];
        cell.readButton.accessibilityHint=local?RBL(@"Opens the copy on this iPad."):RBL(@"Opens the book without waiting for a full download.");
    }
    NSString *status=[[RBTransferManager sharedManager] statusForURL:url session:self.storytellerSession];
    if(!local&&!status&&[[RBTransferManager sharedManager] checkingCopyForURL:url session:self.storytellerSession])status=@"Checking";
    [cell showDownloadState:status?:(local?@"Saved":nil)];
}
- (void)offlineCopiesChanged {[self queueChanged:nil];}
- (void)queueChanged:(NSNotification *)note {
    if(self.navigationController.topViewController!=self||[self handleExpiredSession]||!self.catalog)return;
    // Do not race a queued download or a late local receipt against its preview.
    for(NSURL *url in self.previews.allKeys)if(![self canPreviewURL:url]){
        [self.previews[url] cancel];[self.previews removeObjectForKey:url];
    }
    [self schedulePreviews];
    // Keep scrolling and VoiceOver focus stable while another book downloads.
    NSArray *rows=self.catalog[@"rows"];
    for(NSIndexPath *index in self.tableView.indexPathsForVisibleRows){
        if(index.row>=rows.count)continue;
        RBOnlineBookCell *cell=(id)[self.tableView cellForRowAtIndexPath:index];
        if([cell isKindOfClass:[RBOnlineBookCell class]])
            [self updateOnlineCell:cell row:rows[index.row]];
    }
}
- (NSIndexPath *)bookIndex:(UIButton *)sender {
    if(self.transfer||self.presentedViewController||self.navigationController.topViewController!=self||
       [self handleExpiredSession]||sender.tag<0||sender.tag>=[self.catalog[@"rows"] count])return nil;
    NSIndexPath *index=[NSIndexPath indexPathForRow:sender.tag inSection:0];
    RBOnlineBookCell *cell=(id)[self.tableView cellForRowAtIndexPath:index];
    if(![cell isKindOfClass:[RBOnlineBookCell class]]||(cell.readButton!=sender&&cell.offlineButton!=sender))return nil;
    return [self canReadOnline:self.catalog[@"rows"][index.row]]?index:nil;
}
- (void)readBook:(UIButton *)sender {
    NSIndexPath *index=[self bookIndex:sender];
    if(index)[self tableView:self.tableView didSelectRowAtIndexPath:index];
}
- (void)offlineBook:(UIButton *)sender {
    NSIndexPath *index=[self bookIndex:sender];if(!index)return;
    NSTimeInterval now=[NSProcessInfo processInfo].systemUptime;
    if(self.lastDownloadTime>0&&self.lastDownloadRow==index.row&&now-self.lastDownloadTime<.55)return;
    self.lastDownloadRow=index.row;self.lastDownloadTime=now;
    NSDictionary *row=self.catalog[@"rows"][index.row];
    NSURL *url=row[@"URL"];
    NSString *status=[[RBTransferManager sharedManager] statusForURL:url session:self.storytellerSession];
    if((!status||[status isEqual:@"Saved"])&&[self hasOfflineCopy:url]){
        [self tableView:self.tableView didSelectRowAtIndexPath:index];return;
    }
    if(status){[self showDownloads];return;}
    if([[RBTransferManager sharedManager] checkingCopyForURL:url session:self.storytellerSession]){
        [self queueChanged:nil];return;
    }
    // Enqueue in place so the reader can start another book immediately.
    RBTransferController *queue=[[RBTransferController alloc] initWithImportCompletion:self.importCompletion];
    [queue enqueueURL:url kind:RBOPDSEPUB title:row[@"title"] session:self.storytellerSession];
    if(queue.navigationItem.prompt){
        [self showMessage:queue.navigationItem.prompt title:@"Downloads"];return;
    }
    [self queueChanged:nil];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,
        [NSString stringWithFormat:RBL(@"%@ added to downloads"),row[@"title"]]);
}
- (RBOnlineBookCell *)onlineCellForRow:(NSDictionary *)row index:(NSIndexPath *)index {
    RBOnlineBookCell *cell=(id)[self.tableView dequeueReusableCellWithIdentifier:@"onlineEPUB"];
    if(!cell)cell=[[RBOnlineBookCell alloc] initWithOwner:self];
    RBStyleCell(cell);
    cell.textLabel.text=row[@"title"];
    cell.detailTextLabel.textColor=RBReaderAccent(nil);
    cell.readButton.tag=cell.offlineButton.tag=index.row;
    cell.downloadState=nil;
    [self updateOnlineCell:cell row:row];
    cell.userInteractionEnabled=!self.transfer;
    return cell;
}
- (void)loadCatalog:(NSURL *)url {[self beginURL:url kind:RBOPDSCatalog title:nil];}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.catalog?[self.catalog[@"rows"] count]:(self.storytellerSession||self.retryURL||self.loginOrigin?1:2+SavedFeeds().count);
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *book=self.catalog[@"rows"][indexPath.row];
    if([self canReadOnline:book])return [self onlineCellForRow:book index:indexPath];
    UITableViewCell *cell=[tableView dequeueReusableCellWithIdentifier:@"opds"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"opds"];
    RBStyleCell(cell);cell.textLabel.numberOfLines=2;cell.detailTextLabel.numberOfLines=1;cell.imageView.image=nil;
    if(!self.catalog){
        cell.textLabel.text=self.storytellerSession?@"Open Storyteller library":indexPath.row==0?@"Open catalog":@"Connect Storyteller";
        cell.detailTextLabel.text=self.storytellerSession?@"Try loading your library again":indexPath.row==0?@"Books from an OPDS address":@"Your Storyteller library";
        if(self.retryURL){
            cell.textLabel.text=self.transfer?RBL(@"Loading catalog…"):RBL(@"Try again");
            cell.detailTextLabel.text=self.retryURL.host;
        }else if(self.loginOrigin){
            cell.textLabel.text=@"Sign in to Storyteller";cell.detailTextLabel.text=self.loginOrigin.host;
        }else if(!self.storytellerSession&&indexPath.row>=2){
            NSDictionary *saved=SavedFeeds()[indexPath.row-2];
            cell.textLabel.text=saved[@"title"];cell.detailTextLabel.text=[@"Saved catalog · " stringByAppendingString:[NSURL URLWithString:saved[@"address"]].host];
        }
        cell.imageView.image=RBReaderIcon(@"library",24);cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    }
    else{
        NSDictionary *row=self.catalog[@"rows"][indexPath.row];RBOPDSKind kind=[row[@"kind"] unsignedIntegerValue];
        cell.textLabel.text=row[@"title"];
        cell.detailTextLabel.text=[NSString stringWithFormat:@"%@ • %@",row[@"searchTemplate"]?@"Search":kind==RBOPDSCatalog?@"Open catalog":!self.storytellerSession&&kind!=RBOPDSEPUB?@"Stream or download":[NSString stringWithFormat:@"Download %@",RBOPDSFormatName(kind)],[row[@"URL"] host]];
        cell.accessoryType=kind==RBOPDSCatalog?UITableViewCellAccessoryDisclosureIndicator:UITableViewCellAccessoryNone;
        cell.imageView.image=RBReaderIcon(kind==RBOPDSCatalog?@"catalog":@"download",24);
    }
    cell.userInteractionEnabled=!self.transfer;cell.textLabel.enabled=!self.transfer;cell.detailTextLabel.enabled=!self.transfer;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if(self.transfer||self.presentedViewController||[self handleExpiredSession]||
       (NSUInteger)indexPath.row>=(NSUInteger)[self tableView:tableView numberOfRowsInSection:indexPath.section])return;
    if(!self.catalog){
        if(self.retryURL)[self loadCatalog:self.retryURL];
        else if(self.loginOrigin)[self signInToStorytellerOrigin:self.loginOrigin];
        else if(self.storytellerSession)[self loadCatalog:[NSURL URLWithString:self.opensAllBooks?@"/opds/v2/books":@"/opds/v2" relativeToURL:self.storytellerSession.origin].absoluteURL];
        else if(indexPath.row==0)[self enterURL];
        else if(indexPath.row==1)[self enterStoryteller];
        else [self openPage:RBOPDSURL(SavedFeeds()[indexPath.row-2][@"address"],nil)];return;
    }
    NSDictionary *row=self.catalog[@"rows"][indexPath.row];RBOPDSKind kind=[row[@"kind"] unsignedIntegerValue];
    if(self.storytellerSession&&![self.storytellerSession authorizationForURL:row[@"URL"]]){
        [self showMessage:@"This link points outside the selected HTTPS server and was not opened." title:@"Storyteller origin"];return;
    }
    if(row[@"searchTemplate"]){[self searchRow:row];return;}
    if(kind==RBOPDSCatalog){[self openPage:row[@"URL"]];return;}
    if([self canReadOnline:row]){
        NSTimeInterval now=[NSProcessInfo processInfo].systemUptime;
        if(self.lastReadTime>0&&now-self.lastReadTime<.65)return;
        self.lastReadTime=now;
        self.readOnline(row[@"URL"],row[@"title"],self.storytellerSession);
        return;
    }
    BOOL stream=!self.storytellerSession&&(kind==RBOPDSMP3||kind==RBOPDSM4B);
    NSString *message=[NSString stringWithFormat:stream?@"Stream this %@ from %@ or download for offline use?":@"Save this %@ from %@ for offline use?",RBOPDSFormatName(kind),[row[@"URL"] host]];
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:row[@"title"] message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    if(stream)[alert addAction:[UIAlertAction actionWithTitle:@"Stream" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        [RBTransferController streamURL:row[@"URL"] title:row[@"title"] from:self];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Download" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){[self beginURL:row[@"URL"] kind:kind title:row[@"title"]];}]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end

// Test the catalog's session transitions without a token or a network request.
@interface RBPreviewFixtureSession : RBStorytellerSession
@property(nonatomic) BOOL expired;
@end
@implementation RBPreviewFixtureSession
- (BOOL)isValid {return !self.expired;}
- (NSURL *)origin {return RBStorytellerOrigin(@"https://books.example");}
@end

// Exercise the real cell and tap route without loading any network resource.
NSDictionary *RBOPDSCatalogUIValidation(void) {
    if(![NSThread isMainThread])return @{@"opdsCatalogMainThread":@NO};
    RBOPDSController *catalog=[RBOPDSController new];
    NSURL *url=[NSURL URLWithString:@"https://books.example/title.epub"];
    NSDictionary *epub=@{@"URL":url,@"title":@"Sample title",@"kind":@(RBOPDSEPUB)};
    catalog.catalog=@{@"rows":@[epub],@"URL":[NSURL URLWithString:@"https://books.example/catalog"]};
    BOOL requiresReader=![catalog canReadOnline:epub];
    __block NSUInteger opens=0;
    catalog.readOnline=^(NSURL *target,NSString *title,RBStorytellerSession *session){
        if(!session&&[target isEqual:url]&&[title isEqual:@"Sample title"])opens++;
    };
    NSIndexPath *index=[NSIndexPath indexPathForRow:0 inSection:0];
    RBOnlineBookCell *cell=(id)[catalog tableView:catalog.tableView cellForRowAtIndexPath:index];
    if(![cell isKindOfClass:[RBOnlineBookCell class]])return @{@"opdsCatalogReadCell":@NO};
    cell.frame=CGRectMake(0,0,540,80);[cell setNeedsLayout];[cell layoutIfNeeded];
    BOOL controls=[cell accessibilityElementCount]==2&&cell.readButton.accessibilityLabel.length&&
        cell.offlineButton.accessibilityLabel.length&&cell.offlineButton.bounds.size.height>=44&&
        cell.readButton.bounds.size.height>=44&&cell.readButton.bounds.size.width>=44&&
        [cell.offlineButton.currentTitle isEqual:RBL(@"Download")];
    [cell showDownloadState:@"Queued"];
    BOOL state=[cell.offlineButton.currentTitle isEqual:RBL(@"Queued")];
    [cell showDownloadState:@"Checking"];
    BOOL protected=!cell.offlineButton.enabled&&cell.readButton.enabled&&
        [cell.offlineButton.currentTitle isEqual:RBL(@"Checking…")]&&cell.offlineButton.accessibilityHint.length>0;
    [cell showDownloadState:nil];
    protected=protected&&cell.offlineButton.enabled;
    catalog.offlinePath=^NSString *(NSURL *target,RBStorytellerSession *session){
        return !session&&[target isEqual:url]?@"sample.epub":nil;
    };
    [catalog updateOnlineCell:cell row:epub];
    BOOL saved=[cell.offlineButton.currentTitle isEqual:RBL(@"Saved")]&&[cell.detailTextLabel.text hasPrefix:RBL(@"Read offline")];
    catalog.offlinePath=nil;[catalog updateOnlineCell:cell row:epub];
    [catalog tableView:catalog.tableView didSelectRowAtIndexPath:index];
    [catalog tableView:catalog.tableView didSelectRowAtIndexPath:index];
    NSMutableDictionary *checks=[RBOnlineOpenValidation() mutableCopy];
    [checks addEntriesFromDictionary:@{@"opdsCatalogReadNowOnce":@(opens==1&&!catalog.transfer),
             @"opdsCatalogSeparateOfflineButton":@(controls&&state&&[cell.offlineButton.currentTitle isEqual:RBL(@"Download")]),
             @"opdsCatalogOfflineCopyShown":@(saved),
             @"opdsCatalogCheckingKeepsReadEnabled":@(protected),
             @"opdsCatalogReadEligibility":@(requiresReader&&[catalog canReadOnline:epub]&&
                 ![catalog canReadOnline:@{@"URL":url,@"kind":@(RBOPDSMP3)}]&&
                 ![catalog canReadOnline:@{@"URL":[NSURL URLWithString:@"http://books.example/title.epub"],@"kind":@(RBOPDSEPUB)}])}];
    RBPreviewFixtureSession *account=[RBPreviewFixtureSession new];
    NSURL *story=[NSURL URLWithString:@"https://books.example/api/v2/books/22222222-2222-4222-8222-222222222222/files?format=readaloud"];
    catalog.storytellerSession=account;
    BOOL eligible=[catalog canPreviewURL:story]&&![catalog canPreviewURL:url];
    RBRemotePublication *preview=[[RBRemotePublication alloc] initWithURL:story session:account];
    catalog.previews=[@{story:preview} mutableCopy];
    catalog.offlinePath=^NSString *(NSURL *target,RBStorytellerSession *session){
        return session==account&&[target isEqual:story]?@"saved.epub":nil;
    };
    checks[@"opdsCatalogLateSaveCancelsPreview"]=@(eligible&&![catalog takePreviewForURL:story]&&preview.cancelled&&!catalog.previews.count);
    catalog.offlinePath=nil;
    preview=[[RBRemotePublication alloc] initWithURL:story session:account];catalog.previews[story]=preview;
    [catalog backgrounded:nil];
    checks[@"opdsCatalogBackgroundStopsPreviews"]=@(preview.cancelled&&!catalog.previews.count&&[catalog canPreviewURL:story]);
    NSDictionary *lookup=@{@"searchTemplate":@"/opds/v2/search{?query}",@"URL":account.origin,
        @"title":@"Search",@"kind":@(RBOPDSCatalog)};
    [catalog installCatalog:@{@"rows":@[epub,lookup]}];
    checks[@"opdsInlineLibrarySearch"]=@(catalog.searchLink==lookup&&catalog.catalogSearch&&
        catalog.tableView.tableHeaderView==catalog.catalogSearch&&[catalog.catalog[@"rows"] isEqual:@[epub]]);
    account.expired=YES;[catalog reconnectOnReturnForSession:account];
    BOOL expired=[catalog handleExpiredSession];
    checks[@"opdsCatalogExpiredSessionDropsRows"]=@(expired&&!catalog.storytellerSession&&!catalog.catalog&&!catalog.searchLink&&!catalog.tableView.tableHeaderView&&
        catalog.connectOnAppear&&[catalog.loginOrigin isEqual:account.origin]&&
        [catalog tableView:catalog.tableView numberOfRowsInSection:0]==1);
    [catalog clearStorytellerCatalog];catalog.retryURL=url;
    UITableViewCell *retry=[catalog tableView:catalog.tableView cellForRowAtIndexPath:index];
    checks[@"opdsCatalogRetainsFailedPageForRetry"]=@([retry.textLabel.text isEqual:RBL(@"Try again")]&&[retry.detailTextLabel.text isEqual:url.host]);
    return checks;
}

// The synchronous fixture takes an exclusive, bounded test window without
// pumping the main run loop. No real transfer or delegate operation can overlap
// the small direct calls below; production always uses RBTransferQueue().
static BOOL BeginOfflineFixtureWindow(void) {
    if(![NSThread isMainThread]||OfflineFixtureWindow)return NO;
    NSCondition *gate=[NSCondition new];__block NSUInteger state=0;__block BOOL granted=NO;
    [gate lock];
    [RBTransferQueue() addOperationWithBlock:^{
        [gate lock];
        if(state==0){
            if(!ActiveTransfers.count&&!ActivePartials.count){OfflineFixtureWindow=YES;[RBTransferQueue() setSuspended:YES];granted=YES;}
            state=1;[gate signal];
        }
        [gate unlock];
    }];
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:5];
    while(state==0&&[gate waitUntilDate:deadline]){}
    if(state==0)state=2; // A late worker must not suspend the queue after timeout.
    BOOL result=granted;[gate unlock];return result;
}
@interface RBOPDSCancelledPublication : RBOPDSTransfer @end
@implementation RBOPDSCancelledPublication
- (BOOL)claimPublication {
    @synchronized(self){self.cancellationIntent=YES;}
    return [super claimPublication];
}
@end
@interface RBOPDSBoundFixtureTransfer : RBOPDSTransfer
@property(nonatomic,strong) NSURLRequest *capturedRequest;
@property(nonatomic) BOOL pauseAtVerification;
@property(nonatomic) unsigned deferredSeconds;
@end
@implementation RBOPDSBoundFixtureTransfer
// A regression must not turn a synthetic large-edition test into live I/O.
- (NSMutableURLRequest *)parallelRequest {return nil;}
- (void)deferEditionForSeconds:(unsigned)seconds {self.deferredSeconds=seconds;}
- (void)beginFileRequest:(NSURLRequest *)request {self.capturedRequest=request;}
- (void)verifyClosedEdition {
    if(self.pauseAtVerification)[self pause];else [super verifyClosedEdition];
}
@end
@interface RBTransferRecord (OfflineFixture)
- (void)useBase:(NSString *)base;
@end
@interface RBStorytellerSession (OfflineFixture)
- (instancetype)initWithOrigin:(NSURL *)origin token:(NSString *)token identity:(NSDictionary *)identity;
@end
// Invokes real delegate/admission/publication methods with local response
// objects and private tiny files. It never creates or starts an NSURLSession.
static NSDictionary *TransferFixtureChecks(void) {
    if(![NSThread isMainThread]||ActivePartials.count)
        return @{@"opdsTransferFixtureHasExclusiveMainQueue":@NO};
    NSString *directory=[NSTemporaryDirectory() stringByAppendingPathComponent:[@"opds-fixture-" stringByAppendingString:[NSUUID UUID].UUIDString]];
    NSString *folder=[directory stringByAppendingPathComponent:@".opds-partials"];
    NSFileManager *files=[NSFileManager defaultManager];
    if(![files createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil])
        return @{@"opdsTransferFixtureDirectory":@NO};
    NSMutableDictionary *checks=[NSMutableDictionary dictionary];
    NSMutableSet *priorActive=ActivePartials;BOOL priorCleaned=CleanedPartials;
    ActivePartials=[NSMutableSet set];CleanedPartials=NO;
    NSString *orphan=[folder stringByAppendingPathComponent:[[NSUUID UUID].UUIDString stringByAppendingPathExtension:@"part"]];
    NSString *active=[folder stringByAppendingPathComponent:[[NSUUID UUID].UUIDString stringByAppendingPathExtension:@"part"]];
    NSString *unowned=[folder stringByAppendingPathComponent:@"keep-user-file.txt"];
    NSData *tiny=[@"test" dataUsingEncoding:NSUTF8StringEncoding];
    BOOL written=[tiny writeToFile:orphan atomically:NO]&&[tiny writeToFile:active atomically:NO]&&[tiny writeToFile:unowned atomically:NO];
    [ActivePartials addObject:active];RemoveOrphanedPartials(folder);
    checks[@"opdsOrphanCleanupPreservesActiveAndOtherFiles"]=@(written&&![files fileExistsAtPath:orphan]&&[files fileExistsAtPath:active]&&[files fileExistsAtPath:unowned]);
    [ActivePartials removeObject:active];
    NSURL *url=[NSURL URLWithString:@"https://catalog.example/book.epub"];
    RBOPDSTransfer *(^transfer)(void)=^{
        RBOPDSTransfer *item=[RBOPDSTransfer new];item.kind=RBOPDSEPUB;item.URL=url;item.directory=directory;item.title=@"Fixture";return item;
    };
    NSHTTPURLResponse *(^response)(NSString *)=^(NSString *length){
        NSMutableDictionary *headers=[@{@"Content-Type":@"application/epub+zip"} mutableCopy];
        if(length)headers[@"Content-Length"]=length;
        return [[NSHTTPURLResponse alloc] initWithURL:url statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:headers];
    };
    RBOPDSTransfer *cancelled=transfer();__block NSUInteger callbacks=0;__block BOOL noResult=NO,accepted=NO;
    cancelled.completion=^(NSDictionary *result,NSError *error){callbacks++;noResult=!result&&error!=nil;};
    [cancelled URLSession:nil dataTask:nil didReceiveResponse:response(@"4") completionHandler:^(NSURLSessionResponseDisposition disposition){accepted=disposition==NSURLSessionResponseAllow;}];
    NSString *temporary=[cancelled.temporary copy];
    [cancelled URLSession:nil dataTask:nil didReceiveData:tiny];
    BOOL staged=temporary&&[files fileExistsAtPath:temporary];
    [cancelled cancel];
    [cancelled URLSession:nil dataTask:nil didReceiveData:tiny];
    [cancelled URLSession:nil task:nil didCompleteWithError:nil];
    checks[@"opdsCancellationRemovesPartialAndIgnoresStaleCallbacks"]=@(accepted&&staged&&callbacks==1&&noResult&&cancelled.finished&&![files fileExistsAtPath:temporary]);

    RBOPDSTransfer *oversized=transfer();__block BOOL rejected=NO;
    [oversized URLSession:nil dataTask:nil didReceiveResponse:response(@"2147483649") completionHandler:^(NSURLSessionResponseDisposition disposition){rejected=disposition==NSURLSessionResponseCancel;}];
    checks[@"opdsOversizedHeaderRejectedBeforeFile"]=@(rejected&&oversized.finished&&!oversized.temporary);

    RBOPDSTransfer *shortFile=transfer();
    [shortFile URLSession:nil dataTask:nil didReceiveResponse:response(@"8") completionHandler:^(NSURLSessionResponseDisposition disposition){}];
    NSString *shortPath=[shortFile.temporary copy];
    [shortFile URLSession:nil dataTask:nil didReceiveData:tiny];
    [shortFile URLSession:nil task:nil didCompleteWithError:nil];
    checks[@"opdsIncompleteLengthNeverPublished"]=@(shortPath&&shortFile.finished&&![files fileExistsAtPath:shortPath]&&![files fileExistsAtPath:[directory stringByAppendingPathComponent:@"Fixture.epub"]]);

    RBOPDSTransfer *boundary=transfer();
    [boundary URLSession:nil dataTask:nil didReceiveResponse:response(nil) completionHandler:^(NSURLSessionResponseDisposition disposition){}];
    NSString *boundaryPath=[boundary.temporary copy];boundary.bytes=RBOPDSDownloadLimit-1;
    NSData *one=[tiny subdataWithRange:NSMakeRange(0,1)];
    [boundary URLSession:nil dataTask:nil didReceiveData:one];
    checks[@"opdsExactTwoGiBBoundaryAccepted"]=@(boundaryPath&&!boundary.finished&&boundary.bytes==RBOPDSDownloadLimit&&[files fileExistsAtPath:boundaryPath]);
    [boundary URLSession:nil dataTask:nil didReceiveData:one];
    checks[@"opdsStreamLimitUses64BitCounter"]=@(boundaryPath&&boundary.finished&&boundary.bytes==RBOPDSDownloadLimit&&![files fileExistsAtPath:boundaryPath]);

    RBOPDSTransfer *redirect=transfer();__block BOOL denied=NO;
    NSURLRequest *downgrade=[NSURLRequest requestWithURL:[NSURL URLWithString:@"http://catalog.example/book.epub"]];
    [redirect URLSession:nil task:nil willPerformHTTPRedirection:nil newRequest:downgrade completionHandler:^(NSURLRequest *request){denied=request==nil;}];
    checks[@"opdsTransferRejectsHTTPSDowngrade"]=@(denied&&redirect.finished);
    RBStorytellerSession *auth=[[RBStorytellerSession alloc] initWithOrigin:RBStorytellerOrigin(@"https://catalog.example") token:@"fixture-token" identity:@{@"id":@"fixture-account",@"username":@"Fixture"}];
    RBOPDSTransfer *signedTransfer=transfer();signedTransfer.storytellerSession=auth;
    NSURLRequest *signedRequest=[signedTransfer requestForURL:url];
    checks[@"opdsStorytellerRequestHasScopedBearer"]=@(signedRequest&&[[signedRequest valueForHTTPHeaderField:@"Authorization"] isEqual:@"Bearer fixture-token"]&&!signedRequest.HTTPShouldHandleCookies&&![signedRequest valueForHTTPHeaderField:@"Cookie"]&&![signedTransfer requestForURL:[NSURL URLWithString:@"https://other.invalid/book.epub"]]&&![signedTransfer requestForURL:[NSURL URLWithString:@"https://catalog.example:444/book.epub"]]);
    __block NSURLRequest *sameOriginRedirect=nil;
    [signedTransfer URLSession:nil task:nil willPerformHTTPRedirection:nil newRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://catalog.example/next.epub"]] completionHandler:^(NSURLRequest *request){sameOriginRedirect=request;}];
    checks[@"opdsStorytellerSameOriginRedirectRebuildsBearer"]=@(sameOriginRedirect&&[[sameOriginRedirect valueForHTTPHeaderField:@"Authorization"] isEqual:@"Bearer fixture-token"]&&signedTransfer.redirects==1&&!signedTransfer.finished);
    __block BOOL crossOriginDenied=NO;
    [signedTransfer URLSession:nil task:nil willPerformHTTPRedirection:nil newRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://other.invalid/next.epub"]] completionHandler:^(NSURLRequest *request){crossOriginDenied=request==nil;}];
    checks[@"opdsStorytellerCrossOriginRedirectDenied"]=@(crossOriginDenied&&signedTransfer.finished&&auth.isValid);
    RBOPDSTransfer *authRejected=transfer();authRejected.storytellerSession=auth;__block BOOL rejectedResponse=NO;
    NSHTTPURLResponse *unauthorized=[[NSHTTPURLResponse alloc] initWithURL:url statusCode:401 HTTPVersion:@"HTTP/1.1" headerFields:@{}];
    [authRejected URLSession:nil dataTask:nil didReceiveResponse:unauthorized completionHandler:^(NSURLSessionResponseDisposition disposition){rejectedResponse=disposition==NSURLSessionResponseCancel;}];
    checks[@"opdsStoryteller401InvalidatesSharedSession"]=@(rejectedResponse&&authRejected.finished&&!auth.isValid&&![auth authorizationForURL:url]);
    RBOPDSTransfer *anonymous=transfer();
    checks[@"opdsAnonymousRequestNeverHasBearer"]=@([anonymous requestForURL:url]&& ![[anonymous requestForURL:url] valueForHTTPHeaderField:@"Authorization"]);
    // Original, tiny ZIP fixture: real archive CRC and EPUB container/package
    // admission are exercised before the normal completed-file publication path.
    NSData *epub=[[NSData alloc] initWithBase64EncodedString:@"UEsDBBQAAAAAAAAAIShvYassFAAAABQAAAAIAAAAbWltZXR5cGVhcHBsaWNhdGlvbi9lcHViK3ppcFBLAwQUAAAACAAAACEo0NOWG38AAAC5AAAAFgAAAE1FVEEtSU5GL2NvbnRhaW5lci54bWxNjUEOAiEMRa/CjoVB9oRh4U0qU5QMtM1QEr29xpjR3V+8/17MTAqVcDeP3mgsdu4UGEYdgaDjCJoDC9LKeXYkDR8sHDeb4s6spTYcv2nKbM0J6H2xF+bNC+QNbnhmKdZ0XCs4fQouFkRazaCVyTNeZbgvenqHrE/R/+n9kU0vUEsDBBQAAAAIAAAAIShVuyRhlwAAANsAAAAQAAAAQm9vay9wYWNrYWdlLm9wZk2PQQrCMBBFrxK6yULMFF0I0vYuQzNpgk06JIOttzfUou7m8z/vMR3j+MCJ1JNyCUvqm6tpG7XFOZVeexG+A6zraoJlZ5Y8waVtb7Cw00MXSdCiINQTU3BUZOiCUFTB9nr0yEJZK5/JfaPZvMRZq0g24FleTL1G5jmMKNUPe32qfl2p8MMWDok+9Iqrgn/ovj0WcHw0vAFQSwMEFAAAAAgAAAAhKOd/52JYAAAAcAAAABIAAABCb29rL2NoYXB0ZXIueGh0bWyzySjJzVGoyM3JK7ZVzygpKbDS1y8vL9crN9bLL0rXN7S0tNSvAKlRt7PJSE1MsbMpySzJSbVzy6woKS1KtdGHcG30IZJJ+SmVdjYFCOkCoBREUB9kih0AUEsBAhQDFAAAAAAAAAAhKG9hqywUAAAAFAAAAAgAAAAAAAAAAAAAAKSBAAAAAG1pbWV0eXBlUEsBAhQDFAAAAAgAAAAhKNDTlht/AAAAuQAAABYAAAAAAAAAAAAAAKSBOgAAAE1FVEEtSU5GL2NvbnRhaW5lci54bWxQSwECFAMUAAAACAAAACEoVbskYZcAAADbAAAAEAAAAAAAAAAAAAAApIHtAAAAQm9vay9wYWNrYWdlLm9wZlBLAQIUAxQAAAAIAAAAISjnf+diWAAAAHAAAAASAAAAAAAAAAAAAACkgbIBAABCb29rL2NoYXB0ZXIueGh0bWxQSwUGAAAAAAQABAD4AAAAOgIAAAAA" options:0];
    // Exercise the managed delegate with actual file I/O and a synthetic
    // disconnect, pause and exact tail. No NSURLSession object is created.
    NSString *validator=@"\"original\"";
    NSUInteger split=epub.length/2;
    NSString *range=[NSString stringWithFormat:@"bytes %lu-%lu/%lu",(unsigned long)split,
        (unsigned long)epub.length-1,(unsigned long)epub.length];
    NSHTTPURLResponse *(^media)(NSInteger,NSString *)=^NSHTTPURLResponse *(NSInteger status,NSString *tag){
        NSMutableDictionary *headers=[@{@"ETag":tag,@"Content-Type":@"application/epub+zip",
            @"Content-Length":[NSString stringWithFormat:@"%lu",(unsigned long)(status==206?epub.length-split:epub.length)]} mutableCopy];
        if(status==206)headers[@"Content-Range"]=range;
        return [[NSHTTPURLResponse alloc] initWithURL:url statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:headers];
    };
    RBTransferRecord *(^pausedRecord)(void)=^RBTransferRecord *{
        RBOPDSTransfer *item=transfer();
        RBTransferRecord *record=[[RBTransferRecord alloc] initWithURL:url kind:RBOPDSEPUB title:@"Managed" sessionOnly:NO];
        [record useBase:[directory stringByAppendingPathComponent:[NSUUID UUID].UUIDString]];
        if(![record prepareWithCancellation:nil])return nil;
        item.record=record;
        [item URLSession:nil dataTask:nil didReceiveResponse:media(200,validator) completionHandler:^(NSURLSessionResponseDisposition disposition){}];
        [item URLSession:nil dataTask:nil didReceiveData:[epub subdataWithRange:NSMakeRange(0,split)]];
        [item pause];
        return item.finished&&!item.committed&&[record prepareWithCancellation:nil]&&record.bytes==split?record:nil;
    };
    RBTransferRecord *resume=pausedRecord();
    RBOPDSTransfer *joined=transfer();joined.record=resume;joined.title=@"Managed";
    __block NSString *managedPath=nil;
    joined.completion=^(NSDictionary *result,NSError *error){managedPath=error?nil:result[@"path"];};
    [joined URLSession:nil dataTask:nil didReceiveResponse:media(206,validator) completionHandler:^(NSURLSessionResponseDisposition disposition){}];
    [joined URLSession:nil dataTask:nil didReceiveData:[epub subdataWithRange:NSMakeRange(split,epub.length-split)]];
    [joined URLSession:nil task:nil didCompleteWithError:nil];
    checks[@"opdsManagedPauseResumeFullEPUB"]=@(resume&&joined.committed&&managedPath&&
        [[NSData dataWithContentsOfFile:managedPath] isEqual:epub]&&![files fileExistsAtPath:resume.partial]);
    RBOPDSBoundFixtureTransfer *restart=[RBOPDSBoundFixtureTransfer new];
    restart.record=pausedRecord();restart.kind=RBOPDSEPUB;restart.URL=url;restart.directory=directory;restart.title=@"Restart";
    [restart URLSession:nil dataTask:nil didReceiveResponse:media(206,@"\"changed\"") completionHandler:^(NSURLSessionResponseDisposition disposition){}];
    checks[@"opdsManagedChangedTailRetriesUnconditionally"]=@(restart.capturedRequest&&restart.record.bytes==split&&
        [files fileExistsAtPath:restart.record.partial]&&
        ![restart.capturedRequest valueForHTTPHeaderField:@"Range"]&&![restart.capturedRequest valueForHTTPHeaderField:@"If-Range"]);
    [restart URLSession:nil dataTask:nil didReceiveResponse:media(200,@"\"changed\"") completionHandler:^(NSURLSessionResponseDisposition disposition){}];
    [restart URLSession:nil dataTask:nil didReceiveData:tiny];[restart cancel];
    checks[@"opdsManagedCancelDropsPartial"]=@(restart.record&&restart.finished&&!restart.committed&&![files fileExistsAtPath:restart.record.partial]);

    // Bound readaloud acquisition fixture. Feed real delegate events from
    // both detail requests and an independently hashed, valid EPUB.
    NSURL *storyOrigin=RBStorytellerOrigin(@"https://story.example");
    NSString *bookUUID=@"22222222-2222-4222-8222-222222222222";
    NSString *userUUID=@"11111111-1111-4111-8111-111111111111";
    NSString *formatUUID=@"33333333-3333-4333-8333-333333333333";
    NSURL *fileURL=[NSURL URLWithString:[NSString stringWithFormat:@"/api/v2/books/%@/files?format=readaloud",bookUUID] relativeToURL:storyOrigin].absoluteURL;
    NSURL *detailURL=[NSURL URLWithString:[NSString stringWithFormat:@"/api/v2/books/%@",bookUUID] relativeToURL:storyOrigin].absoluteURL;
    NSString *bindingDir=[directory stringByAppendingPathComponent:@"bindings"];
    NSString *fp=[NSString stringWithFormat:@"f:%lu:1796817600",(unsigned long)epub.length];
    NSDictionary *detailJSON=@{@"uuid":bookUUID,@"readaloud":@{@"uuid":formatUUID,@"status":@"ALIGNED",@"missing":@NO,@"fileSize":@(epub.length),@"fingerprint":fp}};
    RBStorytellerSession *bookAuth=[[RBStorytellerSession alloc] initWithOrigin:storyOrigin token:@"fixture-token" identity:@{@"id":userUUID,@"username":@"Fixture"}];
    RBOPDSBoundFixtureTransfer *(^boundTransfer)(NSString *)=^RBOPDSBoundFixtureTransfer *(NSString *title){
        RBOPDSBoundFixtureTransfer *item=[RBOPDSBoundFixtureTransfer new];item.kind=RBOPDSEPUB;item.URL=fileURL;item.directory=directory;item.title=title;item.storytellerSession=bookAuth;
        item.storytellerBookUUID=RBSTReadaloudBookUUID(storyOrigin,fileURL);item.bindingDirectory=bindingDir;[item requestEditionDetails:1];return item;
    };
    void (^deliverDetail)(RBOPDSBoundFixtureTransfer *,NSDictionary *)=^(RBOPDSBoundFixtureTransfer *item,NSDictionary *json){
        NSData *data=[NSJSONSerialization dataWithJSONObject:json options:0 error:nil];
        NSHTTPURLResponse *http=[[NSHTTPURLResponse alloc] initWithURL:detailURL statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:@{@"Content-Type":@"application/json",@"Content-Length":[NSString stringWithFormat:@"%lu",(unsigned long)data.length]}];
        [item URLSession:nil dataTask:nil didReceiveResponse:http completionHandler:^(NSURLSessionResponseDisposition disposition){}];
        [item URLSession:nil dataTask:nil didReceiveData:data];[item URLSession:nil task:nil didCompleteWithError:nil];
    };
    NSHTTPURLResponse *(^boundResponse)(NSString *)=^NSHTTPURLResponse *(NSString *sha){
        return [[NSHTTPURLResponse alloc] initWithURL:fileURL statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:@{@"Content-Type":@"application/epub+zip",@"Content-Length":[NSString stringWithFormat:@"%lu",(unsigned long)epub.length],@"Last-Modified":@"2026-12-09T12:00:00.789Z",@"ETag":@"\"0123456789abcdef0123456789abcdef\"",@"X-Storyteller-Hash":sha}];
    };
    unsigned char expected[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(epub.bytes,(CC_LONG)epub.length,expected);
    NSMutableString *goodHash=[NSMutableString stringWithCapacity:2*CC_SHA256_DIGEST_LENGTH];
    for(size_t i=0;i<sizeof(expected);i++)[goodHash appendFormat:@"%02x",expected[i]];
    void (^deliverFile)(RBOPDSBoundFixtureTransfer *,NSString *)=^(RBOPDSBoundFixtureTransfer *item,NSString *sha){
        [item URLSession:nil dataTask:nil didReceiveResponse:boundResponse(sha) completionHandler:^(NSURLSessionResponseDisposition disposition){}];
        [item URLSession:nil dataTask:nil didReceiveData:epub];[item URLSession:nil task:nil didCompleteWithError:nil];
    };
    RBOPDSBoundFixtureTransfer *bound=boundTransfer(@"Bound fixture");
    checks[@"opdsBoundAcquisitionStartsWithAuthenticatedBookDetail"]=@(bound.detailStage==1&&[bound.capturedRequest.URL isEqual:detailURL]&&[[bound.capturedRequest valueForHTTPHeaderField:@"Authorization"] isEqual:@"Bearer fixture-token"]);
    __block NSDictionary *boundSaved=nil;bound.completion=^(NSDictionary *result,NSError *error){boundSaved=error?nil:result;};
    deliverDetail(bound,detailJSON);
    checks[@"opdsBoundFileRequestFollowsVerifiedDetail"]=@(bound.detailStage==0&&[bound.capturedRequest.URL isEqual:fileURL]&&bound.editionDetails!=nil&&!bound.temporary);
    deliverFile(bound,goodHash);
    checks[@"opdsBoundFileNotPublishedBeforeSecondDetail"]=@(bound.detailStage==2&&bound.temporary&&bound.verifiedEdition&&!bound.committed&&!boundSaved&&[bound.capturedRequest.URL isEqual:detailURL]);
    deliverDetail(bound,detailJSON);
    NSDictionary *savedBinding=RBSTLoadAcquiredBinding(bindingDir,@"Bound fixture.epub");
    checks[@"opdsBoundAcquisitionPublishesVerifiedFileAndBinding"]=@(bound.finished&&bound.committed&&[boundSaved[@"bindingSaved"] boolValue]&&[boundSaved[@"editionVerified"] boolValue]&&[savedBinding[@"sha256"] isEqual:goodHash]&&[[NSData dataWithContentsOfFile:boundSaved[@"path"]] isEqual:epub]);
    RBOPDSBoundFixtureTransfer *wrongHash=boundTransfer(@"Wrong hash");
    deliverDetail(wrongHash,detailJSON);deliverFile(wrongHash,@"0000000000000000000000000000000000000000000000000000000000000000");
    checks[@"opdsBoundHashMismatchNeverPublishes"]=@(wrongHash.finished&&!wrongHash.committed&&!wrongHash.temporary&&![files fileExistsAtPath:[directory stringByAppendingPathComponent:@"Wrong hash.epub"]]);
    RBOPDSBoundFixtureTransfer *changed=boundTransfer(@"Changed edition");
    deliverDetail(changed,detailJSON);deliverFile(changed,goodHash);
    NSMutableDictionary *changedJSON=[detailJSON mutableCopy];NSMutableDictionary *changedReadaloud=[detailJSON[@"readaloud"] mutableCopy];changedReadaloud[@"uuid"]=@"44444444-4444-4444-8444-444444444444";changedJSON[@"readaloud"]=changedReadaloud;
    deliverDetail(changed,changedJSON);
    checks[@"opdsBoundEditionChangeNeverPublishes"]=@(changed.finished&&!changed.committed&&!changed.temporary&&![files fileExistsAtPath:[directory stringByAppendingPathComponent:@"Changed edition.epub"]]);
    // Pause a real signed prefix. An unchanged edition can request the
    // suffix. A different account must never use it, even with the same tag.
    RBOPDSBoundFixtureTransfer *prefixJob=boundTransfer(@"Prefix");
    RBTransferRecord *prefix=[[RBTransferRecord alloc] initWithURL:fileURL kind:RBOPDSEPUB title:prefixJob.title sessionOnly:YES];
    [prefix useBase:[directory stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
    BOOL prefixReady=[prefix prepareWithCancellation:nil];
    prefixJob.record=prefix;deliverDetail(prefixJob,detailJSON);
    [prefixJob URLSession:nil dataTask:nil didReceiveResponse:boundResponse(goodHash) completionHandler:^(NSURLSessionResponseDisposition d){}];
    NSData *firstHalf=[epub subdataWithRange:NSMakeRange(0,split)];
    [prefixJob URLSession:nil dataTask:nil didReceiveData:firstHalf];[prefixJob pause];
    prefixReady=prefixReady&&prefixJob.finished&&[prefix prepareWithCancellation:nil]&&prefix.bytes==split;
    RBOPDSBoundFixtureTransfer *unchanged=boundTransfer(@"Unchanged");
    unchanged.record=prefix;deliverDetail(unchanged,detailJSON);
    NSString *suffix=[NSString stringWithFormat:@"bytes=%lu-",(unsigned long)split];
    checks[@"opdsBoundUnchangedPartialKeepsRange"]=@(prefixReady&&!unchanged.restarted&&
        [[unchanged.capturedRequest valueForHTTPHeaderField:@"Range"] isEqual:suffix]&&
        [[unchanged.capturedRequest valueForHTTPHeaderField:@"If-Range"] isEqual:prefix.etag]);
    [unchanged pause];
    NSDictionary *original=prefix.boundMetadata;
    NSMutableDictionary *foreign=[original mutableCopy];foreign[@"userID"]=formatUUID;
    prefix.boundMetadata=foreign;
    RBOPDSBoundFixtureTransfer *otherUser=boundTransfer(@"Other account");
    otherUser.record=prefix;deliverDetail(otherUser,detailJSON);
    checks[@"opdsBoundForeignPartialStopsBeforeFileRequest"]=@(prefixReady&&otherUser.finished&&
        [otherUser.capturedRequest.URL isEqual:detailURL]&&prefix.bytes==split);
    prefix.boundMetadata=original;

    // Model a replacement large enough for parallel GETs. Reject a bad full
    // response before opening or truncating the old private file.
    NSMutableDictionary *largeEdition=[changedReadaloud mutableCopy];
    largeEdition[@"fileSize"]=@(RBParallelSpan+1);
    largeEdition[@"fingerprint"]=[NSString stringWithFormat:@"f:%u:1796817600",RBParallelSpan+1u];
    RBOPDSBoundFixtureTransfer *stale=boundTransfer(@"Large replacement");
    stale.record=prefix;stale.allowsParallelRanges=YES;
    deliverDetail(stale,@{@"uuid":bookUUID,@"readaloud":largeEdition});
    BOOL freshRequest=stale.restarted&&!stale.parallel&&[stale.capturedRequest.URL isEqual:fileURL]&&
        ![stale.capturedRequest valueForHTTPHeaderField:@"Range"]&&![stale.capturedRequest valueForHTTPHeaderField:@"If-Range"];
    [stale URLSession:nil dataTask:nil didReceiveResponse:boundResponse(goodHash) completionHandler:^(NSURLSessionResponseDisposition d){}];
    checks[@"opdsBoundChangedPartialKeepsPrefixUntilAdmission"]=@(prefixReady&&freshRequest&&stale.finished&&
        !stale.committed&&[prefix prepareWithCancellation:nil]&&prefix.bytes==split&&
        [[NSData dataWithContentsOfFile:prefix.partial] isEqual:firstHalf]);
    // Re-importing identical bytes can change just the format UUID. A valid
    // full body followed by the new details must succeed on this attempt.
    RBOPDSBoundFixtureTransfer *replacement=boundTransfer(@"Reimported");
    replacement.record=prefix;deliverDetail(replacement,changedJSON);
    BOOL freshBody=replacement.restarted&&[replacement.capturedRequest.URL isEqual:fileURL]&&
        ![replacement.capturedRequest valueForHTTPHeaderField:@"Range"]&&![replacement.capturedRequest valueForHTTPHeaderField:@"If-Range"];
    deliverFile(replacement,goodHash);deliverDetail(replacement,changedJSON);
    NSDictionary *newBinding=RBSTLoadAcquiredBinding(bindingDir,@"Reimported.epub");
    checks[@"opdsBoundChangedUUIDRestartsWithoutMixingBytes"]=@(prefixReady&&freshBody&&replacement.committed&&
        [newBinding[@"formatUUID"] isEqual:changedReadaloud[@"uuid"]]&&[newBinding[@"sha256"] isEqual:goodHash]);

    // The full managed file must survive suspension at the final byte, the
    // disk proof and the second detail request. Reuse the production callbacks
    // above, with each request captured rather than sent to a network.
    RBTransferRecord *(^interrupted)(NSUInteger)=^RBTransferRecord *(NSUInteger phase){
        RBOPDSBoundFixtureTransfer *item=boundTransfer(@"Interrupted");
        RBTransferRecord *record=[[RBTransferRecord alloc] initWithURL:fileURL kind:RBOPDSEPUB title:item.title sessionOnly:YES];
        [record useBase:[directory stringByAppendingPathComponent:[NSUUID UUID].UUIDString]];
        if(![record prepareWithCancellation:nil])return nil;
        item.record=record;item.pauseAtVerification=phase==1;
        deliverDetail(item,detailJSON);
        [item URLSession:nil dataTask:nil didReceiveResponse:boundResponse(goodHash) completionHandler:^(NSURLSessionResponseDisposition d){}];
        [item URLSession:nil dataTask:nil didReceiveData:epub];
        if(phase==0)[item pause];
        else{
            [item URLSession:nil task:nil didCompleteWithError:nil];
            if(phase==2){
                if(item.detailStage!=2||!item.verifiedEdition)return nil;
                NSError *timeout=[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil];
                for(unsigned attempt=0;attempt<2;attempt++){
                    [item URLSession:nil task:nil didCompleteWithError:timeout];
                    if(!item.editionRetryPending||item.deferredSeconds!=(1u<<attempt)||item.finished)return nil;
                    [item resumeEditionRetry];
                    if(![item.capturedRequest.URL isEqual:detailURL]||item.detailStage!=2)return nil;
                }
                [item URLSession:nil task:nil didCompleteWithError:timeout];
            }
        }
        return item.finished&&!item.committed&&record.canResumeVerification&&[files fileExistsAtPath:record.partial]?record:nil;
    };
    RBOPDSBoundFixtureTransfer *(^retryFile)(RBTransferRecord *,NSDictionary *)=
        ^RBOPDSBoundFixtureTransfer *(RBTransferRecord *record,NSDictionary *json){
        if(!record||![record prepareWithCancellation:nil]||!record.canResumeVerification)return nil;
        RBOPDSBoundFixtureTransfer *item=boundTransfer(@"Retried");
        item.record=record;deliverDetail(item,json);return item;
    };
    void (^probe)(RBOPDSBoundFixtureTransfer *,NSString *,NSData *)=
        ^(RBOPDSBoundFixtureTransfer *item,NSString *sha,NSData *body){
        NSMutableDictionary *headers=[boundResponse(sha).allHeaderFields mutableCopy];
        headers[@"Content-Length"]=@"1";headers[@"Content-Range"]=[NSString stringWithFormat:@"bytes 0-0/%lu",(unsigned long)epub.length];
        NSHTTPURLResponse *http=[[NSHTTPURLResponse alloc] initWithURL:fileURL statusCode:206 HTTPVersion:@"HTTP/1.1" headerFields:headers];
        [item URLSession:nil dataTask:nil didReceiveResponse:http completionHandler:^(NSURLSessionResponseDisposition d){}];
        if(body)[item URLSession:nil dataTask:nil didReceiveData:body];
        [item URLSession:nil task:nil didCompleteWithError:nil];
    };
    NSData *firstByte=[epub subdataWithRange:NSMakeRange(0,1)];
    RBTransferRecord *lastByte=interrupted(0);
    RBOPDSBoundFixtureTransfer *recovered=retryFile(lastByte,detailJSON);
    checks[@"opdsBoundResumeProbesOneByteAfterLastWrite"]=@(recovered.checkingSavedEdition&&
        [recovered.capturedRequest.URL isEqual:fileURL]&&[[recovered.capturedRequest valueForHTTPHeaderField:@"Range"] isEqual:@"bytes=0-0"]&&
        [[recovered.capturedRequest valueForHTTPHeaderField:@"If-Range"] isEqual:lastByte.etag]&&
        [[recovered.capturedRequest valueForHTTPHeaderField:@"Authorization"] isEqual:@"Bearer fixture-token"]);
    __block NSString *recoveredPath=nil;
    recovered.completion=^(NSDictionary *result,NSError *error){recoveredPath=error?nil:result[@"path"];};
    [recovered URLSession:nil task:nil didCompleteWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNetworkConnectionLost userInfo:nil]];
    BOOL retryScheduled=recovered.editionRetryPending&&recovered.deferredSeconds==1;
    [recovered resumeEditionRetry];
    checks[@"opdsBoundTransientProbeRepeatsOnlyOneByte"]=@(retryScheduled&&!recovered.editionRetryPending&&
        [[recovered.capturedRequest valueForHTTPHeaderField:@"Range"] isEqual:@"bytes=0-0"]);
    probe(recovered,goodHash,firstByte);
    BOOL verifiedAgain=recovered.detailStage==2&&recovered.verifiedEdition&&!recovered.committed&&
        recovered.bytes==epub.length&&[recovered.capturedRequest.URL isEqual:detailURL];
    deliverDetail(recovered,detailJSON);
    checks[@"opdsBoundResumePublishesOnlyAfterDiskProofAndSecondDetail"]=@(verifiedAgain&&recovered.committed&&recoveredPath&&
        [[NSData dataWithContentsOfFile:recoveredPath] isEqual:epub]&&![files fileExistsAtPath:lastByte.partial]&&
        [RBSTLoadAcquiredBinding(bindingDir,recoveredPath.lastPathComponent)[@"sha256"] isEqual:goodHash]);
    RBOPDSBoundFixtureTransfer *noRanges=retryFile(interrupted(1),detailJSON);
    __block BOOL bodyStopped=NO;
    [noRanges URLSession:nil dataTask:nil didReceiveResponse:boundResponse(goodHash)
        completionHandler:^(NSURLSessionResponseDisposition d){bodyStopped=d==NSURLSessionResponseCancel;}];
    checks[@"opdsBoundResumeSkipsMatchingFullBodyAfterHashPause"]=@(bodyStopped&&noRanges.detailStage==2&&noRanges.verifiedEdition&&!noRanges.committed);
    [noRanges cancel];
    checks[@"opdsBoundResumeCancellationDropsPendingFile"]=@(noRanges.finished&&!noRanges.committed&&![files fileExistsAtPath:noRanges.record.partial]);
    RBTransferRecord *timedOut=interrupted(2);
    checks[@"opdsBoundFinalConfirmationRetriesAreBounded"]=@(timedOut.canResumeVerification);
    NSHTTPURLResponse *notReady=[[NSHTTPURLResponse alloc] initWithURL:fileURL statusCode:503 HTTPVersion:@"HTTP/1.1"
        headerFields:@{@"Retry-After":@"4"}];
    RBOPDSBoundFixtureTransfer *deferred=retryFile(timedOut,detailJSON);
    [deferred URLSession:nil dataTask:nil didReceiveResponse:notReady completionHandler:^(NSURLSessionResponseDisposition d){}];
    [deferred URLSession:nil task:nil didCompleteWithError:nil]; // callback from the retired task
    BOOL delayHonored=deferred.editionRetryPending&&deferred.deferredSeconds==4&&!deferred.finished;
    NSURLRequest *beforePause=deferred.capturedRequest;
    [deferred pause];[deferred resumeEditionRetry];
    checks[@"opdsBoundRetryHonorsServerDelayAndPause"]=@(delayHonored&&deferred.finished&&timedOut.canResumeVerification&&
        beforePause==deferred.capturedRequest);
    RBOPDSBoundFixtureTransfer *trust=retryFile(timedOut,detailJSON);
    [trust URLSession:nil task:nil didCompleteWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorSecureConnectionFailed userInfo:nil]];
    checks[@"opdsBoundTrustFailureNeverRetried"]=@(trust.finished&&!trust.editionRetries&&!trust.committed);
    RBOPDSBoundFixtureTransfer *deniedProbe=retryFile(timedOut,detailJSON);
    NSHTTPURLResponse *forbidden=[[NSHTTPURLResponse alloc] initWithURL:fileURL statusCode:403 HTTPVersion:@"HTTP/1.1" headerFields:@{}];
    [deniedProbe URLSession:nil dataTask:nil didReceiveResponse:forbidden completionHandler:^(NSURLSessionResponseDisposition d){}];
    checks[@"opdsBoundPermissionFailureNeverRetried"]=@(deniedProbe.finished&&!deniedProbe.editionRetries&&!deniedProbe.committed);
    RBOPDSBoundFixtureTransfer *truncated=retryFile(timedOut,detailJSON);
    probe(truncated,goodHash,nil);
    checks[@"opdsBoundFinalDetailAndProbeFailureKeepCheckpoint"]=@(truncated.finished&&!truncated.committed&&timedOut.canResumeVerification);
    RBOPDSBoundFixtureTransfer *different=retryFile(timedOut,detailJSON);
    probe(different,@"0000000000000000000000000000000000000000000000000000000000000000",firstByte);
    checks[@"opdsBoundResumeRejectsChangedServerHash"]=@(different.finished&&!different.committed&&!timedOut.canResumeVerification&&
        [timedOut prepareWithCancellation:nil]&&!timedOut.bytes);
    RBOPDSBoundFixtureTransfer *newEdition=retryFile(interrupted(1),changedJSON);
    checks[@"opdsBoundResumeRejectsChangedBookDetails"]=@(newEdition.finished&&!newEdition.committed&&!newEdition.record.canResumeVerification&&
        [newEdition.capturedRequest.URL isEqual:detailURL]);
    RBTransferRecord *altered=interrupted(1);
    RBOPDSBoundFixtureTransfer *corrupt=retryFile(altered,detailJSON);
    NSMutableData *tampered=[epub mutableCopy];
    ((unsigned char *)tampered.mutableBytes)[10]^=1; // local ZIP timestamp only
    BOOL replaced=altered&&[tampered writeToFile:altered.partial atomically:YES];
    probe(corrupt,goodHash,firstByte);
    checks[@"opdsBoundResumeRejectsChangedDiskBytes"]=@(replaced&&corrupt.finished&&!corrupt.committed&&!altered.canResumeVerification);
    RBOPDSBoundFixtureTransfer *cancelBound=boundTransfer(@"Cancel bound");deliverDetail(cancelBound,detailJSON);deliverFile(cancelBound,goodHash);[cancelBound cancel];
    checks[@"opdsBoundCancelDuringSecondDetailRemovesFile"]=@(cancelBound.finished&&!cancelBound.committed&&!cancelBound.temporary&&![files fileExistsAtPath:[directory stringByAppendingPathComponent:@"Cancel bound.epub"]]);
    RBOPDSBoundFixtureTransfer *redirectBound=boundTransfer(@"Redirect bound");__block BOOL refused=NO;
    [redirectBound URLSession:nil task:nil willPerformHTTPRedirection:nil newRequest:[NSURLRequest requestWithURL:detailURL] completionHandler:^(NSURLRequest *request){refused=request==nil;}];
    checks[@"opdsBoundEditionRefusesEvenSameOriginRedirect"]=@(refused&&redirectBound.finished);
    RBOPDSTransfer *successful=transfer();__block NSString *savedPath=nil;__block NSUInteger savedCallbacks=0;__block BOOL mainCallback=NO;
    successful.completion=^(NSDictionary *result,NSError *error){savedCallbacks++;savedPath=error?nil:result[@"path"];mainCallback=[NSThread isMainThread];};
    [successful URLSession:nil dataTask:nil didReceiveResponse:response([NSString stringWithFormat:@"%lu",(unsigned long)epub.length]) completionHandler:^(NSURLSessionResponseDisposition disposition){}];
    [successful URLSession:nil dataTask:nil didReceiveData:epub];
    [successful URLSession:nil task:nil didCompleteWithError:nil];
    checks[@"opdsValidatedEPUBPublicationCompletesOnce"]=@(successful.finished&&successful.committed&&savedCallbacks==1&&mainCallback&&successful.descriptor<0&&!successful.temporary&&savedPath&&[[NSData dataWithContentsOfFile:savedPath] isEqual:epub]);
    [successful cancel];[successful URLSession:nil task:nil didCompleteWithError:nil];
    checks[@"opdsCommittedFileSurvivesLateCancellation"]=@(savedCallbacks==1&&savedPath&&[[NSData dataWithContentsOfFile:savedPath] isEqual:epub]);

    RBOPDSTransfer *collision=transfer();__block NSString *secondPath=nil;
    collision.completion=^(NSDictionary *result,NSError *error){secondPath=error?nil:result[@"path"];};
    [collision URLSession:nil dataTask:nil didReceiveResponse:response([NSString stringWithFormat:@"%lu",(unsigned long)epub.length]) completionHandler:^(NSURLSessionResponseDisposition disposition){}];
    [collision URLSession:nil dataTask:nil didReceiveData:epub];[collision URLSession:nil task:nil didCompleteWithError:nil];
    checks[@"opdsPublicationPreservesExistingName"]=@(savedPath&&secondPath&&![secondPath isEqual:savedPath]&&[[NSData dataWithContentsOfFile:savedPath] isEqual:epub]&&[[NSData dataWithContentsOfFile:secondPath] isEqual:epub]);

    RBOPDSCancelledPublication *atCommit=[RBOPDSCancelledPublication new];atCommit.kind=RBOPDSEPUB;atCommit.URL=url;atCommit.directory=directory;atCommit.title=@"Cancelled";
    __block BOOL commitCancelled=NO;
    atCommit.completion=^(NSDictionary *result,NSError *error){commitCancelled=!result&&error!=nil;};
    [atCommit URLSession:nil dataTask:nil didReceiveResponse:response([NSString stringWithFormat:@"%lu",(unsigned long)epub.length]) completionHandler:^(NSURLSessionResponseDisposition disposition){}];
    [atCommit URLSession:nil dataTask:nil didReceiveData:epub];[atCommit URLSession:nil task:nil didCompleteWithError:nil];
    checks[@"opdsCancellationBeforeCommitRollsBackPublication"]=@(atCommit.finished&&!atCommit.committed&&commitCancelled&&savedPath&&![files fileExistsAtPath:[directory stringByAppendingPathComponent:@"Cancelled.epub"]]&&[[NSData dataWithContentsOfFile:savedPath] isEqual:epub]);

    RBOPDSTransfer *delayed=transfer();
    [delayed URLSession:nil dataTask:nil didReceiveResponse:response(@"4") completionHandler:^(NSURLSessionResponseDisposition disposition){}];
    [delayed URLSession:nil dataTask:nil didReceiveData:tiny];NSString *delayedPath=[delayed.temporary copy];
    NSCondition *cancelGate=[NSCondition new];__block BOOL requested=NO;[cancelGate lock];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{[delayed cancel];[cancelGate lock];requested=YES;[cancelGate signal];[cancelGate unlock];});
    NSDate *cancelDeadline=[NSDate dateWithTimeIntervalSinceNow:2];
    while(!requested&&[cancelGate waitUntilDate:cancelDeadline]){}
    BOOL immediate=requested&&[delayed cancellationRequested]&&!delayed.finished;[cancelGate unlock];
    [delayed URLSession:nil task:nil didCompleteWithError:nil];
    checks[@"opdsCancellationIntentDoesNotWaitForFileQueue"]=@(immediate&&delayed.finished&&delayedPath&&![files fileExistsAtPath:delayedPath]);

    [cancelled cancel];[oversized cancel];[shortFile cancel];[boundary cancel];[redirect cancel];[successful cancel];[collision cancel];[atCommit cancel];[delayed cancel];
    ActivePartials=priorActive;CleanedPartials=priorCleaned;
    [files removeItemAtPath:directory error:nil];return checks;
}
NSDictionary *RBOPDSTransferNativeValidation(void) {
    if(!BeginOfflineFixtureWindow())return @{@"opdsTransferFixtureHasExclusiveMainQueue":@NO};
    NSMutableSet *priorActive=ActivePartials;BOOL priorCleaned=CleanedPartials;
    @try {return TransferFixtureChecks();}
    @catch(NSException *exception){return @{@"opdsTransferFixtureCompletedWithoutException":@NO};}
    @finally {ActivePartials=priorActive;CleanedPartials=priorCleaned;OfflineFixtureWindow=NO;[RBTransferQueue() setSuspended:NO];}
}
