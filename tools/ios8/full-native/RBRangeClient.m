#import "RBRangeClient.h"
#import "RBStorytellerLogin.h"
#import "RBStorytellerCore.h"
#import "RBTransferCore.h"
#import "RBOPDSCore.h"

enum { RBRangeLanes=3, RBRangeLimit=4*1024*1024 };

static NSError *RangeError(NSInteger code,NSString *message) {
    // Foundation errors can include the full acquisition URL. Only forward
    // actionable reader messages, never the request, its headers or query.
    return [NSError errorWithDomain:@"Minstrel.Range" code:code
                            userInfo:@{NSLocalizedDescriptionKey:message}];
}
static NSError *Unavailable(void) {
    return RangeError(NSURLErrorNetworkConnectionLost,@"Couldn’t load this part of the book. Check Wi-Fi and try again.");
}
static NSError *Expired(void) {
    return RangeError(NSURLErrorUserAuthenticationRequired,@"Sign in to Storyteller again to read this book.");
}
static NSError *Denied(void) {
    return RangeError(NSURLErrorNoPermissionsToReadFile,@"This server did not grant access to this book.");
}
static NSError *Changed(void) {
    return RangeError(NSURLErrorBadServerResponse,@"This edition changed or the server cannot send part of the book. Reopen it or download it for offline reading.");
}
static NSError *Stopped(void) {
    return RangeError(NSURLErrorCancelled,@"Reading stopped.");
}
static BOOL ValidSlice(uint64_t size,uint64_t start,NSUInteger count) {
    return size<=RBOPDSDownloadLimit&&count&&count<=RBRangeLimit&&start<size&&count<=size-start;
}
static NSURLRequest *RangeRequest(NSURL *url,RBStorytellerSession *session,uint64_t start,
                                  NSUInteger count,NSDictionary *edition) {
    if(!RBStorytellerSameOrigin(session?session.origin:url,url))return nil;
    NSString *authorization=[session authorizationForURL:url];
    if(session&&!authorization.length)return nil;
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:url
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15];
    request.HTTPShouldHandleCookies=NO;
    [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    [request setValue:@"no-store" forHTTPHeaderField:@"Cache-Control"];
    [request setValue:[NSString stringWithFormat:@"bytes=%llu-%llu",start,start+count-1] forHTTPHeaderField:@"Range"];
    if(edition)[request setValue:edition[@"tag"] forHTTPHeaderField:@"If-Range"];
    if(authorization)[request setValue:authorization forHTTPHeaderField:@"Authorization"];
    return request;
}

