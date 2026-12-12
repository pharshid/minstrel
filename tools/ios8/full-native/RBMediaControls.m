#import "RBMediaControls.h"
#import "RBPlaybackSession.h"

@implementation RBMediaControls {
    BOOL _registered;
    BOOL _hasItem;
#if RB_IOS6
    BOOL _legacyEnabled;
    BOOL _legacyLoading;
#endif
    NSDictionary *_lastPublishedInfo;
}
- (BOOL)registered {return _registered;}
- (NSDictionary *)lastPublishedInfo {return _lastPublishedInfo;}
- (void)sendNowPlayingInfo:(NSDictionary *)information {
    _lastPublishedInfo=[information copy];
    [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo=_lastPublishedInfo;
}
- (void)install {
    if(_registered)return;
#if RB_IOS6
    [[UIApplication sharedApplication] beginReceivingRemoteControlEvents];
#else
    MPRemoteCommandCenter *center=[MPRemoteCommandCenter sharedCommandCenter];
    [center.playCommand addTarget:self action:@selector(play:)];
    [center.pauseCommand addTarget:self action:@selector(pause:)];
    [center.togglePlayPauseCommand addTarget:self action:@selector(toggle:)];
    [center.skipForwardCommand addTarget:self action:@selector(forward:)];
    [center.skipBackwardCommand addTarget:self action:@selector(backward:)];
    [center.changePlaybackRateCommand addTarget:self action:@selector(changeRate:)];
    center.changePlaybackRateCommand.supportedPlaybackRates=@[@0.5,@0.75,@1.0,@1.25,@1.5,@1.75,@2.0];
    center.skipForwardCommand.preferredIntervals=@[@30];
    center.skipBackwardCommand.preferredIntervals=@[@15];
    center.nextTrackCommand.enabled=NO;center.previousTrackCommand.enabled=NO;
    center.seekForwardCommand.enabled=NO;center.seekBackwardCommand.enabled=NO;
    center.stopCommand.enabled=NO;
#endif
    _registered=YES;
    [self setEnabled:NO];
}
- (void)setEnabled:(BOOL)enabled {
#if RB_IOS6
    _legacyEnabled=enabled;
    _legacyLoading=NO;
#else
    MPRemoteCommandCenter *center=[MPRemoteCommandCenter sharedCommandCenter];
    center.playCommand.enabled=enabled;center.pauseCommand.enabled=enabled;
    center.togglePlayPauseCommand.enabled=enabled;
    center.skipForwardCommand.enabled=enabled;center.skipBackwardCommand.enabled=enabled;
    center.changePlaybackRateCommand.enabled=enabled&&self.rateRequested!=nil;
#endif
}
- (void)dealloc {
    if(!_registered)return;
#if RB_IOS6
    [[UIApplication sharedApplication] endReceivingRemoteControlEvents];
#else
    MPRemoteCommandCenter *c=[MPRemoteCommandCenter sharedCommandCenter];
    for(MPRemoteCommand *command in @[c.playCommand,c.pauseCommand,c.togglePlayPauseCommand,c.skipForwardCommand,c.skipBackwardCommand,c.changePlaybackRateCommand])
        [command removeTarget:self];
#endif
}
#if RB_IOS6
- (BOOL)handleRemoteControlEvent:(UIEvent *)event {
    if(!_registered || !_hasItem || event.type!=UIEventTypeRemoteControl)return NO;
    // Loading only accepts cancellation. A toggle must never start new playback
    // while the prior request is still loading.
    switch(event.subtype){
        case UIEventSubtypeRemoteControlStop:
        case UIEventSubtypeRemoteControlPause:
            return (_legacyEnabled||_legacyLoading) && [self pause:event]==RBRemoteSuccess;
        case UIEventSubtypeRemoteControlTogglePlayPause:
            if(_legacyLoading)return [self pause:event]==RBRemoteSuccess;
            return _legacyEnabled && [self toggle:event]==RBRemoteSuccess;
        case UIEventSubtypeRemoteControlPlay:
            return _legacyEnabled && [self play:event]==RBRemoteSuccess;
        case UIEventSubtypeRemoteControlNextTrack:
            return _legacyEnabled && [self forward:event]==RBRemoteSuccess;
        case UIEventSubtypeRemoteControlPreviousTrack:
            return _legacyEnabled && [self backward:event]==RBRemoteSuccess;
        default:return NO;
    }
}
#endif
- (void)clear {
    _hasItem=NO;[self setEnabled:NO];
    [self sendNowPlayingInfo:nil];
}
- (void)publishNowPlayingInfo:(NSDictionary *)information available:(BOOL)available {
    if(!_registered)return;
    double duration=[information[MPMediaItemPropertyPlaybackDuration] doubleValue];
    if(!information.count||!isfinite(duration)||duration<=0){[self clear];return;}
    _hasItem=available;
    [self setEnabled:available];
    [self sendNowPlayingInfo:information];
}
- (void)publishTitle:(NSString *)title chapter:(NSString *)chapter session:(RBPlaybackSession *)session chapterIndex:(NSUInteger)index chapterCount:(NSUInteger)count {
    if(!_registered||!session.chapterDuration)return;
    _hasItem=YES;
    BOOL active=session.state==RBPlaybackPlaying;
    BOOL available=session.state==RBPlaybackPlaying||session.state==RBPlaybackPaused||session.state==RBPlaybackFinished;
    [self setEnabled:available];
#if RB_IOS6
    _legacyLoading=session.state==RBPlaybackLoading;
#else
    if(session.state==RBPlaybackLoading)[MPRemoteCommandCenter sharedCommandCenter].pauseCommand.enabled=YES;
#endif
    NSDictionary *information=@{
      MPMediaItemPropertyTitle:chapter?:@"Chapter",
      MPMediaItemPropertyAlbumTitle:title?:@"Minstrel",
      MPMediaItemPropertyPlaybackDuration:@(session.chapterDuration),
      MPNowPlayingInfoPropertyElapsedPlaybackTime:@(session.chapterTime),
      MPNowPlayingInfoPropertyPlaybackRate:@(active?session.playbackRate:0.0),
#if !RB_IOS6
      MPNowPlayingInfoPropertyDefaultPlaybackRate:@(session.playbackRate),
#endif
      MPNowPlayingInfoPropertyPlaybackQueueIndex:@(index),
      MPNowPlayingInfoPropertyPlaybackQueueCount:@(count)
    };
    [self sendNowPlayingInfo:information];
}
- (void)observeCommand:(NSString *)name event:(RBRemoteControlEvent *)event {
    void (^observer)(NSString *,RBRemoteControlEvent *)=self.commandObserved;if(!observer)return;
    if([NSThread isMainThread])observer(name,event);else dispatch_async(dispatch_get_main_queue(),^{observer(name,event);});
}
- (RBRemoteStatus)perform:(void(^)(void))action {
    if(!_hasItem||!action)return RBRemoteFailed;
    if([NSThread isMainThread])action();
    else dispatch_async(dispatch_get_main_queue(),action);
    return RBRemoteSuccess;
}
- (RBRemoteStatus)play:(RBRemoteControlEvent *)event {[self observeCommand:@"play" event:event];return [self perform:self.playRequested];}
- (RBRemoteStatus)pause:(RBRemoteControlEvent *)event {[self observeCommand:@"pause" event:event];return [self perform:self.pauseRequested];}
- (RBRemoteStatus)toggle:(RBRemoteControlEvent *)event {[self observeCommand:@"toggle" event:event];return [self perform:self.toggleRequested];}
- (RBRemoteStatus)forward:(RBRemoteControlEvent *)event {
    [self observeCommand:@"forward" event:event];
    double interval=30;
#if !RB_IOS6
    if([event isKindOfClass:[MPSkipIntervalCommandEvent class]])interval=[(MPSkipIntervalCommandEvent *)event interval];
#endif
    void(^handler)(double)=self.skipRequested;
    if(!handler)return RBRemoteFailed;
    return [self perform:^{handler(interval);}];
}
- (RBRemoteStatus)backward:(RBRemoteControlEvent *)event {
    [self observeCommand:@"backward" event:event];
    double interval=15;
#if !RB_IOS6
    if([event isKindOfClass:[MPSkipIntervalCommandEvent class]])interval=[(MPSkipIntervalCommandEvent *)event interval];
#endif
    void(^handler)(double)=self.skipRequested;
    if(!handler)return RBRemoteFailed;
    return [self perform:^{handler(-interval);}];
}
- (RBRemoteStatus)changeRate:(RBRemoteControlEvent *)event {
    [self observeCommand:@"changeRate" event:event];
#if RB_IOS6
    return RBRemoteFailed; // iOS 6 has no remote rate event. The on-screen control still works.
#else
    if(![event isKindOfClass:[MPChangePlaybackRateCommandEvent class]]||!self.rateRequested)return RBRemoteFailed;
    double rate=[(MPChangePlaybackRateCommandEvent *)event playbackRate];
    if(!isfinite(rate)||rate<0.5||rate>2.0)return RBRemoteFailed;
    void(^handler)(double)=self.rateRequested;return [self perform:^{handler(rate);}];
#endif
}
@end
