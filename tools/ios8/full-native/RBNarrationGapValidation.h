#import <UIKit/UIKit.h>

// Explicit device-only check using the synthetic book bundled with Checks.
// Covers starting narration from an untimed page, continuing past sections
// without audio, and unusable timing entries. Audio is silent and muted.
void RBRunNarrationGapValidation(UIViewController *reader);
