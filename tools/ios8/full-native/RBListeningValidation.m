#import "RBListeningValidation.h"
#import "RBListeningPolicy.h"
#import "RBPlaybackSession.h"
#import "RBReadingPositionCoordinator.h"
#import "RBTextAudit.h"
#import "RBPlaybackControlsValidation.h"
#import <objc/runtime.h>
#import <math.h>

@interface UIViewController (RBListeningTestReader)
- (void)setAutomaticRewindSeconds:(unsigned)seconds;
- (BOOL)configureSleepMode:(RBSleepMode)mode duration:(double)seconds;
- (RBSleepMode)sleepMode;
- (BOOL)stoppedAtSleepBoundary;
- (void)seekToChapterTime:(double)seconds;
- (void)setPlaybackRate:(double)rate;
- (void)setFollowPlayback:(BOOL)following;
- (void)resumeReading;
- (void)pauseNarration;
- (void)playNarration;
- (BOOL)savePosition;
@end

static const char RBListeningValidationKey=0;
static double RBUptime(void){return [NSProcessInfo processInfo].systemUptime;}
static NSString *RBListeningReportPath(NSString *name){
    return [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:name];
}

@interface RBListeningValidation : NSObject
@property(nonatomic,weak) UIViewController *reader;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) NSMutableDictionary *report,*checks;
@property(nonatomic,strong) NSDictionary *reading;
@property(nonatomic,copy) NSString *chapter;
@property(nonatomic) NSInteger chapterIndex;
@property(nonatomic) NSUInteger phase;
@property(nonatomic) double began,deadline,clockBefore,pauseClock,armedAt,backgroundAt,backgroundWall;
@property(nonatomic) BOOL done,backgroundRequested,backgroundObserved;
@end

