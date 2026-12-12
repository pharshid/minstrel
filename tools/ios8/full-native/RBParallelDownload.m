#import "RBParallelDownload.h"
#import "RBParallelRanges.h"
#import "RBStorytellerAcquisition.h"
#import "RBTransferRecord.h"
#import <dispatch/dispatch.h>

// All callbacks run on RBTransferQueue. Each lane uses its own ephemeral
// session so the iOS 6 single-task session can service simultaneous GETs.
// A slot stays in the window until all its preceding bytes are on disk.
@interface RBParallelPart : NSObject {
@public RBParallelSlice slice;
}
@property(nonatomic,strong) NSURLSession *session;
@property(nonatomic,strong) NSURLSessionDataTask *task;
@property(nonatomic,strong) NSMutableData *buffer;
@property(nonatomic) BOOL accepted,complete;
@end
@implementation RBParallelPart
@end

@interface RBParallelDownload () <NSURLSessionDataDelegate,NSURLSessionTaskDelegate> {
    RBParallelTuner _tuner;
}
@property(nonatomic,weak) id<RBParallelSink> sink;
@property(nonatomic,copy) NSDictionary *details,*metadata;
@property(nonatomic,strong) NSMutableArray *parts;
@property(nonatomic,copy) NSString *address;
@property(nonatomic) uint64_t cursor,total,received;
@property(nonatomic) BOOL stopped,opened;
@property(nonatomic) uint32_t span;
@property(nonatomic) NSUInteger lanes,retries;
- (void)fill;
- (void)issue:(RBParallelPart *)part;
@end

