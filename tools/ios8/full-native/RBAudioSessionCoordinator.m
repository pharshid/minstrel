#import "RBAudioSessionCoordinator.h"

@interface RBAudioSessionCoordinator ()
@property(nonatomic) BOOL ownsActivation;
@property(nonatomic) NSUInteger activationAttempts;
@property(nonatomic) NSUInteger activationSuccesses;
@property(nonatomic) NSUInteger reusedActivations;
@property(nonatomic) NSUInteger invalidations;
@property(nonatomic,strong) NSNotification *lastInvalidatingNotification;
@end

@implementation RBAudioSessionCoordinator
+ (instancetype)shared {
    static RBAudioSessionCoordinator *state;
    static dispatch_once_t once;
    dispatch_once(&once,^{state=[RBAudioSessionCoordinator new];});
    return state;
}
- (instancetype)init {
    if((self=[super init])){
        NSNotificationCenter *center=[NSNotificationCenter defaultCenter];
        [center addObserver:self selector:@selector(interruption:) name:AVAudioSessionInterruptionNotification object:nil];
        [center addObserver:self selector:@selector(mediaReset:) name:AVAudioSessionMediaServicesWereResetNotification object:nil];
    }
    return self;
}
+ (BOOL)activatePlayback:(NSError **)error {
    RBAudioSessionCoordinator *state=[self shared];
    AVAudioSession *session=[AVAudioSession sharedInstance];
    if(![session.category isEqualToString:AVAudioSessionCategoryPlayback]){
        state.ownsActivation=NO;
        if(![session setCategory:AVAudioSessionCategoryPlayback error:error])return NO;
    }
    // Reasserting a nonmixable category/activation at each decoder handoff can
    // invoke background activation policy. Keep a successful app activation
    // across seeks, graph replacements and backend replacements instead.
    if(state.ownsActivation){state.reusedActivations++;return YES;}
    state.activationAttempts++;
    if(![session setActive:YES error:error]){state.ownsActivation=NO;return NO;}
    state.ownsActivation=YES;state.activationSuccesses++;
    return YES;
}
+ (void)invalidate {
    [self invalidateForNotification:nil];
}
+ (void)invalidateForNotification:(NSNotification *)notification {
    RBAudioSessionCoordinator *state=[self shared];
    // Both the coordinator and an active backend receive these notifications.
    // Deduplicate by notification identity so observer order cannot invalidate
    // an activation that the backend has already restored during this event.
    if(notification&&state.lastInvalidatingNotification==notification)return;
    if(notification)state.lastInvalidatingNotification=notification;
    state.ownsActivation=NO;state.invalidations++;
}
+ (NSDictionary *)diagnostics {
    RBAudioSessionCoordinator *state=[self shared];
    return @{@"ownsActivation":@(state.ownsActivation),
             @"activationAttempts":@(state.activationAttempts),
             @"activationSuccesses":@(state.activationSuccesses),
             @"reusedActivations":@(state.reusedActivations),
             @"invalidations":@(state.invalidations)};
}
- (void)interruption:(NSNotification *)note {
    if(![NSThread isMainThread]){dispatch_async(dispatch_get_main_queue(),^{[self interruption:note];});return;}
    if([note.userInfo[AVAudioSessionInterruptionTypeKey] integerValue]==AVAudioSessionInterruptionTypeBegan)
        [[self class] invalidateForNotification:note];
}
- (void)mediaReset:(NSNotification *)note {
    if(![NSThread isMainThread]){dispatch_async(dispatch_get_main_queue(),^{[self mediaReset:note];});return;}
    [[self class] invalidateForNotification:note];
}
@end
