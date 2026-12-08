#import <Foundation/Foundation.h>
#import <MediaPlayer/MediaPlayer.h>
@class RBPlaybackSession;

// MediaPlayer adapter. No rendering, archive, or persistence dependencies.
@interface RBMediaControls : NSObject
@property(nonatomic,copy) void (^playRequested)(void);
@property(nonatomic,copy) void (^pauseRequested)(void);
@property(nonatomic,copy) void (^toggleRequested)(void);
@property(nonatomic,copy) void (^skipRequested)(double seconds);
@property(nonatomic,copy) void (^rateRequested)(double rate);
// Optional diagnostic observer; receives commands without claiming input origin.
@property(nonatomic,copy) void (^commandObserved)(NSString *name,MPRemoteCommandEvent *event);
@property(nonatomic,readonly) BOOL registered;
- (void)install;
- (void)publishTitle:(NSString *)title chapter:(NSString *)chapter session:(RBPlaybackSession *)session chapterIndex:(NSUInteger)index chapterCount:(NSUInteger)count;
- (void)clear;
- (MPRemoteCommandHandlerStatus)play:(MPRemoteCommandEvent *)event;
- (MPRemoteCommandHandlerStatus)pause:(MPRemoteCommandEvent *)event;
- (MPRemoteCommandHandlerStatus)toggle:(MPRemoteCommandEvent *)event;
- (MPRemoteCommandHandlerStatus)forward:(MPRemoteCommandEvent *)event;
- (MPRemoteCommandHandlerStatus)backward:(MPRemoteCommandEvent *)event;
- (MPRemoteCommandHandlerStatus)changeRate:(MPRemoteCommandEvent *)event;
@end
