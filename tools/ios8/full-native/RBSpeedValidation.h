#import <UIKit/UIKit.h>

// Explicit, muted device validation. The caller must stop its normal playback
// before presenting this test controller. It writes fresh run-ID-tagged reports
// to Documents and removes its generated, non-publication tone assets afterward.
void RBRunSpeedValidation(UIViewController *host);
