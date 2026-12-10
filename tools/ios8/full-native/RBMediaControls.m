#import "RBMediaControls.h"
#import "RBPlaybackSession.h"

@implementation RBMediaControls {
    BOOL _registered;
    BOOL _hasItem;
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
    _registered=YES;
    [self setEnabled:NO];
}
- (void)setEnabled:(BOOL)enabled {
    MPRemoteCommandCenter *center=[MPRemoteCommandCenter sharedCommandCenter];
    center.playCommand.enabled=enabled;center.pauseCommand.enabled=enabled;
    center.togglePlayPauseCommand.enabled=enabled;
    center.skipForwardCommand.enabled=enabled;center.skipBackwardCommand.enabled=enabled;
    center.changePlaybackRateCommand.enabled=enabled&&self.rateRequested!=nil;
}
- (void)dealloc {
    if(!_registered)return;
    MPRemoteCommandCenter *c=[MPRemoteCommandCenter sharedCommandCenter];
    for(MPRemoteCommand *command in @[c.playCommand,c.pauseCommand,c.togglePlayPauseCommand,c.skipForwardCommand,c.skipBackwardCommand,c.changePlaybackRateCommand])
        [command removeTarget:self];
}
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
    if(session.state==RBPlaybackLoading)[MPRemoteCommandCenter sharedCommandCenter].pauseCommand.enabled=YES;
    NSDictionary *information=@{
      MPMediaItemPropertyTitle:chapter?:@"Chapter",
      MPMediaItemPropertyAlbumTitle:title?:@"Minstrel",
      MPMediaItemPropertyPlaybackDuration:@(session.chapterDuration),
      MPNowPlayingInfoPropertyElapsedPlaybackTime:@(session.chapterTime),
      MPNowPlayingInfoPropertyPlaybackRate:@(active?session.playbackRate:0.0),
      MPNowPlayingInfoPropertyDefaultPlaybackRate:@(session.playbackRate),
      MPNowPlayingInfoPropertyPlaybackQueueIndex:@(index),
      MPNowPlayingInfoPropertyPlaybackQueueCount:@(count)
    };
    [self sendNowPlayingInfo:information];
}
- (void)observeCommand:(NSString *)name event:(MPRemoteCommandEvent *)event {
    void (^observer)(NSString *,MPRemoteCommandEvent *)=self.commandObserved;if(!observer)return;
    if([NSThread isMainThread])observer(name,event);else dispatch_async(dispatch_get_main_queue(),^{observer(name,event);});
}
- (MPRemoteCommandHandlerStatus)perform:(void(^)(void))action {
    if(!_hasItem||!action)return MPRemoteCommandHandlerStatusCommandFailed;
    if([NSThread isMainThread])action();
    else dispatch_async(dispatch_get_main_queue(),action);
    return MPRemoteCommandHandlerStatusSuccess;
}
- (MPRemoteCommandHandlerStatus)play:(MPRemoteCommandEvent *)event {[self observeCommand:@"play" event:event];return [self perform:self.playRequested];}
- (MPRemoteCommandHandlerStatus)pause:(MPRemoteCommandEvent *)event {[self observeCommand:@"pause" event:event];return [self perform:self.pauseRequested];}
- (MPRemoteCommandHandlerStatus)toggle:(MPRemoteCommandEvent *)event {[self observeCommand:@"toggle" event:event];return [self perform:self.toggleRequested];}
- (MPRemoteCommandHandlerStatus)forward:(MPRemoteCommandEvent *)event {
    [self observeCommand:@"forward" event:event];
    double interval=[event isKindOfClass:[MPSkipIntervalCommandEvent class]]?[(MPSkipIntervalCommandEvent *)event interval]:30;
    void(^handler)(double)=self.skipRequested;
    if(!handler)return MPRemoteCommandHandlerStatusCommandFailed;
    return [self perform:^{handler(interval);}];
}
- (MPRemoteCommandHandlerStatus)backward:(MPRemoteCommandEvent *)event {
    [self observeCommand:@"backward" event:event];
    double interval=[event isKindOfClass:[MPSkipIntervalCommandEvent class]]?[(MPSkipIntervalCommandEvent *)event interval]:15;
    void(^handler)(double)=self.skipRequested;
    if(!handler)return MPRemoteCommandHandlerStatusCommandFailed;
    return [self perform:^{handler(-interval);}];
}
- (MPRemoteCommandHandlerStatus)changeRate:(MPRemoteCommandEvent *)event {
    [self observeCommand:@"changeRate" event:event];
    if(![event isKindOfClass:[MPChangePlaybackRateCommandEvent class]]||!self.rateRequested)return MPRemoteCommandHandlerStatusCommandFailed;
    double rate=[(MPChangePlaybackRateCommandEvent *)event playbackRate];
    if(!isfinite(rate)||rate<0.5||rate>2.0)return MPRemoteCommandHandlerStatusCommandFailed;
    void(^handler)(double)=self.rateRequested;return [self perform:^{handler(rate);}];
}
@end
