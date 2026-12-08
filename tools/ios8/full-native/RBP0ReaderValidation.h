#import <UIKit/UIKit.h>

// Explicit device-only host integration test. The launch must use the isolated
// P0 test database. Actions are invoked programmatically; this is not a test of
// physical rotation, headphone buttons, VoiceOver gestures, or touch delivery.
void RBRunP0ReaderValidation(UIViewController *reader);
