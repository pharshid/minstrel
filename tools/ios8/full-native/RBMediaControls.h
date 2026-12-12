#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>
@class RBPlaybackSession;

// iOS 6 delivers UIEvents to the first responder. iOS 8 delivers commands
// to the shared command center. Both use the same playback owner and actions.
#if RB_IOS6
typedef UIEvent RBRemoteControlEvent;
typedef NS_ENUM(NSInteger,RBRemoteStatus) { RBRemoteSuccess, RBRemoteFailed };
#else
typedef MPRemoteCommandEvent RBRemoteControlEvent;
typedef MPRemoteCommandHandlerStatus RBRemoteStatus;
static const RBRemoteStatus RBRemoteSuccess=MPRemoteCommandHandlerStatusSuccess;
static const RBRemoteStatus RBRemoteFailed=MPRemoteCommandHandlerStatusCommandFailed;
#endif

// MediaPlayer adapter. No rendering, archive, or persistence dependencies.
@interface RBMediaControls : NSObject
@property(nonatomic,copy) void (^playRequested)(void);
@property(nonatomic,copy) void (^pauseRequested)(void);
@property(nonatomic,copy) void (^toggleRequested)(void);
@property(nonatomic,copy) void (^skipRequested)(double seconds);
@property(nonatomic,copy) void (^rateRequested)(double rate);
// Optional diagnostic observer; receives commands without claiming input origin.
@property(nonatomic,copy) void (^commandObserved)(NSString *name,RBRemoteControlEvent *event);
@property(nonatomic,readonly) BOOL registered;
// Exact immutable dictionary most recently assigned to MPNowPlayingInfoCenter.
// This records app publication, not acknowledgement by the system media UI.
@property(nonatomic,readonly,copy) NSDictionary *lastPublishedInfo;
- (void)install;
#if RB_IOS6
- (BOOL)handleRemoteControlEvent:(UIEvent *)event;
#endif
- (void)publishTitle:(NSString *)title chapter:(NSString *)chapter session:(RBPlaybackSession *)session chapterIndex:(NSUInteger)index chapterCount:(NSUInteger)count;
// The same registered command targets serve the selected standalone session.
- (void)publishNowPlayingInfo:(NSDictionary *)information available:(BOOL)available;
- (void)clear;
- (RBRemoteStatus)play:(RBRemoteControlEvent *)event;
- (RBRemoteStatus)pause:(RBRemoteControlEvent *)event;
- (RBRemoteStatus)toggle:(RBRemoteControlEvent *)event;
- (RBRemoteStatus)forward:(RBRemoteControlEvent *)event;
- (RBRemoteStatus)backward:(RBRemoteControlEvent *)event;
- (RBRemoteStatus)changeRate:(RBRemoteControlEvent *)event;
@end