// Missing optional headers are allowed. Ambiguous, duplicated or malformed
// headers must never be treated as absent.
static NSString *Field(NSDictionary *fields,NSString *name,BOOL *ok) {
    NSString *value=nil;
    for(id key in fields) {
        if(![key isKindOfClass:NSString.class]||[key caseInsensitiveCompare:name]!=NSOrderedSame)continue;
        id raw=fields[key];
        if(value||![raw isKindOfClass:NSString.class]||![raw length]||[raw length]>256||
           [raw rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound) {
            *ok=NO;return nil;
        }
        value=raw;
    }
    return value;
}
static NSDictionary *ResponseEdition(NSHTTPURLResponse *http,uint64_t start,NSUInteger count,
                                      NSDictionary *expected) {
    if(http.statusCode!=206)return nil;
    BOOL ok=YES;
    NSDictionary *fields=http.allHeaderFields;
    NSString *coding=Field(fields,@"Content-Encoding",&ok),*range=Field(fields,@"Content-Range",&ok);
    NSString *length=Field(fields,@"Content-Length",&ok),*tag=Field(fields,@"ETag",&ok);
    NSString *digest=Field(fields,@"X-Storyteller-Hash",&ok);
    if(!ok||!RBTransferStrongTag(tag.UTF8String)||(digest&&!RBSTValidSHA256(digest.UTF8String))||
       (coding&&[coding caseInsensitiveCompare:@"identity"]!=NSOrderedSame)||
       (length&&![length isEqual:@(count).stringValue]))return nil;
    uint64_t total=[expected[@"size"] unsignedLongLongValue];
    if(!expected&&(start||count!=1||!RBTransferProbeSize(range.UTF8String,1,&total)))return nil;
    if(!ValidSlice(total,start,count)||
       ![range isEqual:[NSString stringWithFormat:@"bytes %llu-%llu/%llu",start,start+count-1,total]])return nil;
    NSDictionary *edition=@{@"tag":tag,@"size":@(total),@"sha256":digest.lowercaseString?:@""};
    return !expected||[edition isEqual:expected]?edition:nil;
}
static BOOL TransientError(NSError *error) {
    if(![error.domain isEqual:NSURLErrorDomain])return NO;
    switch(error.code) {
        case NSURLErrorCannotConnectToHost:case NSURLErrorCannotFindHost:
        case NSURLErrorDNSLookupFailed:case NSURLErrorTimedOut:
        case NSURLErrorNetworkConnectionLost:case NSURLErrorNotConnectedToInternet:return YES;
        default:return NO;
    }
}

// One short-lived delegate per GET. Its connection and buffer are touched
// exclusively on the client's serial callback queue. The shared condition
// hands immutable results to callers without spinning a run loop on a worker.
@interface RBRangeAttempt : NSObject <NSURLConnectionDataDelegate>
@property(nonatomic,strong) NSCondition *gate;
@property(nonatomic,strong) NSURLRequest *request;
@property(nonatomic,strong) NSURLConnection *connection;
@property(nonatomic,strong) NSDictionary *expected,*edition;
@property(nonatomic,strong) NSMutableData *buffer;
@property(nonatomic) uint64_t start;
@property(nonatomic) NSUInteger count;
@property(nonatomic) BOOL done,retry,unauthorized;
@property(nonatomic,strong) NSError *error;
- (void)launchOn:(NSOperationQueue *)queue;
- (void)finish:(NSError *)error retry:(BOOL)retry;
@end

@implementation RBRangeAttempt
- (void)launchOn:(NSOperationQueue *)queue {
    if(self.done)return;
    self.connection=[[NSURLConnection alloc] initWithRequest:self.request delegate:self startImmediately:NO];
    if(!self.connection){[self finish:Unavailable() retry:YES];return;}
    [self.connection setDelegateQueue:queue];
    [self.connection start];
}
- (void)finish:(NSError *)error retry:(BOOL)retry {
    if(self.done)return;
    [self.gate lock];
    self.error=error;self.retry=retry;self.done=YES;
    [self.gate broadcast];
    [self.gate unlock];
    [self.connection cancel];
    self.connection=nil;
    self.request=nil;
}
- (BOOL)connectionShouldUseCredentialStorage:(NSURLConnection *)connection {return NO;}
- (NSCachedURLResponse *)connection:(NSURLConnection *)connection willCacheResponse:(NSCachedURLResponse *)response {
    return nil;
}
- (NSURLRequest *)connection:(NSURLConnection *)connection willSendRequest:(NSURLRequest *)request
            redirectResponse:(NSURLResponse *)redirect {
    return [self approveRequest:request redirect:redirect];
}
- (NSURLRequest *)approveRequest:(NSURLRequest *)request redirect:(NSURLResponse *)redirect {
    if(self.done)return nil;
    if(redirect||![request.URL.absoluteString isEqual:self.request.URL.absoluteString]) {
        [self finish:Changed() retry:NO];return nil;
    }
    return self.request;
}
- (void)connection:(NSURLConnection *)connection
     willSendRequestForAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge {
    if(!self.done&&[challenge.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust]) {
        [challenge.sender performDefaultHandlingForAuthenticationChallenge:challenge];
    }else{
        NSHTTPURLResponse *http=(NSHTTPURLResponse *)challenge.failureResponse;
        self.unauthorized=[http isKindOfClass:NSHTTPURLResponse.class]&&http.statusCode==401&&
            [http.URL.absoluteString isEqual:self.request.URL.absoluteString];
        [challenge.sender cancelAuthenticationChallenge:challenge];
        [self finish:self.unauthorized?Expired():Denied() retry:NO];
    }
}
- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    [self receiveResponse:response];
}
- (void)receiveResponse:(NSURLResponse *)response {
    if(self.done)return;
    if(self.buffer||![response isKindOfClass:NSHTTPURLResponse.class]||
       ![response.URL.absoluteString isEqual:self.request.URL.absoluteString]) {
        [self finish:Changed() retry:NO];return;
    }
    NSHTTPURLResponse *http=(NSHTTPURLResponse *)response;
    NSInteger status=http.statusCode;
    if(status==401){self.unauthorized=YES;[self finish:Expired() retry:NO];return;}
    if(status==403){[self finish:Denied() retry:NO];return;}
    if(status==408||status==500||status==502||status==503||status==504) {
        [self finish:Unavailable() retry:YES];return;
    }
    self.edition=ResponseEdition(http,self.start,self.count,self.expected);
    if(!self.edition){[self finish:Changed() retry:NO];return;}
    self.buffer=[NSMutableData dataWithCapacity:self.count];
}
- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    [self receiveData:data];
}
- (void)receiveData:(NSData *)data {
    if(self.done)return;
    if(!self.buffer||data.length>self.count-self.buffer.length){[self finish:Changed() retry:NO];return;}
    [self.buffer appendData:data];
}
- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    [self completeBody];
}
- (void)completeBody {
    if(self.done)return;
    if(!self.buffer||self.buffer.length!=self.count){[self finish:Unavailable() retry:YES];return;}
    [self finish:nil retry:NO];
}
- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    [self finish:Unavailable() retry:TransientError(error)];
}
@end

