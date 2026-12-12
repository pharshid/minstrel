#import <Foundation/Foundation.h>

// Main-thread AVPlayer adapter. Opening a source never starts playback.
// A nil edition key means a position is usable only during this session.
@interface RBRemoteAudioSource : NSObject
@property(nonatomic,readonly,copy) NSURL *URL;
@property(nonatomic,readonly,copy) NSString *editionKey;
@property(nonatomic,readonly) BOOL ready,seekable,buffering;
@property(nonatomic,readonly) double duration,currentTime;
@property(nonatomic,copy) void (^changed)(void);
@property(nonatomic,copy) void (^failed)(NSString *);
@property(nonatomic,copy) void (^ended)(void);
- (instancetype)initWithURL:(NSURL *)url;
- (void)prepare;
- (void)invalidate;
- (BOOL)playAtRate:(double)rate;
- (void)pause;
- (BOOL)seekTo:(double)seconds;
@end
NSDictionary *RBRemoteAudioValidation(void);
