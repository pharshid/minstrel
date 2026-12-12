#import "RBWebDAV.h"
#import "RBClassicSession.h"
#import "RBLocalization.h"

enum { RBDAVLimit = 8*1024*1024 };

static NSError *RBDAVFailure(NSInteger code,NSString *message) {
    return [NSError errorWithDomain:NSURLErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey:message}];
}
static BOOL RBDAVPlain(NSString *value) {
    return [value rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location==NSNotFound;
}
static BOOL RBDAVURL(NSURL *url) {
    if(![url isKindOfClass:[NSURL class]]||url.baseURL||![url.scheme.lowercaseString isEqual:@"https"]||
       !url.host.length||url.user||url.password||url.query||url.fragment||url.absoluteString.length>4096)return NO;
    NSString *raw=url.absoluteString;
    if(![raw.lowercaseString hasPrefix:@"https://"]||raw.length<10||!RBDAVPlain(raw)||
       [raw rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"?#\\"]].location!=NSNotFound)return NO;
    NSRange slash=[raw rangeOfString:@"/" options:0 range:NSMakeRange(8,raw.length-8)];
    if(slash.location==NSNotFound||slash.location<=8||[raw hasSuffix:@"/"])return NO;
    NSString *authority=[raw substringWithRange:NSMakeRange(8,slash.location-8)];
    if([authority hasSuffix:@":"]||[authority rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"@% "]].location!=NSNotFound)return NO;
    if(url.port&&(url.port.integerValue<1||url.port.integerValue>65535))return NO;
    NSString *resource=[raw substringFromIndex:slash.location+1];
    for(NSString *component in [resource componentsSeparatedByString:@"/"]){
        NSString *decoded=component.stringByRemovingPercentEncoding;
        if(!decoded.length||!RBDAVPlain(decoded)||[decoded isEqual:@"."]||[decoded isEqual:@".."]||
           [decoded rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/\\"]].location!=NSNotFound)return NO;
    }
    return YES;
}
static NSString *RBDAVTag(NSString *value) {
    if(![value isKindOfClass:[NSString class]]||value.length<2||value.length>1024||
        ![value hasPrefix:@"\""]||![value hasSuffix:@"\""])return nil;
    // A single quoted, opaque entity tag. Never accept weak validators,
    // a list, a wildcard or line breaks in a conditional request header.
    for(NSUInteger i=1;i<value.length-1;i++){
        unichar c=[value characterAtIndex:i];
        if(c<0x21||c=='"'||c>0x7e)return nil;
    }
    return [value copy];
}
static NSString *RBDAVResponseTag(NSHTTPURLResponse *response) {
    NSDictionary *fields=response.allHeaderFields;
    for(NSString *key in fields)if([key caseInsensitiveCompare:@"ETag"]==NSOrderedSame)return RBDAVTag(fields[key]);
    return nil;
}
// iOS 6 has no public NSData base64 encoder. Encode just the credentials
// entered for this HTTPS request. Never consult shared credential storage.
static NSString *RBDAVBasic(NSString *user,NSString *password) {
    if(!user.length||!password.length||user.length>512||password.length>2048||!RBDAVPlain(user)||!RBDAVPlain(password)||
       [user rangeOfString:@":"].location!=NSNotFound)return nil;
    NSData *value=[[NSString stringWithFormat:@"%@:%@",user,password] dataUsingEncoding:NSUTF8StringEncoding];
    if(!value.length)return nil;
    static const char digits[]="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    const uint8_t *p=value.bytes;
    NSMutableData *base64=[NSMutableData dataWithLength:4*((value.length+2)/3)];
    char *out=base64.mutableBytes;
    for(NSUInteger i=0;i<value.length;i+=3){
        uint32_t bits=((uint32_t)p[i])<<16;
        if(i+1<value.length)bits|=((uint32_t)p[i+1])<<8;
        if(i+2<value.length)bits|=p[i+2];
        *out++=digits[bits>>18];*out++=digits[(bits>>12)&63];
        *out++=i+1<value.length?digits[(bits>>6)&63]:'=';
        *out++=i+2<value.length?digits[bits&63]:'=';
    }
    return [@"Basic " stringByAppendingString:[[NSString alloc] initWithData:base64 encoding:NSASCIIStringEncoding]];
}
static NSURLRequest *RBDAVRequest(NSString *method,NSURL *url,NSString *user,NSString *password,NSData *body,NSString *etag) {
    BOOL upload=[method isEqual:@"PUT"],remove=[method isEqual:@"DELETE"],get=[method isEqual:@"GET"];
    if(!RBDAVURL(url)||(!get&&!upload&&!remove)||(upload?(!body.length||body.length>RBDAVLimit):body!=nil)||
       (remove&&!etag)||(get&&etag)||(etag&&!RBDAVTag(etag)))return nil;
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:45];
    request.HTTPMethod=method;request.HTTPShouldHandleCookies=NO;
    [request setValue:@"no-store" forHTTPHeaderField:@"Cache-Control"];
    [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    if(user.length||password.length){
        NSString *header=RBDAVBasic(user,password);
        if(!header)return nil;
        [request setValue:header forHTTPHeaderField:@"Authorization"];
    }
    if(etag)[request setValue:etag forHTTPHeaderField:@"If-Match"];
    else if(upload)[request setValue:@"*" forHTTPHeaderField:@"If-None-Match"];
    if(upload){
        [request setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
        request.HTTPBody=body;
    }
    return [request copy];
}

@interface RBWebDAV () <NSURLSessionDataDelegate>
@end
@implementation RBWebDAV {
    NSURLSession *_session;
    NSURLSessionDataTask *_task;
    NSURL *_url;
    NSInteger _status;
    NSMutableData *_bytes;
    NSString *_strongTag;
    RBWebDAVCompletion _completion;
}
+ (BOOL)validURL:(NSURL *)url {return RBDAVURL(url);}
- (void)send:(NSString *)method url:(NSURL *)url user:(NSString *)username password:(NSString *)password
        body:(NSData *)body etag:(NSString *)etag completion:(RBWebDAVCompletion)completion {
    if(!completion)return;
    if(![NSThread isMainThread]){
        dispatch_async(dispatch_get_main_queue(),^{[self send:method url:url user:username password:password body:body etag:etag completion:completion];});
        return;
    }
    NSURLRequest *request=RBDAVRequest(method,url,username,password,body,etag);
    if(_completion||!request){
        NSError *error=_completion?RBDAVFailure(NSURLErrorResourceUnavailable,RBL(@"Another backup request is running.")):
            RBDAVFailure(NSURLErrorBadURL,RBL(@"Check the HTTPS file URL, account, revision and 8 MiB backup limit."));
        dispatch_async(dispatch_get_main_queue(),^{completion(0,nil,nil,error);});return;
    }
    _completion=[completion copy];_bytes=[NSMutableData data];_url=[url copy];_status=0;
    NSURLSessionConfiguration *configuration=[NSURLSessionConfiguration ephemeralSessionConfiguration];
    configuration.HTTPCookieStorage=nil;configuration.HTTPShouldSetCookies=NO;
    configuration.URLCredentialStorage=nil;configuration.URLCache=nil;
    configuration.timeoutIntervalForResource=90;
    _session=[NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:[NSOperationQueue mainQueue]];
    _task=[_session dataTaskWithRequest:request];
    if(!_task){[self finish:RBDAVFailure(NSURLErrorCannotConnectToHost,RBL(@"Could not start the backup request."))];return;}
    [_task resume];
}
- (void)finish:(NSError *)error {
    if(!_completion)return;
    RBWebDAVCompletion reply=_completion;_completion=nil;
    NSInteger status=_status;
    NSData *bytes=error?nil:_bytes;
    NSString *tag=error?nil:_strongTag;
    [_session invalidateAndCancel];
    _task=nil;_session=nil;_url=nil;_strongTag=nil;_bytes=nil;_status=0;
    dispatch_async(dispatch_get_main_queue(),^{reply(status,bytes,tag,error);});
}
- (void)cancel {
    if(![NSThread isMainThread]){dispatch_async(dispatch_get_main_queue(),^{[self cancel];});return;}
    [self finish:RBDAVFailure(NSURLErrorCancelled,RBL(@"Backup request canceled."))];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))completion {
    completion(nil);
    if(task==_task&&session==_session)[self finish:RBDAVFailure(NSURLErrorHTTPTooManyRedirects,RBL(@"Redirect blocked. Enter the final HTTPS file URL."))];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition,NSURLCredential *))completion {
    BOOL trust=task==_task&&session==_session&&[challenge.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust];
    completion(trust?NSURLSessionAuthChallengePerformDefaultHandling:NSURLSessionAuthChallengeCancelAuthenticationChallenge,nil);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response
    completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
    if(task!=_task||session!=_session){completion(NSURLSessionResponseCancel);return;}
    [self receive:response completionHandler:completion];
}
- (void)receive:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
    if(_status||![response isKindOfClass:[NSHTTPURLResponse class]]||![response.URL.absoluteString isEqual:_url.absoluteString]){
        completion(NSURLSessionResponseCancel);
        [self finish:RBDAVFailure(NSURLErrorBadServerResponse,RBL(@"Unexpected backup response."))];return;
    }
    NSHTTPURLResponse *http=(NSHTTPURLResponse *)response;
    _status=http.statusCode;
    if((_status>=300&&_status<400)||response.expectedContentLength>RBDAVLimit){
        completion(NSURLSessionResponseCancel);
        [self finish:_status>=300&&_status<400?RBDAVFailure(NSURLErrorHTTPTooManyRedirects,RBL(@"Backup redirects are disabled.")):
            RBDAVFailure(NSURLErrorDataLengthExceedsMaximum,RBL(@"Backup response exceeds 8 MiB."))];return;
    }
    _strongTag=RBDAVResponseTag(http);
    completion(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if(task!=_task||session!=_session)return;
    if(data.length>RBDAVLimit-_bytes.length){[self finish:RBDAVFailure(NSURLErrorDataLengthExceedsMaximum,RBL(@"Backup response exceeds 8 MiB."))];return;}
    [_bytes appendData:data];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if(task!=_task||session!=_session)return;
    if(!error&&!_status)error=RBDAVFailure(NSURLErrorBadServerResponse,RBL(@"No backup response received."));
    [self finish:error];
}
// Feed synthetic status lines to the same response delegate without opening
// a URL session or accessing any account, user data or network service.
+ (BOOL)checkStatus:(NSInteger)status {
    RBWebDAV *probe=[RBWebDAV new];
    probe->_url=[NSURL URLWithString:@"https://example.invalid/study.json"];
    NSHTTPURLResponse *response=[[NSHTTPURLResponse alloc] initWithURL:probe->_url statusCode:status HTTPVersion:@"HTTP/1.1"
        headerFields:@{@"eTag":@"\"rev1\""}];
    __block BOOL accepted=NO;
    [probe receive:response completionHandler:^(NSURLSessionResponseDisposition result){
        accepted=result==NSURLSessionResponseAllow;
    }];
    return status==302?!accepted:accepted&&probe->_status==status&&[probe->_strongTag isEqual:@"\"rev1\""];
}
@end
NSDictionary *RBWebDAVValidation(void) {
    NSURL *url=[NSURL URLWithString:@"https://example.invalid:8443/books/my%20book.json"];
    NSData *body=[@"{}" dataUsingEncoding:NSUTF8StringEncoding];
    NSString *tag=@"\"rev1\"";
    NSURLRequest *read=RBDAVRequest(@"GET",url,nil,nil,nil,nil);
    NSURLRequest *create=RBDAVRequest(@"PUT",url,nil,nil,body,nil);
    NSURLRequest *replace=RBDAVRequest(@"PUT",url,nil,nil,body,tag);
    NSURLRequest *remove=RBDAVRequest(@"DELETE",url,nil,nil,nil,tag);
    BOOL invalid=YES;
    for(NSString *s in @[@"http://example.invalid/a",@"https://example.invalid/",@"https://example.invalid/a?x",
        @"https://example.invalid/a#x",@"https://user@example.invalid/a",@"https://example.invalid/a%2Fb",
        @"https://example.invalid/folder/",@"https://example.invalid/a/%2e%2e/b"])
        if([RBWebDAV validURL:[NSURL URLWithString:s]])invalid=NO;
    NSDictionary *checks=@{
        @"mainThread":@([NSThread isMainThread]),
        @"httpsSingleResource":@([RBWebDAV validURL:url]&&invalid),
        @"anonymousRead":@(read&&!read.HTTPShouldHandleCookies&&![read valueForHTTPHeaderField:@"Authorization"]&&
            [read.HTTPMethod isEqual:@"GET"]&&!read.HTTPBody),
        @"explicitCredentialsOnly":@([RBDAVBasic(@"u",@"p") isEqual:@"Basic dTpw"]&&!RBDAVBasic(@"u:x",@"p")&&
            !RBDAVBasic(@"u",@"p\n")&&!RBDAVRequest(@"GET",url,nil,@"p",nil,nil)),
        @"createOnly":@([[create valueForHTTPHeaderField:@"If-None-Match"] isEqual:@"*"]&&![create valueForHTTPHeaderField:@"If-Match"]),
        @"replaceAndDelete":@([[replace valueForHTTPHeaderField:@"If-Match"] isEqual:tag]&&
            [[remove valueForHTTPHeaderField:@"If-Match"] isEqual:tag]&&!RBDAVRequest(@"DELETE",url,nil,nil,nil,nil)),
        @"rejectWeakOrMissingTag":@(!RBDAVTag(nil)&&!RBDAVTag(@"W/\"weak\"")&&!RBDAVTag(@"*")&&!RBDAVTag(@"\"a\", \"b\"")&&
            !RBDAVTag(@"\"bad\nvalue\"")&&!RBDAVRequest(@"PUT",url,nil,nil,body,@"W/\"weak\"")),
        @"rejectOtherMethods":@(!RBDAVRequest(@"POST",url,nil,nil,body,nil)&&!RBDAVRequest(@"GET",url,nil,nil,body,nil)),
        @"statusAndNoRedirect":@([RBWebDAV checkStatus:404]&&[RBWebDAV checkStatus:409]&&[RBWebDAV checkStatus:412]&&[RBWebDAV checkStatus:302]),
        @"uploadBound":@(!RBDAVRequest(@"PUT",url,nil,nil,[NSMutableData dataWithLength:RBDAVLimit+1],nil))};
    return @{@"checks":checks,@"ok":@(![checks.allValues containsObject:@NO])};
}
