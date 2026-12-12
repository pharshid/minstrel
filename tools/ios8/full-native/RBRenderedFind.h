#import <UIKit/UIKit.h>
@class RBTextAudit;
#ifdef RB_VALIDATION_MAILBOX
@class RBRemotePublication;
NSDictionary *RBRemoteFindValidation(RBRemotePublication *book);
#endif
BOOL RBVerifyFindHit(NSString *text, NSDictionary *hit);
NSArray *RBFindMatches(NSString *text, NSString *query, NSUInteger limit, NSOperation *token);

// The cursor is the first unexamined UTF-16 position, ready for another page.
NSArray *RBFindMatchesFrom(NSString *text,NSString *query,NSUInteger limit,NSOperation *token,NSUInteger *cursor);

@interface RBRenderedFind : UITableViewController <UISearchBarDelegate>
- (void)invalidate;
- (instancetype)initWithPublication:(RBTextAudit *)publication options:(NSDictionary *)options
    current:(NSUInteger)current worker:(dispatch_queue_t)worker select:(void (^)(NSDictionary *hit))select;
@end
