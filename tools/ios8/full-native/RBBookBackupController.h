#import <UIKit/UIKit.h>

@interface RBBookBackupController : UITableViewController
@property(nonatomic,copy) void (^restored)(void);
@end

// Round-trip a validation fixture in an isolated temporary directory.
BOOL RBValidateBookBackup(NSString *fixture);
