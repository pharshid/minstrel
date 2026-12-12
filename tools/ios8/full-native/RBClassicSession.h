#ifndef RB_CLASSIC_SESSION_H
#define RB_CLASSIC_SESSION_H

#if defined(RB_IOS6)
#import <Foundation/Foundation.h>

// Minimal foreground-only transport for the reader's serial OPDS/Storyteller
// delegates. Include after UIKit/Foundation in the iOS 6 build only.
@class RBClassicSession, RBClassicTask;
typedef NS_ENUM(NSInteger, RBClassicResponseDisposition) {
    RBClassicResponseCancel, RBClassicResponseAllow
};
typedef NS_ENUM(NSInteger, RBClassicAuthDisposition) {
    RBClassicAuthUseCredential, RBClassicAuthDefault, RBClassicAuthCancel
};

@protocol RBClassicTaskDelegate <NSObject>
- (void)URLSession:(RBClassicSession *)session task:(RBClassicTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))completion;
- (void)URLSession:(RBClassicSession *)session task:(RBClassicTask *)task
    didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(RBClassicAuthDisposition, NSURLCredential *))completion;
- (void)URLSession:(RBClassicSession *)session task:(RBClassicTask *)task didCompleteWithError:(NSError *)error;
@end

@protocol RBClassicDataDelegate <RBClassicTaskDelegate>
- (void)URLSession:(RBClassicSession *)session dataTask:(RBClassicTask *)task
    didReceiveResponse:(NSURLResponse *)response
    completionHandler:(void (^)(RBClassicResponseDisposition))completion;
- (void)URLSession:(RBClassicSession *)session dataTask:(RBClassicTask *)task didReceiveData:(NSData *)data;
@end

@interface RBClassicConfiguration : NSObject
@property(nonatomic,strong) NSHTTPCookieStorage *HTTPCookieStorage;
@property(nonatomic,strong) NSURLCredentialStorage *URLCredentialStorage;
@property(nonatomic,strong) NSURLCache *URLCache;
@property(nonatomic) BOOL HTTPShouldSetCookies;
@property(nonatomic) NSTimeInterval timeoutIntervalForResource;
+ (instancetype)ephemeralSessionConfiguration;
@end

@interface RBClassicSession : NSObject
+ (instancetype)sessionWithConfiguration:(RBClassicConfiguration *)configuration
                                delegate:(id<RBClassicDataDelegate>)delegate
                           delegateQueue:(NSOperationQueue *)queue;
- (RBClassicTask *)dataTaskWithRequest:(NSURLRequest *)request;
- (void)invalidateAndCancel;
@end

@interface RBClassicTask : NSObject
- (void)resume;
- (void)cancel;
@end

// Only the HTTPS origin, raw read-aloud endpoint and file-link fragment
// operations used by this reader are supported.
@interface RBClassicURLComponents : NSObject
@property(nonatomic,copy) NSString *scheme, *host, *fragment;
@property(nonatomic,copy) NSNumber *port;
@property(nonatomic,readonly) NSString *percentEncodedPath, *percentEncodedQuery;
@property(nonatomic,readonly) NSURL *URL;
+ (instancetype)componentsWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolve;
@end

#define NSURLComponents RBClassicURLComponents
#define NSURLSessionConfiguration RBClassicConfiguration
#define NSURLSession RBClassicSession
#define NSURLSessionDataTask RBClassicTask
#define NSURLSessionTask RBClassicTask
#define NSURLSessionDataDelegate RBClassicDataDelegate
#define NSURLSessionTaskDelegate RBClassicTaskDelegate
#define NSURLSessionResponseDisposition RBClassicResponseDisposition
#define NSURLSessionResponseAllow RBClassicResponseAllow
#define NSURLSessionResponseCancel RBClassicResponseCancel
#define NSURLSessionAuthChallengeDisposition RBClassicAuthDisposition
#define NSURLSessionAuthChallengeUseCredential RBClassicAuthUseCredential
#define NSURLSessionAuthChallengePerformDefaultHandling RBClassicAuthDefault
#define NSURLSessionAuthChallengeCancelAuthenticationChallenge RBClassicAuthCancel
#endif
#endif
