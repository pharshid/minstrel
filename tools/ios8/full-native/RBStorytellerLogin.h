#import <UIKit/UIKit.h>

// Storyteller web-v2.14.23 device authorization. The account session lives only
// in the current catalog navigation stack; no password or token is persisted.
NSURL *RBStorytellerOrigin(NSString *address);
BOOL RBStorytellerSameOrigin(NSURL *origin, NSURL *url);
@interface RBStorytellerSession : NSObject
@property(nonatomic,strong,readonly) NSURL *origin;
@property(nonatomic,copy,readonly) NSString *userID,*username;
@property(nonatomic,readonly,getter=isValid) BOOL valid;
- (NSString *)authorizationForURL:(NSURL *)url;
- (void)invalidate;
@end
@interface RBStorytellerLoginController : UITableViewController
- (instancetype)initWithOrigin:(NSURL *)origin completion:(void (^)(RBStorytellerSession *session))completion;
@end
NSDictionary *RBStorytellerLoginNativeValidation(void);
