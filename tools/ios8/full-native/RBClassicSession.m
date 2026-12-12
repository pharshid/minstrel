#import "RBClassicSession.h"

#if defined(RB_IOS6)
#import <dispatch/dispatch.h>

@implementation RBClassicConfiguration
+ (instancetype)ephemeralSessionConfiguration { return [self new]; }
@end

@interface RBClassicSession ()
@property(atomic,strong) id<RBClassicDataDelegate> delegate;
@property(nonatomic,strong) NSOperationQueue *queue;
@property(nonatomic) NSTimeInterval timeout;
@property(nonatomic,strong) RBClassicTask *active;
@end

@interface RBClassicTask () <NSURLConnectionDataDelegate>
@property(nonatomic,weak) RBClassicSession *session;
@property(nonatomic,copy) NSURLRequest *request;
@property(nonatomic,strong) NSURLConnection *connection;
@property(nonatomic) BOOL started, accepted;
@property(atomic) BOOL stopped;
@end

@implementation RBClassicSession
+ (instancetype)sessionWithConfiguration:(RBClassicConfiguration *)configuration
                                delegate:(id<RBClassicDataDelegate>)delegate
                           delegateQueue:(NSOperationQueue *)queue {
    RBClassicSession *session = [self new];
    session.delegate = delegate;
    session.queue = queue ?: [NSOperationQueue mainQueue];
    session.timeout = configuration.timeoutIntervalForResource;
    return session;
}
- (RBClassicTask *)dataTaskWithRequest:(NSURLRequest *)request {
    // All four clients use one task at a time, advancing only on completion.
    @synchronized(self) {
        if (!self.delegate || (_active && !_active.stopped)) return nil;
        RBClassicTask *task = [RBClassicTask new];
        task.session = self;
        task.request = request;
        _active = task;
        return task;
    }
}
- (void)invalidateAndCancel {
    RBClassicTask *task;
    @synchronized(self) {
        self.delegate = nil;
        task = _active;
        _active = nil;
    }
    [task cancel];
}
@end

// The callers already validate endpoints and build fresh requests on redirects.
// Never reuse the system's proposed redirect headers, cookies or cached responses.
static NSURLRequest *RBClassicRequest(NSURLRequest *request) {
    NSURL *url = request.URL;
    BOOL secure = [url.scheme.lowercaseString isEqual:@"https"];
    if (!url.host.length || url.user || url.password ||
        (!secure && (![url.scheme.lowercaseString isEqual:@"http"] ||
                     ![request.HTTPMethod isEqual:@"GET"] ||
                     [request valueForHTTPHeaderField:@"Authorization"]))) return nil;
    NSMutableURLRequest *copy = [request mutableCopy];
    copy.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    copy.HTTPShouldHandleCookies = NO;
    [copy setValue:nil forHTTPHeaderField:@"Cookie"];
    return copy;
}

static NSError *RBClassicError(NSInteger code) {
    return [NSError errorWithDomain:NSURLErrorDomain code:code userInfo:nil];
}