static BOOL RetryTransport(NSError *error) {
    if(![error.domain isEqual:NSURLErrorDomain])return NO;
    switch(error.code){
        case NSURLErrorTimedOut:
        case NSURLErrorCannotConnectToHost:
        case NSURLErrorCannotFindHost:
        case NSURLErrorDNSLookupFailed:
        case NSURLErrorNetworkConnectionLost:
        case NSURLErrorNotConnectedToInternet:return YES;
        default:return NO;
    }
}
@implementation RBParallelDownload
- (instancetype)initWithDetails:(NSDictionary *)details offset:(uint64_t)offset
                       metadata:(NSDictionary *)metadata sink:(id<RBParallelSink>)sink {
    if((self=[super init])){
        _details=[details copy];_metadata=[metadata copy];_sink=sink;
        _total=[details[@"size"] unsignedLongLongValue];_cursor=_received=offset;
        _parts=[NSMutableArray array];_span=RBParallelSpan;_lanes=RBParallelWidth;
    }
    return self;
}
- (double)uptime {return NSProcessInfo.processInfo.systemUptime;}
- (NSDictionary *)laneSummary {
    return @{@"selected":@(self.lanes),@"sampled":@((BOOL)(_tuner.rounds>0)),
        @"rounds":@(_tuner.rounds),@"retries":@(self.retries),
        @"Mbps1":@(_tuner.mbps[0]),@"Mbps2":@(_tuner.mbps[1]),@"Mbps3":@(_tuner.mbps[2])};
}
- (RBParallelPart *)partForTask:(NSURLSessionTask *)task {
    if(!task||self.stopped)return nil;
    for(RBParallelPart *part in self.parts)if(part.task==task)return part;
    return nil;
}
- (void)retire:(RBParallelPart *)part {
    NSURLSessionDataTask *task=part.task;NSURLSession *session=part.session;
    part.task=nil;part.session=nil;part.accepted=NO;
    [task cancel];[session invalidateAndCancel];
}
- (void)cancel {
    if(self.stopped)return;
    self.stopped=YES;
    for(RBParallelPart *part in self.parts)[self retire:part];
    [self.parts removeAllObjects];self.sink=nil;
}
- (void)end:(NSString *)message fallback:(BOOL)fallback {
    if(self.stopped)return;
    id<RBParallelSink> owner=self.sink;
    [self cancel];
    NSError *error=message?[NSError errorWithDomain:@"Minstrel.RangeDownload" code:1
        userInfo:@{NSLocalizedDescriptionKey:message}]:nil;
    [owner parallelComplete:error fallback:fallback];
}
- (void)fail:(NSString *)message {[self end:message fallback:NO];}
- (void)start {
    if(self.parts.count||self.stopped)return;
    if(self.cursor>=self.total||self.total>2147483648ULL||(self.cursor&&!self.metadata)){
        [self fail:@"The download length or saved edition is invalid."];return;
    }
    [self fill];
}
- (void)fill {
    // Before the first 206, only one GET is outstanding. A server ignoring
    // Range will therefore never stream three full copies of the book.
    RBParallelSlice slice;
    while(!self.stopped&&self.parts.count<self.lanes&&(self.opened||!self.parts.count)&&
          RBParallelPlan(self.total,self.cursor,self.span,(unsigned)self.parts.count,&slice)){
        RBParallelPart *part=[RBParallelPart new];part->slice=slice;
        self.cursor=slice.limit;[self.parts addObject:part];
        [self issue:part];
    }
}
- (void)send:(NSMutableURLRequest *)request part:(RBParallelPart *)part {
    NSURLSessionConfiguration *configuration=[NSURLSessionConfiguration ephemeralSessionConfiguration];
    configuration.HTTPCookieStorage=nil;configuration.HTTPShouldSetCookies=NO;
    configuration.URLCredentialStorage=nil;configuration.URLCache=nil;
    configuration.timeoutIntervalForResource=600;
    part.session=[NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:RBTransferQueue()];
    part.task=[part.session dataTaskWithRequest:request];
    if(!part.task){[self fail:@"Could not start the download. Tap Retry."];return;}
    [part.task resume];
}
- (void)issue:(RBParallelPart *)part {
    if(self.stopped||![self.parts containsObject:part]||part.task||part.complete)return;
    NSMutableURLRequest *request=[self.sink parallelRequest];
    if(!self.address)self.address=request.URL.absoluteString;
    if(!request||![request.URL.absoluteString isEqual:self.address]){
        [self fail:@"The signed-in download is no longer available."];return;
    }
    NSString *range=[NSString stringWithFormat:@"bytes=%llu-%llu",part->slice.next,part->slice.limit-1];
    [request setValue:range forHTTPHeaderField:@"Range"];
    [request setValue:self.metadata[@"etag"] forHTTPHeaderField:@"If-Range"];
    [self send:request part:part];
}
- (void)delay:(unsigned)seconds part:(RBParallelPart *)part {
    __weak RBParallelDownload *owner=self;
    __weak RBParallelPart *held=part;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)seconds*NSEC_PER_SEC),
                   dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{
        [RBTransferQueue() addOperationWithBlock:^{
            RBParallelPart *live=held;if(live)[owner issue:live];
        }];
    });
}
- (void)retry:(RBParallelPart *)part wait:(NSString *)retryAfter {
    [self retire:part];
    unsigned seconds=RBParallelRetry(&part->slice);
    if(retryAfter.length){
        // Honor bounded delta-seconds. Never retry earlier than a long or
        // unsupported Retry-After value, leave that decision to the reader.
        if(retryAfter.length>2||[retryAfter rangeOfCharacterFromSet:
             [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location!=NSNotFound||
             retryAfter.intValue>60)seconds=0;
        else if(seconds)seconds=MAX(seconds,(unsigned)retryAfter.intValue);
    }
    if(!seconds){[self fail:@"The download stopped. Check the connection and tap Retry."];return;}
    self.retries++;
    [self.sink parallelProgress:self.received retrying:YES];
    [self delay:seconds part:part];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))completion {
    completion(nil);
    if([self partForTask:task])[self fail:@"The server redirected a signed-in download."];
}
- (void)challenge:(NSURLAuthenticationChallenge *)challenge
    completion:(void (^)(NSURLSessionAuthChallengeDisposition,NSURLCredential *))completion {
    if(!self.stopped&&[challenge.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust]){
        completion(NSURLSessionAuthChallengePerformDefaultHandling,nil);return;
    }
    completion(NSURLSessionAuthChallengeCancelAuthenticationChallenge,nil);
    if(!self.stopped&&[challenge.failureResponse isKindOfClass:[NSHTTPURLResponse class]]&&
       [(NSHTTPURLResponse *)challenge.failureResponse statusCode]==401&&
       [challenge.failureResponse.URL.absoluteString isEqual:self.address])[self.sink parallelUnauthorized];
    [self fail:@"The server rejected the signed-in download. Check the account."];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition,NSURLCredential *))completion {
    if(![self partForTask:task]){completion(NSURLSessionAuthChallengeCancelAuthenticationChallenge,nil);return;}
    [self challenge:challenge completion:completion];
}
- (void)URLSession:(NSURLSession *)session didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition,NSURLCredential *))completion {
    for(RBParallelPart *part in self.parts)if(part.session==session){
        [self challenge:challenge completion:completion];return;
    }
    completion(NSURLSessionAuthChallengeCancelAuthenticationChallenge,nil);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
    didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
    RBParallelPart *part=[self partForTask:task];
    if(!part){completion(NSURLSessionResponseCancel);return;}
    NSHTTPURLResponse *http=[response isKindOfClass:[NSHTTPURLResponse class]]?(NSHTTPURLResponse *)response:nil;
    if(part.accepted||![http.URL.absoluteString isEqual:self.address]){
        completion(NSURLSessionResponseCancel);[self fail:@"Unexpected response to a signed-in download."];return;
    }
    if(http.statusCode!=206){
        completion(NSURLSessionResponseCancel);
        if(RBParallelRetryStatus((int)http.statusCode)){
            [self retry:part wait:RBTransferHeader(http,@"Retry-After")];return;
        }
        // No range body has been accepted yet. A full initial response
        // or a server refusing ranges gets one clean, validated serial GET.
        if(!self.opened&&(http.statusCode==200||http.statusCode==416)){
            [self end:nil fallback:YES];return;
        }
        if(http.statusCode==401)[self.sink parallelUnauthorized];
        [self fail:@"The server declined this range. Check the book and account, then retry."];return;
    }
    NSDictionary *meta=RBSTSegmentMetadata(self.details,http,part->slice.next,part->slice.limit);
    NSString *type=http.MIMEType.lowercaseString;
    BOOL format=!type.length||RBOPDSKindForType(type.UTF8String)==RBOPDSEPUB||
        [@[@"application/octet-stream",@"binary/octet-stream",@"application/zip"] containsObject:type];
    BOOL valid=meta&&format&&(http.expectedContentLength<0||
        (uint64_t)http.expectedContentLength==part->slice.limit-part->slice.next);
    if(!valid||(self.metadata&&![self.metadata isEqual:meta])){
        completion(NSURLSessionResponseCancel);
        // A server can ignore If-Range and send a different tag in a 206.
        // Reject that body. Before opening the file, the sink can still
        // request one validated full response, as for a 200 or 416 above.
        if(valid&&!self.opened&&self.received&&![self.metadata[@"etag"] isEqual:meta[@"etag"]]){
            [self end:nil fallback:YES];return;
        }
        [self fail:@"The range or book edition changed. No unverified data was added."];return;
    }
    if(!self.opened){
        self.metadata=meta;
        if(![self.sink parallelOpen:meta]){
            completion(NSURLSessionResponseCancel);[self fail:@"Unable to open the partial download. Check free space and retry."];return;
        }
        // Exclude the initial connection, edition proof and file open.
        self.lanes=RBParallelTuneBegin(&_tuner,self.total,self.received,self.span,[self uptime],(unsigned)self.lanes);
        self.opened=YES;
    }
    part.accepted=YES;
    completion(NSURLSessionResponseAllow);
    [self fill];
}
- (BOOL)write:(NSData *)data {
    if([self.sink parallelWrite:data])return YES;
    [self fail:@"The partial download could not be saved. Check storage and retry."];return NO;
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    RBParallelPart *part=[self partForTask:task];
    if(!part||!data.length)return;
    if(!part.accepted||!RBParallelReceive(&part->slice,data.length)){
        [self fail:@"A range response went beyond the requested bytes."];return;
    }
    if(part==self.parts.firstObject){
        if(![self write:data])return;
    }else{
        // At most two 4 MiB buffers. A slow head cannot cause unbounded data
        // retention. A promoted head writes the buffered prefix exactly once.
        if(!part.buffer)part.buffer=[NSMutableData dataWithCapacity:(NSUInteger)(part->slice.limit-part->slice.start)];
        [part.buffer appendData:data];
    }
    self.received+=data.length;
    if(RBParallelTuneDue(&_tuner,self.received)){
        unsigned lanes=RBParallelTuneSample(&_tuner,self.total,self.received,[self uptime]);
        if(lanes!=self.lanes){self.lanes=lanes;[self fill];}
    }
    [self.sink parallelProgress:self.received retrying:NO];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    RBParallelPart *part=[self partForTask:task];
    if(!part)return;
    // A transient disconnect can arrive after the final data callback.
    // Retry only a missing suffix. An exact accepted 206 still goes through
    // both whole-file digest checks. A hard error always stops the job.
    if(error&&!RetryTransport(error)){
        [self fail:@"The range download failed. Check the server and tap Retry."];return;
    }
    if(part->slice.next!=part->slice.limit){[self retry:part wait:nil];return;}
    if(!part.accepted){[self fail:@"The range was not accepted. Check the server and tap Retry."];return;}
    [self retire:part];part.complete=YES;
    while(self.parts.count){
        RBParallelPart *first=self.parts.firstObject;
        if(first.buffer.length){
            NSData *prefix=first.buffer;first.buffer=nil;
            if(![self write:prefix])return;
        }
        if(!first.complete)break;
        [self.parts removeObjectAtIndex:0];
    }
    [self fill];
    if(!self.parts.count&&!self.stopped){
        [self end:self.received==self.total?nil:@"The download was incomplete." fallback:NO];
    }
}
@end

