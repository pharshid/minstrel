#import <UIKit/UIKit.h>
@class RBTextAudit,RBStorytellerSession;

// One reader-owned, process-local account and a frozen reader context.
// The caller owns the publication's serial worker and guards against later
// navigation, playback, render-option or binding changes.
@interface RBStorytellerReaderController : UITableViewController
- (instancetype)initWithPublication:(RBTextAudit *)publication
    binding:(NSDictionary *)binding snapshot:(NSDictionary *)snapshot
    options:(NSDictionary *)options worker:(dispatch_queue_t)worker
    account:(RBStorytellerSession *)account
    current:(BOOL (^)(void))current
    sessionChanged:(void (^)(RBStorytellerSession *))sessionChanged
    requiresPull:(BOOL)requiresPull
    pullRequiredChanged:(void (^)(BOOL))pullRequiredChanged
    apply:(BOOL (^)(NSDictionary *result,NSString *chapter,NSDictionary *rendered,BOOL listening))apply;
@end