@implementation RBListeningValidation
- (RBPlaybackSession *)playback{return [self.reader valueForKey:@"playback"];}
- (RBReadingPositionCoordinator *)positions{return [self.reader valueForKey:@"positionCoordinator"];}
- (void)progress {
    self.report[@"phase"]=@(self.phase);
    [self.report writeToFile:RBListeningReportPath(@"native-listening-progress.plist") atomically:YES];
}
- (void)advance:(NSUInteger)phase timeout:(double)timeout {
    self.phase=phase;self.began=RBUptime();self.deadline=self.began+timeout;[self progress];
}
- (void)finish:(BOOL)ok reason:(NSString *)reason {
    if(self.done)return;self.done=YES;[self.timer invalidate];self.timer=nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self.reader configureSleepMode:RBSleepOff duration:0];[self.reader pauseNarration];
    self.report[@"ok"]=@(ok);self.report[@"readyForBackground"]=@NO;self.report[@"finishedAt"]=[NSDate date];
    self.report[@"diagnostics"]=self.playback.diagnostics?:@{};
    if(reason)self.report[@"error"]=reason;
    [self progress];[self.report writeToFile:RBListeningReportPath(@"native-listening-result.plist") atomically:YES];
    objc_setAssociatedObject(self.reader,&RBListeningValidationKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (BOOL)check:(BOOL)value name:(NSString *)name {
    self.checks[name]=@(value);if(!value)[self finish:NO reason:name];return value;
}
- (BOOL)readingUnchanged {return [self.positions.readingPosition isEqual:self.reading];}
- (void)start:(UIViewController *)reader background:(BOOL)background {
    self.reader=reader;self.backgroundRequested=background;self.checks=[NSMutableDictionary dictionary];
    self.report=[@{@"runID":[NSUUID UUID].UUIDString,@"mode":@"listening-policy",@"backend":self.playback.backendName?:@"",@"checks":self.checks,@"startedAt":[NSDate date],@"backgroundRequested":@(background),@"readyForBackground":@NO} mutableCopy];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(backgrounded:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(foregrounded:) name:UIApplicationDidBecomeActiveNotification object:nil];
    self.playback.muted=YES;
    self.timer=[NSTimer timerWithTimeInterval:.1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
    [self advance:0 timeout:60];
}
- (void)tick:(NSTimer *)timer {
    if(self.done)return;
    UIViewController *r=self.reader;RBPlaybackSession *p=self.playback;
    if(!r){[self finish:NO reason:@"Reader released"];return;}
    if(RBUptime()>self.deadline){[self finish:NO reason:[NSString stringWithFormat:@"Phase %lu timed out",(unsigned long)self.phase]];return;}
    if([[r valueForKey:@"busy"] boolValue]||[[r valueForKey:@"typographyRendering"] boolValue])return;
    if(p.state==RBPlaybackFailed){[self finish:NO reason:@"Playback failed"];return;}
    double elapsed=RBUptime()-self.began;
    switch(self.phase){
    case 0:{
        if([UIApplication sharedApplication].applicationState!=UIApplicationStateActive||p.state!=RBPlaybackPaused)return;
        if(![self check:p.chapterDuration>100 name:@"timedChapterReady"])return;
        NSDictionary *controls=RBValidatePlaybackControls();
        self.report[@"controls"]=controls;
        if(![self check:[controls[@"ok"] boolValue] name:@"controlsLayoutAndAccessibility"])return;
        self.chapter=[r valueForKey:@"listeningChapterPath"];self.chapterIndex=[[r valueForKey:@"listeningChapterIndex"] integerValue];
        [r setFollowPlayback:NO];self.reading=[self.positions.readingPosition copy];
        if([p.backendName isEqual:@"AVAudioEngine"]){
            NSDictionary *cold=p.diagnostics;self.report[@"initialPausedQueue"]=cold[@"queueDepth"]?:@(-1);
            if(![self check:[cold[@"queueDepth"] unsignedIntegerValue]==0&&[cold[@"scheduledSegments"] unsignedIntegerValue]==0&&![cold[@"playIntent"] boolValue] name:@"coldPausedOpenHasNoFileCommands"])return;
        }
        [r setPlaybackRate:2];[r setAutomaticRewindSeconds:10];[r seekToChapterTime:30];[self advance:1 timeout:25];break;
    }
    case 1:{
        if(p.state!=RBPlaybackPaused)return;
        if(![self check:fabs(p.chapterTime-30)<.2&&[self readingUnchanged] name:@"pausedSourceSeek"])return;
        if([p.backendName isEqual:@"AVAudioEngine"]){
            NSDictionary *cold=p.diagnostics;self.report[@"pausedSeekQueue"]=cold[@"queueDepth"]?:@(-1);
            if(![self check:[cold[@"queueDepth"] unsignedIntegerValue]==0&&[cold[@"scheduledSegments"] unsignedIntegerValue]==0&&![cold[@"playIntent"] boolValue] name:@"coldPausedSeekHasNoFileCommands"])return;
        }
        [r playNarration];[self advance:2 timeout:25];break;
    }
    case 2:{
        if(p.state!=RBPlaybackPlaying)return;
        if([p.backendName isEqual:@"AVAudioEngine"]){
            NSDictionary *primed=p.diagnostics;self.report[@"firstPlayingQueue"]=primed[@"queueDepth"]?:@(-1);
            if(![self check:[primed[@"queueDepth"] unsignedIntegerValue]>0&&[primed[@"scheduledSegments"] unsignedIntegerValue]>0&&[primed[@"playIntent"] boolValue] name:@"explicitPlayPrimesColdQueue"])return;
        }
        self.clockBefore=p.chapterTime;self.armedAt=RBUptime();
        if(![self check:[r configureSleepMode:RBSleepCountdown duration:2] name:@"countdownArmed"])return;
        [self advance:3 timeout:15];break;
    }
    case 3:{
        if(p.state!=RBPlaybackPaused)return;
        self.pauseClock=p.chapterTime;
        double wallElapsed=RBUptime()-self.armedAt,advance=self.pauseClock-self.clockBefore;
        self.report[@"countdownWallSeconds"]=@(wallElapsed);self.report[@"countdownSourceSeconds"]=@(advance);
        if(![self check:[r sleepMode]==RBSleepOff&&wallElapsed>=1.8&&wallElapsed<4.5&&advance>2.5&&advance<8 name:@"timedPauseAtDoubleSpeed"])return;
        [self advance:4 timeout:12];break;
    }
    case 4:{
        if(elapsed<5.3)return;
        if(![self check:p.state==RBPlaybackPaused&&fabs(p.chapterTime-self.pauseClock)<.15&&[self readingUnchanged] name:@"sleepPauseRemainsPaused"])return;
        self.clockBefore=self.pauseClock;[r playNarration];[self advance:5 timeout:25];break;
    }
    case 5:{
        if(p.state!=RBPlaybackPlaying)return;
        double rewind=self.clockBefore-p.chapterTime;self.report[@"observedRewindSourceSeconds"]=@(rewind);
        if(![self check:rewind>7&&rewind<10.5&&[self readingUnchanged] name:@"automaticRewindResumesCorrectly"])return;
        [r pauseNarration];[r seekToChapterTime:45];[self advance:6 timeout:25];break;
    }
    case 6:{
        if(p.state!=RBPlaybackPaused||elapsed<5.3)return;
        if(![self check:fabs(p.chapterTime-45)<.2 name:@"manualSeekAfterPause"])return;
        [r playNarration];[self advance:7 timeout:25];break;
    }
    case 7:{
        if(p.state!=RBPlaybackPlaying)return;
        if(![self check:p.chapterTime>=44.75&&p.chapterTime<48.5&&[self readingUnchanged] name:@"manualSeekCancelsRewind"])return;
        if(![self check:[r configureSleepMode:RBSleepCountdown duration:1]&&[r configureSleepMode:RBSleepOff duration:0] name:@"timerCancellationAccepted"])return;
        self.clockBefore=p.chapterTime;[self advance:8 timeout:10];break;
    }
    case 8:{
        if(elapsed<2)return;
        if(![self check:p.state==RBPlaybackPlaying&&p.chapterTime>self.clockBefore+2 name:@"canceledTimerDoesNotPause"])return;
        [r pauseNarration];[r seekToChapterTime:p.chapterDuration-4];[self advance:9 timeout:30];break;
    }
    case 9:{
        if(p.state!=RBPlaybackPaused)return;
        if(![self check:fabs(p.chapterDuration-p.chapterTime-4)<.2 name:@"preparedEndOfSection"])return;
        if(![self check:[r configureSleepMode:RBSleepSectionEnd duration:0] name:@"sectionTimerArmed"])return;
        [r playNarration];[self advance:10 timeout:25];break;
    }
    case 10:{
        if(p.state!=RBPlaybackFinished)return;
        if(elapsed<3.5)return;
        if(![self check:[r sleepMode]==RBSleepOff&&[r stoppedAtSleepBoundary]&&[[r valueForKey:@"listeningChapterPath"] isEqual:self.chapter]&&fabs(p.chapterTime-p.chapterDuration)<.15&&[self readingUnchanged] name:@"sectionTimerPreventsHandoff"])return;
        [r setAutomaticRewindSeconds:0];[r playNarration];[self advance:11 timeout:35];break;
    }
    case 11:{
        if(p.state!=RBPlaybackPlaying)return;
        if(![self check:![[r valueForKey:@"listeningChapterPath"] isEqual:self.chapter]&&[[r valueForKey:@"listeningChapterIndex"] integerValue]>self.chapterIndex&&![r stoppedAtSleepBoundary]&&[self readingUnchanged] name:@"resumeAfterSectionEndAdvances"])return;
        if(!self.backgroundRequested){[self finish:YES reason:nil];return;}
        [r setPlaybackRate:1];self.report[@"readyForBackground"]=@YES;[self advance:12 timeout:90];break;
    }
    case 12:
        // Await an actual app-switch notification. The countdown is armed
        // inside that notification, not prematurely in the foreground.
        break;
    case 13:
        // The app may suspend once audio pauses. Verify on foreground return.
        break;
    }
}
- (void)backgrounded:(NSNotification *)note {
    if(self.done||self.phase!=12||self.backgroundObserved)return;
    if(self.playback.state!=RBPlaybackPlaying){[self finish:NO reason:@"Background test entered without playing audio"];return;}
    self.backgroundObserved=YES;self.backgroundAt=RBUptime();self.backgroundWall=[NSDate timeIntervalSinceReferenceDate];self.clockBefore=self.playback.chapterTime;
    self.report[@"backgroundObserved"]=@YES;self.report[@"backgroundStartSourceSeconds"]=@(self.clockBefore);
    self.report[@"readyForBackground"]=@NO;
    if(![self check:[self.reader configureSleepMode:RBSleepCountdown duration:3] name:@"backgroundTimerArmed"])return;
    [self advance:13 timeout:120];
}
- (void)foregrounded:(NSNotification *)note {
    if(self.done||self.phase!=13||!self.backgroundObserved)return;
    // Allow the host's normal did-become-active handler to finish first.
    dispatch_async(dispatch_get_main_queue(),^{
        if(self.done)return;
        double elapsed=MAX(RBUptime()-self.backgroundAt,[NSDate timeIntervalSinceReferenceDate]-self.backgroundWall);
        double source=self.playback.chapterTime-self.clockBefore;
        self.report[@"backgroundSeconds"]=@(elapsed);self.report[@"backgroundSourceAdvance"]=@(source);
        BOOL ok=elapsed>=7&&elapsed<120&&source>1.8&&source<4.8&&self.playback.state==RBPlaybackPaused&&[self.reader sleepMode]==RBSleepOff&&[self readingUnchanged];
        if(![self check:ok name:@"realBackgroundTimerPausedBeforeReturn"])return;
        [self finish:YES reason:nil];
    });
}
@end

void RBRunListeningValidation(UIViewController *reader,BOOL background) {
    if(objc_getAssociatedObject(reader,&RBListeningValidationKey))return;
    RBListeningValidation *validation=[RBListeningValidation new];
    objc_setAssociatedObject(reader,&RBListeningValidationKey,validation,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [validation start:reader background:background];
}
