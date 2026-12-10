#import <UIKit/UIKit.h>
#import "RBPlaybackBackend.h"
#import "RBListeningPolicy.h"

// Times are seconds on the chapter's source timeline, independent of speed.
// The host owns playback and reading positions; this view only sends actions.
@interface RBPlaybackControls : UIView
@property(nonatomic,copy) void (^playPause)(void);
@property(nonatomic,copy) void (^skipBySeconds)(double seconds);
@property(nonatomic,copy) void (^seekToChapterTime)(double seconds);
@property(nonatomic,copy) void (^chooseRate)(void);
@property(nonatomic,copy) void (^chooseListeningOptions)(void);
@property(nonatomic,copy) void (^resumeReading)(void);
@property(nonatomic,copy) void (^resumeListening)(void);
@property(nonatomic,copy) void (^followChanged)(BOOL following);
@property(nonatomic,copy) void (^expansionChanged)(BOOL expanded);
@property(nonatomic,copy) BOOL (^canAutoCollapse)(void);
- (void)noteInteraction;
- (void)collapseIfIdle;
@property(nonatomic) BOOL expanded;
@property(nonatomic,readonly) UIButton *playButton;
@property(nonatomic,readonly) UIButton *backButton;
@property(nonatomic,readonly) UIButton *forwardButton;
@property(nonatomic,readonly) UIButton *rateButton;
@property(nonatomic,readonly) UIButton *sleepButton;
@property(nonatomic,readonly) UIButton *readingButton;
@property(nonatomic,readonly) UIButton *listeningButton;
@property(nonatomic,readonly) UIButton *followButton;
@property(nonatomic,readonly) UIButton *moreButton;
@property(nonatomic,readonly) UISlider *seekSlider;
@property(nonatomic,readonly) BOOL scrubbing;
+ (CGFloat)heightForWidth:(CGFloat)width;
+ (CGFloat)heightForWidth:(CGFloat)width expanded:(BOOL)expanded;
- (void)applyReadingOptions:(NSDictionary *)options;
- (void)updateSleepMode:(RBSleepMode)mode remaining:(double)seconds rewind:(unsigned)rewind available:(BOOL)available;
- (void)updateState:(RBPlaybackState)state
              time:(double)time
          duration:(double)duration
              rate:(double)rate
         following:(BOOL)following
  readingAvailable:(BOOL)readingAvailable
listeningAvailable:(BOOL)listeningAvailable;
@end

@interface RBPlaybackRateController : UITableViewController
- (instancetype)initWithRate:(double)rate changed:(void(^)(double rate))changed;
@end

NSString *RBPlaybackTimeLabel(double seconds);
NSString *RBPlaybackRateLabel(double rate);
