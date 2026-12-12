#pragma once
#import <Foundation/Foundation.h>

// The iOS 6 defaults API can report failure for unrelated preference
// domains. Only this app's own domain stores the validation resume keys.
// Require a successful flush, and separately verify the actual values.
static inline BOOL RBFlushValidationDefaults(NSUserDefaults *settings) {
    if([settings synchronize])return YES;
#if defined(RB_VALIDATION_MAILBOX) && defined(RB_IOS6)
    return CFPreferencesSynchronize(kCFPreferencesCurrentApplication,
                                    kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
#else
    return NO;
#endif
}

#ifdef RB_VALIDATION_MAILBOX
NSArray *RBValidationArguments(void);
#else
static inline NSArray *RBValidationArguments(void) {return [NSProcessInfo processInfo].arguments;}
#endif
