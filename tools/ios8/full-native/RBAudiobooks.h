#import <UIKit/UIKit.h>
@interface RBAudiobooks : UITableViewController
// The root browser calls this once when it leaves its navigation stack.
@property(nonatomic,copy) void (^closed)(void);
@end
