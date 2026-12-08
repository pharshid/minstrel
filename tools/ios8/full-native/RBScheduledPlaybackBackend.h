#import "RBPlaybackBackend.h"
// iOS 8 AVAudioEngine scheduler. Source and chapter positions are integer frames;
// the player's rendered sample clock is the only playback-position authority.
@interface RBScheduledPlaybackBackend : NSObject<RBPlaybackBackend>
@property(nonatomic,copy) RBAssetLoader assetLoader;
@property(nonatomic,copy) void (^cueChanged)(NSUInteger index,NSDictionary *cue);
@property(nonatomic,copy) void (^stateChanged)(RBPlaybackState state);
@property(nonatomic,copy) void (^chapterFinished)(void);
@property(nonatomic,copy) void (^failed)(NSError *error);
@property(nonatomic) BOOL muted;
@property(nonatomic) double playbackRate;
@property(nonatomic) double diagnosticTailDrainSeconds;
@end
