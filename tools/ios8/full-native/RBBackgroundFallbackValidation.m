#import "RBBackgroundFallbackValidation.h"
#import "RBPlaybackSession.h"
#import <objc/runtime.h>
#import <mach/mach.h>
#import <math.h>

static const char RBBackgroundFallbackAssociation;
static NSString *const RBFallbackExpectedReason=@"Mixed channel counts or sample rates require the AudioPlayer compatibility backend";
static double RBFallbackUptime(void) {return [NSProcessInfo processInfo].systemUptime;}
static NSString *RBFallbackDocument(NSString *name) {
    return [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:name];
}
static BOOL RBIsEngine(NSString *name) {return [name rangeOfString:@"AVAudioEngine"].location!=NSNotFound;}
static BOOL RBIsPlayer(NSString *name) {return !RBIsEngine(name)&&[name rangeOfString:@"AVAudioPlayer"].location!=NSNotFound;}
static NSDictionary *RBFallbackMemory(void) {
    mach_task_basic_info_data_t info;mach_msg_type_number_t count=MACH_TASK_BASIC_INFO_COUNT;
    if(task_info(mach_task_self(),MACH_TASK_BASIC_INFO,(task_info_t)&info,&count)!=KERN_SUCCESS)return @{};
    return @{@"residentBytes":@(info.resident_size),@"peakResidentBytes":@(info.resident_size_max)};
}

