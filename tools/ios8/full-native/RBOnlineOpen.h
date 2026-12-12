#import <UIKit/UIKit.h>
@class RBStorytellerSession,RBRemotePublication,RBTextAudit;
@interface RBOnlineOpen : UIViewController
@property(nonatomic,strong) RBRemotePublication *preview;
// Recheck the catalog's exact URL + session snapshot after a queue visit.
// openSaved returns NO if the item disappeared since the snapshot.
@property(nonatomic,copy) NSString *(^offlinePath)(NSURL *url,RBStorytellerSession *session);
@property(nonatomic,copy) BOOL (^openSaved)(NSString *path);
- (instancetype)initWithURL:(NSURL *)url title:(NSString *)title session:(RBStorytellerSession *)session
                     opened:(void(^)(RBTextAudit *publication))opened;
@end
NSDictionary *RBOnlineOpenValidation(void);
