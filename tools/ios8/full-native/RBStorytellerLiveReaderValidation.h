#import <UIKit/UIKit.h>
@class RBStorytellerSession;
// Only the explicitly launched isolated validation bundle may use this
// handoff. The ordinary reader and its normal database are not replaced.
UIViewController *RBSTMakeLiveReader(void);
BOOL RBSTBeginLiveReaderValidation(UIWindow *window, RBStorytellerSession *account,
    NSString *path, NSDictionary *binding, NSDictionary *locator, NSMutableDictionary *report);
