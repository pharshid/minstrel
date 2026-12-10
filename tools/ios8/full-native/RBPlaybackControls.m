#import "RBPlaybackControls.h"
#import "RBReadingUI.h"
#import "RBReaderStyle.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static double RBControlRate(double rate) {return isfinite(rate)?MAX(0.5,MIN(2,rate)):1;}
NSString *RBPlaybackTimeLabel(double seconds) {
    // Keep malformed metadata from overflowing the integer conversion.
    NSUInteger whole=(NSUInteger)floor(isfinite(seconds)?MAX(0,MIN(359999999,seconds)):0);
    if(whole>=3600)return [NSString stringWithFormat:@"%lu:%02lu:%02lu",(unsigned long)(whole/3600),(unsigned long)((whole/60)%60),(unsigned long)(whole%60)];
    return [NSString stringWithFormat:@"%lu:%02lu",(unsigned long)(whole/60),(unsigned long)(whole%60)];
}
NSString *RBPlaybackRateLabel(double rate) {
    NSString *number=[NSString stringWithFormat:@"%.2f",RBControlRate(rate)];
    while([number hasSuffix:@"0"])number=[number substringToIndex:number.length-1];
    if([number hasSuffix:@"."])number=[number substringToIndex:number.length-1];
    return [number stringByAppendingString:@"×"];
}
static NSString *RBSpokenPlaybackTime(double seconds) {
    NSUInteger whole=(NSUInteger)floor(isfinite(seconds)?MAX(0,MIN(359999999,seconds)):0);
    NSUInteger hours=whole/3600,minutes=(whole/60)%60,remaining=whole%60;
    if(hours)return [NSString stringWithFormat:@"%lu hours, %lu minutes, %lu seconds",(unsigned long)hours,(unsigned long)minutes,(unsigned long)remaining];
    return [NSString stringWithFormat:@"%lu minutes, %lu seconds",(unsigned long)minutes,(unsigned long)remaining];
}

@interface RBChapterSeekSlider : UISlider
@end
@implementation RBChapterSeekSlider
- (void)adjustBy:(float)seconds {
    if(!self.enabled)return;
    float next=MAX(self.minimumValue,MIN(self.maximumValue,self.value+seconds));
    if(next==self.value)return;
    self.value=next;[self sendActionsForControlEvents:UIControlEventValueChanged];
}
- (void)accessibilityIncrement {[self adjustBy:15];}
- (void)accessibilityDecrement {[self adjustBy:-15];}
@end

// Keep the Follow label's geometry independent of UIKit's system-button
// title sizing when captions disable this otherwise selected control.
@interface RBFollowPagesButton : UIButton
@end
@implementation RBFollowPagesButton
- (CGRect)titleRectForContentRect:(CGRect)contentRect {return contentRect;}
@end

