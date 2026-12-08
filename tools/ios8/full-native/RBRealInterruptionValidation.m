#import "RBRealInterruptionValidation.h"
#import "RBPlaybackSession.h"
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <mach/mach.h>
#import <math.h>

static const char RBRealInterruptionAssociation;

static double RBInterruptionUptime(void) {
    return [NSProcessInfo processInfo].systemUptime;
}
static NSString *RBInterruptionDocument(NSString *name) {
    return [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:name];
}
static NSDictionary *RBInterruptionMemory(void) {
    mach_task_basic_info_data_t info;mach_msg_type_number_t count=MACH_TASK_BASIC_INFO_COUNT;
    if(task_info(mach_task_self(),MACH_TASK_BASIC_INFO,(task_info_t)&info,&count)!=KERN_SUCCESS)return @{};
    return @{@"residentBytes":@(info.resident_size),@"peakResidentBytes":@(info.resident_size_max)};
}

@interface RBRealInterruptionValidation : NSObject
@property(nonatomic,weak) UIViewController *reader;
@property(nonatomic,strong) RBPlaybackSession *playback;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) NSMutableDictionary *report;
@property(nonatomic,strong) NSMutableArray *events;
@property(nonatomic) NSUInteger phase;
@property(nonatomic,copy) NSString *phaseName;
@property(nonatomic) double deadline;
@property(nonatomic) double initialClock;
@property(nonatomic) double lastPlayingClock;
@property(nonatomic) double lastPlayingUptime;
@property(nonatomic) double beginUptime;
@property(nonatomic) double endedUptime;
@property(nonatomic) double clockAtBegin;
@property(nonatomic) double pausedClock;
@property(nonatomic) double pausedAt;
@property(nonatomic) double maximumPauseDrift;
@property(nonatomic) double firstResumeClock;
@property(nonatomic) NSUInteger pausedSamples;
@property(nonatomic) BOOL hasPausedClock;
@property(nonatomic) BOOL hasResumeClock;
@property(nonatomic) BOOL sawBackground;
@property(nonatomic) BOOL done;
@end

