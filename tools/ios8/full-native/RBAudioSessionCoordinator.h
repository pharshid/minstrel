#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

// App-owned activation bookkeeping, shared by every playback backend. This is
// not an OS isActive query; interruptions and media resets invalidate ownership.
// Commands and diagnostics are confined to the main thread.
@interface RBAudioSessionCoordinator : NSObject
+ (BOOL)activatePlayback:(NSError **)error;
+ (void)invalidate;
+ (void)invalidateForNotification:(NSNotification *)notification;
+ (NSDictionary *)diagnostics;
@end