@interface RBPlaybackControls ()
@property(nonatomic,readwrite,strong) UIButton *playButton,*backButton,*forwardButton,*rateButton,*sleepButton,*readingButton,*listeningButton,*followButton;
@property(nonatomic,readwrite,strong) UISlider *seekSlider;
@property(nonatomic,strong) UILabel *timeLabel,*durationLabel;
@property(nonatomic,strong) UIView *topRule,*positionRule;
@property(nonatomic,copy) NSDictionary *readingOptions;
@property(nonatomic,readwrite) BOOL scrubbing;
@property(nonatomic) BOOL following;
@property(nonatomic) double sourceTime,sourceDuration;
@end
@implementation RBPlaybackControls
+ (CGFloat)heightForWidth:(CGFloat)width {return width>=700?88:132;}
- (UIButton *)button:(NSString *)title label:(NSString *)label action:(SEL)action {
    UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];
    RBStyleActionButton(button,nil,title,label);
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];[self addSubview:button];return button;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if((self=[super initWithFrame:frame])){
        self.isAccessibilityElement=NO;
        _backButton=[self button:nil label:@"Skip back 15 seconds" action:@selector(back)];
        _playButton=[self button:nil label:@"Play narration" action:@selector(toggle)];
        _forwardButton=[self button:nil label:@"Skip forward 30 seconds" action:@selector(forward)];
        [_backButton setImage:RBReaderIcon(@"skip-back",30) forState:UIControlStateNormal];
        [_forwardButton setImage:RBReaderIcon(@"skip-forward",30) forState:UIControlStateNormal];
        _playButton.layer.cornerRadius=22;_playButton.accessibilityIdentifier=@"reader.play";
        _rateButton=[self button:@"1×" label:@"Playback speed" action:@selector(rate)];
        _sleepButton=[self button:@"Sleep" label:@"Sleep timer and automatic rewind" action:@selector(listeningOptions)];
        _sleepButton.accessibilityHint=@"Sets when narration stops and how far to rewind when resuming.";
        [self updateSleepMode:RBSleepOff remaining:0 rewind:0 available:NO];
        _readingButton=[self button:@"Reading place" label:@"Return to reading position" action:@selector(read)];
        _listeningButton=[self button:@"Resume audio" label:@"Resume listening" action:@selector(listen)];
        _followButton=[[RBFollowPagesButton alloc] initWithFrame:CGRectZero];
        RBStyleActionButton(_followButton,nil,@"Follow pages: On",@"Follow pages with narration");
        [_followButton addTarget:self action:@selector(follow) forControlEvents:UIControlEventTouchUpInside];[self addSubview:_followButton];
        _followButton.titleLabel.font=[UIFont systemFontOfSize:14];_followButton.titleLabel.numberOfLines=1;
        _followButton.titleLabel.adjustsFontSizeToFitWidth=NO;_followButton.titleLabel.textAlignment=NSTextAlignmentCenter;
        _followButton.titleLabel.lineBreakMode=NSLineBreakByTruncatingTail;
        for(UIButton *button in @[_readingButton,_listeningButton]){
            button.titleLabel.numberOfLines=2;button.titleLabel.textAlignment=NSTextAlignmentCenter;
            button.titleLabel.lineBreakMode=NSLineBreakByWordWrapping;button.titleLabel.adjustsFontSizeToFitWidth=NO;
        }
        _readingButton.accessibilityHint=@"Returns to your reading position. Narration keeps its own position.";
        _listeningButton.accessibilityHint=@"Starts playback from your saved listening position and follows the narration.";
        _followButton.accessibilityHint=@"Choose whether narration turns the ordinary book pages. Turning a page yourself stops following. Captions have their own presentation.";
        _rateButton.accessibilityHint=@"Adjust from half speed to double speed while preserving pitch.";
        _seekSlider=[[RBChapterSeekSlider alloc] initWithFrame:CGRectZero];_seekSlider.continuous=YES;
        _seekSlider.isAccessibilityElement=YES;
        _seekSlider.minimumValue=0;_seekSlider.maximumValue=1;
        _seekSlider.accessibilityLabel=@"Position in listening section";
        _seekSlider.accessibilityHint=@"Swipe up or down to seek 15 seconds. Times use the original narration speed.";
        [_seekSlider addTarget:self action:@selector(scrubBegan:) forControlEvents:UIControlEventTouchDown];
        [_seekSlider addTarget:self action:@selector(scrubChanged:) forControlEvents:UIControlEventValueChanged];
        [_seekSlider addTarget:self action:@selector(scrubEnded:) forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside];
        [_seekSlider addTarget:self action:@selector(scrubCancelled:) forControlEvents:UIControlEventTouchCancel];
        [self addSubview:_seekSlider];
        _timeLabel=[UILabel new];_durationLabel=[UILabel new];
        for(UILabel *label in @[_timeLabel,_durationLabel]){label.font=[UIFont systemFontOfSize:13];label.textAlignment=NSTextAlignmentCenter;label.adjustsFontSizeToFitWidth=YES;label.minimumScaleFactor=0.85;label.isAccessibilityElement=NO;[self addSubview:label];}
        _topRule=[UIView new];_positionRule=[UIView new];[self addSubview:_topRule];[self addSubview:_positionRule];
        _topRule.isAccessibilityElement=NO;_positionRule.isAccessibilityElement=NO;
        _followButton.layer.cornerRadius=8;
        [self applyReadingOptions:@{}];
        [self updateState:RBPlaybackIdle time:0 duration:0 rate:1 following:YES readingAvailable:NO listeningAvailable:NO];
    }return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];CGFloat w=MAX(0,self.bounds.size.width),inset=w>=700?12:8,gap=4,usable=MAX(0,w-2*inset);
    NSArray *transport=@[self.backButton,self.playButton,self.forwardButton,self.rateButton,self.sleepButton];
    NSArray *positions=@[self.readingButton,self.listeningButton,self.followButton];
    // The source timeline stays above its transport. Reading and listening
    // destinations form a separate group, without shrinking their tap targets.
    CGFloat positionY=44,positionStart=inset,positionSpace=usable;
    if(w>=700){
        [self.readingButton setTitle:@"Reading place" forState:UIControlStateNormal];
        [self.listeningButton setTitle:@"Resume audio" forState:UIControlStateNormal];
        CGFloat widths[]={48,56,48,52,64};CGFloat x=inset;
        for(NSUInteger i=0;i<transport.count;i++){UIView *view=transport[i];view.frame=CGRectMake(x,44,widths[i],44);x+=widths[i]+gap;}
        positionStart=x+12;positionSpace=MAX(132,w-inset-positionStart);
        self.positionRule.hidden=NO;self.positionRule.frame=CGRectMake(x+5,54,1/[UIScreen mainScreen].scale,24);
    }else{
        // Keep the destination and playback intent explicit even at 320 pt.
        // Two lines fit inside the existing 44-point target without tiny type.
        [self.readingButton setTitle:@"Reading place" forState:UIControlStateNormal];
        [self.listeningButton setTitle:@"Resume audio" forState:UIControlStateNormal];
        CGFloat transportSpace=MAX(0,usable-gap*(transport.count-1));
        for(NSUInteger i=0;i<transport.count;i++){
            CGFloat left=floor(inset+transportSpace*i/transport.count+gap*i),right=floor(inset+transportSpace*(i+1)/transport.count+gap*i);
            UIView *view=transport[i];view.frame=CGRectMake(left,44,right-left,44);
        }
        positionY=88;self.positionRule.hidden=YES;
    }
    CGFloat positionsUsable=MAX(0,positionSpace-gap*(positions.count-1));
    for(NSUInteger i=0;i<positions.count;i++){
        CGFloat left=floor(positionStart+positionsUsable*i/positions.count+gap*i),right=floor(positionStart+positionsUsable*(i+1)/positions.count+gap*i);
        UIView *view=positions[i];view.frame=CGRectMake(left,positionY,right-left,44);
    }
    CGFloat timeWidth=w>=500?70:56;
    self.timeLabel.frame=CGRectMake(inset,0,timeWidth,44);
    self.durationLabel.frame=CGRectMake(w-inset-timeWidth,0,timeWidth,44);
    self.seekSlider.frame=CGRectMake(inset+timeWidth,0,MAX(44,w-2*(inset+timeWidth)),44);
    self.topRule.frame=CGRectMake(inset,0,usable,1/[UIScreen mainScreen].scale);
    [self updateFollowTitle];
    self.accessibilityElements=@[self.seekSlider,self.backButton,self.playButton,self.forwardButton,self.rateButton,self.sleepButton,self.readingButton,self.listeningButton,self.followButton];
}
- (void)updateSleepMode:(RBSleepMode)mode remaining:(double)seconds rewind:(unsigned)rewind available:(BOOL)available {
    self.sleepButton.enabled=available;
    NSString *timerValue=@"Off",*title=@"Sleep";
    if(mode==RBSleepSectionEnd){title=@"End";timerValue=@"End of listening section";}
    else if(mode==RBSleepCountdown){
        unsigned minutes=(unsigned)ceil(MAX(0,MIN(7200,isfinite(seconds)?seconds:0))/60.0);
        title=[NSString stringWithFormat:@"%um",minutes];
        timerValue=[NSString stringWithFormat:@"%u minutes remaining",minutes];
    }
    [self.sleepButton setTitle:title forState:UIControlStateNormal];
    self.sleepButton.accessibilityValue=[NSString stringWithFormat:@"Timer: %@. Automatic rewind: %@.",timerValue,rewind?[NSString stringWithFormat:@"%u seconds",rewind]:@"Off"];
}
- (void)applyReadingOptions:(NSDictionary *)options {
    self.readingOptions=[options copy];self.backgroundColor=RBReadingBackground(options);self.tintColor=RBReaderAccent(options);
    self.timeLabel.textColor=RBReaderSecondary(options);self.durationLabel.textColor=RBReaderSecondary(options);
    self.topRule.backgroundColor=RBReaderSeparator(options);self.positionRule.backgroundColor=RBReaderSeparator(options);
    self.seekSlider.minimumTrackTintColor=RBReaderAccent(options);
    self.seekSlider.maximumTrackTintColor=[options[@"theme"] isEqual:@"night"]?[UIColor colorWithWhite:0.38 alpha:1]:[UIColor colorWithWhite:0.68 alpha:1];
    self.playButton.backgroundColor=RBReaderAccent(options);self.playButton.tintColor=RBReadingBackground(options);
    [self.followButton setTitleColor:RBReaderAccent(options) forState:UIControlStateNormal];
    [self.followButton setTitleColor:[RBReaderAccent(options) colorWithAlphaComponent:0.65] forState:UIControlStateHighlighted];
    [self.followButton setTitleColor:RBReaderSecondary(options) forState:UIControlStateDisabled];
    self.followButton.backgroundColor=self.following?[RBReaderAccent(options) colorWithAlphaComponent:0.12]:[UIColor clearColor];
}
- (void)updateState:(RBPlaybackState)state time:(double)time duration:(double)duration rate:(double)rate following:(BOOL)following readingAvailable:(BOOL)readingAvailable listeningAvailable:(BOOL)listeningAvailable {
    self.sourceDuration=isfinite(duration)?MAX(0,MIN(359999999,duration)):0;
    self.sourceTime=isfinite(time)?MAX(0,MIN(self.sourceDuration,time)):0;
    self.following=following;
    BOOL loading=state==RBPlaybackLoading,playing=state==RBPlaybackPlaying;
    BOOL usableTimeline=(playing||state==RBPlaybackPaused||state==RBPlaybackFinished)&&self.sourceDuration>0;
    self.playButton.enabled=listeningAvailable;
    [self.playButton setImage:RBReaderIcon((loading||playing)?@"pause":@"play",24) forState:UIControlStateNormal];
    self.playButton.alpha=self.playButton.enabled?1:0.35;
    self.playButton.accessibilityLabel=loading?@"Pause pending narration":playing?@"Pause narration":@"Play narration";
    self.playButton.accessibilityValue=loading?@"Loading":playing?@"Playing":state==RBPlaybackPaused?@"Paused":state==RBPlaybackFinished?@"Finished":nil;
    self.backButton.enabled=self.forwardButton.enabled=listeningAvailable&&usableTimeline;
    self.rateButton.enabled=listeningAvailable;
    [self.rateButton setTitle:RBPlaybackRateLabel(rate) forState:UIControlStateNormal];
    self.rateButton.accessibilityValue=[NSString stringWithFormat:@"%.2f times normal speed",RBControlRate(rate)];
    self.readingButton.enabled=readingAvailable;self.listeningButton.enabled=listeningAvailable&&!loading;
    self.followButton.enabled=listeningAvailable;
    [self updateFollowTitle];
    self.followButton.accessibilityValue=following?@"On":@"Off";
    self.followButton.accessibilityTraits=UIAccessibilityTraitButton|(following?UIAccessibilityTraitSelected:0);
    self.followButton.backgroundColor=following?[RBReaderAccent(self.readingOptions) colorWithAlphaComponent:0.12]:[UIColor clearColor];
    BOOL canSeek=listeningAvailable&&usableTimeline;
    if(!canSeek&&self.scrubbing)self.scrubbing=NO;
    self.seekSlider.enabled=canSeek;
    self.seekSlider.maximumValue=(float)(self.sourceDuration>0?self.sourceDuration:1);
    if(!self.scrubbing)self.seekSlider.value=(float)self.sourceTime;
    [self updateTimeLabels];
}
- (void)updateFollowTitle {
    NSString *title=self.bounds.size.width>=700?(self.following?@"Follow pages: On":@"Follow pages: Off"):(self.following?@"Follow: On":@"Follow: Off");
    [self.followButton setTitle:title forState:UIControlStateNormal];
    [self.followButton setTitle:title forState:UIControlStateDisabled];
}
- (void)updateTimeLabels {
    double time=self.scrubbing?self.seekSlider.value:self.sourceTime;
    self.timeLabel.text=RBPlaybackTimeLabel(time);self.durationLabel.text=RBPlaybackTimeLabel(self.sourceDuration);
    self.seekSlider.accessibilityValue=[NSString stringWithFormat:@"%@ of %@",RBSpokenPlaybackTime(time),RBSpokenPlaybackTime(self.sourceDuration)];
}
- (void)toggle {if(self.playPause)self.playPause();}
- (void)back {if(self.skipBySeconds)self.skipBySeconds(-15);}
- (void)forward {if(self.skipBySeconds)self.skipBySeconds(30);}
- (void)rate {if(self.chooseRate)self.chooseRate();}
- (void)listeningOptions {if(self.chooseListeningOptions)self.chooseListeningOptions();}
- (void)read {if(self.resumeReading)self.resumeReading();}
- (void)listen {if(self.resumeListening)self.resumeListening();}
- (void)follow {if(self.followChanged)self.followChanged(!self.following);}
- (void)scrubBegan:(UISlider *)slider {if(slider.enabled)self.scrubbing=YES;}
- (void)scrubChanged:(UISlider *)slider {
    if(!slider.enabled)return;
    if(self.scrubbing){[self updateTimeLabels];return;}
    // Accessibility adjustments don't send touch-down/up events.
    self.sourceTime=MAX(0,MIN(self.sourceDuration,slider.value));[self updateTimeLabels];
    if(self.seekToChapterTime)self.seekToChapterTime(self.sourceTime);
}
- (void)scrubEnded:(UISlider *)slider {
    if(!self.scrubbing)return;
    self.scrubbing=NO;self.sourceTime=MAX(0,MIN(self.sourceDuration,slider.value));[self updateTimeLabels];
    if(slider.enabled&&self.seekToChapterTime)self.seekToChapterTime(self.sourceTime);
}
- (void)scrubCancelled:(UISlider *)slider {
    self.scrubbing=NO;slider.value=(float)self.sourceTime;[self updateTimeLabels];
}
@end