@implementation RBRealInterruptionValidation
- (void)setStatus:(NSString *)message {
    UILabel *label=[self.reader valueForKey:@"status"];
    label.text=message;
}
- (BOOL)engineSelected {
    NSString *backend=self.playback.backendName?:@"";
    return [backend rangeOfString:@"AVAudioEngine"].location!=NSNotFound;
}
- (BOOL)writeProgress {
    self.report[@"phase"]=self.phaseName?:@"";
    self.report[@"phaseIndex"]=@(self.phase);
    self.report[@"backend"]=self.playback.backendName?:@"";
    self.report[@"diagnostics"]=self.playback.diagnostics?:@{};
    self.report[@"events"]=[self.events copy];
    self.report[@"backgroundObserved"]=@(self.sawBackground);
    return [self.report writeToFile:RBInterruptionDocument(@"native-real-interruption-progress.plist") atomically:YES];
}
- (void)moveTo:(NSUInteger)phase name:(NSString *)name timeout:(double)timeout {
    self.phase=phase;self.phaseName=name;self.deadline=RBInterruptionUptime()+timeout;
    if(![self writeProgress])[self finish:NO reason:@"Could not write fresh real-interruption progress"];
}
- (void)start:(UIViewController *)reader {
    NSAssert([NSThread isMainThread],@"Real interruption validation must start on the main thread");
    self.reader=reader;
    self.playback=[reader valueForKey:@"playback"];
    self.events=[NSMutableArray array];
    self.report=[NSMutableDictionary dictionary];
    self.report[@"runID"]=[NSUUID UUID].UUIDString;
    self.report[@"startedAt"]=[NSDate date];
    self.report[@"readyForInterruptor"]=@NO;
    self.report[@"observedNotificationsOnly"]=@YES;
    self.report[@"postedInterruptionNotifications"]=@NO;
    self.report[@"expectedBackend"]=@"AVAudioEngine";
    self.report[@"testMethod"]=@"A separate application must activate its nonmixing playback session, play for approximately three seconds, then deactivate with NotifyOthersOnDeactivation";
    self.phaseName=@"starting-reader-playback";
    // These are this validator's own outputs. Removing them prevents a failed
    // new run from being mistaken for a prior successful run.
    [[NSFileManager defaultManager] removeItemAtPath:RBInterruptionDocument(@"native-real-interruption-progress.plist") error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:RBInterruptionDocument(@"native-real-interruption-result.plist") error:nil];
    if(!self.playback){[self finish:NO reason:@"Reader playback session was unavailable"];return;}
    if(![self engineSelected]){[self finish:NO reason:@"The reader did not begin with the AVAudioEngine backend"];return;}
    self.playback.muted=YES;
    self.initialClock=self.playback.chapterTime;
    self.lastPlayingClock=self.initialClock;self.lastPlayingUptime=RBInterruptionUptime();
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(interruptionObserved:) name:AVAudioSessionInterruptionNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(backgroundObserved:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    self.sawBackground=[UIApplication sharedApplication].applicationState==UIApplicationStateBackground;
    self.timer=[NSTimer timerWithTimeInterval:0.1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
    [self moveTo:0 name:@"starting-reader-playback" timeout:12];
    if(self.done)return;
    [self.playback play];
    [self setStatus:@"Preparing the real audio-session interruption test…"];
}
- (void)backgroundObserved:(NSNotification *)notification {
    if(![NSThread isMainThread]){
        __weak RBRealInterruptionValidation *weakSelf=self;
        dispatch_async(dispatch_get_main_queue(),^{[weakSelf backgroundObserved:notification];});
        return;
    }
    if(self.done)return;
    self.sawBackground=YES;self.report[@"backgroundObserved"]=@YES;
    self.report[@"backgroundEnteredAt"]=[NSDate date];
    self.report[@"backgroundEnteredUptime"]=@(RBInterruptionUptime());
    [self writeProgress];
}
- (void)interruptionObserved:(NSNotification *)notification {
    // AVAudioSession does not promise that this observer runs on the main
    // thread. Capture the arrival time first; touch the reader only on main.
    NSDictionary *info=[notification.userInfo copy]?:@{};
    double observedUptime=RBInterruptionUptime();
    NSDate *observedAt=[NSDate date];
    BOOL onMain=[NSThread isMainThread];
    NSString *objectClass=notification.object?NSStringFromClass([notification.object class]):@"nil";
    if(!onMain){
        __weak RBRealInterruptionValidation *weakSelf=self;
        dispatch_async(dispatch_get_main_queue(),^{
            [weakSelf handleInterruption:info observedAt:observedAt uptime:observedUptime arrivedOnMain:NO objectClass:objectClass];
        });
    }else [self handleInterruption:info observedAt:observedAt uptime:observedUptime arrivedOnMain:YES objectClass:objectClass];
}
- (void)observePausedClockAt:(double)now {
    if(self.playback.state!=RBPlaybackPaused)return;
    double clock=self.playback.chapterTime;
    if(!self.hasPausedClock){
        self.hasPausedClock=YES;self.pausedClock=clock;self.pausedAt=now;
        self.report[@"pausedClock"]=@(clock);
    }
    self.pausedSamples++;
    self.maximumPauseDrift=MAX(self.maximumPauseDrift,fabs(clock-self.pausedClock));
}
- (void)handleInterruption:(NSDictionary *)info observedAt:(NSDate *)date uptime:(double)uptime arrivedOnMain:(BOOL)onMain objectClass:(NSString *)objectClass {
    if(self.done)return;
    NSNumber *typeValue=info[AVAudioSessionInterruptionTypeKey];
    NSNumber *optionsValue=info[AVAudioSessionInterruptionOptionKey];
    if(![typeValue respondsToSelector:@selector(unsignedIntegerValue)]){[self finish:NO reason:@"An interruption notification had no valid type"];return;}
    NSUInteger type=typeValue.unsignedIntegerValue;
    NSUInteger options=[optionsValue respondsToSelector:@selector(unsignedIntegerValue)]?optionsValue.unsignedIntegerValue:0;
    UIApplicationState applicationState=[UIApplication sharedApplication].applicationState;
    if(applicationState==UIApplicationStateBackground)self.sawBackground=YES;
    NSString *eventType=type==AVAudioSessionInterruptionTypeBegan?@"began":type==AVAudioSessionInterruptionTypeEnded?@"ended":@"unknown";
    if(self.events.count>=16){[self finish:NO reason:@"Too many interruption events arrived during the bounded test"];return;}
    [self.events addObject:@{@"type":eventType,@"rawType":@(type),@"options":@(options),@"observedAt":date,@"observedUptime":@(uptime),@"handledUptime":@(RBInterruptionUptime()),@"arrivedOnMainThread":@(onMain),@"notificationObjectClass":objectClass?:@"nil",@"applicationState":@(applicationState),@"playbackState":@(self.playback.state),@"logicalClock":@(self.playback.chapterTime),@"backend":self.playback.backendName?:@""}];
    if(![self engineSelected]){[self finish:NO reason:@"Playback fell back from AVAudioEngine during the real interruption"];return;}
    if(type==AVAudioSessionInterruptionTypeBegan){
        if(self.phase!=1){[self finish:NO reason:[NSString stringWithFormat:@"A real interruption began during the unexpected phase %@",self.phaseName]];return;}
        self.beginUptime=uptime;self.clockAtBegin=self.playback.chapterTime;
        double beforePauseDelta=self.clockAtBegin-self.lastPlayingClock;
        double sampleTolerance=MAX(0.5,uptime-self.lastPlayingUptime+0.25);
        self.report[@"beganObserved"]=@YES;self.report[@"beganAt"]=date;
        self.report[@"beginClock"]=@(self.clockAtBegin);
        self.report[@"lastClockBeforeBegin"]=@(self.lastPlayingClock);
        self.report[@"prePauseClockDelta"]=@(beforePauseDelta);
        self.report[@"prePauseClockTolerance"]=@(sampleTolerance);
        self.report[@"readyForInterruptor"]=@NO;
        if(beforePauseDelta < -0.25 || beforePauseDelta>sampleTolerance){[self finish:NO reason:@"The logical sample clock jumped when the interruption began"];return;}
        [self observePausedClockAt:RBInterruptionUptime()];
        [self moveTo:2 name:@"waiting-for-real-interruption-end" timeout:15];
        [self setStatus:@"Observed a real audio-session interruption; checking paused playback…"];
    }else if(type==AVAudioSessionInterruptionTypeEnded){
        if(self.phase!=2||self.beginUptime<=0){[self finish:NO reason:@"An interruption ended without the expected preceding begin event"];return;}
        self.endedUptime=uptime;
        self.report[@"endedObserved"]=@YES;self.report[@"endedAt"]=date;
        self.report[@"endOptions"]=@(options);
        self.report[@"shouldResume"] = @((options&AVAudioSessionInterruptionOptionShouldResume)!=0);
        self.report[@"interruptedSeconds"]=@(MAX(0,uptime-self.beginUptime));
        // The playback observer may already have initiated asynchronous resume.
        // Include this endpoint even if the run loop was suspended in between.
        if(self.hasPausedClock){
            self.maximumPauseDrift=MAX(self.maximumPauseDrift,fabs(self.playback.chapterTime-self.pausedClock));
            self.report[@"pausedClockSeconds"]=@(MAX(0,uptime-self.pausedAt));
        }
        self.report[@"pausedSamples"]=@(self.pausedSamples);
        self.report[@"maximumPausedClockDrift"]=@(self.maximumPauseDrift);
        if(!self.hasPausedClock){[self finish:NO reason:@"No paused playback state was observed during the real interruption"];return;}
        if(uptime-self.beginUptime<2.0||uptime-self.pausedAt<1.5){[self finish:NO reason:@"The real interruption was too short to validate a stable paused clock"];return;}
        if(self.maximumPauseDrift>0.25){[self finish:NO reason:@"The logical sample clock advanced while the audio session was interrupted"];return;}
        self.report[@"pausedClockStable"]=@YES;
        if(!(options&AVAudioSessionInterruptionOptionShouldResume)){[self finish:NO reason:@"The real end notification did not grant ShouldResume"];return;}
        [self moveTo:3 name:@"waiting-for-automatic-engine-resume" timeout:12];
        [self setStatus:@"Observed interruption end; checking automatic sample-clock recovery…"];
    }else [self finish:NO reason:@"An unknown interruption type arrived"];
}
- (void)tick:(NSTimer *)timer {
    if(self.done)return;
    double now=RBInterruptionUptime();
    RBPlaybackState state=self.playback.state;
    if([UIApplication sharedApplication].applicationState==UIApplicationStateBackground)self.sawBackground=YES;
    if(now>self.deadline){
        [self finish:NO reason:[NSString stringWithFormat:@"Real interruption phase '%@' timed out (state %ld, backend %@)",self.phaseName,(long)state,self.playback.backendName?:@"unavailable"]];return;
    }
    if(state==RBPlaybackFailed){[self finish:NO reason:[NSString stringWithFormat:@"Playback failed during %@",self.phaseName]];return;}
    if((state==RBPlaybackPlaying||state==RBPlaybackPaused)&&![self engineSelected]){[self finish:NO reason:@"The reader switched away from AVAudioEngine"];return;}
    if(self.phase==0){
        if(state!=RBPlaybackPlaying||self.playback.chapterTime<self.initialClock+0.3)return;
        self.lastPlayingClock=self.playback.chapterTime;self.lastPlayingUptime=now;
        self.report[@"initialClockAdvanced"]=@YES;self.report[@"initialClock"]=@(self.initialClock);
        self.report[@"readyClock"]=@(self.lastPlayingClock);
        self.report[@"readyAt"]=[NSDate date];
        self.report[@"readyForInterruptor"]=@YES;
        [self moveTo:1 name:@"waiting-for-real-interruption-begin" timeout:30];
        [self setStatus:@"Real interruption test ready. Start the separate audio app."];
    }else if(self.phase==1){
        if(state==RBPlaybackPlaying){self.lastPlayingClock=self.playback.chapterTime;self.lastPlayingUptime=now;}
    }else if(self.phase==2){
        [self observePausedClockAt:now];
        if(!self.hasPausedClock&&now-self.beginUptime>2.0){[self finish:NO reason:@"The reader did not pause after the real interruption began"];return;}
        if(self.maximumPauseDrift>0.25){[self finish:NO reason:@"Playback clock moved during the real interruption"];return;}
        if(self.hasPausedClock&&state==RBPlaybackPlaying&&now-self.beginUptime>0.5){[self finish:NO reason:@"Playback resumed before an interruption-end notification"];return;}
    }else if(self.phase==3){
        if(state!=RBPlaybackPlaying)return;
        double clock=self.playback.chapterTime;
        if(!self.hasResumeClock){
            self.hasResumeClock=YES;self.firstResumeClock=clock;
            self.report[@"firstResumedClock"]=@(clock);
            self.report[@"resumeSecondsAfterEnd"]=@(now-self.endedUptime);
            if(clock<self.pausedClock-0.25||clock>self.pausedClock+0.75){[self finish:NO reason:@"The resumed sample clock did not continue from the paused position"];return;}
        }
        if(clock<self.pausedClock+0.3)return;
        if(!self.sawBackground){[self finish:NO reason:@"The reader was not observed in the background while the separate app interrupted it"];return;}
        self.report[@"automaticResume"]=@YES;
        self.report[@"resumedClockAdvanced"]=@YES;
        self.report[@"resumedClock"]=@(clock);
        self.report[@"backendRemainedEngine"]=@YES;
        self.report[@"resumeAdvanceSeconds"]=@(clock-self.pausedClock);
        [self finish:YES reason:nil];
    }
}
- (void)finish:(BOOL)ok reason:(NSString *)reason {
    if(self.done)return;
    self.done=YES;[self.timer invalidate];self.timer=nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    self.report[@"ok"]=@(ok);self.report[@"readyForInterruptor"]=@NO;
    self.report[@"finishedAt"]=[NSDate date];
    self.report[@"phase"]=self.phaseName?:@"";
    self.report[@"phaseIndex"]=@(self.phase);
    self.report[@"events"]=[self.events copy]?:@[];
    self.report[@"backgroundObserved"]=@(self.sawBackground);
    self.report[@"backend"]=self.playback.backendName?:@"";
    self.report[@"diagnostics"]=self.playback.diagnostics?:@{};
    self.report[@"maximumPausedClockDrift"]=@(self.maximumPauseDrift);
    self.report[@"pausedSamples"]=@(self.pausedSamples);
    self.report[@"memory"]=RBInterruptionMemory();
    if(reason.length)self.report[@"error"]=reason;
    BOOL saved=[self.report writeToFile:RBInterruptionDocument(@"native-real-interruption-result.plist") atomically:YES];
    [self.report writeToFile:RBInterruptionDocument(@"native-real-interruption-progress.plist") atomically:YES];
    // This mode remains muted. It must not produce unexpected sound on a
    // successful recovery or after a failed test.
    self.playback.muted=YES;[self.playback pause];
    [self setStatus:!saved?@"The real-interruption result could not be saved.":ok?@"Real audio-session interruption and recovery passed":reason?:@"Real interruption validation failed"];
    UIViewController *reader=self.reader;
    if(reader)objc_setAssociatedObject(reader,&RBRealInterruptionAssociation,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (void)dealloc {
    [_timer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}
@end

void RBRunRealInterruptionValidation(UIViewController *reader) {
    if(!reader||objc_getAssociatedObject(reader,&RBRealInterruptionAssociation))return;
    RBRealInterruptionValidation *validation=[RBRealInterruptionValidation new];
    objc_setAssociatedObject(reader,&RBRealInterruptionAssociation,validation,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [validation start:reader];
}