@implementation RBRangeClient {
    NSURL *_url;
    RBStorytellerSession *_session;
    NSOperationQueue *_delivery;
    NSCondition *_gate;
    NSDictionary *_edition;
    NSUInteger _active;
    BOOL _cancelled;
}
- (instancetype)initWithURL:(NSURL *)url session:(RBStorytellerSession *)session {
    url=url.absoluteURL;
    if(!RBStorytellerSameOrigin(session?session.origin:url,url)||(session&&!session.isValid))return nil;
    if((self=[super init])) {
        _url=url;_session=session;
        _gate=[NSCondition new];
        _delivery=[NSOperationQueue new];_delivery.maxConcurrentOperationCount=1;
    }
    return self;
}
- (NSDictionary *)edition {
    [_gate lock];NSDictionary *snapshot=_edition;[_gate unlock];return snapshot;
}
- (uint64_t)size {return [self.edition[@"size"] unsignedLongLongValue];}
- (NSString *)validator {return self.edition[@"tag"];}
- (NSString *)sha256 {
    NSString *digest=self.edition[@"sha256"];
    return digest.length?digest:nil;
}
- (void)cancel {
    [_gate lock];_cancelled=YES;[_gate broadcast];[_gate unlock];
}
- (NSData *)fetch:(uint64_t)start count:(NSUInteger)count probe:(BOOL)probe error:(NSError **)error {
    if([NSThread isMainThread]) {
        if(error)*error=RangeError(NSURLErrorUnknown,@"Please open this book again.");return nil;
    }
    [_gate lock];
    while(!_cancelled&&_active>=RBRangeLanes)[_gate wait];
    if(_cancelled){[_gate unlock];if(error)*error=Stopped();return nil;}
    NSDictionary *expected=_edition;
    if(!probe&&!ValidSlice([expected[@"size"] unsignedLongLongValue],start,count)) {
        [_gate unlock];if(error)*error=Changed();return nil;
    }
    _active++;
    [_gate unlock];
    NSData *result=nil;
    NSError *failure=nil;
    for(NSUInteger attempt=0;attempt<3;attempt++)@autoreleasepool {
        [_gate lock];
        if(attempt) {
            NSDate *resume=[NSDate dateWithTimeIntervalSinceNow:attempt==1?0.25:0.75];
            while(!_cancelled&&resume.timeIntervalSinceNow>0&&[_gate waitUntilDate:resume]){}
        }
        BOOL stopped=_cancelled;
        [_gate unlock];
        if(stopped){failure=Stopped();break;}
        RBRangeAttempt *item=[RBRangeAttempt new];
        item.gate=_gate;item.start=start;item.count=count;item.expected=expected;
        NSMutableURLRequest *request=[RangeRequest(_url,_session,start,count,expected) mutableCopy];
        if(self.wifiOnly)request.allowsCellularAccess=NO;
        item.request=request;
        if(!item.request){failure=Expired();break;}
        // CFNetwork pools HTTPS connections across these independent GETs.
        NSOperationQueue *delivery=_delivery;
        [delivery addOperationWithBlock:^{
            [self->_gate lock];BOOL aborted=self->_cancelled;[self->_gate unlock];
            if(aborted)[item finish:Stopped() retry:NO];
            else if(self->_session&&!self->_session.isValid)[item finish:Expired() retry:NO];
            else [item launchOn:delivery];
        }];
        NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:40];
        [_gate lock];
        while(!item.done&&!_cancelled&&deadline.timeIntervalSinceNow>0&&[_gate waitUntilDate:deadline]){}
        BOOL retry=NO;
        if(!item.done) {
            failure=_cancelled?Stopped():Unavailable();retry=!_cancelled;
            [delivery addOperationWithBlock:^{[item finish:Stopped() retry:NO];}];
        }else if(_cancelled)failure=Stopped();
        else if(_session&&!_session.isValid)failure=Expired();
        else if(item.error){
            // Only a 401 for this exact authenticated URL can expire this
            // in-memory session. A denied title leaves other books readable.
            if(item.unauthorized&&_session&&RBStorytellerSameOrigin(_session.origin,_url))[_session invalidate];
            failure=item.error;retry=item.retry;
        }
        else if(_edition&&![_edition isEqual:item.edition])failure=Changed();
        else {
            if(!_edition)_edition=item.edition;
            result=item.buffer;
        }
        [_gate unlock];
        if(!retry)break;
    }
    [_gate lock];_active--;[_gate broadcast];[_gate unlock];
    if(!result&&error)*error=failure?:Unavailable();
    return result;
}
- (BOOL)probe:(NSError **)error {return [self fetch:0 count:1 probe:YES error:error]!=nil;}
- (NSData *)readFrom:(uint64_t)offset length:(NSUInteger)length error:(NSError **)error {
    return [self fetch:offset count:length probe:NO error:error];
}
@end

