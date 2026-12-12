#import "RBPlaybackBackend.h"

typedef NS_ENUM(NSInteger,RBPlaybackBackendPreference) {
    RBPlaybackBackendAutomatic=0,
    RBPlaybackBackendAudioPlayer=1,
    RBPlaybackBackendAudioEngine=2
};

// Stable reader-facing facade. Automatic/AudioEngine prefer the scheduler and
// retain AudioPlayer as a recovery path. Set preference before openCues.
@interface RBPlaybackSession : NSObject<RBPlaybackBackend>
@property(nonatomic) RBPlaybackBackendPreference backendPreference;
@property(nonatomic,readonly) NSString *backendName;
@property(nonatomic,readonly) NSDictionary *diagnostics;
@property(nonatomic,readonly) NSSet *protectedResources;
#if !RB_IOS6
@property(nonatomic,readonly) AVAudioPlayerNode *diagnosticPlayerNode;
@property(nonatomic,readonly) AVAudioNode *diagnosticOutputNode;
#endif
@property(nonatomic) double diagnosticTailDrainSeconds;
@property(nonatomic,copy) RBAssetLoader assetLoader;
@property(nonatomic,copy) void (^cueChanged)(NSUInteger index,NSDictionary *cue);
@property(nonatomic,copy) void (^stateChanged)(RBPlaybackState state);
@property(nonatomic,copy) void (^chapterFinished)(void);
@property(nonatomic,copy) void (^failed)(NSError *error);
@property(nonatomic,readonly) RBPlaybackState state;
@property(nonatomic,readonly) NSUInteger cueIndex;
@property(nonatomic,readonly) NSString *resource;
@property(nonatomic,readonly) double time;
@property(nonatomic,readonly) double chapterTime;
@property(nonatomic,readonly) double chapterDuration;
@property(nonatomic,readonly) double lastHandoffSeconds;
@property(nonatomic,readonly) BOOL lastHandoffPrepared;
- (BOOL)prepareResource:(NSString *)resource path:(NSString *)path;
- (BOOL)hasPreparedResource:(NSString *)resource;
- (void)discardPreparation;
@property(nonatomic) BOOL muted;
@property(nonatomic) double playbackRate;
- (void)openCues:(NSArray *)cues start:(NSUInteger)index offset:(double)offset autoplay:(BOOL)autoplay;
- (void)seekToCue:(NSUInteger)index offset:(double)offset autoplay:(BOOL)autoplay;
- (void)skipBySeconds:(double)seconds;
// Resume from a paused/finished position with one source-clock seek.
// Returns NO without a seek if the backend cannot do this safely.
- (BOOL)resumeRewindingBySeconds:(double)seconds;
- (void)play;
- (void)pause;
- (void)stop;
@end
