#import "RBStorytellerConnectivity.h"
#import "RBStorytellerLogin.h"
#if defined(RB_VALIDATION_MAILBOX) && RB_VALIDATION_MAILBOX
#import "RBValidationMailbox.h"
extern NSString *const RBStandaloneHealthArgument;
#endif
#import <Security/Security.h>
#import <ifaddrs.h>
#import <net/if.h>
#import <netinet/in.h>
#import <arpa/inet.h>

static NSString *ReportPath(NSString *name){
    return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject stringByAppendingPathComponent:name];
}
static NSArray *WiFiIPv4(void){
    struct ifaddrs *list=NULL;NSMutableArray *addresses=[NSMutableArray array];
    if(getifaddrs(&list)!=0)return addresses;
    for(struct ifaddrs *p=list;p;p=p->ifa_next){
        if(!p->ifa_addr||!p->ifa_name||p->ifa_addr->sa_family!=AF_INET||!(p->ifa_flags&IFF_UP))continue;
        NSString *name=[NSString stringWithUTF8String:p->ifa_name];
        if(![name isEqual:@"en0"])continue;
        uint32_t v=ntohl(((struct sockaddr_in *)p->ifa_addr)->sin_addr.s_addr);
        NSString *value=[NSString stringWithFormat:@"%u.%u.%u.%u",(v>>24)&255,(v>>16)&255,(v>>8)&255,v&255];
        if(![addresses containsObject:value])[addresses addObject:value];
    }
    freeifaddrs(list);return addresses;
}
@interface RBSTConnectivityProbe : NSObject <NSURLSessionDataDelegate,NSURLSessionTaskDelegate>
@property(nonatomic,strong) NSURL *origin;
@property(nonatomic,strong) NSMutableDictionary *report;
@property(nonatomic,strong) UILabel *label;
@property(nonatomic,strong) NSURLSession *session;
@property(nonatomic,strong) NSMutableData *data;
@property(nonatomic,strong) NSData *root;
@property(nonatomic) NSInteger httpStatus;
@property(nonatomic) BOOL scoped,done,trustEvaluated,trustSucceeded,systemHealth;
- (void)start:(BOOL)scoped;
@end
@implementation RBSTConnectivityProbe
- (void)start:(BOOL)scoped {
    self.scoped=scoped;self.done=NO;self.trustEvaluated=NO;self.trustSucceeded=NO;self.httpStatus=0;self.data=[NSMutableData data];
    NSURLSessionConfiguration *config=[NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.HTTPCookieStorage=nil;config.HTTPShouldSetCookies=NO;config.URLCredentialStorage=nil;config.URLCache=nil;
    config.timeoutIntervalForResource=15;
    self.session=[NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:[NSOperationQueue mainQueue]];
    NSURL *url=[NSURL URLWithString:@"/api/health" relativeToURL:self.origin].absoluteURL;
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:10];
    request.HTTPShouldHandleCookies=NO;
    if(self.systemHealth){
        request.allowsCellularAccess=NO;
        [request setValue:@"no-store" forHTTPHeaderField:@"Cache-Control"];
        [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    }
    [[self.session dataTaskWithRequest:request] resume];
}
- (void)finish:(NSError *)error {
    if(self.done)return;self.done=YES;
    id object=self.data.length?[NSJSONSerialization JSONObjectWithData:self.data options:0 error:nil]:nil;
    BOOL healthy=!error&&self.httpStatus==200&&self.data.length>=1&&self.data.length<=4096&&
        [object isKindOfClass:[NSDictionary class]]&&[object[@"status"] isEqual:@"healthy"];
    NSMutableDictionary *phase=[@{@"healthy":@(healthy),@"httpStatus":@(self.httpStatus),@"bytes":@(self.data.length),
        @"explicitAnchorEvaluated":@(self.trustEvaluated),@"explicitAnchorSucceeded":@(self.trustSucceeded)} mutableCopy];
    if(error&&!self.systemHealth){phase[@"errorDomain"]=error.domain;phase[@"errorCode"]=@(error.code);}
    self.report[self.scoped?@"scopedDevelopmentCA":@"normalSystemTrust"]=phase;
    NSURLSession *old=self.session;self.session=nil;[old invalidateAndCancel];
    if(!self.systemHealth&&!self.scoped&&self.root.length){[self start:YES];return;}
    self.report[@"finishedAt"]=[NSDate date];
    BOOL passed=[self.report[@"normalSystemTrust"][@"healthy"] boolValue]||
        (!self.systemHealth&&[self.report[@"scopedDevelopmentCA"][@"healthy"] boolValue]);
    self.report[@"ok"]=passed?@YES:@NO;
    if(![self.report writeToFile:ReportPath(@"native-storyteller-connectivity.plist") atomically:YES]){
        self.label.text=@"Could not save the Storyteller check.";return;
    }
#if defined(RB_VALIDATION_MAILBOX) && RB_VALIDATION_MAILBOX
    if(self.systemHealth)RBFinishStandaloneMeasurement();
#endif
    self.label.text=[self.report[@"normalSystemTrust"][@"healthy"] boolValue]?@"Storyteller HTTPS reachable with normal system trust.":[self.report[@"scopedDevelopmentCA"][@"healthy"] boolValue]?@"HTTPS reachable; development CA verified only for this test.":@"Storyteller connectivity check did not pass.";
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void(^)(NSURLRequest *))completionHandler {
    completionHandler(nil);
    if(session==self.session)[self finish:[NSError errorWithDomain:@"Minstrel.Connectivity" code:1 userInfo:nil]];
}
- (void)challenge:(NSURLAuthenticationChallenge *)challenge session:(NSURLSession *)session completion:(void(^)(NSURLSessionAuthChallengeDisposition,NSURLCredential *))completion {
    if(session!=self.session||self.done||![challenge.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust]){
        completion(NSURLSessionAuthChallengeCancelAuthenticationChallenge,nil);return;
    }
    if(!self.scoped){completion(NSURLSessionAuthChallengePerformDefaultHandling,nil);return;}
    // This path exists only in the isolated diagnostic launch. Evaluate the
    // exact selected host with the explicitly supplied public development CA;
    // never accept arbitrary certificates or change any OS trust setting.
    SecTrustRef trust=challenge.protectionSpace.serverTrust;
    SecCertificateRef root=self.root.length<=8192?SecCertificateCreateWithData(NULL,(__bridge CFDataRef)self.root):NULL;
    SecPolicyRef policy=SecPolicyCreateSSL(YES,(__bridge CFStringRef)self.origin.host);
    self.trustEvaluated=YES;
    SecTrustResultType result=kSecTrustResultInvalid;
    BOOL valid=trust&&root&&policy&&
        [challenge.protectionSpace.host caseInsensitiveCompare:self.origin.host]==NSOrderedSame&&
        SecTrustSetPolicies(trust,policy)==errSecSuccess&&
        SecTrustSetAnchorCertificates(trust,(__bridge CFArrayRef)@[(__bridge id)root])==errSecSuccess&&
        SecTrustSetAnchorCertificatesOnly(trust,YES)==errSecSuccess&&
        SecTrustEvaluate(trust,&result)==errSecSuccess&&
        (result==kSecTrustResultUnspecified||result==kSecTrustResultProceed);
    if(root)CFRelease(root);if(policy)CFRelease(policy);
    self.trustSucceeded=valid;
    completion(valid?NSURLSessionAuthChallengeUseCredential:NSURLSessionAuthChallengeCancelAuthenticationChallenge,valid?[NSURLCredential credentialForTrust:trust]:nil);
}
- (void)URLSession:(NSURLSession *)session didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge completionHandler:(void(^)(NSURLSessionAuthChallengeDisposition,NSURLCredential *))completionHandler {
    [self challenge:challenge session:session completion:completionHandler];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge completionHandler:(void(^)(NSURLSessionAuthChallengeDisposition,NSURLCredential *))completionHandler {
    [self challenge:challenge session:session completion:completionHandler];
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void(^)(NSURLSessionResponseDisposition))completionHandler {
    if(session!=self.session||self.done){completionHandler(NSURLSessionResponseCancel);return;}
    if(![response isKindOfClass:[NSHTTPURLResponse class]]||!RBStorytellerSameOrigin(self.origin,response.URL)||
       ![response.URL.path isEqual:@"/api/health"]||response.expectedContentLength>4096||
       (self.systemHealth&&![response.URL.absoluteString isEqual:[self.origin.absoluteString stringByAppendingString:@"/api/health"]])){
        completionHandler(NSURLSessionResponseCancel);[self finish:[NSError errorWithDomain:@"Minstrel.Connectivity" code:2 userInfo:nil]];return;
    }
    self.httpStatus=[(NSHTTPURLResponse *)response statusCode];completionHandler(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if(session!=self.session||self.done)return;
    if(data.length>4096-self.data.length){[self finish:[NSError errorWithDomain:@"Minstrel.Connectivity" code:3 userInfo:nil]];return;}
    [self.data appendData:data];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if(session==self.session)[self finish:error];
}
@end
BOOL RBRunStorytellerConnectivityIfRequested(UIViewController *controller,NSArray *arguments){
    if(![[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"])return NO;
    BOOL systemHealth=NO;
#if defined(RB_VALIDATION_MAILBOX) && RB_VALIDATION_MAILBOX
    if([arguments containsObject:RBStandaloneHealthArgument]){
        if(arguments.count!=2||![arguments.lastObject isEqual:RBStandaloneHealthArgument])return NO;
        systemHealth=YES;
    }
#endif
    NSString *prefix=@"--verify-storyteller-health=";
    NSString *address=nil;
    for(NSString *arg in arguments)if([arg hasPrefix:prefix])address=[arg substringFromIndex:prefix.length];
    if(!address&&![arguments containsObject:@"--verify-storyteller-network"])return NO;
    UILabel *label=[[UILabel alloc] initWithFrame:CGRectInset(controller.view.bounds,20,20)];
    label.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;label.numberOfLines=0;label.textAlignment=NSTextAlignmentCenter;
    controller.view.backgroundColor=[UIColor whiteColor];[controller.view addSubview:label];label.text=@"Checking isolated Storyteller network access…";
    NSMutableDictionary *report=[@{@"runID":[NSUUID UUID].UUIDString,@"startedAt":[NSDate date],@"trustStoreModified":@NO} mutableCopy];
    if(!systemHealth)report[@"wifiIPv4"]=WiFiIPv4();
    if(!address){
        report[@"ok"]=@YES;report[@"finishedAt"]=[NSDate date];
        [report writeToFile:ReportPath(@"native-storyteller-network.plist") atomically:YES];label.text=@"Wi-Fi diagnostic recorded.";return YES;
    }
    NSURL *origin=RBStorytellerOrigin(address);
    if(!origin){report[@"ok"]=@NO;report[@"reason"]=@"Invalid HTTPS origin";[report writeToFile:ReportPath(@"native-storyteller-connectivity.plist") atomically:YES];label.text=@"Invalid HTTPS origin.";return YES;}
    report[@"origin"]=origin.absoluteString;
    RBSTConnectivityProbe *probe=[RBSTConnectivityProbe new];probe.origin=origin;probe.report=report;probe.label=label;
    // The pinned, standalone iPad check measures the same system trust as
    // the reader. It never opens the optional diagnostic CA or sends a token.
    if(systemHealth){probe.systemHealth=YES;[probe start:NO];return YES;}
    // A public certificate, not a credential. Bounded and only loaded
    // for the isolated validation launch from its private Documents.
    NSString *rootPath=ReportPath(@"Storyteller-Dev-Root.cer");
    NSDictionary *attrs=[[NSFileManager defaultManager] attributesOfItemAtPath:rootPath error:nil];
    if([attrs[NSFileType] isEqual:NSFileTypeRegular]&&[attrs[NSFileSize] unsignedLongLongValue]<=8192)
        probe.root=[NSData dataWithContentsOfFile:rootPath];
    [probe start:NO];return YES;
}
