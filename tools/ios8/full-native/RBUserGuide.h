#import <UIKit/UIKit.h>

// Present in a new navigation controller or push from the Library.
@interface RBUserGuideController : UITableViewController
// Stable topics include reading, audio, study, appearance, progress and recovery.
+ (UIViewController *)helpForTopic:(NSString *)topic;
@end
