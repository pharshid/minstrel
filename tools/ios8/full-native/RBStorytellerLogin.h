#import <UIKit/UIKit.h>

// Storyteller web-v2.14.23 device authorization. Remembering a verified
// account is explicit and uses a device-only Keychain record per HTTPS origin.
NSURL *RBStorytellerOrigin(NSString *address);
BOOL RBStorytellerSameOrigin(NSURL *origin, NSURL *url);
@interface RBStorytellerSession : NSObject
@property(nonatomic,strong,readonly) NSURL *origin;
@property(nonatomic,copy,readonly) NSString *userID,*username;
@property(nonatomic,readonly,getter=isValid) BOOL valid;
- (NSString *)authorizationForURL:(NSURL *)url;
- (void)invalidate; // in-memory only
- (BOOL)forgetAndInvalidate; // delete matching remembered token and clear memory
@end
@interface RBStorytellerLoginController : UITableViewController
- (instancetype)initWithOrigin:(NSURL *)origin completion:(void (^)(RBStorytellerSession *session))completion;
@end
// Isolated live validation only: ordinary device-code authorization with
// public user-code reporting. Never report the device code or bearer token.
RBStorytellerLoginController *RBStorytellerValidationLogin(NSURL *origin,void (^observe)(NSDictionary *),void (^completion)(RBStorytellerSession *));
NSDictionary *RBStorytellerLoginNativeValidation(void);
NSDictionary *RBStorytellerKeychainNativeValidation(void);

#ifdef RB_VALIDATION_MAILBOX
NSDictionary *RBStorytellerKeychainRestartValidation(BOOL restore);
#endif
