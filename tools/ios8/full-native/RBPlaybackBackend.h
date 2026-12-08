#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

// All commands, callbacks and property reads are confined to the main thread.
typedef NS_ENUM(NSInteger,RBPlaybackState) {
    RBPlaybackIdle,RBPlaybackLoading,RBPlaybackPaused,RBPlaybackPlaying,RBPlaybackFinished,RBPlaybackFailed
};
typedef void (^RBAssetCompletion)(NSString *path,NSError *error);
typedef void (^RBAssetLoader)(NSString *member,RBAssetCompletion completion);

// Cues carry publication resource names and source seconds. A backend owns its
// decoder/clock; the host owns archive extraction, publication navigation and UI.
@protocol RBPlaybackBackend <NSObject>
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
@property(nonatomic,readonly) NSString *backendName;
@property(nonatomic,readonly) NSDictionary *diagnostics;
// Archive members still held by queued/current/standby decoders. Snapshot this
// on the main thread before extraction or prefetch; never evict these files.
@property(nonatomic,readonly) NSSet *protectedResources;
// Test instrumentation only. Remove an installed tap before seek/reset/stop.
// It is nil for the compatibility backend and until an engine graph is built.
@property(nonatomic,readonly) AVAudioPlayerNode *diagnosticPlayerNode;
// Optional tap-delivery drain for measurement only; default0, clamped to0...1s.
// Production uses the output route's reported presentation/buffer latency.
@property(nonatomic) double diagnosticTailDrainSeconds;
@property(nonatomic) BOOL muted;
- (BOOL)prepareResource:(NSString *)resource path:(NSString *)path;
- (BOOL)hasPreparedResource:(NSString *)resource;
- (void)discardPreparation;
- (void)openCues:(NSArray *)cues start:(NSUInteger)index offset:(double)offset autoplay:(BOOL)autoplay;
- (void)seekToCue:(NSUInteger)index offset:(double)offset autoplay:(BOOL)autoplay;
- (void)skipBySeconds:(double)seconds;
- (void)play;
- (void)pause;
- (void)stop;
@end
