#import "RBPlaybackControls.h"
#import "RBReadingUI.h"
#import "RBReaderStyle.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static double RBControlRate(double rate) {return isfinite(rate)?MAX(0.5,MIN(2,rate)):1;}
NSString *RBPlaybackTimeLabel(double seconds) {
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

@interface RBPlaybackControls ()
@property(nonatomic,readwrite,strong) UIButton *playButton,*backButton,*forwardButton,*rateButton,*sleepButton,*followButton;
@property(nonatomic,readwrite,strong) UISlider *seekSlider;
@property(nonatomic,strong) UILabel *timeLabel,*durationLabel;
@property(nonatomic,strong) UIView *topRule;
@property(nonatomic,copy) NSDictionary *readingOptions;
@property(nonatomic,readwrite) BOOL scrubbing;
@property(nonatomic) BOOL following,showsPause;
@property(nonatomic,copy) NSString *sleepTitle;
@property(nonatomic) double sourceTime,sourceDuration;
@end
@implementation RBPlaybackControls
+ (CGFloat)heightForWidth:(CGFloat)width {return width>=700?48:88;}
- (UIButton *)button:(NSString *)title label:(NSString *)label action:(SEL)action {
    UIButton *button=[UIButton buttonWithType:UIButtonTypeCustom];
    RBStyleActionButton(button,nil,title,label);
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];[self addSubview:button];return button;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if((self=[super initWithFrame:frame])){
        self.isAccessibilityElement=NO;
        _backButton=[self button:nil label:@"Skip back 15 seconds" action:@selector(back)];
        _playButton=[self button:nil label:@"Play narration" action:@selector(toggle)];
        _forwardButton=[self button:nil label:@"Skip forward 30 seconds" action:@selector(forward)];
        _playButton.layer.cornerRadius=22;_playButton.accessibilityIdentifier=@"reader.play";
        _rateButton=[self button:@"1×" label:@"Playback speed" action:@selector(rate)];
        _sleepButton=[self button:nil label:@"Sleep timer and automatic rewind" action:@selector(listeningOptions)];
        _sleepButton.accessibilityHint=@"Choose a countdown, stop at the end of the listening section, or adjust automatic rewind.";
        [self updateSleepMode:RBSleepOff remaining:0 rewind:0 available:NO];
        _followButton=[self button:nil label:@"Follow text with narration" action:@selector(follow)];
        _seekSlider=[[RBChapterSeekSlider alloc] initWithFrame:CGRectZero];_seekSlider.continuous=YES;
        _seekSlider.isAccessibilityElement=YES;_seekSlider.minimumValue=0;_seekSlider.maximumValue=1;
        _seekSlider.accessibilityLabel=@"Position in listening section";
        _seekSlider.accessibilityHint=@"Swipe up or down to seek 15 seconds. Times use the original narration speed.";
        [_seekSlider addTarget:self action:@selector(scrubBegan:) forControlEvents:UIControlEventTouchDown];
        [_seekSlider addTarget:self action:@selector(scrubChanged:) forControlEvents:UIControlEventValueChanged];
        [_seekSlider addTarget:self action:@selector(scrubEnded:) forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside];
        [_seekSlider addTarget:self action:@selector(scrubCancelled:) forControlEvents:UIControlEventTouchCancel];
        [self addSubview:_seekSlider];
        _timeLabel=[UILabel new];_durationLabel=[UILabel new];
        for(UILabel *label in @[_timeLabel,_durationLabel]){label.backgroundColor=[UIColor clearColor];label.font=[UIFont systemFontOfSize:13];label.textAlignment=NSTextAlignmentCenter;label.adjustsFontSizeToFitWidth=YES;label.minimumScaleFactor=0.85;label.isAccessibilityElement=NO;[self addSubview:label];}
        _topRule=[UIView new];[self addSubview:_topRule];_topRule.isAccessibilityElement=NO;
        [self applyReadingOptions:@{}];
        [self updateState:RBPlaybackIdle time:0 duration:0 rate:1 following:YES listeningAvailable:NO];
    }return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    // An active timer shows its remaining time beside the moon.
    CGFloat w=MAX(0,self.bounds.size.width),gap=4,sleepWidth=self.sleepTitle?76:44;
    self.topRule.frame=CGRectMake(8,0,MAX(0,w-16),1/[UIScreen mainScreen].scale);
    if(w>=700){
        CGFloat inset=12,x=inset,y=2,timeWidth=50;
        self.playButton.frame=CGRectMake(x,y,44,44);x+=48;
        self.backButton.frame=CGRectMake(x,y,44,44);x+=48;
        self.timeLabel.frame=CGRectMake(x,y,timeWidth,44);x+=timeWidth+gap;
        CGFloat sliderWidth=MAX(44,w-inset-x-gap-50-gap-44-gap-48-gap-sleepWidth-gap-44);
        self.seekSlider.frame=CGRectMake(x,y,sliderWidth,44);x+=sliderWidth+gap;
        self.durationLabel.frame=CGRectMake(x,y,50,44);x+=54;
        self.forwardButton.frame=CGRectMake(x,y,44,44);x+=48;
        self.rateButton.frame=CGRectMake(x,y,48,44);x+=52;
        self.sleepButton.frame=CGRectMake(x,y,sleepWidth,44);x+=sleepWidth+gap;
        self.followButton.frame=CGRectMake(x,y,44,44);
        self.accessibilityElements=@[self.playButton,self.backButton,self.seekSlider,self.forwardButton,self.rateButton,self.sleepButton,self.followButton];
    }else{
        // Two compact rows preserve 44-point targets even on a 320-point screen.
        CGFloat groupWidth=5*44+4*gap,x=(w-groupWidth)/2,y=44;
        self.backButton.frame=CGRectMake(x,y,44,44);x+=48;
        self.playButton.frame=CGRectMake(x,y,44,44);x+=48;
        self.forwardButton.frame=CGRectMake(x,y,44,44);x+=48;
        self.rateButton.frame=CGRectMake(x,y,44,44);x+=48;
        self.followButton.frame=CGRectMake(x,y,44,44);
        CGFloat inset=8,bottomX=inset,timeWidth=48;
        self.timeLabel.frame=CGRectMake(bottomX,0,timeWidth,44);bottomX+=timeWidth+gap;
        CGFloat sliderWidth=MAX(44,w-2*inset-(48+48+sleepWidth+3*gap));
        self.seekSlider.frame=CGRectMake(bottomX,0,sliderWidth,44);bottomX+=sliderWidth+gap;
        self.durationLabel.frame=CGRectMake(bottomX,0,48,44);bottomX+=52;
        self.sleepButton.frame=CGRectMake(bottomX,0,sleepWidth,44);
        self.accessibilityElements=@[self.seekSlider,self.sleepButton,self.backButton,self.playButton,self.forwardButton,self.rateButton,self.followButton];
    }
}
- (void)updateSleepMode:(RBSleepMode)mode remaining:(double)seconds rewind:(unsigned)rewind available:(BOOL)available {
    self.sleepButton.enabled=available;
    NSString *timerValue=@"Off",*title=nil;
    if(mode==RBSleepSectionEnd){title=@"End";timerValue=@"End of listening section";}
    else if(mode==RBSleepCountdown){
        unsigned minutes=(unsigned)ceil(MAX(0,MIN(7200,isfinite(seconds)?seconds:0))/60.0);
        title=[NSString stringWithFormat:@"%um",minutes];timerValue=[NSString stringWithFormat:@"%u minutes remaining",minutes];
    }
    if(title!=self.sleepTitle&&![title isEqual:self.sleepTitle]){
        self.sleepTitle=title;[self styleSleepButton];[self setNeedsLayout];
    }
    self.sleepButton.accessibilityValue=[NSString stringWithFormat:@"Timer: %@. Automatic rewind: %@.",timerValue,rewind?[NSString stringWithFormat:@"%u seconds",rewind]:@"Off"];
}
- (void)styleSleepButton {
    UIButton *button=self.sleepButton;BOOL active=self.sleepTitle!=nil;
    [button setImage:RBReaderIconForOptions(active?@"sleep-on":@"sleep",24,self.readingOptions) forState:UIControlStateNormal];
    [button setTitle:self.sleepTitle forState:UIControlStateNormal];
    button.titleLabel.font=[UIFont systemFontOfSize:14];
    // Whole points keep the text sharp on a 1x display.
    CGFloat side=4,shift=active?2:0;
    button.contentEdgeInsets=UIEdgeInsetsMake(0,side,0,side);
    button.imageEdgeInsets=UIEdgeInsetsMake(0,-shift,0,shift);button.titleEdgeInsets=UIEdgeInsetsMake(0,shift,0,-shift);
    RBStyleToggleButton(button,active,self.readingOptions);
}
- (void)updateFollowIcon {
    [self.followButton setImage:RBReaderIconForOptions(self.following?@"follow":@"follow-off",24,self.readingOptions) forState:UIControlStateNormal];
}
- (void)applyReadingOptions:(NSDictionary *)options {
    self.readingOptions=[options copy];self.backgroundColor=RBReadingBackground(options);self.tintColor=RBReaderAccent(options);
    self.timeLabel.textColor=RBReaderSecondary(options);self.durationLabel.textColor=RBReaderSecondary(options);
    self.topRule.backgroundColor=[RBReaderSeparator(options) colorWithAlphaComponent:.6];
    self.seekSlider.minimumTrackTintColor=RBReaderAccent(options);
    self.seekSlider.maximumTrackTintColor=[options[@"theme"] isEqual:@"night"]?[UIColor colorWithWhite:.38 alpha:1]:[UIColor colorWithWhite:.68 alpha:1];
    [self.seekSlider setThumbImage:RBReaderSliderThumb(options,NO) forState:UIControlStateNormal];
    [self.seekSlider setThumbImage:RBReaderSliderThumb(options,YES) forState:UIControlStateHighlighted];
    [self.seekSlider setThumbImage:RBReaderSliderThumb(options,NO) forState:UIControlStateDisabled];
    [self.backButton setImage:RBReaderIconForOptions(@"skip-back",24,options) forState:UIControlStateNormal];
    [self.forwardButton setImage:RBReaderIconForOptions(@"skip-forward",24,options) forState:UIControlStateNormal];
    [self.playButton setImage:RBReaderIconForOptions(self.showsPause?@"pause":@"play",24,options) forState:UIControlStateNormal];
    RBStyleInsetButton(self.playButton,RBReaderButtonPrimary,options);
    for(UIButton *button in @[self.backButton,self.forwardButton,self.rateButton])RBStyleInsetButton(button,RBReaderButtonQuiet,options);
    [self styleSleepButton];
    self.rateButton.titleLabel.font=[UIFont systemFontOfSize:14];
    [self updateFollowIcon];
    RBStyleToggleButton(self.followButton,self.following,options);
}
- (void)updateState:(RBPlaybackState)state time:(double)time duration:(double)duration rate:(double)rate following:(BOOL)following listeningAvailable:(BOOL)listeningAvailable {
    self.sourceDuration=isfinite(duration)?MAX(0,MIN(359999999,duration)):0;
    self.sourceTime=isfinite(time)?MAX(0,MIN(self.sourceDuration,time)):0;self.following=following;
    BOOL loading=state==RBPlaybackLoading,playing=state==RBPlaybackPlaying;
    BOOL usableTimeline=(playing||state==RBPlaybackPaused||state==RBPlaybackFinished)&&self.sourceDuration>0;
    self.playButton.enabled=listeningAvailable;
    if(self.showsPause!=(loading||playing)){
        self.showsPause=loading||playing;
        [self.playButton setImage:RBReaderIconForOptions(self.showsPause?@"pause":@"play",24,self.readingOptions) forState:UIControlStateNormal];
    }
    self.playButton.alpha=self.playButton.enabled?1:.35;
    self.playButton.accessibilityLabel=loading?@"Pause pending narration":playing?@"Pause narration":@"Play narration";
    self.playButton.accessibilityValue=loading?@"Loading":playing?@"Playing":state==RBPlaybackPaused?@"Paused":state==RBPlaybackFinished?@"Finished":nil;
    self.backButton.enabled=self.forwardButton.enabled=listeningAvailable&&usableTimeline;
    self.rateButton.enabled=listeningAvailable;
    [self.rateButton setTitle:RBPlaybackRateLabel(rate) forState:UIControlStateNormal];
    self.rateButton.accessibilityValue=[NSString stringWithFormat:@"%.2f times normal speed",RBControlRate(rate)];
    self.followButton.enabled=listeningAvailable;
    [self updateFollowIcon];self.followButton.accessibilityValue=following?@"On. Tapping turns following off and returns to the saved reading position.":@"Off. Tapping follows the listening position without starting audio.";
    self.followButton.accessibilityTraits=UIAccessibilityTraitButton|(following?UIAccessibilityTraitSelected:0);
    RBStyleToggleButton(self.followButton,following,self.readingOptions);
    BOOL canSeek=listeningAvailable&&usableTimeline;
    if(!canSeek&&self.scrubbing)self.scrubbing=NO;
    self.seekSlider.enabled=canSeek;self.seekSlider.maximumValue=(float)(self.sourceDuration>0?self.sourceDuration:1);
    if(!self.scrubbing)self.seekSlider.value=(float)self.sourceTime;
    [self updateTimeLabels];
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
- (void)follow {if(self.followChanged)self.followChanged(!self.following);}
- (void)scrubBegan:(UISlider *)slider {if(slider.enabled)self.scrubbing=YES;}
- (void)scrubChanged:(UISlider *)slider {
    if(!slider.enabled)return;
    if(self.scrubbing){[self updateTimeLabels];return;}
    self.sourceTime=MAX(0,MIN(self.sourceDuration,slider.value));[self updateTimeLabels];
    if(self.seekToChapterTime)self.seekToChapterTime(self.sourceTime);
}
- (void)scrubEnded:(UISlider *)slider {
    if(!self.scrubbing)return;
    self.scrubbing=NO;self.sourceTime=MAX(0,MIN(self.sourceDuration,slider.value));[self updateTimeLabels];
    if(slider.enabled&&self.seekToChapterTime)self.seekToChapterTime(self.sourceTime);
}
- (void)scrubCancelled:(UISlider *)slider {self.scrubbing=NO;slider.value=(float)self.sourceTime;[self updateTimeLabels];}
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
