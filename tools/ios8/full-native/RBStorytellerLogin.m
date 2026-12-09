#import "RBStorytellerLogin.h"
#import "RBOPDSCatalog.h"
#import <math.h>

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
@interface RBStorytellerSession ()
@property(nonatomic,strong,readwrite) NSURL *origin;
@property(nonatomic,copy,readwrite) NSString *userID,*username;
@property(nonatomic,copy) NSString *token;
- (instancetype)initWithOrigin:(NSURL *)origin token:(NSString *)token identity:(NSDictionary *)identity;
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
    [super viewDidLoad];self.title=@"Storyteller Sign In";self.tableView.rowHeight=82;
    self.status=@"Preparing device authorization…";
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if(!self.started){self.started=YES;[self begin];}
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if(self.isMovingFromParentViewController||self.isBeingDismissed||self.navigationController.isBeingDismissed){
        self.closed=YES;[self.request cancel];self.request=nil;self.authorization=nil;
        [self.approvedSession invalidate];self.approvedSession=nil;self.completion=nil;
    }
}
- (void)dealloc {[self.request cancel];[self.approvedSession invalidate];}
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
- (void)begin {
    self.authorization=nil;[self.approvedSession invalidate];self.approvedSession=nil;
    [self setMessage:@"Requesting a device code…"];
    __weak RBStorytellerLoginController *weakSelf=self;
    [self requestPath:@"/api/v2/device/start" method:@"POST" body:nil token:nil completion:^(NSInteger status,NSDictionary *json,NSError *error){
        RBStorytellerLoginController *owner=weakSelf;if(!owner)return;
        NSDictionary *auth=status==200&&!error?DeviceAuthorization(json,owner.origin):nil;
        if(!auth){[owner setMessage:error.localizedDescription?:@"Could not start device authorization. Check the server address and onboarding."];return;}
        owner.authorization=auth;owner.interval=[auth[@"interval"] doubleValue];
        double now=[NSProcessInfo processInfo].systemUptime;
        owner.deadline=now+[auth[@"expires"] doubleValue];owner.nextPoll=now+owner.interval;
        [owner setMessage:@"Open the approval page on a browser, sign in to your account, and enter the displayed code. Then return and check approval."];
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
- (void)completeLogin {
    if(self.request||!self.approvedSession.isValid||self.closed)return;
    RBStorytellerSession *session=self.approvedSession;self.approvedSession=nil;self.authorization=nil;
    void(^completion)(RBStorytellerSession *)=self.completion;self.completion=nil;self.closed=YES;
    if(completion)completion(session);
}
- (NSArray *)rows {
    NSMutableArray *rows=[NSMutableArray arrayWithArray:@[@{@"title":@"Server",@"detail":self.origin.absoluteString?:@"",@"action":@0},
        @{@"title":@"Sign-in status",@"detail":self.status?:@"",@"action":@0}]];
    if(self.approvedSession.isValid)[rows addObject:@{@"title":@"Continue to catalog",@"detail":self.approvedSession.username,@"action":@4}];
    else if(self.authorization){
        [rows addObject:@{@"title":@"Approval code",@"detail":self.authorization[@"userCode"],@"action":@0}];
        [rows addObject:@{@"title":@"Open approval page",@"detail":[self.authorization[@"verification"] absoluteString],@"action":@1}];
        [rows addObject:@{@"title":@"Check approval",@"detail":@"After approving in your browser",@"action":@2}];
        [rows addObject:@{@"title":@"Request new code",@"detail":@"Abandon the previous device code",@"action":@3}];
    }else if(!self.request)[rows addObject:@{@"title":@"Request new code",@"detail":@"Retry device authorization",@"action":@3}];
    return rows;
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {return self.rows.count;}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {return indexPath.row==1?150:82;}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    NSDictionary *row=self.rows[indexPath.row];BOOL actionable=[row[@"action"] intValue]!=0&&!self.request;
    cell.textLabel.text=row[@"title"];cell.detailTextLabel.text=row[@"detail"];cell.detailTextLabel.numberOfLines=0;cell.textLabel.numberOfLines=2;
    cell.selectionStyle=actionable?UITableViewCellSelectionStyleDefault:UITableViewCellSelectionStyleNone;
    cell.accessoryType=actionable?UITableViewCellAccessoryDisclosureIndicator:UITableViewCellAccessoryNone;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];if(self.request||self.closed)return;
    NSInteger action=[self.rows[indexPath.row][@"action"] integerValue];
    if(action==1){
        NSURL *url=self.authorization[@"verification"];
        if(RBStorytellerSameOrigin(self.origin,url))[[UIApplication sharedApplication] openURL:url];
    }else if(action==2)[self checkApproval];else if(action==3)[self begin];else if(action==4)[self completeLogin];
}
@end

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
