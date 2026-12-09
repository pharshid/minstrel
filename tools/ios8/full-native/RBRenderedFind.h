#import <UIKit/UIKit.h>
@class RBTextAudit;
BOOL RBVerifyFindHit(NSString *text, NSDictionary *hit);
NSArray *RBFindMatches(NSString *text, NSString *query, NSUInteger limit, NSOperation *token);

@interface RBRenderedFind : UITableViewController <UISearchBarDelegate>
- (void)invalidate;
- (instancetype)initWithPublication:(RBTextAudit *)publication options:(NSDictionary *)options
    current:(NSUInteger)current worker:(dispatch_queue_t)worker select:(void (^)(NSDictionary *hit))select;
@end