NSDictionary *RBRangeClientValidation(void) {
    NSURL *url=[NSURL URLWithString:@"https://fixture.invalid/book.epub"];
    NSString *tag=@"\"edition-1\"";
    NSString *sha=@"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
    NSDictionary *base=@{@"Content-Range":@"bytes 0-0/2147483648",@"ETag":tag,@"Content-Length":@"1",
                         @"X-Storyteller-Hash":sha};
    NSHTTPURLResponse *(^reply)(NSInteger,NSDictionary *)=^(NSInteger status,NSDictionary *patch) {
        NSMutableDictionary *fields=[base mutableCopy];[fields addEntriesFromDictionary:patch];
        return [[NSHTTPURLResponse alloc] initWithURL:url statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:fields];
    };
    NSDictionary *edition=ResponseEdition(reply(206,@{}),0,1,nil);
    NSDictionary *last=@{@"Content-Range":@"bytes 2147483646-2147483647/2147483648",@"Content-Length":@"2"};
    NSHTTPURLResponse *tail=reply(206,last);
    NSURLRequest *request=RangeRequest(url,nil,2147483646ULL,2,edition);
    RBRangeAttempt *(^attempt)(void)=^{
        RBRangeAttempt *item=[RBRangeAttempt new];
        item.request=request;item.expected=edition;item.start=2147483646ULL;item.count=2;item.gate=[NSCondition new];
        [item receiveResponse:tail];
        return item;
    };
    RBRangeAttempt *ok=attempt(),*shortBody=attempt(),*longBody=attempt();
    [ok receiveData:[NSData dataWithBytes:"ab" length:2]];
    [ok completeBody];
    [shortBody receiveData:[NSData dataWithBytes:"b" length:1]];
    [shortBody completeBody];
    [longBody receiveData:[NSData dataWithBytes:"abc" length:3]];
    RBRangeAttempt *redirect=[RBRangeAttempt new];redirect.gate=[NSCondition new];redirect.request=request;
    NSURLRequest *foreign=[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://other.invalid/file"]];
    BOOL refused=![redirect approveRequest:foreign redirect:reply(302,@{})];
    RBRangeAttempt *expired=[RBRangeAttempt new],*denied=[RBRangeAttempt new];
    for(RBRangeAttempt *test in @[expired,denied]){
        test.gate=[NSCondition new];test.request=request;[test receiveResponse:reply(test==expired?401:403,@{})];
    }
    return @{
        @"rangeHTTPSAndNoCookies":@(request&&!request.HTTPShouldHandleCookies&&
            ![request valueForHTTPHeaderField:@"Authorization"]&&
            [[request valueForHTTPHeaderField:@"Accept-Encoding"] isEqual:@"identity"]&&
            [[request valueForHTTPHeaderField:@"If-Range"] isEqual:tag]&&
            [[request valueForHTTPHeaderField:@"Range"] isEqual:@"bytes=2147483646-2147483647"]&&
            ![[RBRangeClient alloc] initWithURL:[NSURL URLWithString:@"http://fixture.invalid/file"] session:nil]&&
            ![[RBRangeClient alloc] initWithURL:[NSURL URLWithString:@"https://reader@fixture.invalid/file"] session:nil]),
        @"rangeDeniedBookPreservesLogin":@(expired.done&&expired.unauthorized&&!expired.retry&&
            expired.error.code==NSURLErrorUserAuthenticationRequired&&denied.done&&!denied.unauthorized&&
            !denied.retry&&denied.error.code==NSURLErrorNoPermissionsToReadFile),
        @"rangeNoRedirects":@(refused&&redirect.done&&redirect.error&&!redirect.retry),
        @"rangeExactEdition":@(edition&&[edition[@"sha256"] isEqual:sha]&&
            [ResponseEdition(tail,2147483646ULL,2,edition) isEqual:edition]&&
            !ResponseEdition(reply(206,@{@"ETag":@"\"new\""}),0,1,edition)&&
            !ResponseEdition(reply(206,@{@"X-Storyteller-Hash":[sha stringByReplacingCharactersInRange:NSMakeRange(0,1) withString:@"c"]}),0,1,edition)&&
            !ResponseEdition(reply(206,@{@"Content-Range":@"bytes 0-0/20"}),0,1,edition)),
        @"rangeRejectsInvalidResponses":@(!ResponseEdition(reply(200,@{}),0,1,nil)&&
            !ResponseEdition(reply(206,@{@"ETag":@"W/\"weak\""}),0,1,nil)&&
            !ResponseEdition(reply(206,@{@"Content-Encoding":@"gzip"}),0,1,nil)&&
            !ResponseEdition(reply(206,@{@"Content-Range":@"bytes 0-0/2147483649"}),0,1,nil)&&
            !ResponseEdition(reply(206,@{@"Content-Length":@"2"}),0,1,nil)&&
            !ResponseEdition(tail,5,2,edition)),
        @"rangeBodyLengthAndRetry":@(ok.done&&!ok.error&&ok.buffer.length==2&&
            shortBody.done&&shortBody.error&&shortBody.retry&&
            longBody.done&&longBody.error&&!longBody.retry&&!longBody.buffer.length),
        @"rangeBoundedSlices":@(ValidSlice(RBOPDSDownloadLimit,0,RBRangeLimit)&&
            !ValidSlice(RBOPDSDownloadLimit,0,RBRangeLimit+1)&&
            !ValidSlice(10,9,2)&&!ValidSlice(10,0,0)&&!ValidSlice(10,UINT64_MAX,1))
    };
}
