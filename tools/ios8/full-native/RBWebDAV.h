#import <Foundation/Foundation.h>

typedef void (^RBWebDAVCompletion)(NSInteger status,NSData *bytes,NSString *strongETag,NSError *error);

// One outstanding operation per instance. Completion runs on the main queue,
// including cancellation. HTTP statuses are separate from transport failures.
@interface RBWebDAV : NSObject
+ (BOOL)validURL:(NSURL *)url;
- (void)send:(NSString *)method url:(NSURL *)url user:(NSString *)username password:(NSString *)password
        body:(NSData *)body etag:(NSString *)etag completion:(RBWebDAVCompletion)completion;
- (void)cancel;
@end

NSDictionary *RBWebDAVValidation(void);
