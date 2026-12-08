#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>

// Diagnostic-only observation. startWithReader: is inert unless the process
// has --observe-native-hardware. Records evidence, never a manual-test PASS.
@interface RBHardwareValidationObserver : NSObject
@property(nonatomic,readonly) BOOL active;
@property(nonatomic,readonly) NSString *runID;
@property(nonatomic,readonly) NSString *reportPath;
- (BOOL)startWithReader:(UIViewController *)reader;
// Call before the interface transition and after its anchor-restoring reflow.
- (void)rotationWillChangeToSize:(CGSize)size;
- (void)rotationDidChange;
// A nonnil OS event does not distinguish an accessory from Control Center.
- (void)recordRemoteCommand:(NSString *)name event:(MPRemoteCommandEvent *)event;
// Records a handler invocation and current VoiceOver state, not its gesture origin.
- (void)recordAccessibilityAction:(NSString *)name target:(NSString *)target;
- (void)recordEvent:(NSString *)name details:(NSDictionary *)details;
- (void)finish;
@end
