#import "RBMediaControls.h"
#import "RBPlaybackSession.h"

@implementation RBMediaControls {
    BOOL _registered;
    BOOL _hasItem;
}
- (BOOL)registered {return _registered;}
- (void)install {
    if(_registered)return;
    MPRemoteCommandCenter *center=[MPRemoteCommandCenter sharedCommandCenter];
    [center.playCommand addTarget:self action:@selector(play:)];
    [center.pauseCommand addTarget:self action:@selector(pause:)];
    [center.togglePlayPauseCommand addTarget:self action:@selector(toggle:)];
    [center.skipForwardCommand addTarget:self action:@selector(forward:)];
    [center.skipBackwardCommand addTarget:self action:@selector(backward:)];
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
}
- (void)dealloc {
    if(!_registered)return;
    MPRemoteCommandCenter *c=[MPRemoteCommandCenter sharedCommandCenter];
    for(MPRemoteCommand *command in @[c.playCommand,c.pauseCommand,c.togglePlayPauseCommand,c.skipForwardCommand,c.skipBackwardCommand])
        [command removeTarget:self];
}
- (void)clear {
    _hasItem=NO;[self setEnabled:NO];
    [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo=nil;
}
- (void)publishTitle:(NSString *)title chapter:(NSString *)chapter session:(RBPlaybackSession *)session chapterIndex:(NSUInteger)index chapterCount:(NSUInteger)count {
    if(!_registered||!session.chapterDuration)return;
    _hasItem=YES;
    BOOL active=session.state==RBPlaybackPlaying;
    BOOL available=session.state==RBPlaybackPlaying||session.state==RBPlaybackPaused||session.state==RBPlaybackFinished;
    [self setEnabled:available];
    [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo=@{
      MPMediaItemPropertyTitle:chapter?:@"Chapter",
      MPMediaItemPropertyAlbumTitle:title?:@"Minstrel",
      MPMediaItemPropertyPlaybackDuration:@(session.chapterDuration),
      MPNowPlayingInfoPropertyElapsedPlaybackTime:@(session.chapterTime),
      MPNowPlayingInfoPropertyPlaybackRate:@(active?1.0:0.0),
      MPNowPlayingInfoPropertyDefaultPlaybackRate:@1.0,
      MPNowPlayingInfoPropertyPlaybackQueueIndex:@(index),
      MPNowPlayingInfoPropertyPlaybackQueueCount:@(count)
    };
}
- (MPRemoteCommandHandlerStatus)perform:(void(^)(void))action {
    if(!_hasItem||!action)return MPRemoteCommandHandlerStatusCommandFailed;
    if([NSThread isMainThread])action();
    else dispatch_async(dispatch_get_main_queue(),action);
    return MPRemoteCommandHandlerStatusSuccess;
}
- (MPRemoteCommandHandlerStatus)play:(MPRemoteCommandEvent *)event {return [self perform:self.playRequested];}
- (MPRemoteCommandHandlerStatus)pause:(MPRemoteCommandEvent *)event {return [self perform:self.pauseRequested];}
- (MPRemoteCommandHandlerStatus)toggle:(MPRemoteCommandEvent *)event {return [self perform:self.toggleRequested];}
- (MPRemoteCommandHandlerStatus)forward:(MPRemoteCommandEvent *)event {
    double interval=[event isKindOfClass:[MPSkipIntervalCommandEvent class]]?[(MPSkipIntervalCommandEvent *)event interval]:30;
    void(^handler)(double)=self.skipRequested;
    if(!handler)return MPRemoteCommandHandlerStatusCommandFailed;
    return [self perform:^{handler(interval);}];
}
- (MPRemoteCommandHandlerStatus)backward:(MPRemoteCommandEvent *)event {
    double interval=[event isKindOfClass:[MPSkipIntervalCommandEvent class]]?[(MPSkipIntervalCommandEvent *)event interval]:15;
    void(^handler)(double)=self.skipRequested;
    if(!handler)return MPRemoteCommandHandlerStatusCommandFailed;
    return [self perform:^{handler(-interval);}];
}
@end
