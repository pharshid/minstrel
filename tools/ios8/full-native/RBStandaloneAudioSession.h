#import <Foundation/Foundation.h>
#import "RBListeningPolicy.h"

extern NSString * const RBStandaloneAudioSessionDidChangeNotification;
// Posted synchronously on the main thread immediately before standalone Play.
// The reader must pause its EPUB backend before this notification returns.
extern NSString * const RBStandaloneAudioSessionWillPlayNotification;

// One application-owned standalone player. Screens never own playback or an
// extracted ABZ lease. All commands, properties and notifications use main.
@interface RBStandaloneAudioSession : NSObject
+ (instancetype)sharedSession;
@property(nonatomic,readonly,copy) NSString *path;
@property(nonatomic,readonly,copy) NSString *resumeKey;
@property(nonatomic,readonly,copy) NSString *title;
@property(nonatomic,readonly,copy) NSString *author;
@property(nonatomic,readonly,copy) NSString *errorMessage;
@property(nonatomic,readonly,copy) NSArray *chapters;
@property(nonatomic,readonly) NSUInteger activeChapter;
@property(nonatomic,readonly) BOOL loading;
@property(nonatomic,readonly) BOOL ready;
@property(nonatomic,readonly) BOOL playing;
@property(nonatomic,readonly) BOOL ownsPlayback;
@property(nonatomic,readonly) BOOL finished;
@property(nonatomic,readonly) double currentTime;
@property(nonatomic,readonly) double duration;
@property(nonatomic) double playbackRate;
@property(nonatomic,readonly,copy) NSDictionary *nowPlayingInfo;
@property(nonatomic,readonly,copy) NSDictionary *diagnostics;
@property(nonatomic,readonly) RBSleepMode sleepMode;
@property(nonatomic,readonly) double sleepRemaining;
- (BOOL)configureSleepMode:(RBSleepMode)mode duration:(double)seconds;

// Loading another item saves/stops the former item. Loading or reopening never
// starts playback. Reopening the exact selected item preserves its live player.
// validateSource must be a thread-safe immutable source-identity check: it runs
// on the metadata worker and before main-thread Play. released runs on main once
// its player AND outstanding metadata loads have released the file; callers may
// use it to enqueue release of an extracted ABZ file lease.
- (void)loadFilePath:(NSString *)path resumeKey:(NSString *)resumeKey validateSource:(BOOL(^)(void))validateSource released:(void(^)(void))released;
- (void)loadRemoteURL:(NSURL *)url title:(NSString *)title;
@property(nonatomic,readonly) BOOL streaming,seekable;
@property(nonatomic,readonly,copy) NSString *streamStatus;
- (void)reload;
- (BOOL)play;
- (void)pause;
- (void)toggle;
- (void)seekTo:(double)seconds;
- (void)skipBy:(double)seconds;
- (void)savePosition;
// Explicit EPUB play uses this before starting its decoder. The selected
// standalone item remains available through Now Playing, paused at its place.
- (void)yieldToOtherPlayback;
- (void)close;
// Completion follows all outstanding metadata work and invocation of the old
// lease's released callback. ABZ can then enqueue extraction on its worker.
- (void)closeWithCompletion:(void(^)(void))completion;
// Production notifications use this same entry point; native tests may provide
// synthetic notifications, which must be reported as synthetic evidence.
- (void)handleAudioNotification:(NSNotification *)notification;
@end