@implementation RBClassicTask
- (void)resume {
    RBClassicSession *session = self.session;
    @synchronized(self) {
        if (_started || self.stopped || !session) return;
        _started = YES;
    }
    // Connection start, delegate methods, timeout and teardown share the
    // client's serial queue. No timer run loop on a worker thread is needed.
    [session.queue addOperationWithBlock:^{
        if (self.stopped || !session.delegate) return;
        self.request = RBClassicRequest(self.request);
        if (!self.request) { [self complete:RBClassicError(NSURLErrorBadURL)]; return; }
        NSURLConnection *connection = [[NSURLConnection alloc] initWithRequest:self.request
                                                                 delegate:self startImmediately:NO];
        if (!connection) { [self complete:RBClassicError(NSURLErrorCannotConnectToHost)]; return; }
        self.connection = connection;
        [connection setDelegateQueue:session.queue];
        if (self.stopped) { [self disconnect]; return; }
        [connection start];

        NSTimeInterval seconds = session.timeout;
        if (!(seconds > 0 && seconds <= 3600)) seconds = 3600;
        __weak RBClassicTask *weakTask = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)),
                       dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            RBClassicTask *task = weakTask;
            if (task && !task.stopped) {
                [task.session.queue addOperationWithBlock:^{
                    [task complete:RBClassicError(NSURLErrorTimedOut)];
                }];
            }
        });
    }];
}
- (void)disconnect {
    [self.connection cancel];
    self.connection = nil;
    self.request = nil;
}
- (void)cancel {
    // Cancellation can arrive on the UI thread during a file write. The
    // existing clients perform their own cancellation result and file cleanup.
    @synchronized(self) {
        if (self.stopped) return;
        self.stopped = YES;
    }
    [self.session.queue addOperationWithBlock:^{ [self disconnect]; }];
}
- (void)complete:(NSError *)error {
    @synchronized(self) {
        if (self.stopped) return;
        self.stopped = YES;
    }
    RBClassicSession *session = self.session;
    [self disconnect];
    [session.delegate URLSession:session task:self didCompleteWithError:error];
}
- (BOOL)connectionShouldUseCredentialStorage:(NSURLConnection *)connection { return NO; }
- (NSCachedURLResponse *)connection:(NSURLConnection *)connection willCacheResponse:(NSCachedURLResponse *)response {
    return nil;
}
- (NSURLRequest *)connection:(NSURLConnection *)connection willSendRequest:(NSURLRequest *)request
            redirectResponse:(NSURLResponse *)redirect {
    if (self.stopped) return nil;
    if (!redirect) {
        if ([request.URL.absoluteString isEqual:self.request.URL.absoluteString]) return self.request;
        [self complete:RBClassicError(NSURLErrorBadURL)];
        return nil;
    }
    RBClassicSession *session = self.session;
    __block NSURLRequest *approved = nil;
    if ([redirect isKindOfClass:[NSHTTPURLResponse class]]) {
        [session.delegate URLSession:session task:self willPerformHTTPRedirection:(NSHTTPURLResponse *)redirect
            newRequest:request completionHandler:^(NSURLRequest *next) { approved = next; }];
    }
    if (self.stopped) return nil;
    self.request = RBClassicRequest(approved);
    if (!self.request) [self complete:RBClassicError(NSURLErrorHTTPTooManyRedirects)];
    return self.request;
}
- (void)connection:(NSURLConnection *)connection
    willSendRequestForAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge {
    RBClassicSession *session = self.session;
    __block RBClassicAuthDisposition decision = RBClassicAuthCancel;
    if (!self.stopped) {
        [session.delegate URLSession:session task:self didReceiveChallenge:challenge
            completionHandler:^(RBClassicAuthDisposition disposition, NSURLCredential *credential) {
                decision = disposition;
            }];
    }
    // Only the system trust evaluator may approve a server. No supplied
    // credentials or alternate diagnostic CA are accepted by this adapter.
    if (!self.stopped && decision == RBClassicAuthDefault &&
        [challenge.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust]) {
        [challenge.sender performDefaultHandlingForAuthenticationChallenge:challenge];
    } else {
        [challenge.sender cancelAuthenticationChallenge:challenge];
        [self complete:RBClassicError(NSURLErrorUserCancelledAuthentication)];
    }
}
- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    if (self.stopped) return;
    RBClassicSession *session = self.session;
    __block RBClassicResponseDisposition decision = RBClassicResponseCancel;
    if (!self.accepted) {
        [session.delegate URLSession:session dataTask:self didReceiveResponse:response
            completionHandler:^(RBClassicResponseDisposition disposition) { decision = disposition; }];
    }
    if (decision != RBClassicResponseAllow) {
        [self complete:RBClassicError(NSURLErrorBadServerResponse)];
    } else self.accepted = YES;
}
- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    if (self.stopped) return;
    if (!self.accepted) { [self complete:RBClassicError(NSURLErrorBadServerResponse)]; return; }
    RBClassicSession *session = self.session;
    [session.delegate URLSession:session dataTask:self didReceiveData:data];
}
- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    [self complete:self.accepted ? nil : RBClassicError(NSURLErrorBadServerResponse)];
}
- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    [self complete:error];
}
@end

@implementation RBClassicURLComponents {
    NSURL *_source;
}
+ (instancetype)componentsWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolve {
    NSURL *source = resolve ? url.absoluteURL : url;
    if (!source || source.fragment) return nil;
    RBClassicURLComponents *parts = [self new];
    parts->_source = source;
    if (source.isFileURL) return parts;
    // Keep literal path and query bytes. Decoding before the exact endpoint
    // check could turn escaped delimiters into valid path components.
    NSString *text = source.absoluteString;
    if (![text.lowercaseString hasPrefix:@"https://"]) return nil;
    NSRange separator = [text rangeOfString:@"?"];
    if (separator.location != NSNotFound) {
        parts->_percentEncodedQuery = [text substringFromIndex:NSMaxRange(separator)];
        text = [text substringToIndex:separator.location];
    }
    NSRange slash = [text rangeOfString:@"/" options:0 range:NSMakeRange(8, text.length - 8)];
    parts->_percentEncodedPath = slash.location == NSNotFound ? @"" : [text substringFromIndex:slash.location];
    return parts;
}
- (NSURL *)URL {
    if (!_source) {
        if (![_scheme isEqual:@"https"] || !_host.length) return nil;
        NSString *authority = _port ? [NSString stringWithFormat:@"%@:%@", _host, _port] : _host;
        return [NSURL URLWithString:[@"https://" stringByAppendingString:authority]];
    }
    if (!_fragment.length) return _source;
    if (!_source.isFileURL) return nil;
    NSString *escaped = CFBridgingRelease(CFURLCreateStringByAddingPercentEscapes(
        NULL, (__bridge CFStringRef)_fragment, NULL, CFSTR(":/?#[]@!$&'()*+,;=%"), kCFStringEncodingUTF8));
    return escaped ? [NSURL URLWithString:[NSString stringWithFormat:@"%@#%@", _source.absoluteString, escaped]] : nil;
}
@end
#endif
