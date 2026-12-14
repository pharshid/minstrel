#import "RBStorytellerLogin.h"
#import "RBReaderStyle.h"
#import "RBOPDSCatalog.h"
#import <math.h>
#import <Security/Security.h>
#import <dispatch/dispatch.h>

enum { RBStorytellerJSONLimit=32*1024 };
static NSError *LoginError(NSString *message) {
    return [NSError errorWithDomain:@"Minstrel.Storyteller" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
}
static BOOL SafeASCII(NSString *value, NSUInteger maximum) {
    if(![value isKindOfClass:[NSString class]]||!value.length||value.length>maximum)return NO;
    for(NSUInteger i=0;i<value.length;i++){unichar c=[value characterAtIndex:i];if(c<33||c>126)return NO;}
    return YES;
}
static BOOL HostAllowed(NSString *host) {
    if(!SafeASCII(host,253))return NO;
    NSCharacterSet *allowed=[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-"];
    return [host rangeOfCharacterFromSet:allowed.invertedSet].location==NSNotFound&&
        ![host hasPrefix:@"."]&&![host hasSuffix:@"."]&&![host containsString:@".."];
}
static BOOL SecureURL(NSURL *url) {
    if(!url||![[url.scheme lowercaseString] isEqual:@"https"]||url.user||url.password||url.fragment||!HostAllowed(url.host))return NO;
    if(url.port&&(url.port.integerValue<1||url.port.integerValue>65535))return NO;
    NSString *text=url.absoluteString;
    if(!SafeASCII(text,RBOPDSStringLimit)||[text containsString:@"\\"]||
       ![[text lowercaseString] hasPrefix:@"https://"])return NO;
    // Refuse ambiguous/escaped authority spellings before comparing origins.
    NSString *tail=[text substringFromIndex:8];
    NSRange end=[tail rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/?#"]];
    NSString *authority=end.location==NSNotFound?tail:[tail substringToIndex:end.location];
    NSString *expected=url.port?[NSString stringWithFormat:@"%@:%@",url.host,url.port]:url.host;
    return [authority caseInsensitiveCompare:expected]==NSOrderedSame;
}
NSURL *RBStorytellerOrigin(NSString *address) {
    if(!SafeASCII(address,RBOPDSStringLimit)||[address containsString:@"\\"]||[address containsString:@"%"])return nil;
    NSURL *url=[NSURL URLWithString:address];
    if(!SecureURL(url)||url.query||(url.path.length&&![url.path isEqual:@"/"]))return nil;
    // Reconstruct from the actual URL authority. Explicit :443 is canonicalized.
    NSURLComponents *parts=[NSURLComponents new];parts.scheme=@"https";parts.host=url.host.lowercaseString;
    if(url.port.integerValue&&url.port.integerValue!=443)parts.port=url.port;
    NSURL *origin=parts.URL;
    return SecureURL(origin)?origin:nil;
}
BOOL RBStorytellerSameOrigin(NSURL *origin,NSURL *url) {
    if(!SecureURL(origin)||!SecureURL(url))return NO;
    NSInteger a=origin.port?origin.port.integerValue:443,b=url.port?url.port.integerValue:443;
    return a==b&&[origin.host caseInsensitiveCompare:url.host]==NSOrderedSame;
}
static NSURL *Endpoint(NSURL *origin,NSString *path) {
    return [NSURL URLWithString:path relativeToURL:origin].absoluteURL;
}
static NSDictionary *JSONObject(NSData *data) {
    if(!data.length||data.length>RBStorytellerJSONLimit||!RBOPDSJSONWithinDepth(data.bytes,data.length))return nil;
    id result=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [result isKindOfClass:[NSDictionary class]]?result:nil;
}
static BOOL BoundedInteger(id value,NSInteger minimum,NSInteger maximum) {
    if(![value isKindOfClass:[NSNumber class]]||CFGetTypeID((__bridge CFTypeRef)value)==CFBooleanGetTypeID())return NO;
    double n=[value doubleValue];return isfinite(n)&&floor(n)==n&&n>=minimum&&n<=maximum;
}
static NSString *AccountText(id value,NSUInteger limit) {
    if(![value isKindOfClass:[NSString class]]||![value length]||[value length]>limit||
       [value rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location!=NSNotFound)return nil;
    return value;
}
static NSDictionary *DeviceAuthorization(NSDictionary *json,NSURL *origin) {
    NSString *code=json[@"device_code"],*userCode=json[@"user_code"],*uri=json[@"verification_uri"];
    if(!SafeASCII(code,512)||!SafeASCII(userCode,32)||!SafeASCII(uri,RBOPDSStringLimit)||
       !BoundedInteger(json[@"expires_in"],1,1800)||!BoundedInteger(json[@"interval"],1,60))return nil;
    NSCharacterSet *deviceAlphabet=[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"];
    NSCharacterSet *userAlphabet=[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHJKLMNPQRSTUVWXYZ23456789-"];
    if([code rangeOfCharacterFromSet:deviceAlphabet.invertedSet].location!=NSNotFound||
       [userCode rangeOfCharacterFromSet:userAlphabet.invertedSet].location!=NSNotFound)return nil;
    NSURL *verification=[NSURL URLWithString:uri];
    if(!RBStorytellerSameOrigin(origin,verification)||verification.query||![verification.path isEqual:@"/device"])return nil;
    return @{@"code":code,@"userCode":userCode,@"verification":verification,
             @"interval":@(MAX(5,[json[@"interval"] integerValue])),@"expires":json[@"expires_in"]};
}
static NSString *SessionToken(NSDictionary *json) {
    NSString *token=json[@"access_token"];
    if(!SafeASCII(token,4096)||![json[@"token_type"] isKindOfClass:[NSString class]]||
       ![[json[@"token_type"] lowercaseString] isEqual:@"bearer"])return nil;
    // RFC 6750 bearer token alphabet. Do not interpret the token as a JWT.
    NSCharacterSet *allowed=[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~+/="];
    return [token rangeOfCharacterFromSet:allowed.invertedSet].location==NSNotFound?token:nil;
}
// Only the selected, canonical origin is a lookup key. No account listing,
// background login, synchronizable records, or preference/file token fallback.
static NSDictionary *KeychainQuery(NSURL *origin) {
    NSURL *canonical=RBStorytellerOrigin(origin.absoluteString);
    NSString *bundle=[NSBundle mainBundle].bundleIdentifier;
    if(!canonical||!bundle.length||![canonical.absoluteString isEqual:origin.absoluteString])return nil;
    return @{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService:[bundle stringByAppendingString:@".storyteller.session.v1"],
        (__bridge id)kSecAttrAccount:canonical.absoluteString,
#ifndef RB_IOS6
        (__bridge id)kSecAttrSynchronizable:@NO
#endif
    };
}
static NSDictionary *SessionRecord(NSURL *origin,id input) {
    if(![input isKindOfClass:[NSDictionary class]])return nil;
    NSDictionary *r=input;
    NSString *token=SessionToken(@{@"access_token":r[@"token"]?:@"",@"token_type":@"bearer"});
    NSString *user=AccountText(r[@"userID"],128),*name=AccountText(r[@"username"],128);
    if(!KeychainQuery(origin)||![r[@"origin"] isEqual:origin.absoluteString]||
       !BoundedInteger(r[@"version"],1,1)||!token||!user||!name)return nil;
    return @{@"version":@1,@"origin":origin.absoluteString,@"token":[token copy],
        @"userID":[user copy],@"username":[name copy]};
}
// Retry is read-only. An approved session must not overwrite a saved
// session for another account, or an inaccessible/malformed record.
static BOOL KeychainCanRememberAfterRetry(OSStatus status,NSDictionary *stored,NSString *userID) {
    return status==errSecItemNotFound||
        (status==errSecSuccess&&userID.length&&[stored[@"userID"] isEqual:userID]);
}
// All local read/replace/delete sequences use the same lock, including
// rejection callbacks from the serialized transfer worker.
static NSObject *KeychainLock(void) {
    static NSObject *lock;static dispatch_once_t once;
    dispatch_once(&once,^{lock=[NSObject new];});return lock;
}
static NSDictionary *ReadRemembered(NSURL *origin,OSStatus *result) {
    NSDictionary *base=KeychainQuery(origin);if(!base){if(result)*result=errSecParam;return nil;}
    @synchronized(KeychainLock()){
        NSMutableDictionary *query=[base mutableCopy];
        query[(__bridge id)kSecMatchLimit]=(__bridge id)kSecMatchLimitOne;
        query[(__bridge id)kSecReturnData]=@YES;query[(__bridge id)kSecReturnAttributes]=@YES;
        CFTypeRef value=NULL;
        OSStatus status=SecItemCopyMatching((__bridge CFDictionaryRef)query,&value);
        id returned=value?CFBridgingRelease(value):nil;
        NSDictionary *record=nil;
        if(status==errSecSuccess){
            if([returned isKindOfClass:[NSDictionary class]]&&
               [returned[(__bridge id)kSecAttrAccessible] isEqual:(__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly]&&
               [returned[(__bridge id)kSecValueData] isKindOfClass:[NSData class]])
                record=SessionRecord(origin,JSONObject(returned[(__bridge id)kSecValueData]));
            if(!record)status=errSecDecode;
        }
        if(result)*result=status;return record;
    }
}
static OSStatus Remember(NSURL *origin,NSDictionary *input) {
    NSDictionary *base=KeychainQuery(origin),*record=SessionRecord(origin,input);
    if(!base||!record)return errSecParam;
    NSData *data=[NSJSONSerialization dataWithJSONObject:record options:0 error:nil];
    if(!data.length||data.length>RBStorytellerJSONLimit)return errSecParam;
    @synchronized(KeychainLock()){
        NSDictionary *attributes=@{(__bridge id)kSecValueData:data,
            (__bridge id)kSecAttrAccessible:(__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly};
        NSMutableDictionary *query=[base mutableCopy];[query addEntriesFromDictionary:attributes];
        OSStatus status=SecItemAdd((__bridge CFDictionaryRef)query,NULL);
        if(status==errSecDuplicateItem)status=SecItemUpdate((__bridge CFDictionaryRef)base,(__bridge CFDictionaryRef)attributes);
        if(status!=errSecSuccess)return status;
        OSStatus readStatus=errSecSuccess;
        NSDictionary *roundtrip=ReadRemembered(origin,&readStatus);
        if(readStatus==errSecSuccess&&[roundtrip isEqual:record])return errSecSuccess;
        // A save without successful readback is not a remembered session.
        // This item was just written under the same lock; remove it rather
        // than silently leaving an unusable or unverified token behind.
        OSStatus removed=SecItemDelete((__bridge CFDictionaryRef)base);
        return removed==errSecSuccess||removed==errSecItemNotFound?errSecDecode:removed;
    }
}
static OSStatus ForgetRemembered(NSURL *origin,NSString *expectedToken,NSString *expectedUser) {
    NSDictionary *query=KeychainQuery(origin);if(!query)return errSecParam;
    @synchronized(KeychainLock()){
        if(expectedToken){
            OSStatus status=errSecSuccess;NSDictionary *current=ReadRemembered(origin,&status);
            if(status==errSecItemNotFound)return errSecSuccess;
            if(status!=errSecSuccess)return status;
            // Do not delete a newly approved session from an old callback.
            if(![current[@"token"] isEqual:expectedToken]||![current[@"userID"] isEqual:expectedUser])return errSecSuccess;
        }
        OSStatus status=SecItemDelete((__bridge CFDictionaryRef)query);
        return status==errSecItemNotFound?errSecSuccess:status;
    }
}
@interface RBStorytellerSession ()
@property(nonatomic,strong,readwrite) NSURL *origin;
@property(nonatomic,copy,readwrite) NSString *userID,*username;
@property(nonatomic,copy) NSString *token;
@property(nonatomic) BOOL mayHaveRememberedToken;
- (instancetype)initWithOrigin:(NSURL *)origin token:(NSString *)token identity:(NSDictionary *)identity;
- (OSStatus)remember;
@end
@implementation RBStorytellerSession
- (instancetype)initWithOrigin:(NSURL *)origin token:(NSString *)token identity:(NSDictionary *)identity {
    NSString *userID=AccountText(identity[@"id"],128),*username=AccountText(identity[@"username"],128);
    if(!origin||!userID||!username||!SessionToken(@{@"access_token":token?:@"",@"token_type":@"bearer"}))return nil;
    if((self=[super init])){_origin=origin;_token=[token copy];_userID=[userID copy];_username=[username copy];}
    return self;
}
- (BOOL)isValid {@synchronized(self){return _token.length>0;}}
- (NSString *)authorizationForURL:(NSURL *)url {
    if(!RBStorytellerSameOrigin(self.origin,url))return nil;
    @synchronized(self){return _token.length?[@"Bearer " stringByAppendingString:_token]:nil;}
}
- (void)invalidate {@synchronized(self){_token=nil;}}
- (OSStatus)remember {
    @synchronized(self){
        if(!_token.length)return errSecParam;
        self.mayHaveRememberedToken=YES;
        return Remember(self.origin,@{@"version":@1,@"origin":self.origin.absoluteString,
            @"token":_token,@"userID":self.userID,@"username":self.username});
    }
}
- (BOOL)forgetAndInvalidate {
    @synchronized(self){
        // No token means there is no active session to match.
        OSStatus status=_token.length&&self.mayHaveRememberedToken?ForgetRemembered(self.origin,_token,self.userID):errSecSuccess;
        _token=nil;return status==errSecSuccess;
    }
}
@end

// Bounded, one-shot HTTPS JSON request. Never redirects, handles cookies,
// stores credentials, or overrides the platform's server-trust checks.
@interface RBStorytellerRequest : NSObject <NSURLSessionDataDelegate,NSURLSessionTaskDelegate>
@property(nonatomic,strong) NSURL *origin;
@property(nonatomic,strong) NSURLSession *session;
@property(nonatomic,strong) NSURLSessionDataTask *task;
@property(nonatomic,strong) NSMutableData *data;
@property(nonatomic) NSInteger status;
@property(nonatomic) BOOL finished;
@property(nonatomic,copy) void(^completion)(NSInteger,NSDictionary *,NSError *);
- (void)start:(NSString *)path method:(NSString *)method body:(NSDictionary *)body token:(NSString *)token;
- (void)cancel;
@end
@implementation RBStorytellerRequest
- (void)finish:(NSDictionary *)json error:(NSError *)error {
    if(self.finished)return;self.finished=YES;
    [self.task cancel];[self.session invalidateAndCancel];self.task=nil;self.session=nil;self.data=nil;
    void(^callback)(NSInteger,NSDictionary *,NSError *)=self.completion;self.completion=nil;
    if(callback)callback(self.status,json,error);
}
- (void)cancel {self.completion=nil;[self finish:nil error:nil];}
- (NSMutableURLRequest *)requestForPath:(NSString *)path method:(NSString *)method body:(NSDictionary *)body token:(NSString *)token {
    BOOL start=[path isEqual:@"/api/v2/device/start"]&&[method isEqual:@"POST"]&&!body&&!token;
    BOOL exchange=[path isEqual:@"/api/v2/device/token"]&&[method isEqual:@"POST"]&&body.count==1&&SafeASCII(body[@"device_code"],512)&&!token;
    BOOL identity=[path isEqual:@"/api/v2/user"]&&[method isEqual:@"GET"]&&!body&&SessionToken(@{@"access_token":token?:@"",@"token_type":@"bearer"});
    if(!start&&!exchange&&!identity)return nil;
    NSURL *url=Endpoint(self.origin,path);
    if(!RBStorytellerSameOrigin(self.origin,url))return nil;
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20];
    request.HTTPMethod=method;request.HTTPShouldHandleCookies=NO;
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:self.origin.absoluteString forHTTPHeaderField:@"Origin"];
    if(body){
        request.HTTPBody=[NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
        if(!request.HTTPBody)return nil;
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    }
    if(token)[request setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
    return request;
}
- (void)start:(NSString *)path method:(NSString *)method body:(NSDictionary *)body token:(NSString *)token {
    NSMutableURLRequest *request=[self requestForPath:path method:method body:body token:token];
    if(!request){[self finish:nil error:LoginError(@"Invalid secure sign-in request.")];return;}
    NSURLSessionConfiguration *configuration=[NSURLSessionConfiguration ephemeralSessionConfiguration];
    configuration.HTTPCookieStorage=nil;configuration.HTTPShouldSetCookies=NO;configuration.URLCredentialStorage=nil;
    configuration.URLCache=nil;configuration.timeoutIntervalForResource=30;
    self.data=[NSMutableData data];
    self.session=[NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:[NSOperationQueue mainQueue]];
    self.task=[self.session dataTaskWithRequest:request];[self.task resume];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response
    newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(nil);
    [self finish:nil error:LoginError(@"Sign-in redirects are not allowed. Enter the final HTTPS server address.")];
}
- (void)handleChallenge:(NSURLAuthenticationChallenge *)challenge completion:(void (^)(NSURLSessionAuthChallengeDisposition,NSURLCredential *))completion {
    BOOL trust=!self.finished&&[challenge.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust];
    completion(trust?NSURLSessionAuthChallengePerformDefaultHandling:NSURLSessionAuthChallengeCancelAuthenticationChallenge,nil);
    NSHTTPURLResponse *http=[challenge.failureResponse isKindOfClass:[NSHTTPURLResponse class]]?(NSHTTPURLResponse *)challenge.failureResponse:nil;
    if(!self.finished&&!trust&&http.statusCode==401&&RBStorytellerSameOrigin(self.origin,http.URL)){
        self.status=401;[self finish:nil error:LoginError(@"The server rejected this session.")];
    }
}
- (void)URLSession:(NSURLSession *)session didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition,NSURLCredential *))completionHandler {
    [self handleChallenge:challenge completion:completionHandler];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition,NSURLCredential *))completionHandler {
    [self handleChallenge:challenge completion:completionHandler];
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    NSHTTPURLResponse *http=[response isKindOfClass:[NSHTTPURLResponse class]]?(NSHTTPURLResponse *)response:nil;
    if(self.finished||!http||self.status||!RBStorytellerSameOrigin(self.origin,response.URL)||response.expectedContentLength>RBStorytellerJSONLimit){
        completionHandler(NSURLSessionResponseCancel);
        [self finish:nil error:LoginError(@"The server returned an invalid or oversized sign-in response.")];return;
    }
    self.status=http.statusCode;completionHandler(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if(self.finished)return;
    if(!self.status||!RBOPDSBytesFit(self.data.length,data.length,RBStorytellerJSONLimit)){
        [self finish:nil error:LoginError(@"Sign-in response exceeded its size limit.")];return;
    }
    [self.data appendData:data];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if(self.finished)return;
    if(error||!self.status){[self finish:nil error:LoginError(@"Could not complete the secure server request. Check the address, certificate and network.")];return;}
    NSDictionary *json=JSONObject(self.data);
    if(!json){[self finish:nil error:LoginError(@"The server did not return a supported sign-in response.")];return;}
    [self finish:json error:nil];
}
@end

@interface RBStorytellerLoginController ()
@property(nonatomic,strong) NSURL *origin;
@property(nonatomic,strong) RBStorytellerRequest *request;
@property(nonatomic,strong) NSDictionary *authorization;
@property(nonatomic,strong) RBStorytellerSession *approvedSession;
@property(nonatomic,strong) NSDictionary *rememberedAccount;
@property(nonatomic) BOOL keychainUnavailable;
@property(nonatomic,copy) NSString *status;
@property(nonatomic,copy) void(^completion)(RBStorytellerSession *);
@property(nonatomic) BOOL started,closed;
@property(nonatomic) NSTimeInterval deadline,nextPoll,interval;
@end
@implementation RBStorytellerLoginController
- (instancetype)initWithOrigin:(NSURL *)origin completion:(void (^)(RBStorytellerSession *))completion {
    if((self=[super initWithStyle:UITableViewStyleGrouped])){_origin=origin;_completion=[completion copy];}
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];self.title=@"Storyteller Sign In";RBStyleTableView(self.tableView);RBStyleNavigationController(self.navigationController);
    self.status=@"Preparing device authorization…";
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(typeSizeChanged:) name:UIContentSizeCategoryDidChangeNotification object:nil];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if(!self.started){self.started=YES;[self checkRemembered];}
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if(self.isMovingFromParentViewController||self.isBeingDismissed||self.navigationController.isBeingDismissed){
        self.closed=YES;[self.request cancel];self.request=nil;self.authorization=nil;self.rememberedAccount=nil;
        [self.approvedSession invalidate];self.approvedSession=nil;self.completion=nil;
    }
}
- (void)dealloc {[[NSNotificationCenter defaultCenter] removeObserver:self];[self.request cancel];[self.approvedSession invalidate];}
- (void)typeSizeChanged:(NSNotification *)note {[self.tableView reloadData];}
- (void)setMessage:(NSString *)message {self.status=message;[self.tableView reloadData];}
- (void)requestPath:(NSString *)path method:(NSString *)method body:(NSDictionary *)body token:(NSString *)token completion:(void (^)(NSInteger,NSDictionary *,NSError *))completion {
    if(self.request||self.closed)return;
    RBStorytellerRequest *request=[RBStorytellerRequest new];request.origin=self.origin;self.request=request;
    __weak RBStorytellerLoginController *weakSelf=self;__weak RBStorytellerRequest *weakRequest=request;
    request.completion=^(NSInteger status,NSDictionary *json,NSError *error){
        RBStorytellerLoginController *owner=weakSelf;
        if(!owner||owner.closed||owner.request!=weakRequest)return;
        owner.request=nil;completion(status,json,error);[owner.tableView reloadData];
    };
    [self.tableView reloadData];[request start:path method:method body:body token:token];
}
- (void)checkRemembered {
    OSStatus status=errSecSuccess;self.rememberedAccount=ReadRemembered(self.origin,&status);
    if(self.rememberedAccount){
        self.keychainUnavailable=NO;
        [self setMessage:@"A remembered account is available for this HTTPS server. Choose Resume to verify it online, or Forget to remove it."];
        return;
    }
    if(status==errSecItemNotFound){self.keychainUnavailable=NO;[self begin];return;}
    self.keychainUnavailable=YES;
    [self showKeychainFailure:status];
}
- (void)showKeychainFailure:(OSStatus)status {
    if(status==errSecInteractionNotAllowed&&!UIApplication.sharedApplication.protectedDataAvailable){
        [self setMessage:@"Secure storage is locked. Unlock the iPad and retry, or use a temporary session."];
    }else{
        [self setMessage:@"Secure storage is unavailable. Retry secure storage, or use a temporary session. No credentials will be saved outside the Keychain."];
    }
}
- (void)retryKeychain {
    if(self.closed||self.request||self.authorization||!self.keychainUnavailable)return;
    if(!self.approvedSession.isValid){[self checkRemembered];return;}
    OSStatus status=errSecSuccess;
    NSDictionary *stored=ReadRemembered(self.origin,&status);
    if(KeychainCanRememberAfterRetry(status,stored,self.approvedSession.userID)){
        self.keychainUnavailable=NO;
        [self setMessage:@"Secure storage is available. You may remember this account or continue temporarily."];
    }else if(status==errSecSuccess&&stored){
        [self setMessage:@"A different account is saved. Continue temporarily, or reopen sign-in to review the saved account."];
    }else [self showKeychainFailure:status];
}
- (void)resumeRemembered {
    if(self.request||!self.rememberedAccount)return;
    NSDictionary *remembered=self.rememberedAccount;
    [self setMessage:@"Verifying the remembered account on this server…"];
    __weak RBStorytellerLoginController *weakSelf=self;
    [self requestPath:@"/api/v2/user" method:@"GET" body:nil token:remembered[@"token"] completion:^(NSInteger status,NSDictionary *json,NSError *error){
        RBStorytellerLoginController *owner=weakSelf;if(!owner||owner.rememberedAccount!=remembered)return;
        RBStorytellerSession *verified=status==200&&!error?[[RBStorytellerSession alloc] initWithOrigin:owner.origin token:remembered[@"token"] identity:json]:nil;
        if(verified&&[verified.userID isEqual:remembered[@"userID"]]){
            verified.mayHaveRememberedToken=YES;owner.approvedSession=verified;owner.rememberedAccount=nil;
            [owner setMessage:@"Remembered account verified. Continue to open its catalog."];
            return;
        }
        if(status==401||(verified&&![verified.userID isEqual:remembered[@"userID"]])){
            OSStatus removed=ForgetRemembered(owner.origin,remembered[@"token"],remembered[@"userID"]);
            owner.rememberedAccount=nil;owner.keychainUnavailable=removed!=errSecSuccess;
            [owner setMessage:removed==errSecSuccess?@"The saved session was rejected or no longer identifies the same account. Request a new code.":@"Saved-session removal failed. Forget this server's account before remembering another."];
            return;
        }
        [owner setMessage:error.localizedDescription?:@"Could not verify the remembered account. Retry or forget it."];
    }];
}
- (void)forgetAccount {
    if(self.request)return;
    OSStatus status=ForgetRemembered(self.origin,nil,nil);
    if(status!=errSecSuccess){self.keychainUnavailable=YES;[self setMessage:@"Could not remove the remembered account. No new account will be saved until removal succeeds."];return;}
    self.rememberedAccount=nil;self.keychainUnavailable=NO;
    [self setMessage:@"Remembered account removed. Request a new device code."];
}
- (void)begin {
    self.rememberedAccount=nil;self.authorization=nil;[self.approvedSession invalidate];self.approvedSession=nil;
    [self setMessage:@"Requesting a device code…"];
    __weak RBStorytellerLoginController *weakSelf=self;
    [self requestPath:@"/api/v2/device/start" method:@"POST" body:nil token:nil completion:^(NSInteger status,NSDictionary *json,NSError *error){
        RBStorytellerLoginController *owner=weakSelf;if(!owner)return;
        NSDictionary *auth=status==200&&!error?DeviceAuthorization(json,owner.origin):nil;
        if(!auth){[owner setMessage:error.localizedDescription?:@"Could not start device authorization. Check the server address and onboarding."];return;}
        owner.authorization=auth;owner.interval=[auth[@"interval"] doubleValue];
        double now=[NSProcessInfo processInfo].systemUptime;
        owner.deadline=now+[auth[@"expires"] doubleValue];owner.nextPoll=now+owner.interval;
        [owner setMessage:@"1. Open the approval page in your browser.\n2. Enter this code and approve the iPad.\n3. Return here and choose Check approval."];
    }];
}
- (void)checkApproval {
    if(self.request||!self.authorization||self.approvedSession)return;
    double now=[NSProcessInfo processInfo].systemUptime;
    if(now>=self.deadline){self.authorization=nil;[self setMessage:@"The device code expired. Request a new code."];return;}
    if(now<self.nextPoll){[self setMessage:@"Please wait a few seconds before checking approval again."];return;}
    self.nextPoll=now+self.interval;[self setMessage:@"Checking browser approval…"];
    __weak RBStorytellerLoginController *weakSelf=self;
    [self requestPath:@"/api/v2/device/token" method:@"POST" body:@{@"device_code":self.authorization[@"code"]} token:nil completion:^(NSInteger status,NSDictionary *json,NSError *error){
        RBStorytellerLoginController *owner=weakSelf;if(!owner)return;
        if(error){[owner setMessage:error.localizedDescription];return;}
        NSString *token=status==200?SessionToken(json):nil;
        if(token){
            owner.authorization=nil;[owner verifyAccount:token];return;
        }
        id reason=json[@"error"];
        if(status==400&&[reason isEqual:@"authorization_pending"]){owner.nextPoll=[NSProcessInfo processInfo].systemUptime+owner.interval;[owner setMessage:@"Approval is still pending. Complete the browser step and check again."];return;}
        if(status==400&&[reason isEqual:@"slow_down"]){
            owner.interval=MIN(60,owner.interval+5);owner.nextPoll=[NSProcessInfo processInfo].systemUptime+owner.interval;
            [owner setMessage:@"The server asked for a slower check interval. Wait before retrying."];return;
        }
        owner.authorization=nil;
        [owner setMessage:@"The sign-in was denied, expired, or could not be completed. Request a new code."];
    }];
}
- (void)verifyAccount:(NSString *)token {
    [self setMessage:@"Verifying the signed-in account…"];
    __weak RBStorytellerLoginController *weakSelf=self;
    [self requestPath:@"/api/v2/user" method:@"GET" body:nil token:token completion:^(NSInteger status,NSDictionary *json,NSError *error){
        RBStorytellerLoginController *owner=weakSelf;if(!owner)return;
        owner.approvedSession=status==200&&!error?[[RBStorytellerSession alloc] initWithOrigin:owner.origin token:token identity:json]:nil;
        [owner setMessage:owner.approvedSession?[NSString stringWithFormat:@"Approved account: %@. Continue to open its catalog.",owner.approvedSession.username]:@"Could not verify the account. Request a new code."];
    }];
}
- (void)completeLoginRemembering:(BOOL)remember {
    if(self.request||!self.approvedSession.isValid||self.closed)return;
    if(remember){
        OSStatus status=self.keychainUnavailable?errSecNotAvailable:[self.approvedSession remember];
        if(status!=errSecSuccess){
            self.keychainUnavailable=YES;
            [self showKeychainFailure:status];
            return;
        }
    }
    RBStorytellerSession *session=self.approvedSession;self.approvedSession=nil;self.authorization=nil;
    void(^completion)(RBStorytellerSession *)=self.completion;self.completion=nil;self.closed=YES;
    if(completion)completion(session);
}
- (NSArray *)rows {
    NSMutableArray *rows=[NSMutableArray arrayWithArray:@[@{@"title":@"Server",@"detail":self.origin.absoluteString?:@"",@"action":@0},
        @{@"title":@"Sign-in status",@"detail":self.status?:@"",@"action":@0}]];
    if(self.approvedSession.isValid){
        [rows addObject:@{@"title":@"Continue to catalog",@"detail":self.approvedSession.username,@"action":@4}];
        if(!self.keychainUnavailable)[rows addObject:@{@"title":@"Remember this iPad and continue",@"detail":@"Keep this account for future visits",@"action":@5}];
        else [rows addObject:@{@"title":@"Retry secure storage",@"detail":@"Check Keychain access without changing your approved account",@"action":@8}];
    }else if(self.rememberedAccount){
        [rows addObject:@{@"title":@"Resume remembered account",@"detail":self.rememberedAccount[@"username"],@"action":@6}];
        [rows addObject:@{@"title":@"Forget remembered account",@"detail":@"Remove this server’s saved sign-in",@"action":@7}];
    }else if(self.authorization){
        [rows addObject:@{@"title":@"Approval code",@"detail":self.authorization[@"userCode"],@"action":@0}];
        [rows addObject:@{@"title":@"Open approval page",@"detail":[self.authorization[@"verification"] absoluteString],@"action":@1}];
        [rows addObject:@{@"title":@"Check approval",@"detail":@"After approving in your browser",@"action":@2}];
        [rows addObject:@{@"title":@"Request new code",@"detail":@"Replace the code shown above",@"action":@3}];
    }else if(!self.request){
        if(self.keychainUnavailable){
            [rows addObject:@{@"title":@"Retry secure storage",@"detail":@"Check whether the remembered account is accessible",@"action":@8}];
            [rows addObject:@{@"title":@"Forget remembered account",@"detail":@"Explicitly remove any saved account for this server",@"action":@7}];
        }
        [rows addObject:@{@"title":@"Request new code",@"detail":@"Retry device authorization",@"action":@3}];
    }
    return rows;
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {return self.rows.count;}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *row=self.rows[indexPath.row];CGFloat width=MAX((CGFloat)160,tableView.bounds.size.width-64);
    UIFont *title=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    UIFont *detail=[row[@"title"] isEqual:@"Approval code"]?([UIFont fontWithName:@"Menlo-Regular" size:30]?:[UIFont boldSystemFontOfSize:30]):[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    CGFloat titleHeight=MIN(title.lineHeight*2,[row[@"title"] boundingRectWithSize:CGSizeMake(width,CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName:title} context:nil].size.height);
    CGFloat detailHeight=[row[@"detail"] boundingRectWithSize:CGSizeMake(width,CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName:detail} context:nil].size.height;
    return MAX((CGFloat)64,ceil(titleHeight+detailHeight+24));
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    NSDictionary *row=self.rows[indexPath.row];NSInteger action=[row[@"action"] integerValue];BOOL actionable=action!=0&&!self.request;
    RBStyleCell(cell);cell.textLabel.text=row[@"title"];cell.detailTextLabel.text=row[@"detail"];cell.detailTextLabel.numberOfLines=0;cell.textLabel.numberOfLines=2;
    if([row[@"title"] isEqual:@"Approval code"]){
        cell.detailTextLabel.font=[UIFont fontWithName:@"Menlo-Regular" size:30]?:[UIFont boldSystemFontOfSize:30];
        cell.detailTextLabel.textColor=[UIColor darkTextColor];cell.detailTextLabel.lineBreakMode=NSLineBreakByCharWrapping;
    }
    cell.textLabel.textColor=actionable?(action==7?[UIColor colorWithRed:.72 green:.16 blue:.15 alpha:1]:RBReaderAccent(nil)):[UIColor darkTextColor];
    cell.selectionStyle=actionable?UITableViewCellSelectionStyleDefault:UITableViewCellSelectionStyleNone;
    cell.accessoryType=actionable&&(action==1||action==4||action==5)?UITableViewCellAccessoryDisclosureIndicator:UITableViewCellAccessoryNone;
    cell.isAccessibilityElement=YES;cell.accessibilityLabel=[NSString stringWithFormat:@"%@. %@",row[@"title"],row[@"detail"]];
    cell.accessibilityTraits=action?(UIAccessibilityTraitButton|(self.request?UIAccessibilityTraitNotEnabled:0)):UIAccessibilityTraitStaticText;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];if(self.request||self.closed)return;
    NSInteger action=[self.rows[indexPath.row][@"action"] integerValue];
    if(action==1){
        NSURL *url=self.authorization[@"verification"];
        if(RBStorytellerSameOrigin(self.origin,url))[[UIApplication sharedApplication] openURL:url];
    }else if(action==2)[self checkApproval];else if(action==3)[self begin];else if(action==4)[self completeLoginRemembering:NO];else if(action==5)[self completeLoginRemembering:YES];else if(action==6)[self resumeRemembered];else if(action==7)[self forgetAccount];else if(action==8)[self retryKeychain];
}
@end

// Reuse the production authorization controller for a user-approved,
// validation-bundle-only live test. The timer never approves a device; it
// merely checks the ordinary exchange endpoint at its advertised interval.
@interface RBSTValidationLoginController : RBStorytellerLoginController
@property(nonatomic,copy) void(^observe)(NSDictionary *);
@property(nonatomic,strong) NSTimer *validationTimer;
@end
@implementation RBSTValidationLoginController
- (void)checkRemembered {
    self.keychainUnavailable=YES;
    [self begin];
}
- (void)setMessage:(NSString *)message {
    [super setMessage:message];
    if(!self.observe)return;
    NSMutableDictionary *status=[@{@"phase":self.approvedSession.isValid?@"approved":self.authorization?@"awaitingApproval":@"signIn",
        @"message":self.approvedSession.isValid?@"Account verified by the server.":message?:@""} mutableCopy];
    if(self.authorization){
        status[@"userCode"]=self.authorization[@"userCode"];
        status[@"verificationURL"]=[self.authorization[@"verification"] absoluteString];
        double remaining=MAX(0,self.deadline-[NSProcessInfo processInfo].systemUptime);
        status[@"expiresAt"]=[NSDate dateWithTimeIntervalSinceNow:remaining];
    }
    self.observe(status);
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if(!self.validationTimer&&!self.closed){
        self.validationTimer=[NSTimer timerWithTimeInterval:1 target:self selector:@selector(validationTick) userInfo:nil repeats:YES];
        [[NSRunLoop mainRunLoop] addTimer:self.validationTimer forMode:NSRunLoopCommonModes];
    }
}
- (void)viewWillDisappear:(BOOL)animated {
    [self.validationTimer invalidate];self.validationTimer=nil;
    [super viewWillDisappear:animated];
}
- (void)validationTick {
    if(self.closed){[self.validationTimer invalidate];self.validationTimer=nil;return;}
    if(self.approvedSession.isValid&&!self.request){
        [self.validationTimer invalidate];self.validationTimer=nil;
        [self completeLoginRemembering:NO];return;
    }
    if(self.authorization&&!self.request&&[NSProcessInfo processInfo].systemUptime>=self.nextPoll)
        [self checkApproval];
}
@end
RBStorytellerLoginController *RBStorytellerValidationLogin(NSURL *origin,void (^observe)(NSDictionary *),void (^completion)(RBStorytellerSession *)){
    if(![[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"]||!origin||!observe||!completion)return nil;
    RBSTValidationLoginController *controller=[[RBSTValidationLoginController alloc] initWithOrigin:origin completion:completion];
    controller.observe=observe;return controller;
}

NSDictionary *RBStorytellerLoginNativeValidation(void) {
    NSMutableDictionary *checks=[NSMutableDictionary dictionary];
    NSURL *origin=RBStorytellerOrigin(@"https://STORY.example:443/");
    checks[@"storytellerCanonicalHTTPSOrigin"]=@([origin.absoluteString isEqual:@"https://story.example"]);
    checks[@"storytellerRejectsUnsafeServerAddress"]=@(!RBStorytellerOrigin(@"http://story.example")&&!RBStorytellerOrigin(@"https://user:pass@story.example")&&!RBStorytellerOrigin(@"https://story.example/path")&&!RBStorytellerOrigin(@"https://story.example?token=x")&&!RBStorytellerOrigin(@"https://story.example#part")&&!RBStorytellerOrigin(@"https://story%2eexample"));
    checks[@"storytellerSameOriginIncludesPort"]=@(RBStorytellerSameOrigin(origin,[NSURL URLWithString:@"https://STORY.example:443/opds/v2"])&&!RBStorytellerSameOrigin(origin,[NSURL URLWithString:@"https://story.example:444/opds/v2"])&&!RBStorytellerSameOrigin(origin,[NSURL URLWithString:@"https://story.example.attacker.invalid/opds/v2"])&&!RBStorytellerSameOrigin(origin,[NSURL URLWithString:@"http://story.example/opds/v2"]));
    NSDictionary *json=@{@"device_code":@"test-device-code",@"user_code":@"ABCD-EFGH",@"verification_uri":@"https://story.example/device",@"expires_in":@900,@"interval":@5};
    NSDictionary *auth=DeviceAuthorization(json,origin);
    checks[@"storytellerDeviceCodeSchema"]=@([auth[@"code"] isEqual:@"test-device-code"]&&[auth[@"interval"] intValue]==5&&[auth[@"expires"] intValue]==900);
    NSMutableDictionary *bad=[json mutableCopy];bad[@"verification_uri"]=@"https://other.invalid/device";
    BOOL unsafe=!DeviceAuthorization(bad,origin);bad[@"verification_uri"]=@"https://story.example/device?secret=x";unsafe=unsafe&&!DeviceAuthorization(bad,origin);
    bad=[json mutableCopy];bad[@"expires_in"]=@YES;unsafe=unsafe&&!DeviceAuthorization(bad,origin);bad[@"expires_in"]=@900;bad[@"interval"]=@0;
    checks[@"storytellerRejectsMalformedAuthorization"]=@(unsafe&&!DeviceAuthorization(bad,origin));
    checks[@"storytellerBearerSchema"]=@([SessionToken(@{@"access_token":@"fixture-token",@"token_type":@"bearer"}) isEqual:@"fixture-token"]&&!SessionToken(@{@"access_token":@"bad\nheader",@"token_type":@"bearer"})&&!SessionToken(@{@"access_token":@"x",@"token_type":@"basic"}));
    RBStorytellerSession *session=[[RBStorytellerSession alloc] initWithOrigin:origin token:@"fixture-token" identity:@{@"id":@"fixture-user",@"username":@"Reader"}];
    checks[@"storytellerRequiresVerifiedIdentity"]=@(session.isValid&&![[RBStorytellerSession alloc] initWithOrigin:origin token:@"fixture-token" identity:@{@"username":@"Reader"}]);
    checks[@"storytellerBearerConfinedToHTTPSOrigin"]=@([[session authorizationForURL:Endpoint(origin,@"/opds/v2")] isEqual:@"Bearer fixture-token"]&&![session authorizationForURL:[NSURL URLWithString:@"https://other.invalid/opds/v2"]]&&![session authorizationForURL:[NSURL URLWithString:@"http://story.example/opds/v2"]]);
    [session invalidate];checks[@"storytellerSignOutInvalidatesSharedSession"]=@(!session.isValid&&![session authorizationForURL:Endpoint(origin,@"/opds/v2")]);
    checks[@"storytellerBoundedJSON"]=@(JSONObject([@"{\"ok\":true}" dataUsingEncoding:NSUTF8StringEncoding])!=nil&&!JSONObject([NSMutableData dataWithLength:RBStorytellerJSONLimit+1])&&!JSONObject([@"[]" dataUsingEncoding:NSUTF8StringEncoding]));
    RBStorytellerRequest *request=[RBStorytellerRequest new];request.origin=origin;
    NSURLRequest *start=[request requestForPath:@"/api/v2/device/start" method:@"POST" body:nil token:nil];
    NSURLRequest *exchange=[request requestForPath:@"/api/v2/device/token" method:@"POST" body:@{@"device_code":@"fixture-code"} token:nil];
    NSURLRequest *identity=[request requestForPath:@"/api/v2/user" method:@"GET" body:nil token:@"fixture-token"];
    checks[@"storytellerDeviceRequestsCarryNoBearer"]=@(start&&exchange&&![start valueForHTTPHeaderField:@"Authorization"]&&![exchange valueForHTTPHeaderField:@"Authorization"]&&!start.HTTPShouldHandleCookies&&!exchange.HTTPShouldHandleCookies&&[JSONObject(exchange.HTTPBody)[@"device_code"] isEqual:@"fixture-code"]);
    checks[@"storytellerIdentityRequestScoped"]=@(identity&&[[identity valueForHTTPHeaderField:@"Authorization"] isEqual:@"Bearer fixture-token"]&&[[identity.URL path] isEqual:@"/api/v2/user"]&&!identity.HTTPBody&&!identity.HTTPShouldHandleCookies&&![request requestForPath:@"https://other.invalid/api/v2/user" method:@"GET" body:nil token:@"fixture-token"]&&![request requestForPath:@"/api/v2/device/start" method:@"POST" body:nil token:@"fixture-token"]);
    __block BOOL redirectDenied=NO;__block NSUInteger callbacks=0;
    request.completion=^(NSInteger status,NSDictionary *body,NSError *error){if(error)callbacks++;};
    [request URLSession:nil task:nil willPerformHTTPRedirection:nil newRequest:identity completionHandler:^(NSURLRequest *next){redirectDenied=next==nil;}];
    [request URLSession:nil task:nil didCompleteWithError:nil];
    checks[@"storytellerSignInRejectsRedirectAndLateCallback"]=@(redirectDenied&&request.finished&&callbacks==1);
    RBStorytellerRequest *bounded=[RBStorytellerRequest new];bounded.origin=origin;bounded.status=200;bounded.data=[NSMutableData dataWithLength:RBStorytellerJSONLimit];
    [bounded URLSession:nil dataTask:nil didReceiveData:[NSData dataWithBytes:"x" length:1]];
    checks[@"storytellerStreamLimitEnforced"]=@(bounded.finished&&!bounded.data);
    RBStorytellerRequest *cancelled=[RBStorytellerRequest new];cancelled.origin=origin;__block BOOL called=NO;
    cancelled.completion=^(NSInteger status,NSDictionary *body,NSError *error){called=YES;};
    [cancelled cancel];[cancelled URLSession:nil task:nil didCompleteWithError:nil];
    checks[@"storytellerCancellationDiscardsCallback"]=@(cancelled.finished&&!called);
    return checks;
}


// Only synthetic records, under fresh random names in the Checks app.
// This diagnostic never changes the accessibility policy for real sessions.
static NSDictionary *KeychainProtectionProbes(void) {
    NSMutableDictionary *results=[NSMutableDictionary dictionary];
    NSArray *cases=@[@[@"default",[NSNull null]],
        @[@"whenUnlocked",(__bridge id)kSecAttrAccessibleWhenUnlocked],
        @[@"whenUnlockedDeviceOnly",(__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly],
        @[@"afterFirstUnlockDeviceOnly",(__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]];
    for(NSArray *test in cases){
        NSString *nonce=NSUUID.UUID.UUIDString;
        NSString *service=[[NSBundle mainBundle].bundleIdentifier stringByAppendingFormat:@".storyteller.protection-probe.%@",nonce];
        NSData *bytes=[nonce dataUsingEncoding:NSUTF8StringEncoding];
        NSDictionary *base=@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
            (__bridge id)kSecAttrService:service,(__bridge id)kSecAttrAccount:nonce};
        NSMutableDictionary *read=[base mutableCopy];read[(__bridge id)kSecReturnData]=@YES;
        read[(__bridge id)kSecMatchLimit]=(__bridge id)kSecMatchLimitOne;
        CFTypeRef value=NULL;OSStatus before=SecItemCopyMatching((__bridge CFDictionaryRef)read,&value);
        if(value){CFRelease(value);value=NULL;}
        NSMutableDictionary *add=[base mutableCopy];add[(__bridge id)kSecValueData]=bytes;
        if(test[1]!=[NSNull null])add[(__bridge id)kSecAttrAccessible]=test[1];
        OSStatus written=SecItemAdd((__bridge CFDictionaryRef)add,NULL);
        OSStatus loaded=errSecNotAvailable,removed=errSecNotAvailable,after=errSecNotAvailable;
        BOOL equal=NO;
        if(written==errSecSuccess){
            loaded=SecItemCopyMatching((__bridge CFDictionaryRef)read,&value);
            equal=loaded==errSecSuccess&&value&&[(__bridge id)value isEqual:bytes];
            if(value){CFRelease(value);value=NULL;}
            removed=SecItemDelete((__bridge CFDictionaryRef)base);
            after=SecItemCopyMatching((__bridge CFDictionaryRef)read,&value);
            if(value){CFRelease(value);value=NULL;}
        }
        results[test[0]]=@{@"before":@(before),@"add":@(written),@"read":@(loaded),@"equal":@(equal),@"delete":@(removed),@"after":@(after)};
    }
    NSString *path=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"minstrel-protection-%@",NSUUID.UUID.UUIDString]];
    NSData *sample=[@"Minstrel disposable file-protection probe" dataUsingEncoding:NSUTF8StringEncoding];
    NSError *error=nil;
    BOOL wrote=[sample writeToFile:path options:NSDataWritingFileProtectionComplete error:&error];
    NSDictionary *attrs=[[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
    BOOL equal=wrote&&[[NSData dataWithContentsOfFile:path] isEqual:sample];
    BOOL removed=!wrote||[[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    results[@"completeProtectionFile"]=@{@"write":@(wrote),@"readEqual":@(equal),@"protectionAttribute":attrs[NSFileProtectionKey]?:@"unavailable",@"removed":@(removed),@"errorCode":@(error.code)};
    return results;
}

#ifdef RB_VALIDATION_MAILBOX
// Cold mailbox tests use only a reserved, freshly generated .invalid origin
// and a fixed synthetic credential. The marker contains no session secret.
// A failed cleanup retains the marker so the same test record can be reviewed.
NSDictionary *RBStorytellerKeychainRestartValidation(BOOL restore) {
    NSMutableDictionary *report=[@{@"ok":@NO,@"restore":@(restore)} mutableCopy];
    if(![[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"])return report;
    NSString *path=[[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject]
        stringByAppendingPathComponent:@"minstrel-keychain-restart-marker.plist"];
    NSFileManager *fm=[NSFileManager defaultManager];
    NSString *token=@"fixture-keychain-cold-restart";
    NSDictionary *identity=@{@"id":@"fixture-cold-account",@"username":@"Fixture"};
    NSNumber *pid=@([NSProcessInfo processInfo].processIdentifier);
    NSDictionary *marker=nil;
    if(restore){
        NSDictionary *attrs=[fm attributesOfItemAtPath:path error:nil];
        if(![attrs[NSFileType] isEqual:NSFileTypeRegular]||[attrs[NSFileSize] unsignedLongLongValue]>4096)return report;
        marker=[NSDictionary dictionaryWithContentsOfFile:path];
    }else{
        if([fm fileExistsAtPath:path])return report;
        marker=@{@"nonce":NSUUID.UUID.UUIDString.lowercaseString,@"seedPID":pid};
    }
    NSString *nonce=marker[@"nonce"];
    NSNumber *seedPID=marker[@"seedPID"];
    if(![nonce isKindOfClass:[NSString class]]||![[[NSUUID alloc] initWithUUIDString:nonce].UUIDString.lowercaseString isEqual:nonce]||
       ![seedPID isKindOfClass:[NSNumber class]]||seedPID.intValue<=0)return report;
    NSURL *origin=RBStorytellerOrigin([NSString stringWithFormat:@"https://fixture-cold-%@.invalid",nonce]);
    if(!origin)return report;
    NSDictionary *expected=@{@"version":@1,@"origin":origin.absoluteString,@"token":token,
        @"userID":identity[@"id"],@"username":identity[@"username"]};
    OSStatus status=errSecSuccess;
    NSDictionary *existing=ReadRemembered(origin,&status);
    report[@"readStatus"]=@(status);report[@"pid"]=pid;report[@"seedPID"]=seedPID;
    if(restore){
        BOOL distinct=![pid isEqual:seedPID];
        BOOL equal=status==errSecSuccess&&[existing isEqual:expected];
        report[@"freshProcess"]=@(distinct);report[@"recordMatches"]=@(equal);
        if(!distinct||!equal)return report;
        OSStatus removed=ForgetRemembered(origin,token,identity[@"id"]);
        OSStatus after=errSecSuccess;NSDictionary *left=ReadRemembered(origin,&after);
        BOOL cleaned=removed==errSecSuccess&&!left&&after==errSecItemNotFound;
        report[@"deleteStatus"]=@(removed);report[@"afterStatus"]=@(after);
        report[@"recordRemoved"]=@(cleaned);
        BOOL markerRemoved=cleaned&&[fm removeItemAtPath:path error:nil];
        report[@"markerRemoved"]=@(markerRemoved);
        report[@"ok"]=@(distinct&&equal&&cleaned&&markerRemoved);
    }else{
        if(existing||status!=errSecItemNotFound||![marker writeToFile:path atomically:YES])return report;
        RBStorytellerSession *session=[[RBStorytellerSession alloc] initWithOrigin:origin token:token identity:identity];
        OSStatus saved=[session remember];[session invalidate];
        OSStatus after=errSecSuccess;NSDictionary *loaded=ReadRemembered(origin,&after);
        BOOL ready=saved==errSecSuccess&&after==errSecSuccess&&[loaded isEqual:expected];
        report[@"saveStatus"]=@(saved);report[@"afterStatus"]=@(after);
        report[@"readyForProcessTermination"]=@(ready);report[@"ok"]=@(ready);
        if(!ready){
            if([loaded isEqual:expected])ForgetRemembered(origin,token,identity[@"id"]);
            OSStatus finalStatus=errSecSuccess;
            if(!ReadRemembered(origin,&finalStatus)&&finalStatus==errSecItemNotFound)[fm removeItemAtPath:path error:nil];
        }
    }
    return report;
}
#endif

NSDictionary *RBStorytellerKeychainNativeValidation(void) {
    NSMutableDictionary *report=[NSMutableDictionary dictionary];
    NSMutableDictionary *checks=[NSMutableDictionary dictionary];report[@"checks"]=checks;
    NSURL *origin=RBStorytellerOrigin([NSString stringWithFormat:@"https://fixture-%@.invalid",[[NSUUID UUID].UUIDString lowercaseString]]);
    NSURL *other=RBStorytellerOrigin([NSString stringWithFormat:@"https://fixture-%@.invalid",[[NSUUID UUID].UUIDString lowercaseString]]);
    NSDictionary *identity=@{@"id":@"fixture-account",@"username":@"Fixture"};
    RBStorytellerSession *old=[[RBStorytellerSession alloc] initWithOrigin:origin token:@"fixture-keychain-token-a" identity:identity];
    RBStorytellerSession *newer=[[RBStorytellerSession alloc] initWithOrigin:origin token:@"fixture-keychain-token-b" identity:identity];
    NSDictionary *record=@{@"version":@1,@"origin":origin.absoluteString,@"token":@"fixture-keychain-token-a",@"userID":identity[@"id"],@"username":identity[@"username"]};
    checks[@"keychainRecordRequiresExactOriginAndValidSchema"]=@(SessionRecord(origin,record)&&!SessionRecord(other,record)&&!SessionRecord(origin,@{@"token":@"bad"}));
    NSDictionary *query=KeychainQuery(origin);
    checks[@"keychainScopeUsesBundleAndNonsynchronizingOrigin"]=@([query[(__bridge id)kSecAttrService] hasPrefix:[NSBundle mainBundle].bundleIdentifier]&&[query[(__bridge id)kSecAttrAccount] isEqual:origin.absoluteString]
#ifndef RB_IOS6
        &&[query[(__bridge id)kSecAttrSynchronizable] isEqual:@NO]
#endif
    );
    // Diagnose the Security server independently of the session schema. The
    // probe uses a random service/account and nonce, never a credential, and
    // deletes the item before returning. Separate return-data/attributes
    // queries distinguish keybag/accessibility failure from query-shape bugs.
    if([[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"]){
        NSMutableDictionary *probe=[NSMutableDictionary dictionary];
        UIApplication *app=[UIApplication sharedApplication];
        report[@"protectedDataAvailable"]=@(app.protectedDataAvailable);
        report[@"applicationState"]=@(app.applicationState);
        report[@"mainThread"]=@([NSThread isMainThread]);
        report[@"protectionProbes"]=KeychainProtectionProbes();
        NSString *nonce=NSUUID.UUID.UUIDString;
        NSString *service=[[NSBundle mainBundle].bundleIdentifier stringByAppendingFormat:@".storyteller.keychain.probe.%@",nonce];
        NSString *account=nonce;
        NSData *payload=[nonce dataUsingEncoding:NSUTF8StringEncoding];
        NSDictionary *base=@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
            (__bridge id)kSecAttrService:service,(__bridge id)kSecAttrAccount:account};
        NSMutableDictionary *dataQuery=[base mutableCopy];
        dataQuery[(__bridge id)kSecMatchLimit]=(__bridge id)kSecMatchLimitOne;
        dataQuery[(__bridge id)kSecReturnData]=@YES;
        NSMutableDictionary *attributesQuery=[base mutableCopy];
        attributesQuery[(__bridge id)kSecMatchLimit]=(__bridge id)kSecMatchLimitOne;
        attributesQuery[(__bridge id)kSecReturnAttributes]=@YES;
        NSMutableDictionary *bothQuery=[dataQuery mutableCopy];
        bothQuery[(__bridge id)kSecReturnAttributes]=@YES;
        CFTypeRef value=NULL;
        OSStatus dataBefore=SecItemCopyMatching((__bridge CFDictionaryRef)dataQuery,&value);
        if(value){CFRelease(value);value=NULL;}
        OSStatus attributesBefore=SecItemCopyMatching((__bridge CFDictionaryRef)attributesQuery,&value);
        if(value){CFRelease(value);value=NULL;}
        OSStatus bothBefore=SecItemCopyMatching((__bridge CFDictionaryRef)bothQuery,&value);
        if(value){CFRelease(value);value=NULL;}
        NSDictionary *add=@{(__bridge id)kSecValueData:payload,
            (__bridge id)kSecAttrAccessible:(__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly};
        NSMutableDictionary *addQuery=[base mutableCopy];[addQuery addEntriesFromDictionary:add];
        OSStatus addStatus=SecItemAdd((__bridge CFDictionaryRef)addQuery,NULL);
        OSStatus dataAfter=errSecNotAvailable,attributesAfter=errSecNotAvailable,bothAfter=errSecNotAvailable;
        BOOL roundtrip=NO;
        if(addStatus==errSecSuccess){
            value=NULL;dataAfter=SecItemCopyMatching((__bridge CFDictionaryRef)dataQuery,&value);
            NSData *loaded=value?CFBridgingRelease(value):nil;value=NULL;
            value=NULL;attributesAfter=SecItemCopyMatching((__bridge CFDictionaryRef)attributesQuery,&value);
            NSDictionary *attributes=value?CFBridgingRelease(value):nil;value=NULL;
            value=NULL;bothAfter=SecItemCopyMatching((__bridge CFDictionaryRef)bothQuery,&value);
            NSDictionary *combined=value?CFBridgingRelease(value):nil;value=NULL;
            roundtrip=dataAfter==errSecSuccess&&[loaded isEqual:payload]&&
                attributesAfter==errSecSuccess&&[attributes[(__bridge id)kSecAttrAccessible] isEqual:(__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly]&&
                bothAfter==errSecSuccess&&[combined[(__bridge id)kSecValueData] isEqual:payload];
        }
        OSStatus deleteStatus=SecItemDelete((__bridge CFDictionaryRef)base);
        probe[@"dataQueryBeforeAdd"]=@(dataBefore);probe[@"attributesQueryBeforeAdd"]=@(attributesBefore);
        probe[@"combinedQueryBeforeAdd"]=@(bothBefore);probe[@"addStatus"]=@(addStatus);
        probe[@"dataQueryAfterAdd"]=@(dataAfter);probe[@"attributesQueryAfterAdd"]=@(attributesAfter);
        probe[@"combinedQueryAfterAdd"]=@(bothAfter);probe[@"roundtrip"]=@(roundtrip);
        probe[@"deleteStatus"]=@(deleteStatus);probe[@"nonceOnly"]=@YES;
        report[@"storageProbe"]=probe;
    }
    checks[@"keychainRetryAllowsMissingRecord"]=@(KeychainCanRememberAfterRetry(errSecItemNotFound,nil,identity[@"id"]));
    checks[@"keychainRetryAllowsSameAccount"]=@(KeychainCanRememberAfterRetry(errSecSuccess,record,identity[@"id"]));
    checks[@"keychainRetryRejectsDifferentAccount"]=@(!KeychainCanRememberAfterRetry(errSecSuccess,record,@"fixture-different"));
    checks[@"keychainRetryRejectsUnavailableRecord"]=@(!KeychainCanRememberAfterRetry(errSecInteractionNotAllowed,nil,identity[@"id"])&&
        !KeychainCanRememberAfterRetry(errSecDecode,nil,identity[@"id"]));
    checks[@"sessionOnlySignOutNeverRequiresKeychain"]=@(old.isValid&&[old forgetAndInvalidate]&&!old.isValid);
    old=[[RBStorytellerSession alloc] initWithOrigin:origin token:@"fixture-keychain-token-a" identity:identity];
    // Actual Security.framework mutations are limited to the separate
    // validation bundle and newly generated reserved .invalid origins.
    if(![[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"]){
        report[@"storageExercised"]=@NO;report[@"available"]=@NO;
        report[@"reason"]=@"Storage mutation requires the isolated validation bundle.";
    }else{
        OSStatus status=errSecSuccess;
        NSDictionary *existing=ReadRemembered(origin,&status);
        report[@"initialStatus"]=@(status);
        report[@"storageExercised"]=@YES;
        if(!existing&&status==errSecItemNotFound){
            OSStatus saved=[old remember];
            report[@"saveStatus"]=@(saved);
            if(saved==errSecSuccess){
                report[@"available"]=@YES;
                NSDictionary *loaded=ReadRemembered(origin,&status);
                checks[@"keychainDeviceOnlyRoundTrip"]=@(status==errSecSuccess&&[loaded isEqual:record]);
                OSStatus otherStatus=errSecSuccess;
                checks[@"keychainSeparateOriginNotReadable"]=@(!ReadRemembered(other,&otherStatus)&&otherStatus==errSecItemNotFound);
                OSStatus replaced=[newer remember];
                checks[@"keychainUpdateReadback"]=@(replaced==errSecSuccess&&[ReadRemembered(origin,&status)[@"token"] isEqual:@"fixture-keychain-token-b"]&&status==errSecSuccess);
                BOOL forgottenOld=[old forgetAndInvalidate];
                checks[@"keychainStaleSessionCannotEraseReplacement"]=@(forgottenOld&&!old.isValid&&[ReadRemembered(origin,&status)[@"token"] isEqual:@"fixture-keychain-token-b"]);
                BOOL forgottenNew=[newer forgetAndInvalidate];
                checks[@"keychainSignOutDeletesMatchingSavedSession"]=@(forgottenNew&&!newer.isValid&&!ReadRemembered(origin,&status)&&status==errSecItemNotFound);
            }else{
                report[@"available"]=@NO;
                checks[@"keychainSaveFailureKeepsTemporarySessionUsable"]=@(old.isValid&&[[old authorizationForURL:Endpoint(origin,@"/opds/v2")] isEqual:@"Bearer fixture-keychain-token-a"]);
            }
            OSStatus cleanup=ForgetRemembered(origin,nil,nil);report[@"cleanupStatus"]=@(cleanup);
            OSStatus after=errSecSuccess;NSDictionary *left=ReadRemembered(origin,&after);
            if([report[@"available"] boolValue])checks[@"keychainTestRecordRemoved"]=@(cleanup==errSecSuccess&&!left&&after==errSecItemNotFound);
            else report[@"cleanupConfirmed"]=@(!left&&after==errSecItemNotFound);
        }else{
            report[@"available"]=@NO;
            checks[@"keychainUnavailableLeavesSessionOnlyUsable"]=@([[old authorizationForURL:Endpoint(origin,@"/opds/v2")] isEqual:@"Bearer fixture-keychain-token-a"]);
        }
    }
    [old invalidate];[newer invalidate];
    BOOL ok=YES;for(NSNumber *value in checks.allValues)ok=ok&&value.boolValue;report[@"ok"]=@(ok);
    return report;
}
