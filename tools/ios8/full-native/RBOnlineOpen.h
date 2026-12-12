#import <UIKit/UIKit.h>
@class RBStorytellerSession,RBRemotePublication,RBTextAudit;
@interface RBOnlineOpen : UIViewController
@property(nonatomic,strong) RBRemotePublication *preview;
- (instancetype)initWithURL:(NSURL *)url title:(NSString *)title session:(RBStorytellerSession *)session
                     opened:(void(^)(RBTextAudit *publication))opened;
@end