// Deterministic offline checks, including the actual range response delegate.
// No session, account or listener is constructed in this subclass.
@interface RBParallelTestTask : NSObject
@end
@implementation RBParallelTestTask
- (void)cancel {}
@end

@interface RBParallelFixture : RBParallelDownload <RBParallelSink>
@property(nonatomic,strong) NSMutableData *result;
@property(nonatomic,copy) NSString *range,*condition;
@property(nonatomic) NSUInteger completions,attempts;
@property(nonatomic) uint64_t reported;
@property(nonatomic) BOOL failed,fallback,retrying,unauthorized;
@property(nonatomic) double clockSeconds;
@end
@implementation RBParallelFixture
- (double)uptime {return self.clockSeconds;}
+ (instancetype)fixtureAt:(uint64_t)offset metadata:(NSDictionary *)metadata size:(uint64_t)size {
    NSDictionary *details=@{@"origin":@"https://story.example",@"userID":@"11111111-1111-4111-8111-111111111111",
        @"bookUUID":@"22222222-2222-4222-8222-222222222222",@"formatUUID":@"33333333-3333-4333-8333-333333333333",
        @"format":@"readaloud",@"fingerprint":[NSString stringWithFormat:@"f:%llu:1796817600",size],@"size":@(size)};
    RBParallelFixture *f=[[self alloc] initWithDetails:details offset:offset metadata:metadata sink:nil];
    f.span=4;f.result=[NSMutableData data];f.sink=f;[f start];return f;
}
+ (instancetype)fixtureAt:(uint64_t)offset metadata:(NSDictionary *)metadata {
    return [self fixtureAt:offset metadata:metadata size:12];
}
- (NSMutableURLRequest *)parallelRequest {
    return [NSMutableURLRequest requestWithURL:[NSURL URLWithString:
        @"https://story.example/api/v2/books/22222222-2222-4222-8222-222222222222/files?format=readaloud"]];
}
- (BOOL)parallelOpen:(NSDictionary *)metadata {return YES;}
- (BOOL)parallelWrite:(NSData *)data {[self.result appendData:data];return YES;}
- (void)parallelProgress:(uint64_t)received retrying:(BOOL)retry {
    self.reported=received;if(retry)self.retrying=YES;
}
- (void)parallelComplete:(NSError *)error fallback:(BOOL)fallback {
    self.completions++;self.failed=error!=nil;self.fallback=fallback;
}
- (void)parallelUnauthorized {self.unauthorized=YES;}
- (void)send:(NSMutableURLRequest *)request part:(RBParallelPart *)part {
    self.range=[request valueForHTTPHeaderField:@"Range"];self.condition=[request valueForHTTPHeaderField:@"If-Range"];
    self.attempts++;part.task=(id)[RBParallelTestTask new];
}
- (void)delay:(unsigned)seconds part:(RBParallelPart *)part {[self issue:part];}
- (void)respond:(RBParallelPart *)part status:(NSInteger)status change:(BOOL)changed {
    if(!part)return;
    NSDictionary *headers=@{@"Content-Type":@"application/epub+zip",
        @"Content-Length":[NSString stringWithFormat:@"%llu",part->slice.limit-part->slice.next],
        @"Content-Range":[NSString stringWithFormat:@"bytes %llu-%llu/%llu",part->slice.next,part->slice.limit-1,self.total],
        @"Last-Modified":@"2026-12-09T12:00:00.789Z",
        @"ETag":changed?@"\"0123456789abcdef0123456789abcdea\"":@"\"0123456789abcdef0123456789abcdef\"",
        @"X-Storyteller-Hash":@"d682ed4ca4d989c134ec94f1551e1ec580dd6d5a6ecde9f3d35e6e4a717fbde4"};
    NSHTTPURLResponse *http=[[NSHTTPURLResponse alloc] initWithURL:[self parallelRequest].URL statusCode:status
        HTTPVersion:@"HTTP/1.1" headerFields:headers];
    [self URLSession:nil dataTask:part.task didReceiveResponse:http
        completionHandler:^(NSURLSessionResponseDisposition disposition){}];
}
- (void)deliver:(NSString *)text task:(NSURLSessionDataTask *)task {
    [self URLSession:nil dataTask:task didReceiveData:[text dataUsingEncoding:NSUTF8StringEncoding]];
}
@end