@interface RBBackgroundFallbackValidation : NSObject
@property(nonatomic,weak) UIViewController *reader;
@property(nonatomic,strong) RBPlaybackSession *playback;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) NSMutableDictionary *report;
@property(nonatomic,strong) NSMutableArray *transitions;
@property(nonatomic,copy) NSString *phaseName;
@property(nonatomic,copy) NSString *lastKnownBackend;
@property(nonatomic) double began;
@property(nonatomic) double readyAt;
@property(nonatomic) double backgroundAt;
@property(nonatomic) double lastProgress;
@property(nonatomic) double lastClock;
@property(nonatomic) double minimumClockDelta;
@property(nonatomic) double maximumClock;
@property(nonatomic) NSUInteger samples;
@property(nonatomic) NSUInteger engineToPlayerTransitions;
@property(nonatomic) BOOL ready;
@property(nonatomic) BOOL backgroundObserved;
@property(nonatomic) BOOL fallbackObserved;
@property(nonatomic) BOOL done;
@end
@implementation RBBackgroundFallbackValidation
- (void)setStatus:(NSString *)message {
    UILabel *label=[self.reader valueForKey:@"status"];label.text=message;
}
- (BOOL)writeProgress {
    self.report[@"phase"]=self.phaseName?:@"";
    self.report[@"backend"]=self.playback.backendName?:@"";
    self.report[@"diagnostics"]=self.playback.diagnostics?:@{};
    self.report[@"backgroundObserved"]=@(self.backgroundObserved);
    self.report[@"clockSamples"]=@(self.samples);
    self.report[@"logicalClock"]=@(self.playback.chapterTime);
    self.report[@"minimumClockDelta"]=@(self.minimumClockDelta);
    self.report[@"transitions"]=[self.transitions copy];
    if(self.backgroundObserved)self.report[@"backgroundSeconds"]=@(MAX(0,RBFallbackUptime()-self.backgroundAt));
    return [self.report writeToFile:RBFallbackDocument(@"native-background-fallback-progress.plist") atomically:YES];
}
- (void)start:(UIViewController *)reader {
    NSAssert([NSThread isMainThread],@"Background fallback validation starts on main");
    self.reader=reader;self.playback=[reader valueForKey:@"playback"];
    self.report=[NSMutableDictionary dictionary];self.transitions=[NSMutableArray array];
    self.report[@"runID"]=[NSUUID UUID].UUIDString;self.report[@"startedAt"]=[NSDate date];
    self.report[@"readyForBackground"]=@NO;
    self.report[@"expectedFallbackReason"]=RBFallbackExpectedReason;
    self.report[@"expectedCues"]=@49;self.report[@"expectedDuration"]=@36.75;
    self.report[@"sourceRates"]=@[@44100,@48000];
    self.report[@"testMethod"]=@"Actual reader: 48 repeated 0.75-second 44.1 kHz AAC clips followed by one 0.75-second 48 kHz AAC clip";
    self.phaseName=@"starting-foreground-engine-playback";self.began=RBFallbackUptime();
    [[NSFileManager defaultManager] removeItemAtPath:RBFallbackDocument(@"native-background-fallback-progress.plist") error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:RBFallbackDocument(@"native-background-fallback-result.plist") error:nil];
    NSDictionary *chapter=[reader valueForKey:@"chapter"];NSArray *cues=chapter[@"cues"];
    if(!self.playback||cues.count!=49||fabs(self.playback.chapterDuration-36.75)>0.001){[self finish:NO reason:@"The background fallback fixture did not contain the expected 49 clips and 36.75-second timeline"];return;}
    NSString *first=cues[0][@"audio"],*last=cues[48][@"audio"];
    for(NSUInteger i=0;i<48;i++){
        NSDictionary *cue=cues[i];
        if(![cue[@"audio"] isEqual:first]||fabs([cue[@"begin"] doubleValue])>0.00001||fabs([cue[@"end"] doubleValue]-0.75)>0.00001){[self finish:NO reason:@"The fixture's initial 44.1 kHz repetition sequence was unexpected"];return;}
    }
    if(!first.length||!last.length||[first isEqual:last]||fabs([cues[48][@"begin"] doubleValue])>0.00001||fabs([cues[48][@"end"] doubleValue]-0.75)>0.00001){[self finish:NO reason:@"The fixture's final mixed-rate clip was unexpected"];return;}
    self.report[@"firstResource"]=first;self.report[@"finalResource"]=last;
    self.lastKnownBackend=self.playback.backendName?:@"";
    if(!RBIsEngine(self.lastKnownBackend)||[self.playback.diagnostics[@"fallbackCount"] unsignedIntegerValue]!=0){[self finish:NO reason:@"The fixture did not start on AVAudioEngine with zero fallbacks"];return;}
    self.report[@"initialBackend"]=self.lastKnownBackend;
    self.playback.muted=YES;
    self.lastClock=self.playback.chapterTime;self.maximumClock=self.lastClock;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(enteredBackground:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    self.timer=[NSTimer timerWithTimeInterval:0.05 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
    if(![self writeProgress]){[self finish:NO reason:@"Could not write fresh background fallback progress"];return;}
    [self.playback play];
    [self setStatus:@"Preparing the background audio-backend handoff test…"];
}
- (void)enteredBackground:(NSNotification *)notification {
    if(![NSThread isMainThread]){
        __weak RBBackgroundFallbackValidation *weakSelf=self;
        dispatch_async(dispatch_get_main_queue(),^{[weakSelf enteredBackground:notification];});return;
    }
    if(self.done||self.backgroundObserved)return;
    self.backgroundObserved=YES;self.backgroundAt=RBFallbackUptime();
    self.report[@"backgroundEnteredAt"]=[NSDate date];
    self.report[@"backgroundStartClock"]=@(self.playback.chapterTime);
    if(!self.ready){[self finish:NO reason:@"The reader entered the background before the foreground readiness check"];return;}
    self.phaseName=@"playing-engine-in-background";[self writeProgress];
}
- (void)tick:(NSTimer *)timer {
    if(self.done)return;
    double now=RBFallbackUptime(),clock=self.playback.chapterTime;
    RBPlaybackState state=self.playback.state;
    NSString *backend=self.playback.backendName?:@"";
    NSDictionary *diagnostics=self.playback.diagnostics?:@{};
    UIApplicationState applicationState=[UIApplication sharedApplication].applicationState;
    if(state==RBPlaybackFailed){[self finish:NO reason:[NSString stringWithFormat:@"Reader playback failed during %@",self.phaseName]];return;}
    if(now-self.began>60){[self finish:NO reason:[NSString stringWithFormat:@"Background fallback validation timed out during %@",self.phaseName]];return;}
    if(!isfinite(clock)){[self finish:NO reason:@"Playback returned a nonfinite logical clock"];return;}
    double delta=clock-self.lastClock;
    self.minimumClockDelta=MIN(self.minimumClockDelta,delta);
    self.maximumClock=MAX(self.maximumClock,clock);self.samples++;
    if(delta < -0.005){
        self.report[@"clockBeforeRegression"]=@(self.lastClock);self.report[@"clockAfterRegression"]=@(clock);
        [self finish:NO reason:[NSString stringWithFormat:@"Logical playback clock moved backward by %.6f seconds during %@",-delta,self.phaseName]];return;
    }
    self.lastClock=clock;
    NSUInteger fallbackCount=[diagnostics[@"fallbackCount"] unsignedIntegerValue];
    if(fallbackCount>1){[self finish:NO reason:@"More than one compatibility fallback occurred"];return;}
    if(fallbackCount==1&&![diagnostics[@"fallbackReason"] isEqual:RBFallbackExpectedReason]){[self finish:NO reason:@"The fallback reason did not match the mixed-format compatibility case"];return;}
    if(RBIsEngine(backend)||RBIsPlayer(backend)){
        if(![backend isEqual:self.lastKnownBackend]){
            [self.transitions addObject:@{@"from":self.lastKnownBackend?:@"",@"to":backend,@"logicalClock":@(clock),@"elapsedSeconds":@(now-self.began),@"applicationState":@(applicationState),@"playbackState":@(state)}];
            if(RBIsEngine(self.lastKnownBackend)&&RBIsPlayer(backend)){
                self.engineToPlayerTransitions++;
                if(!self.backgroundObserved||applicationState!=UIApplicationStateBackground){[self finish:NO reason:@"The engine-to-player handoff occurred before the reader was in the background"];return;}
                self.fallbackObserved=YES;self.phaseName=@"finishing-player-clip-in-background";
                self.report[@"fallbackObservedAt"]=[NSDate date];
                self.report[@"fallbackClock"]=@(clock);
                self.report[@"fallbackBackgroundSeconds"]=@(now-self.backgroundAt);
                self.report[@"fallbackReason"]=diagnostics[@"fallbackReason"]?:@"";
                self.report[@"fallbackDiagnostics"]=diagnostics;
                [self writeProgress];
            }else if(RBIsPlayer(self.lastKnownBackend)&&RBIsEngine(backend)){[self finish:NO reason:@"Playback unexpectedly switched back to AVAudioEngine during the fallback fixture"];return;}
            self.lastKnownBackend=backend;
        }
    }
    if(!self.ready){
        if(now-self.began>12){[self finish:NO reason:@"Foreground engine playback did not reach readiness within 12 seconds"];return;}
        if(state==RBPlaybackPlaying&&clock>0.3&&applicationState==UIApplicationStateActive){
            if(!RBIsEngine(backend)||fallbackCount!=0){[self finish:NO reason:@"The engine fell back before the foreground readiness check"];return;}
            self.ready=YES;self.readyAt=now;self.report[@"readyForBackground"]=@YES;
            self.report[@"readyAt"]=[NSDate date];self.report[@"readyClock"]=@(clock);
            self.phaseName=@"waiting-for-settings-background";
            if(![self writeProgress]){[self finish:NO reason:@"Could not publish readyForBackground"];return;}
            [self setStatus:@"Background fallback test ready. Open Settings while narration continues."];
        }
    }else if(!self.backgroundObserved&&now-self.readyAt>25){[self finish:NO reason:@"No background transition occurred within 25 seconds of readiness"];return;}
    if(self.backgroundObserved&&applicationState==UIApplicationStateActive){[self finish:NO reason:@"The reader returned to the foreground before the fallback test finished"];return;}
    if(state==RBPlaybackFinished){
        self.report[@"finalLogicalClock"]=@(clock);
        self.report[@"finalPlaybackState"]=@(state);
        self.report[@"engineToPlayerTransitions"]=@(self.engineToPlayerTransitions);
        self.report[@"fallbackCount"]=@(fallbackCount);
        self.report[@"finishedInBackground"]=@(applicationState==UIApplicationStateBackground);
        self.report[@"backgroundSeconds"]=@(self.backgroundObserved?now-self.backgroundAt:0);
        self.report[@"noBackwardClockJump"]=@(self.minimumClockDelta>=-0.005);
        if(!self.fallbackObserved||self.engineToPlayerTransitions!=1||fallbackCount!=1||!RBIsPlayer(backend)){[self finish:NO reason:@"Playback finished without exactly one engine-to-player compatibility handoff"];return;}
        if(!self.backgroundObserved||applicationState!=UIApplicationStateBackground||now-self.backgroundAt<=5){[self finish:NO reason:@"The final clip did not finish after more than five seconds in the background"];return;}
        if(fabs(clock-36.75)>0.02){[self finish:NO reason:@"The fallback did not finish at the expected logical chapter endpoint"];return;}
        if(![diagnostics[@"fallbackReason"] isEqual:RBFallbackExpectedReason]){[self finish:NO reason:@"The completed fallback did not retain its mixed-format reason"];return;}
        [self finish:YES reason:nil];return;
    }
    if(now-self.lastProgress>=2){
        self.lastProgress=now;
        if(![self writeProgress])[self finish:NO reason:@"Could not update background fallback progress"];
    }
}
- (void)finish:(BOOL)ok reason:(NSString *)reason {
    if(self.done)return;
    self.done=YES;[self.timer invalidate];self.timer=nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    self.report[@"ok"]=@(ok);self.report[@"readyForBackground"]=@NO;
    self.report[@"finishedAt"]=[NSDate date];
    self.report[@"phase"]=self.phaseName?:@"";
    self.report[@"backend"]=self.playback.backendName?:@"";
    self.report[@"diagnostics"]=self.playback.diagnostics?:@{};
    self.report[@"transitions"]=[self.transitions copy]?:@[];
    self.report[@"engineToPlayerTransitions"]=@(self.engineToPlayerTransitions);
    self.report[@"clockSamples"]=@(self.samples);
    self.report[@"minimumClockDelta"]=@(self.minimumClockDelta);
    self.report[@"maximumLogicalClock"]=@(self.maximumClock);
    self.report[@"backgroundObserved"]=@(self.backgroundObserved);
    self.report[@"memory"]=RBFallbackMemory();
    if(reason.length)self.report[@"error"]=reason;
    BOOL saved=[self.report writeToFile:RBFallbackDocument(@"native-background-fallback-result.plist") atomically:YES];
    [self.report writeToFile:RBFallbackDocument(@"native-background-fallback-progress.plist") atomically:YES];
    self.playback.muted=YES;[self.playback pause];
    [self setStatus:!saved?@"The background fallback result could not be saved.":ok?@"Background audio-backend fallback passed":reason?:@"Background fallback validation failed"];
    UIViewController *reader=self.reader;
    if(reader)objc_setAssociatedObject(reader,&RBBackgroundFallbackAssociation,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (void)dealloc {
    [_timer invalidate];[[NSNotificationCenter defaultCenter] removeObserver:self];
}
@end

void RBRunBackgroundFallbackValidation(UIViewController *reader) {
    if(!reader||objc_getAssociatedObject(reader,&RBBackgroundFallbackAssociation))return;
    RBBackgroundFallbackValidation *validation=[RBBackgroundFallbackValidation new];
    objc_setAssociatedObject(reader,&RBBackgroundFallbackAssociation,validation,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [validation start:reader];
}
