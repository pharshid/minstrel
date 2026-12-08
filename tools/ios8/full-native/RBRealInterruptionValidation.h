#import <UIKit/UIKit.h>

// Explicit device-only validation of notifications caused by a separate app.
// This validator never posts AVAudioSession interruption notifications.
void RBRunRealInterruptionValidation(UIViewController *reader);
