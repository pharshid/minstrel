#import <UIKit/UIKit.h>
@interface RBAudiobooks : UITableViewController
// A supplied resume key is independent of the file's temporary identity.
// validateSource runs before loading/playing; released runs only after player
// and pending metadata loads have stopped needing the selected file.
- (instancetype)initWithFilePath:(NSString *)path resumeKey:(NSString *)resumeKey validateSource:(BOOL(^)(void))validateSource released:(void(^)(void))released;
// The root browser calls this once when it leaves its navigation stack.
@property(nonatomic,copy) void (^closed)(void);
@end