NSDictionary *RBParallelDownloadValidation(void) {
    NSMutableDictionary *checks=[NSMutableDictionary dictionary];
    RBParallelFixture *f=[RBParallelFixture fixtureAt:0 metadata:nil];
    RBParallelPart *head=f.parts.firstObject;
    BOOL single=f.parts.count==1&&[f.range isEqual:@"bytes=0-3"]&&!f.condition;
    [f respond:head status:206 change:NO];
    BOOL window=single&&f.parts.count==3&&f.attempts==3&&[f.condition isEqual:f.metadata[@"etag"]];
    BOOL retry=NO,ordered=NO;
    if(window){
        RBParallelPart *second=f.parts[1],*third=f.parts[2];
        [f respond:third status:206 change:NO];[f deliver:@"ijkl" task:third.task];
        [f URLSession:nil task:third.task didCompleteWithError:nil];
        [f respond:second status:206 change:NO];[f deliver:@"ef" task:second.task];
        window=!f.result.length&&f.reported==6;
        NSURLSessionDataTask *stale=head.task;
        [f deliver:@"ab" task:stale];
        [f URLSession:nil task:stale didCompleteWithError:[NSError errorWithDomain:NSURLErrorDomain
             code:NSURLErrorNetworkConnectionLost userInfo:nil]];
        [f deliver:@"xx" task:stale];
        retry=f.retrying&&f.attempts==4&&[f.range isEqual:@"bytes=2-3"]&&f.result.length==2&&
            [f.condition isEqual:f.metadata[@"etag"]];
        [f respond:head status:206 change:NO];[f deliver:@"cd" task:head.task];
        [f URLSession:nil task:head.task didCompleteWithError:nil];
        ordered=f.result.length==6;
        [f deliver:@"gh" task:second.task];[f URLSession:nil task:second.task didCompleteWithError:nil];
        ordered=ordered&&f.completions==1&&!f.failed&&!f.fallback&&f.reported==12&&
            [f.result isEqual:[@"abcdefghijkl" dataUsingEncoding:NSUTF8StringEncoding]];
    }
    checks[@"parallelThreeBoundedRequestsAfterProof"]=@(window);
    checks[@"parallelRetryOnlyMissingSuffix"]=@(retry&&[f.laneSummary[@"retries"] isEqual:@1]&&
        ![f.laneSummary[@"sampled"] boolValue]);
    checks[@"parallelOrderedWriteWithHeadPromotion"]=@(ordered);
    // Exercise the real delegate and fill path with scaled-down 4-byte
    // ranges. The slowest trial ends while two sibling requests are active.
    NSString *body=@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
    RBParallelFixture *adaptive=[RBParallelFixture fixtureAt:0 metadata:nil size:body.length];
    BOOL widths=YES,drained=YES;
    for(NSUInteger i=0;i<13;i++){
        RBParallelPart *part=adaptive.parts.firstObject;
        if(!part||part->slice.start!=4*i){widths=NO;break;}
        [adaptive respond:part status:206 change:NO];
        NSUInteger expected=i<9?i/3+1:1;
        widths=widths&&adaptive.lanes==expected&&adaptive.parts.count<=RBParallelWidth;
        if(i==9||i==10)drained=drained&&adaptive.attempts==11&&adaptive.parts.count==11-i;
        adaptive.clockSeconds+=expected;
        [adaptive deliver:[body substringWithRange:NSMakeRange(i*4,4)] task:part.task];
        [adaptive URLSession:nil task:part.task didCompleteWithError:nil];
    }
    NSDictionary *summary=adaptive.laneSummary;
    checks[@"parallelMeasuresAllThreeWidths"]=@(widths&&[summary[@"sampled"] boolValue]&&
        [summary[@"selected"] isEqual:@1]&&[summary[@"Mbps1"] doubleValue]>[summary[@"Mbps2"] doubleValue]&&
        [summary[@"Mbps2"] doubleValue]>[summary[@"Mbps3"] doubleValue]&&[summary[@"Mbps3"] doubleValue]>0);
    checks[@"parallelDownshiftDrainsOutstandingRanges"]=@(drained&&adaptive.attempts==13&&
        adaptive.completions==1&&!adaptive.failed&&adaptive.reported==body.length&&
        [adaptive.result isEqual:[body dataUsingEncoding:NSUTF8StringEncoding]]);
    RBParallelFixture *resume=[RBParallelFixture fixtureAt:4 metadata:f.metadata];
    BOOL resumed=[resume.range isEqual:@"bytes=4-7"]&&[resume.condition isEqual:f.metadata[@"etag"]];
    [resume respond:resume.parts.firstObject status:206 change:NO];
    [resume respond:resume.parts.lastObject status:206 change:YES];
    checks[@"parallelResumeRejectsEditionChange"]=@(resumed&&resume.failed&&!resume.fallback&&!resume.result.length);
    RBParallelFixture *newTag=[RBParallelFixture fixtureAt:4 metadata:f.metadata];
    [newTag respond:newTag.parts.firstObject status:206 change:YES];
    checks[@"parallelChangedInitialTagRejectsBodyAndRequestsFullFile"]=@(newTag.fallback&&!newTag.failed&&
        newTag.completions==1&&newTag.attempts==1&&!newTag.result.length);
    // A transient close after the last byte must not request an empty
    // suffix. A hard transport failure still aborts the same exact body.
    BOOL transport=YES;
    for(NSNumber *code in @[@(NSURLErrorNetworkConnectionLost),@(NSURLErrorSecureConnectionFailed)]){
        RBParallelFixture *tail=[RBParallelFixture fixtureAt:8 metadata:f.metadata];
        RBParallelPart *last=tail.parts.firstObject;
        [tail respond:last status:206 change:NO];[tail deliver:@"ijkl" task:last.task];
        NSError *close=[NSError errorWithDomain:NSURLErrorDomain code:code.integerValue userInfo:nil];
        [tail URLSession:nil task:last.task didCompleteWithError:close];
        transport=transport&&tail.completions==1&&tail.attempts==1&&!tail.fallback&&!tail.retrying&&
            tail.reported==12&&[tail.result isEqual:[@"ijkl" dataUsingEncoding:NSUTF8StringEncoding]]&&
            tail.failed==(code.integerValue==NSURLErrorSecureConnectionFailed);
    }
    checks[@"parallelExactSuffixAllowsOnlyTransientDisconnect"]=@(transport);
    BOOL fallback=YES;
    for(NSNumber *status in @[@200,@416]){
        RBParallelFixture *server=[RBParallelFixture fixtureAt:0 metadata:nil];
        [server respond:server.parts.firstObject status:status.integerValue change:NO];
        fallback=fallback&&server.completions==1&&server.fallback&&!server.failed&&server.attempts==1&&!server.result.length;
    }
    checks[@"parallelCleanSerialFallback"]=@(fallback);
    RBParallelFixture *cancel=[RBParallelFixture fixtureAt:0 metadata:nil];
    [cancel respond:cancel.parts.firstObject status:206 change:NO];
    RBParallelPart *pending=cancel.parts.firstObject;
    NSURLSessionDataTask *late=pending.task;
    [cancel cancel];[cancel deliver:@"late" task:late];[cancel URLSession:nil task:late didCompleteWithError:nil];
    checks[@"parallelCancelRetiresAllRequests"]=@(late&&!cancel.parts.count&&!cancel.completions&&!cancel.result.length);
    RBParallelFixture *busy=[RBParallelFixture fixtureAt:0 metadata:nil];
    for(unsigned i=0;i<5;i++)[busy respond:busy.parts.firstObject status:503 change:NO];
    checks[@"parallelBoundedRetryOnBusyServer"]=@(busy.failed&&!busy.fallback&&busy.attempts==4&&busy.completions==1);
    RBParallelFixture *excess=[RBParallelFixture fixtureAt:0 metadata:nil];
    [excess respond:excess.parts.firstObject status:206 change:NO];
    RBParallelPart *chunk=excess.parts.firstObject;
    [excess deliver:@"abcde" task:chunk.task];
    checks[@"parallelRejectsOversizedResponse"]=@(excess.failed&&!excess.result.length);
    return checks;
}
