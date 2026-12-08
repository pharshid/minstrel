#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

// Main-thread playback session. The host supplies archive resources asynchronously.
typedef NS_ENUM(NSInteger,RBPlaybackState) {
    RBPlaybackIdle,RBPlaybackLoading,RBPlaybackPaused,RBPlaybackPlaying,RBPlaybackFinished,RBPlaybackFailed
};
typedef void (^RBAssetCompletion)(NSString *path,NSError *error);
typedef void (^RBAssetLoader)(NSString *member,RBAssetCompletion completion);
@interface RBPlaybackSession : NSObject<AVAudioPlayerDelegate>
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
- (void)openCues:(NSArray *)cues start:(NSUInteger)index offset:(double)offset autoplay:(BOOL)autoplay;
- (void)seekToCue:(NSUInteger)index offset:(double)offset autoplay:(BOOL)autoplay;
- (void)skipBySeconds:(double)seconds;
- (void)play;
- (void)pause;
- (void)stop;
@end
