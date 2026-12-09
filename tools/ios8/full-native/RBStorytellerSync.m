#import "RBStorytellerSync.h"
#import "RBStorytellerLogin.h"
#import "RBStorytellerAcquisition.h"
#import "RBStorytellerPosition.h"
#import "RBOPDSCatalog.h"
#import <math.h>
#import <dispatch/dispatch.h>

typedef NS_ENUM(NSUInteger,RBSTSyncStage) {
    RBSTSyncBeforeDetail=1,RBSTSyncRange,RBSTSyncAfterDetail,
    RBSTSyncPull,RBSTSyncPublish,RBSTSyncConflict
};
static NSOperationQueue *SyncQueue(void){
    static NSOperationQueue *q;static dispatch_once_t once;
    dispatch_once(&once,^{q=[NSOperationQueue new];q.maxConcurrentOperationCount=1;q.name=@"Minstrel.StorytellerPosition";});
    return q;
}
static NSDictionary *Dictionary(id x){return [x isKindOfClass:[NSDictionary class]]?x:nil;}
static BOOL Equal(NSString *a,NSString *b){return [a isKindOfClass:[NSString class]]&&[b isKindOfClass:[NSString class]]&&[a compare:b options:NSLiteralSearch]==NSOrderedSame;}
static NSString *UUIDValue(id x){
    if(![x isKindOfClass:[NSString class]]||[x length]!=36)return nil;
    NSString *uuid=[[[NSUUID alloc] initWithUUIDString:x] UUIDString];
    return uuid&&[uuid caseInsensitiveCompare:x]==NSOrderedSame?uuid.lowercaseString:nil;
}
static BOOL Timestamp(id x){
    return [x isKindOfClass:[NSNumber class]]&&CFGetTypeID((__bridge CFTypeRef)x)!=CFBooleanGetTypeID()&&RBSTValidTimestamp([x doubleValue]);
}
static NSDictionary *JSON(NSData *data,NSUInteger limit){
    if(!data.length||data.length>limit||!RBOPDSJSONWithinDepth(data.bytes,data.length))return nil;
    return Dictionary([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]);
}
static BOOL SafeString(id x,NSUInteger limit){
    return [x isKindOfClass:[NSString class]]&&[x length]>0&&
        [x lengthOfBytesUsingEncoding:NSUTF8StringEncoding]<=limit&&
        [x rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location==NSNotFound;
}
// Structural checks here are intentionally narrower than general Readium.
// Chapter-specific existence and range checks remain in RBSTPreviewRemote.
static BOOL WireLocator(id value){
    NSDictionary *locator=Dictionary(value),*locations=Dictionary(locator[@"locations"]);
    NSString *href=locator[@"href"];char decoded[RBSTMemberLimit+1];
    if(![locator[@"type"] isEqual:@"application/xhtml+xml"]||!SafeString(href,RBSTHrefLimit)||!RBSTDecodeMember(href.UTF8String,decoded,sizeof(decoded)))return NO;
    NSArray *fragments=[locations[@"fragments"] isKindOfClass:[NSArray class]]?locations[@"fragments"]:nil;
    if(fragments.count!=1||!SafeString(fragments.firstObject,4096))return NO;
    for(id key in locations){
        if([key isEqual:@"fragments"])continue;
        id value=locations[key];
        if(![value isKindOfClass:[NSNumber class]]||CFGetTypeID((__bridge CFTypeRef)value)==CFBooleanGetTypeID())return NO;
        double n=[value doubleValue];if(!isfinite(n))return NO;
        if([key isEqual:@"progression"]||[key isEqual:@"totalProgression"]){if(n<0||n>1)return NO;}
        else if([key isEqual:@"position"]){if(n<1||n>9007199254740991.0||floor(n)!=n)return NO;}
        else return NO;
    }
    return YES;
}
static NSDictionary *RemoteEnvelope(NSDictionary *response,NSDictionary *binding){
    if(!Equal(UUIDValue(response[@"userId"]),binding[@"userID"])||
       !Equal(UUIDValue(response[@"bookUuid"]),binding[@"bookUUID"])||
       !Timestamp(response[@"timestamp"])||!WireLocator(response[@"locator"]))return nil;
    // Do not carry arbitrary server fields, or normalize away a conflict.
    return @{@"userId":binding[@"userID"],@"bookUuid":binding[@"bookUUID"],@"locator":response[@"locator"],@"timestamp":@([response[@"timestamp"] longLongValue])};
}
static BOOL AccountMatches(RBStorytellerSession *session,NSDictionary *binding){
    return session.isValid&&Equal(session.origin.absoluteString,binding[@"origin"])&&Equal(UUIDValue(session.userID),binding[@"userID"]);
}
@interface RBStorytellerSync () <NSURLSessionDataDelegate,NSURLSessionTaskDelegate>
@property(nonatomic,strong) RBStorytellerSession *account;
@property(nonatomic,copy) NSString *localPath;
@property(nonatomic,copy) NSDictionary *binding,*proposal,*beforeDetails;
@property(nonatomic,strong) RBStorytellerEdition *proof;
@property(nonatomic,strong) NSURLSession *session;
@property(atomic,strong) NSURLSessionDataTask *task;
@property(nonatomic,strong) NSURLRequest *currentRequest;
@property(nonatomic,strong) NSHTTPURLResponse *response;
@property(nonatomic,strong) NSMutableData *data;
@property(nonatomic) RBSTSyncStage stage;
@property(nonatomic) BOOL started,finished,cancelled,publishDispatched,publishRejected,offlineFixture;
@property(nonatomic,copy) void(^completion)(NSDictionary *);
@end
@implementation RBStorytellerSync
+ (instancetype)operationForSession:(RBStorytellerSession *)session localPath:(NSString *)path locator:(NSDictionary *)locator chapter:(NSString *)chapter rendered:(NSDictionary *)rendered timestamp:(NSNumber *)timestamp completion:(void (^)(NSDictionary *))completion {
    if(![NSThread isMainThread]||!path.isAbsolutePath||!completion)return nil;
    NSString *directory=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    if(!Equal(path.stringByDeletingLastPathComponent,directory))return nil;
    NSDictionary *binding=RBSTLoadAcquiredBinding(RBSTBindingDirectory(),path.lastPathComponent);
    if(!binding||!AccountMatches(session,binding))return nil;
    NSDictionary *proposal=locator?RBSTPositionProposal(locator,chapter,rendered,timestamp):nil;
    if(locator&&!proposal)return nil;
    RBStorytellerSync *operation=[self new];operation.account=session;operation.localPath=path;operation.binding=binding;
    operation.proposal=proposal;operation.completion=completion;return operation;
}
- (BOOL)isCancelled {@synchronized(self){return _cancelled;}}
- (BOOL)isFinished {@synchronized(self){return _finished;}}
- (BOOL)mayHaveWritten {@synchronized(self){return _publishDispatched&&!_publishRejected;}}
- (void)finishStatus:(NSString *)status message:(NSString *)message remote:(NSDictionary *)remote {
    @synchronized(self){if(_finished)return;_finished=YES;}
    [self.task cancel];[self.session invalidateAndCancel];self.task=nil;self.session=nil;self.currentRequest=nil;self.response=nil;self.data=nil;
    NSMutableDictionary *result=[@{@"status":status,@"message":message?:@""} mutableCopy];
    if(self.proposal)result[@"proposal"]=self.proposal;
    if(remote&&self.proof){result[@"remote"]=remote;result[@"edition"]=self.proof;result[@"metadata"]=self.binding;}
    void(^completion)(NSDictionary *)=self.completion;self.completion=nil;self.account=nil;self.proof=nil;
    if(completion){NSDictionary *snapshot=[result copy];if([NSThread isMainThread])completion(snapshot);else dispatch_async(dispatch_get_main_queue(),^{completion(snapshot);});}
}
- (void)fail:(NSString *)message {
    if(self.stage==RBSTSyncConflict){
        [self finishStatus:@"conflictUnresolved" message:@"The server rejected the publication as a conflict. The current remote sentence could not be verified; the original proposal is retained." remote:nil];return;
    }
    if([self mayHaveWritten]){
        [self finishStatus:@"writeOutcomeUnknown" message:@"The publication may have reached the server. Pull before retrying; retain the original timestamp." remote:nil];return;
    }
    [self finishStatus:@"failed" message:message remote:nil];
}
- (BOOL)stopIfCancelled {
    if([self isFinished])return YES;
    if(![self isCancelled])return NO;
    if(self.stage==RBSTSyncConflict||(self.stage==RBSTSyncPublish&&self.publishRejected&&self.response.statusCode==409))[self finishStatus:@"conflictUnresolved" message:@"Conflict lookup cancelled. The original proposal is retained." remote:nil];
    else if([self mayHaveWritten])[self fail:nil];
    else [self finishStatus:@"cancelled" message:@"Cancelled before a position write." remote:nil];
    return YES;
}
- (void)cancel {
    @synchronized(self){if(_finished||_cancelled)return;_cancelled=YES;}
    [self.task cancel];
    if(self.offlineFixture)[self stopIfCancelled];
    else [SyncQueue() addOperationWithBlock:^{[self stopIfCancelled];}];
}
- (void)start {
    @synchronized(self){if(_started||_finished)return;_started=YES;}
    [SyncQueue() addOperationWithBlock:^{[self startOnWork];}];
}
- (void)startOnWork {
    if([self stopIfCancelled])return;
    if(!AccountMatches(self.account,self.binding)){[self fail:@"Sign in to the same server and account that acquired this edition."];return;}
    __weak RBStorytellerSync *weakSelf=self;
    self.proof=[RBStorytellerEdition verifyLocalPath:self.localPath metadata:self.binding cancelled:^BOOL{return [weakSelf isCancelled];}];
    if([self stopIfCancelled])return;
    if(!self.proof){[self fail:@"The local EPUB no longer matches its saved edition association."];return;}
    if(!self.offlineFixture){
        NSURLSessionConfiguration *c=[NSURLSessionConfiguration ephemeralSessionConfiguration];
        c.HTTPCookieStorage=nil;c.HTTPShouldSetCookies=NO;c.URLCredentialStorage=nil;c.URLCache=nil;c.timeoutIntervalForResource=120;
        self.session=[NSURLSession sessionWithConfiguration:c delegate:self delegateQueue:SyncQueue()];
    }
    [self beginStage:RBSTSyncBeforeDetail];
}
- (NSMutableURLRequest *)requestForStage:(RBSTSyncStage)stage {
    if(!AccountMatches(self.account,self.binding)||!UUIDValue(self.binding[@"bookUUID"]))return nil;
    NSString *base=[NSString stringWithFormat:@"/api/v2/books/%@",self.binding[@"bookUUID"]];
    NSString *path=stage==RBSTSyncRange?[base stringByAppendingString:@"/files?format=readaloud"]:
        (stage==RBSTSyncBeforeDetail||stage==RBSTSyncAfterDetail)?base:[base stringByAppendingString:@"/positions"];
    NSURL *url=[NSURL URLWithString:path relativeToURL:self.account.origin].absoluteURL;
    NSString *authorization=[self.account authorizationForURL:url];if(!authorization)return nil;
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:60];
    request.HTTPMethod=stage==RBSTSyncPublish?@"POST":@"GET";request.HTTPShouldHandleCookies=NO;
    [request setValue:authorization forHTTPHeaderField:@"Authorization"];
    [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    [request setValue:self.account.origin.absoluteString forHTTPHeaderField:@"Origin"];
    [request setValue:stage==RBSTSyncRange?@"application/epub+zip":@"application/json" forHTTPHeaderField:@"Accept"];
    if(stage==RBSTSyncRange){
        [request setValue:@"bytes=0-0" forHTTPHeaderField:@"Range"];
        [request setValue:self.binding[@"etag"] forHTTPHeaderField:@"If-Range"];
    }
    if(stage==RBSTSyncPublish){
        if(!self.proposal||!Timestamp(self.proposal[@"timestamp"])||!WireLocator(self.proposal[@"locator"]))return nil;
        NSData *body=[NSJSONSerialization dataWithJSONObject:self.proposal options:0 error:nil];
        if(!body.length||body.length>32768)return nil;
        request.HTTPBody=body;[request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    }
    return request;
}
- (void)beginStage:(RBSTSyncStage)stage {
    if([self stopIfCancelled])return;
    self.stage=stage;
    if(![self.proof matchesLocalFileAndMetadata:self.binding]){[self fail:@"Local edition changed. No new position request was sent."];return;}
    NSMutableURLRequest *request=[self requestForStage:stage];
    if(!request){[self fail:@"The bound account or position request is no longer valid."];return;}
    self.currentRequest=request;self.response=nil;self.data=[NSMutableData data];
    @synchronized(self){
        if(_cancelled){}else{
            if(stage==RBSTSyncPublish)_publishDispatched=YES;
            if(!self.offlineFixture){self.task=[self.session dataTaskWithRequest:request];[self.task resume];}
            return;
        }
    }
    [self stopIfCancelled];
}
- (NSUInteger)responseLimit {
    if(self.stage==RBSTSyncBeforeDetail||self.stage==RBSTSyncAfterDetail)return RBSTBookDetailLimit;
    if(self.stage==RBSTSyncRange)return 1;
    return 32768;
}
- (BOOL)currentTask:(NSURLSessionTask *)task {
    return ![self isFinished]&&(!task||task==self.task);
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void(^)(NSURLRequest *))completionHandler {
    completionHandler(nil);
    if([self currentTask:task])[self fail:@"Position and edition requests cannot follow redirects."];
}
- (void)rejectSession {
    BOOL removed=[self.account forgetAndInvalidate];
    [self fail:removed?@"The Storyteller account session was rejected. Sign in again.":@"Session rejected. Saved-account removal failed; forget the account before signing in again."];
}
- (void)challenge:(NSURLAuthenticationChallenge *)challenge completion:(void(^)(NSURLSessionAuthChallengeDisposition,NSURLCredential *))completion {
    BOOL trust=![self isFinished]&&![self isCancelled]&&[challenge.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust];
    completion(trust?NSURLSessionAuthChallengePerformDefaultHandling:NSURLSessionAuthChallengeCancelAuthenticationChallenge,nil);
    NSHTTPURLResponse *http=[challenge.failureResponse isKindOfClass:[NSHTTPURLResponse class]]?(NSHTTPURLResponse *)challenge.failureResponse:nil;
    if(!trust&&http.statusCode==401&&Equal(http.URL.absoluteString,self.currentRequest.URL.absoluteString)){
        if(self.stage==RBSTSyncPublish)@synchronized(self){_publishRejected=YES;}
        [self rejectSession];
    }
}
- (void)URLSession:(NSURLSession *)session didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge completionHandler:(void(^)(NSURLSessionAuthChallengeDisposition,NSURLCredential *))completionHandler {
    [self challenge:challenge completion:completionHandler];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge completionHandler:(void(^)(NSURLSessionAuthChallengeDisposition,NSURLCredential *))completionHandler {
    if(![self currentTask:task]){completionHandler(NSURLSessionAuthChallengeCancelAuthenticationChallenge,nil);return;}
    [self challenge:challenge completion:completionHandler];
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void(^)(NSURLSessionResponseDisposition))completionHandler {
    if(![self currentTask:task]||[self stopIfCancelled]){completionHandler(NSURLSessionResponseCancel);return;}
    NSHTTPURLResponse *http=[response isKindOfClass:[NSHTTPURLResponse class]]?(NSHTTPURLResponse *)response:nil;
    if(!http||self.response||!Equal(http.URL.absoluteString,self.currentRequest.URL.absoluteString)){
        completionHandler(NSURLSessionResponseCancel);[self fail:@"Unexpected position or edition response."];return;
    }
    NSInteger status=http.statusCode;
    if(self.stage==RBSTSyncPublish&&(status==401||status==403||status==404||status==409))@synchronized(self){_publishRejected=YES;}
    if(status==401){completionHandler(NSURLSessionResponseCancel);[self rejectSession];return;}
    if(status==403){completionHandler(NSURLSessionResponseCancel);[self fail:@"This account is not permitted to access the requested position or edition."];return;}
    BOOL detail=self.stage==RBSTSyncBeforeDetail||self.stage==RBSTSyncAfterDetail;
    BOOL acceptable=detail?status==200:self.stage==RBSTSyncRange?status==206:
        self.stage==RBSTSyncPublish?(status==204||status==409):(status==200||status==404);
    if(!acceptable||response.expectedContentLength>(int64_t)[self responseLimit]){
        completionHandler(NSURLSessionResponseCancel);[self fail:status==404?@"The bound publication was not found.":@"Invalid, changed or oversized server edition/position response."];return;
    }
    if(self.stage==RBSTSyncRange){
        NSDictionary *metadata=RBSTRangeMetadata(self.beforeDetails,http);
        if(![metadata isEqual:self.binding]){
            completionHandler(NSURLSessionResponseCancel);[self fail:@"The server read-aloud hash, ETag or edition has changed. Reacquire the book."];return;
        }
    }
    self.response=http;completionHandler(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if(![self currentTask:task]||[self stopIfCancelled])return;
    if(!self.response||!RBOPDSBytesFit(self.data.length,data.length,[self responseLimit])){[self fail:@"The position or edition response exceeded its bound."];return;}
    [self.data appendData:data];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if(![self currentTask:task]||[self stopIfCancelled])return;
    if(error||!self.response){[self fail:@"Could not complete the trusted HTTPS edition/position request."];return;}
    NSInteger status=self.response.statusCode;
    if(self.stage==RBSTSyncBeforeDetail||self.stage==RBSTSyncAfterDetail){
        NSDictionary *detail=RBSTReadaloudDetails(self.account.origin,self.account.userID,self.binding[@"bookUUID"],RBSTParseBoundedBookDetail(self.data));
        if(!detail||!Equal(detail[@"formatUUID"],self.binding[@"formatUUID"])||!Equal(detail[@"fingerprint"],self.binding[@"fingerprint"])){
            [self fail:@"The server's read-aloud edition changed or is unavailable. Reacquire the book."];return;
        }
        if(self.stage==RBSTSyncBeforeDetail){self.beforeDetails=detail;[self beginStage:RBSTSyncRange];return;}
        if(![detail isEqual:self.beforeDetails]){[self fail:@"The server's edition changed during verification."];return;}
        [self beginStage:self.proposal?RBSTSyncPublish:RBSTSyncPull];return;
    }
    if(self.stage==RBSTSyncRange){
        if(self.data.length!=1){[self fail:@"The server did not return the exact one-byte edition check."];return;}
        [self beginStage:RBSTSyncAfterDetail];return;
    }
    if(self.stage==RBSTSyncPublish){
        if(status==204&&!self.data.length){
            [self finishStatus:@"published" message:@"Storyteller accepted the shared sentence. The local anchors were not changed." remote:nil];return;
        }
        if(status==409){[self beginStage:RBSTSyncConflict];return;}
        [self fail:@"Unexpected position write response."];return;
    }
    if(status==404){
        [self finishStatus:self.stage==RBSTSyncConflict?@"conflictNoPosition":@"noPosition" message:@"No remote position is currently available." remote:nil];return;
    }
    NSDictionary *remote=RemoteEnvelope(JSON(self.data,32768),self.binding);
    if(!remote||!AccountMatches(self.account,self.binding)||![self.proof matchesLocalFileAndMetadata:self.binding]){
        [self fail:@"Remote position is not a supported verified-account sentence."];return;
    }
    [self finishStatus:self.stage==RBSTSyncConflict?@"conflict":@"remote" message:self.stage==RBSTSyncConflict?@"Publication conflict. Review the remote sentence; no automatic overwrite was attempted.":@"Remote sentence received. Resolve and preview before applying." remote:remote];
}
@end

@interface RBStorytellerSession (RBSTSyncFixtures)
- (instancetype)initWithOrigin:(NSURL *)origin token:(NSString *)token identity:(NSDictionary *)identity;
@end
NSDictionary *RBStorytellerSyncNativeValidation(void){
    // No network requests are created. Exercise the real transport state
    // machine against bounded response objects and a known independent hash.
    NSMutableDictionary *checks=[NSMutableDictionary dictionary];
    NSURL *origin=RBStorytellerOrigin(@"https://sync.example");
    NSString *user=@"11111111-1111-4111-8111-111111111111",*book=@"22222222-2222-4222-8222-222222222222",*format=@"33333333-3333-4333-8333-333333333333";
    NSString *chapter=@"Book/chapter.xhtml",*audio=@"Book/audio.m4a";
    NSDictionary *cue=@{@"fragment":@"s1",@"audio":audio,@"begin":@0,@"end":@1};
    NSDictionary *rendered=@{@"text":[[NSAttributedString alloc] initWithString:@"Echo"],@"cues":@[cue],
        @"ranges":@{@"s1":[NSValue valueWithRange:NSMakeRange(0,4)]},@"logicalTextByFragment":@{@"s1":@"Echo"}};
    NSDictionary *locator=RBSTLocatorForReading(chapter,rendered,1);
    NSNumber *timestamp=@1796817600123LL;
    NSDictionary *proposal=RBSTPositionProposal(locator,chapter,rendered,timestamp);
    NSString *dir=[NSTemporaryDirectory() stringByAppendingPathComponent:[@"sync-fixture-" stringByAppendingString:[NSUUID UUID].UUIDString]];
    NSFileManager *fm=[NSFileManager defaultManager];
    BOOL made=[fm createDirectoryAtPath:dir withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions:@0700} error:nil];
    NSString *path=[dir stringByAppendingPathComponent:@"Fixture.epub"];
    BOOL written=made&&[[@"abc" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path atomically:NO];
    NSDictionary *binding=@{@"origin":origin.absoluteString,@"userID":user,@"bookUUID":book,@"formatUUID":format,
        @"format":@"readaloud",@"fingerprint":@"f:3:1796817600",@"etag":@"\"0123456789abcdef0123456789abcdef\"",
        @"sha256":@"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"};
    NSDictionary *detail=@{@"uuid":book,@"readaloud":@{@"uuid":format,@"status":@"ALIGNED",@"missing":@NO,@"fileSize":@3,@"fingerprint":binding[@"fingerprint"]}};
    NSDateFormatter *formatter=[NSDateFormatter new];formatter.locale=[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];formatter.timeZone=[NSTimeZone timeZoneForSecondsFromGMT:0];formatter.dateFormat=@"EEE, dd MMM yyyy HH:mm:ss 'GMT'";
    NSDictionary *rangeHeaders=@{@"Content-Length":@"1",@"Content-Range":@"bytes 0-0/3",@"Content-Type":@"application/epub+zip",@"Last-Modified":[formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:1796817600]],@"ETag":binding[@"etag"],@"X-Storyteller-Hash":binding[@"sha256"]};
    NSDictionary *remote=@{@"userId":user,@"bookUuid":book,@"timestamp":timestamp,@"locator":locator?:@{}};
    __block NSDictionary *result=nil;__block NSUInteger callbacks=0;
    RBStorytellerSync *(^operation)(BOOL)=^RBStorytellerSync *(BOOL publish){
        result=nil;callbacks=0;
        RBStorytellerSync *item=[RBStorytellerSync new];item.offlineFixture=YES;item.account=[[RBStorytellerSession alloc] initWithOrigin:origin token:@"fixture-token" identity:@{@"id":user,@"username":@"Fixture"}];
        item.localPath=path;item.binding=binding;item.proposal=publish?proposal:nil;
        item.completion=^(NSDictionary *out){result=out;callbacks++;};
        [item startOnWork];return item;
    };
    void (^deliver)(RBStorytellerSync *,NSInteger,NSDictionary *,NSData *)=^(RBStorytellerSync *item,NSInteger status,NSDictionary *headers,NSData *body){
        NSHTTPURLResponse *http=[[NSHTTPURLResponse alloc] initWithURL:item.currentRequest.URL statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:headers?:@{}];
        [item URLSession:nil dataTask:nil didReceiveResponse:http completionHandler:^(NSURLSessionResponseDisposition disposition){}];
        if(body.length)[item URLSession:nil dataTask:nil didReceiveData:body];
        [item URLSession:nil task:nil didCompleteWithError:nil];
    };
    NSData *detailJSON=[NSJSONSerialization dataWithJSONObject:detail options:0 error:nil];
    NSData *remoteJSON=[NSJSONSerialization dataWithJSONObject:remote options:0 error:nil];
    NSData *one=[@"a" dataUsingEncoding:NSUTF8StringEncoding];
    void (^verifyEdition)(RBStorytellerSync *)=^(RBStorytellerSync *item){
        deliver(item,200,nil,detailJSON);
        if(item.isFinished)return;
        deliver(item,206,rangeHeaders,one);
        if(item.isFinished)return;
        deliver(item,200,nil,detailJSON);
    };
    checks[@"syncFixtureUsesVerifiedIndependentBytes"]=@(written&&proposal!=nil);
    RBStorytellerSync *pull=operation(NO);
    checks[@"syncStartsWithSameAccountDetailAndNoWrite"]=@(pull.stage==RBSTSyncBeforeDetail&&[pull.currentRequest.HTTPMethod isEqual:@"GET"]&&[[pull.currentRequest valueForHTTPHeaderField:@"Authorization"] isEqual:@"Bearer fixture-token"]&&!pull.currentRequest.HTTPShouldHandleCookies&&!pull.publishDispatched);
    deliver(pull,200,nil,detailJSON);
    checks[@"syncRequestsOneByteWithOriginalETag"]=@(pull.stage==RBSTSyncRange&&[[pull.currentRequest valueForHTTPHeaderField:@"Range"] isEqual:@"bytes=0-0"]&&[[pull.currentRequest valueForHTTPHeaderField:@"If-Range"] isEqual:binding[@"etag"]]);
    deliver(pull,206,rangeHeaders,one);
    checks[@"syncChecksEditionAgainBeforePosition"]=@(pull.stage==RBSTSyncAfterDetail&&!pull.publishDispatched);
    deliver(pull,200,nil,detailJSON);
    checks[@"syncPullUsesExactPositionEndpoint"]=@(pull.stage==RBSTSyncPull&&[pull.currentRequest.URL.path hasSuffix:@"/positions"]&&[pull.currentRequest.HTTPMethod isEqual:@"GET"]);
    deliver(pull,200,nil,remoteJSON);
    RBStorytellerEdition *proof=result[@"edition"];
    checks[@"syncPullReturnsValidatedEnvelopeAndLocalProof"]=@(callbacks==1&&[result[@"status"] isEqual:@"remote"]&&[result[@"remote"] isEqual:remote]&&RBSTPreviewRemote(result[@"remote"],proof,result[@"metadata"],chapter,rendered));
    RBStorytellerSync *missing=operation(NO);verifyEdition(missing);deliver(missing,404,nil,nil);
    checks[@"syncDistinguishesNoRemotePosition"]=@(callbacks==1&&[result[@"status"] isEqual:@"noPosition"]);
    RBStorytellerSync *publish=operation(YES);verifyEdition(publish);
    NSDictionary *posted=JSON(publish.currentRequest.HTTPBody,32768);
    checks[@"syncPublishPreservesExplicitTimestampAndLocator"]=@(publish.stage==RBSTSyncPublish&&[publish.currentRequest.HTTPMethod isEqual:@"POST"]&&[posted isEqual:proposal]&&[posted[@"timestamp"] isEqual:timestamp]&&publish.publishDispatched);
    deliver(publish,204,nil,nil);
    checks[@"syncPublishAcknowledgedOnlyByEmpty204"]=@(callbacks==1&&[result[@"status"] isEqual:@"published"]&&[result[@"proposal"] isEqual:proposal]);
    RBStorytellerSync *conflict=operation(YES);verifyEdition(conflict);deliver(conflict,409,nil,nil);
    checks[@"syncConflictFetchesWithoutRepeatingWrite"]=@(conflict.stage==RBSTSyncConflict&&[conflict.currentRequest.HTTPMethod isEqual:@"GET"]&&conflict.publishRejected&&callbacks==0);
    NSMutableDictionary *later=[remote mutableCopy];later[@"timestamp"]=@1796817600124LL;
    deliver(conflict,200,nil,[NSJSONSerialization dataWithJSONObject:later options:0 error:nil]);
    checks[@"syncConflictRetainsProposalAndRemote"]=@(callbacks==1&&[result[@"status"] isEqual:@"conflict"]&&[result[@"proposal"] isEqual:proposal]&&[result[@"remote"] isEqual:later]);
    RBStorytellerSync *unknown=operation(YES);verifyEdition(unknown);
    [unknown URLSession:nil task:nil didCompleteWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil]];
    checks[@"syncLostPostResponseDoesNotInventRetryTimestamp"]=@(callbacks==1&&[result[@"status"] isEqual:@"writeOutcomeUnknown"]&&[result[@"proposal"] isEqual:proposal]);
    RBStorytellerSync *cancel=operation(YES);[cancel cancel];
    checks[@"syncCancelBeforeWriteStopsOnce"]=@(callbacks==1&&[result[@"status"] isEqual:@"cancelled"]&&!cancel.publishDispatched);
    RBStorytellerSync *lateCancel=operation(YES);verifyEdition(lateCancel);[lateCancel cancel];
    checks[@"syncCancelAfterPostReportsUnknownOutcome"]=@(callbacks==1&&[result[@"status"] isEqual:@"writeOutcomeUnknown"]&&[result[@"proposal"] isEqual:proposal]);
    RBStorytellerSync *badRange=operation(YES);deliver(badRange,200,nil,detailJSON);
    NSMutableDictionary *headers=[rangeHeaders mutableCopy];headers[@"Content-Range"]=@"bytes 0-0/4";
    deliver(badRange,206,headers,one);
    checks[@"syncRejectsMismatchedRangeBeforeWrite"]=@(callbacks==1&&[result[@"status"] isEqual:@"failed"]&&!badRange.publishDispatched);
    RBStorytellerSync *full=operation(YES);deliver(full,200,nil,detailJSON);deliver(full,200,rangeHeaders,one);
    checks[@"syncRejectsFullFileFallbackBeforeWrite"]=@(callbacks==1&&[result[@"status"] isEqual:@"failed"]&&!full.publishDispatched);
    RBStorytellerSync *changedHash=operation(YES);deliver(changedHash,200,nil,detailJSON);
    headers=[rangeHeaders mutableCopy];headers[@"X-Storyteller-Hash"]=@"0000000000000000000000000000000000000000000000000000000000000000";
    deliver(changedHash,206,headers,one);
    checks[@"syncRejectsServerHashChangeBeforeWrite"]=@(callbacks==1&&[result[@"status"] isEqual:@"failed"]&&!changedHash.publishDispatched);
    RBStorytellerSync *changedDetail=operation(YES);deliver(changedDetail,200,nil,detailJSON);deliver(changedDetail,206,rangeHeaders,one);
    NSMutableDictionary *altered=[detail mutableCopy];NSMutableDictionary *edition=[detail[@"readaloud"] mutableCopy];edition[@"uuid"]=@"44444444-4444-4444-8444-444444444444";altered[@"readaloud"]=edition;
    deliver(changedDetail,200,nil,[NSJSONSerialization dataWithJSONObject:altered options:0 error:nil]);
    checks[@"syncRejectsFormatReplacementBeforeWrite"]=@(callbacks==1&&[result[@"status"] isEqual:@"failed"]&&!changedDetail.publishDispatched);
    RBStorytellerSync *redirect=operation(YES);__block BOOL blocked=NO;
    [redirect URLSession:nil task:nil willPerformHTTPRedirection:nil newRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://other.invalid/positions"]] completionHandler:^(NSURLRequest *request){blocked=request==nil;}];
    checks[@"syncNeverFollowsRedirects"]=@(blocked&&callbacks==1&&!redirect.publishDispatched);
    RBStorytellerSync *unauthorized=operation(YES);RBStorytellerSession *oldAccount=unauthorized.account;
    deliver(unauthorized,401,nil,nil);
    checks[@"syncVerified401InvalidatesSessionWithoutWrite"]=@(callbacks==1&&!oldAccount.isValid&&!unauthorized.publishDispatched);
    RBStorytellerSync *wrongAccount=operation(NO);verifyEdition(wrongAccount);
    NSMutableDictionary *wrong=[remote mutableCopy];wrong[@"userId"]=format;
    deliver(wrongAccount,200,nil,[NSJSONSerialization dataWithJSONObject:wrong options:0 error:nil]);
    checks[@"syncRejectsWrongRemoteAccount"]=@(callbacks==1&&[result[@"status"] isEqual:@"failed"]&&!result[@"remote"]);
    RBStorytellerSync *dom=operation(NO);verifyEdition(dom);
    wrong=[remote mutableCopy];wrong[@"locator"]=@{@"href":chapter,@"type":@"application/xhtml+xml",@"locations":@{@"fragments":@[@"s1"],@"domRange":@{}}};
    deliver(dom,200,nil,[NSJSONSerialization dataWithJSONObject:wrong options:0 error:nil]);
    checks[@"syncRejectsUnsupportedRemoteDOM"]=@(callbacks==1&&[result[@"status"] isEqual:@"failed"]&&!result[@"remote"]);
    RBStorytellerSync *localChange=operation(YES);deliver(localChange,200,nil,detailJSON);deliver(localChange,206,rangeHeaders,one);
    BOOL replaced=[[@"abd" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path atomically:YES];
    deliver(localChange,200,nil,detailJSON);
    checks[@"syncLocalReplacementPreventsPositionWrite"]=@(replaced&&callbacks==1&&[result[@"status"] isEqual:@"failed"]&&!localChange.publishDispatched);
    RBStorytellerSync *wrongBytes=operation(YES);
    checks[@"syncRehashRejectsStaleLocalBindingBeforeNetwork"]=@(callbacks==1&&[result[@"status"] isEqual:@"failed"]&&!wrongBytes.currentRequest&&!wrongBytes.publishDispatched);
    if(made)[fm removeItemAtPath:dir error:nil];
    BOOL ok=YES;for(NSNumber *v in checks.allValues)ok=ok&&v.boolValue;checks[@"ok"]=@(ok);return checks;
}
