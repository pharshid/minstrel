#ifndef RB_VALIDATION_MAILBOX_H
#define RB_VALIDATION_MAILBOX_H

#if defined(RB_VALIDATION_MAILBOX) && RB_VALIDATION_MAILBOX
#import <Foundation/Foundation.h>

// End a standalone network measurement only after its report has been saved.
// The regular USB mailbox and the ordinary reader never use this path.
void RBFinishStandaloneMeasurement(void);

typedef void (^RBMailboxTeardown)(NSDictionary *suite, BOOL timedOut, void (^done)(BOOL idle));

// One instance per validation process. All app callbacks run on the main
// thread. The run block receives the bundled suite, never user-supplied flags.
// Automatic and background jobs run in place. Host reads progress during
// background playback. Polling for the final report resumes in foreground.
// Teardown must call done(YES) only after all work writing reports has stopped.
// A timeout or failed teardown requires a new process before another suite.
// An idle warm process publishes "restarting" for a new cold request and
// exits, leaving the request unchanged. The host relaunches without writing
// it again and requires the same request ID and a new process session UUID.
@interface RBValidationMailbox : NSObject
+ (instancetype)startWithIdle:(BOOL (^)(void))idle
                          run:(BOOL (^)(NSDictionary *suite))run
                     teardown:(RBMailboxTeardown)teardown;
- (void)stop;
@end
#endif
#endif
