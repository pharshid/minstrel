#import "RBPlaybackBackend.h"
// Compatibility implementation retained for unsupported engine formats and
// runtime setup/decoding failures. It keeps the original timer-driven behavior.
@interface RBAudioPlayerBackend : NSObject<RBPlaybackBackend,AVAudioPlayerDelegate>
@property(nonatomic,copy) RBAssetLoader assetLoader;
@property(nonatomic,copy) void (^cueChanged)(NSUInteger index,NSDictionary *cue);
@property(nonatomic,copy) void (^stateChanged)(RBPlaybackState state);
@property(nonatomic,copy) void (^chapterFinished)(void);
@property(nonatomic,copy) void (^failed)(NSError *error);
@property(nonatomic) BOOL muted;
@property(nonatomic) double playbackRate;
@property(nonatomic) double diagnosticTailDrainSeconds;
@end
