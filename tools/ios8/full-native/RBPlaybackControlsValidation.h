#import <UIKit/UIKit.h>
// Device-only UIKit contract checks. Invoke explicitly on the main thread;
// this does not establish physical rotation or real VoiceOver gesture coverage.
NSDictionary *RBValidatePlaybackControls(void);