@interface RBPlaybackRateController ()
@property(nonatomic) double playbackRate;
@property(nonatomic,copy) void (^changed)(double);
@end
@implementation RBPlaybackRateController
- (instancetype)initWithRate:(double)rate changed:(void(^)(double))changed {
    if((self=[super initWithStyle:UITableViewStyleGrouped])){_playbackRate=RBControlRate(rate);_changed=[changed copy];self.title=@"Playback speed";}return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];RBStyleTableView(self.tableView);RBStyleNavigationController(self.navigationController);
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(contentSizeChanged:) name:UIContentSizeCategoryDidChangeNotification object:nil];
}
- (void)dealloc {[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (void)contentSizeChanged:(NSNotification *)notification {[self.tableView reloadData];}
- (NSArray *)presets {return @[@0.5,@0.75,@1,@1.25,@1.5,@1.75,@2];}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {return 2;}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {return section==0?1:[self presets].count;}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {return MAX(indexPath.section==0?60:44,ceil([UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight)+20);}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {return section==0?@"Adjust in steps of 0.05×":@"Common speeds";}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section==0?@"Changing speed keeps voices natural and preserves your listening place.":nil;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];RBStyleCell(cell);
    if(indexPath.section==0){
        cell.textLabel.text=RBPlaybackRateLabel(self.playbackRate);cell.selectionStyle=UITableViewCellSelectionStyleNone;
        // UIStepper's standard 29-point height is too small for this reader.
        // Explicit buttons retain the same 0.05 steps with full 44-point targets.
        UIView *adjustment=[[UIView alloc] initWithFrame:CGRectMake(0,0,96,44)];
        for(NSUInteger i=0;i<2;i++){
            UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];button.frame=CGRectMake(i*52,0,44,44);
            RBStyleActionButton(button,nil,i?@"+":@"−",i?@"Increase playback speed":@"Decrease playback speed");
            button.titleLabel.font=[UIFont systemFontOfSize:24];button.layer.cornerRadius=6;button.layer.borderWidth=1/[UIScreen mainScreen].scale;button.layer.borderColor=RBReaderSeparator(nil).CGColor;
            button.enabled=i?self.playbackRate<2:self.playbackRate>0.5;button.accessibilityValue=[NSString stringWithFormat:@"%.2f times normal speed",self.playbackRate];
            button.accessibilityHint=@"Changes speed by 0.05 without moving your listening position.";
            [button addTarget:self action:i?@selector(increaseRate):@selector(decreaseRate) forControlEvents:UIControlEventTouchUpInside];[adjustment addSubview:button];
        }
        cell.accessoryView=adjustment;
    }else{
        double preset=[[self presets][indexPath.row] doubleValue];cell.textLabel.text=RBPlaybackRateLabel(preset);
        cell.accessibilityLabel=[NSString stringWithFormat:@"%.2f times normal speed",preset];
        cell.accessoryType=fabs(self.playbackRate-preset)<0.001?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;
    }return cell;
}
- (void)selectRate:(double)rate {
    self.playbackRate=RBControlRate(round(rate*20)/20);[self.tableView reloadData];if(self.changed)self.changed(self.playbackRate);
}
- (void)decreaseRate {[self selectRate:self.playbackRate-0.05];}
- (void)increaseRate {[self selectRate:self.playbackRate+0.05];}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if(indexPath.section==1)[self selectRate:[[self presets][indexPath.row] doubleValue]];
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
}
- (void)done {[self dismissViewControllerAnimated:YES completion:nil];}
@end
