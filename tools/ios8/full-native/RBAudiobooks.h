#import <UIKit/UIKit.h>
@interface RBAudiobooks : UITableViewController
// Playback and an extracted-file lease are handed to the app-owned session.
// Leaving this screen never stops audio or releases a file still in use.
- (instancetype)initWithFilePath:(NSString *)path resumeKey:(NSString *)resumeKey validateSource:(BOOL(^)(void))validateSource released:(void(^)(void))released;
// A fresh screen for the selected item; it does not reload, seek or autoplay.
+ (instancetype)currentPlayerController;
// The root browser calls this once when it leaves its navigation stack.
@property(nonatomic,copy) void (^closed)(void);
@end
