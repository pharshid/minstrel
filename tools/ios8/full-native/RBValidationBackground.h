#pragma once

#ifdef RB_VALIDATION_MAILBOX
#import <Foundation/Foundation.h>

// Validation app only. Call on the main thread after clearing old reports and
// before constructing the reader. A failure requires a fresh checks process.
@interface RBValidationBackground : NSObject
+ (void)observeSuite:(NSDictionary *)suite;
+ (NSString *)failure;
+ (void)stop;
@end
#endif
