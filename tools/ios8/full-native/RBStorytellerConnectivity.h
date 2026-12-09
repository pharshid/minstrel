#import <UIKit/UIKit.h>
// Validation-bundle-only diagnostics. Normal application launches never use
// a custom anchor or collect network interface addresses.
BOOL RBRunStorytellerConnectivityIfRequested(UIViewController *controller,NSArray *arguments);
