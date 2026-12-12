#import "RBSpeedValidation.h"
#import "RBValidationArguments.h"
#import "RBPlaybackSession.h"
#import "RBMediaControls.h"
#if RB_IOS6
#import <AudioToolbox/AudioToolbox.h>
#else
#import <libkern/OSAtomic.h>
#endif
#import <mach/mach.h>
#import <math.h>

#if !RB_IOS6
// These bounded buffers exist only in the explicitly requested diagnostic run.
// The tap is after TimePitch and before mixer muting. Source-node captures do
// not establish pitch preservation and are deliberately not used for this test.
static const NSUInteger RBSpeedCaptureCapacity=44100*22;
static float *RBSpeedSamples[2];
static NSUInteger RBSpeedSampleCount,RBSpeedTapCallbacks;
static double RBSpeedSampleRate;
static BOOL RBSpeedCaptureActive,RBSpeedCaptureValid,RBSpeedCaptureOverflow;
static OSSpinLock RBSpeedCaptureLock=OS_SPINLOCK_INIT;
#endif
static double RBSpeedNow(void) { return [NSProcessInfo processInfo].systemUptime; }
static NSString *RBSpeedReport(NSString *name) {
    return [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:name];
}
static BOOL RBWriteTone(NSString *path,double rate,double duration,NSError **error) {
#if RB_IOS6
    // Generate the same two-tone CAF with interleaved 16-bit PCM. The iOS 6
    // AVAudioPlayer tests measure the source clock and interruption behavior.
    AudioStreamBasicDescription format={0};
    format.mSampleRate=rate;
    format.mFormatID=kAudioFormatLinearPCM;
    format.mFormatFlags=kAudioFormatFlagIsSignedInteger|kAudioFormatFlagIsPacked|kAudioFormatFlagsNativeEndian;
    format.mFramesPerPacket=1;
    format.mBitsPerChannel=16;
    format.mChannelsPerFrame=2;
    format.mBytesPerFrame=format.mBytesPerPacket=2*sizeof(SInt16);
    AudioFileID file=NULL;
    OSStatus status=AudioFileCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],
        kAudioFileCAFType,&format,kAudioFileFlags_EraseFile,&file);
    SInt16 samples[4096*2];
    SInt64 count=llround(duration*rate);
    for(SInt64 start=0;!status&&start<count;start+=4096){
        UInt32 frames=(UInt32)MIN(4096,count-start);
        for(UInt32 i=0;i<frames;i++){
            double t=(start+i)/rate;
            double amplitude=8191*MAX(0,MIN(1,MIN(t/0.02,(duration-t)/0.02)));
            samples[2*i]=(SInt16)lrint(amplitude*sin(2*M_PI*440*t));
            samples[2*i+1]=(SInt16)lrint(amplitude*sin(2*M_PI*660*t));
        }
        UInt32 written=frames;
        status=AudioFileWritePackets(file,false,frames*format.mBytesPerFrame,NULL,start,&written,samples);
        if(!status&&written!=frames)status=kAudioFileUnspecifiedError;
    }
    if(file){OSStatus closeStatus=AudioFileClose(file);if(!status)status=closeStatus;}
    if(status&&error)*error=[NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:nil];
    return status==noErr;
#else
    AVAudioFormat *format=[[AVAudioFormat alloc] initStandardFormatWithSampleRate:rate channels:2];
    AVAudioFile *file=[[AVAudioFile alloc] initForWriting:[NSURL fileURLWithPath:path] settings:format.settings error:error];
    if(!file)return NO;
    AVAudioPCMBuffer *buffer=[[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:4096];
    AVAudioFramePosition count=llround(duration*rate);
    for(AVAudioFramePosition start=0;start<count;start+=4096){
        buffer.frameLength=(AVAudioFrameCount)MIN(4096,count-start);
        for(AVAudioFrameCount i=0;i<buffer.frameLength;i++){
            double t=(start+i)/rate;
            double envelope=MIN(1,MIN(t/0.02,(duration-t)/0.02));
            for(NSUInteger channel=0;channel<2;channel++)
                buffer.floatChannelData[channel][i]=(float)(0.25*MAX(0,envelope)*sin(2*M_PI*(channel?660:440)*t));
        }
        if(![file writeFromBuffer:buffer error:error])return NO;
    }
    return YES;
#endif
}

@interface RBSpeedValidationController : UIViewController
@property(nonatomic,strong) UILabel *label;
@property(nonatomic,strong) RBPlaybackSession *playback;
@property(nonatomic,strong) RBMediaControls *media;
#if !RB_IOS6
@property(nonatomic,strong) AVAudioNode *tappedNode;
#endif
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) NSMutableDictionary *report;
@property(nonatomic,strong) NSMutableDictionary *phaseReport;
@property(nonatomic,strong) NSMutableArray *results;
@property(nonatomic,strong) NSArray *cases;
@property(nonatomic,copy) NSString *fixtureDirectory;
@property(nonatomic) UIBackgroundTaskIdentifier assetTask;
@property(nonatomic) NSUInteger phase,step;
@property(nonatomic) double began,stepBegan,baseline,previousPosition;
@property(nonatomic) double steadyBegan,steadyStart,steadyLast,steadyEnded;
@property(nonatomic) double phaseRate,maxBackstep,lastProgress;
@property(nonatomic) BOOL started,done,phaseFinished;
@end

@implementation RBSpeedValidationController
- (void)viewDidLoad {
    [super viewDidLoad];self.view.backgroundColor=[UIColor whiteColor];
    self.label=[[UILabel alloc] initWithFrame:CGRectInset(self.view.bounds,30,30)];
    self.label.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    self.label.numberOfLines=0;self.label.textAlignment=NSTextAlignmentCenter;
    self.label.text=@"Preparing muted playback-speed tests…";[self.view addSubview:self.label];
    self.assetTask=UIBackgroundTaskInvalid;self.media=[RBMediaControls new];[self.media install];
    self.report=[NSMutableDictionary dictionary];self.results=[NSMutableArray array];
    self.report[@"runID"]=[NSUUID UUID].UUIDString;self.report[@"mode"]=@"playback-speed";
    self.report[@"startedAt"]=[NSDate date];self.report[@"muted"]=@YES;
    self.report[@"sourceToneHz"]=@[@440,@660];self.report[@"sourceDurationSeconds"]=@8;
#if !RB_IOS6
    self.report[@"enginePitchMethod"]=@"Post-TimePitch, pre-muted-mixer output PCM; steady positive zero-crossing frequency and output signal duration";
#endif
    self.report[@"audioPlayerPitchMethod"]=@"Apple documented enableRate/rate contract; independently captured audible pitch is not measured by this harness";
    self.report[@"syntheticInterruptionChecks"]=@YES;
    self.report[@"acousticOutputRecorded"]=@NO;
#if RB_IOS6
    self.cases=@[@{@"backend":@"AVAudioPlayer",@"rate":@0.5},@{@"backend":@"AVAudioPlayer",@"rate":@1.0},
                 @{@"backend":@"AVAudioPlayer",@"rate":@1.5},@{@"backend":@"AVAudioPlayer",@"rate":@2.0},
                 @{@"backend":@"AVAudioPlayer",@"rate":@0.5,@"dynamic":@YES}];
#else
    self.cases=@[@{@"backend":@"AVAudioEngine",@"rate":@0.5},@{@"backend":@"AVAudioEngine",@"rate":@1.0},
                 @{@"backend":@"AVAudioEngine",@"rate":@1.5},@{@"backend":@"AVAudioEngine",@"rate":@2.0},
                 @{@"backend":@"AVAudioPlayer",@"rate":@0.5},@{@"backend":@"AVAudioPlayer",@"rate":@1.0},
                 @{@"backend":@"AVAudioPlayer",@"rate":@1.5},@{@"backend":@"AVAudioPlayer",@"rate":@2.0},
                 @{@"backend":@"AVAudioEngine",@"rate":@0.5,@"dynamic":@YES},
                 @{@"backend":@"AVAudioPlayer",@"rate":@0.5,@"dynamic":@YES},
                 @{@"backend":@"AVAudioEngine",@"rate":@1.75,@"fallback":@YES}];
    if([RBValidationArguments() containsObject:@"--speed-fallback-only"]){
        self.cases=@[self.cases.lastObject];self.report[@"mode"]=@"playback-speed-fallback";
    }
#endif
    [[NSFileManager defaultManager] removeItemAtPath:RBSpeedReport(@"native-speed-result.plist") error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:RBSpeedReport(@"native-speed-progress.plist") error:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(startWhenActive) name:UIApplicationDidBecomeActiveNotification object:nil];
    dispatch_async(dispatch_get_main_queue(),^{[self startWhenActive];});
}
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];[_timer invalidate];
}
- (void)startWhenActive {
    if(self.started||self.done||[UIApplication sharedApplication].applicationState!=UIApplicationStateActive)return;
    self.started=YES;
#if RB_IOS6
    if([RBValidationArguments() containsObject:@"--speed-fallback-only"]){
        [self fail:@"AVAudioEngine fallback requires iOS 8. Run the AVAudioPlayer suite instead."];
        return;
    }
#endif
    NSString *cache=[NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES) firstObject];
    self.fixtureDirectory=[cache stringByAppendingPathComponent:[@"native-speed-fixtures-" stringByAppendingString:self.report[@"runID"]]];
    NSError *error=nil;
    if(![[NSFileManager defaultManager] createDirectoryAtPath:self.fixtureDirectory withIntermediateDirectories:YES attributes:nil error:&error]||
       !RBWriteTone([self.fixtureDirectory stringByAppendingPathComponent:@"tone-44100.caf"],44100,8,&error)||
       !RBWriteTone([self.fixtureDirectory stringByAppendingPathComponent:@"tone-48000.caf"],48000,2,&error)){
        [self fail:error.localizedDescription?:@"Could not generate test tone assets"];return;
    }
#if !RB_IOS6
    for(NSUInteger channel=0;channel<2;channel++)RBSpeedSamples[channel]=calloc(RBSpeedCaptureCapacity,sizeof(float));
    if(!RBSpeedSamples[0]||!RBSpeedSamples[1]){[self fail:@"Could not allocate bounded output-capture buffers"];return;}
#endif
    [self beginCase:0];
    if(self.done)return;
    self.timer=[NSTimer timerWithTimeInterval:0.05 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
}
- (void)beginAssetTask {
    if(self.assetTask!=UIBackgroundTaskInvalid)return;
    __weak RBSpeedValidationController *weakSelf=self;
    self.assetTask=[[UIApplication sharedApplication] beginBackgroundTaskWithExpirationHandler:^{[weakSelf fail:@"Speed-test asset task expired"];}];
}
- (void)endAssetTask {
    if(self.assetTask==UIBackgroundTaskInvalid)return;
    UIBackgroundTaskIdentifier task=self.assetTask;self.assetTask=UIBackgroundTaskInvalid;
    [[UIApplication sharedApplication] endBackgroundTask:task];
}
- (void)publishMedia {
    [self.media publishTitle:@"Muted speed validation" chapter:[NSString stringWithFormat:@"Case %lu",(unsigned long)self.phase+1]
                     session:self.playback chapterIndex:self.phase chapterCount:self.cases.count];
}
- (void)detachTap {
#if !RB_IOS6
    OSSpinLockLock(&RBSpeedCaptureLock);RBSpeedCaptureActive=NO;OSSpinLockUnlock(&RBSpeedCaptureLock);
    if(self.tappedNode){[self.tappedNode removeTapOnBus:0];self.tappedNode=nil;}
#endif
}
- (void)stopCase {
    [self.playback pause];[self detachTap];[self.playback stop];
    self.playback.failed=nil;self.playback.chapterFinished=nil;self.playback.stateChanged=nil;
    self.playback=nil;[self endAssetTask];
}
- (void)recordTransition:(NSString *)event {
    NSMutableArray *events=self.phaseReport[@"events"];
    if(!events){events=[NSMutableArray array];self.phaseReport[@"events"]=events;}
    if(events.count>=64)return;
    [events addObject:@{@"event":event,@"wallSeconds":@(RBSpeedNow()-self.began),@"state":@(self.playback.state),
                       @"backend":self.playback.backendName?:@"",@"cue":@(self.playback.cueIndex),
                       @"resource":self.playback.resource?:@"",@"sourceSeconds":@(self.playback.time),
                       @"chapterSeconds":@(self.playback.chapterTime),@"rate":@(self.playback.playbackRate)}];
}
- (void)observeSourceClock {
    if(!self.step||[self.cases[self.phase][@"dynamic"] boolValue]||self.playback.state==RBPlaybackIdle||self.playback.state==RBPlaybackFailed)return;
    double position=self.playback.chapterTime,backstep=self.previousPosition-position;
    if(backstep>self.maxBackstep&&backstep>0.00001)[self recordTransition:@"backward-source-step"];
    self.maxBackstep=MAX(self.maxBackstep,backstep);self.previousPosition=position;
}
- (void)writeProgress {
    self.report[@"phase"]=@(self.phase);self.report[@"step"]=@(self.step);
    self.report[@"elapsedSeconds"]=@(RBSpeedNow()-self.began);
    self.report[@"case"]=self.phase<self.cases.count?self.cases[self.phase]:@{};
    self.report[@"diagnostics"]=self.playback.diagnostics?:@{};self.report[@"results"]=self.results;
    [self.report writeToFile:RBSpeedReport(@"native-speed-progress.plist") atomically:YES];
}
- (void)fail:(NSString *)message {
    if(self.done)return;self.report[@"error"]=message?:@"Playback speed validation failed";
    self.report[@"failedCase"]=@(self.phase);self.report[@"failedStep"]=@(self.step);
    self.report[@"lastDiagnostics"]=self.playback.diagnostics?:@{};
    if(self.phaseReport)self.report[@"partialCase"]=self.phaseReport;
    [self finish:NO];
}
- (void)finish:(BOOL)ok {
    if(self.done)return;self.done=YES;
    [self.timer invalidate];self.timer=nil;[self stopCase];[self.media clear];
#if !RB_IOS6
    OSSpinLockLock(&RBSpeedCaptureLock);
    for(NSUInteger channel=0;channel<2;channel++){free(RBSpeedSamples[channel]);RBSpeedSamples[channel]=NULL;}
    OSSpinLockUnlock(&RBSpeedCaptureLock);
#endif
    if(self.fixtureDirectory)[[NSFileManager defaultManager] removeItemAtPath:self.fixtureDirectory error:nil];
    self.report[@"ok"]=@(ok);self.report[@"finishedAt"]=[NSDate date];self.report[@"results"]=self.results;
    mach_task_basic_info_data_t info;mach_msg_type_number_t count=MACH_TASK_BASIC_INFO_COUNT;
    if(task_info(mach_task_self(),MACH_TASK_BASIC_INFO,(task_info_t)&info,&count)==KERN_SUCCESS)
        self.report[@"peakResidentBytes"]=@(info.resident_size_max);
    [self.report writeToFile:RBSpeedReport(@"native-speed-result.plist") atomically:YES];
#if RB_IOS6
    self.label.text=ok?@"AVAudioPlayer speed tests passed. Pitch was not measured.":self.report[@"error"];
#else
    self.label.text=ok?@"Playback speed tests passed.\n\nEngine pitch measured after the time effect.\nAVAudioPlayer pitch follows Apple’s API contract; no acoustic recording was made.":self.report[@"error"];
#endif
}
- (NSArray *)sourceCues:(BOOL)fallback {
    NSMutableArray *cues=[NSMutableArray array];
    for(NSUInteger i=0;i<(fallback?6:8);i++)[cues addObject:@{@"audio":@"tone-44100.caf",@"begin":@(i),@"end":@(i+1),@"fragment":[NSString stringWithFormat:@"tone-%lu",(unsigned long)i]}];
    if(fallback)[cues addObject:@{@"audio":@"tone-48000.caf",@"begin":@0,@"end":@2,@"fragment":@"mixed-rate"}];
    return cues;
}
- (void)beginCase:(NSUInteger)index {
    [self stopCase];if(self.done)return;
    if(index>=self.cases.count){[self finish:YES];return;}
    self.phase=index;self.step=0;self.phaseFinished=NO;self.maxBackstep=0;self.previousPosition=0;
    self.steadyBegan=0;self.steadyStart=0;self.steadyLast=0;self.steadyEnded=0;
    self.began=RBSpeedNow();self.stepBegan=self.began;self.lastProgress=0;
    NSDictionary *test=self.cases[index];self.phaseRate=[test[@"rate"] doubleValue];
    self.phaseReport=[test mutableCopy];self.playback=[RBPlaybackSession new];
    self.playback.muted=YES;self.playback.backendPreference=[test[@"backend"] isEqual:@"AVAudioPlayer"]?RBPlaybackBackendAudioPlayer:RBPlaybackBackendAudioEngine;
    self.playback.playbackRate=NAN;BOOL normalizes=self.playback.playbackRate==1;
    self.playback.playbackRate=0.1;normalizes=normalizes&&self.playback.playbackRate==0.5;
    self.playback.playbackRate=5;normalizes=normalizes&&self.playback.playbackRate==2;
    self.playback.playbackRate=self.phaseRate;self.phaseReport[@"normalizedRateRange"]=@(normalizes);
    if(!normalizes){[self fail:@"Playback rate normalization failed"];return;}
    BOOL steady=![test[@"dynamic"] boolValue]&&![test[@"fallback"] boolValue];
    self.playback.diagnosticTailDrainSeconds=steady?0.5:0;
    __weak RBSpeedValidationController *weakSelf=self;
    self.playback.assetLoader=^(NSString *member,RBAssetCompletion completion){
        RBSpeedValidationController *s=weakSelf;if(!s)return;[s beginAssetTask];
        NSString *path=[s.fixtureDirectory stringByAppendingPathComponent:member];
        double delay=([test[@"fallback"] boolValue]&&[member isEqual:@"tone-48000.caf"]&&[s.playback.backendName isEqual:@"AVAudioEngine"])?2.0:0.02;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            completion(path,nil);
        });
    };
    self.playback.failed=^(NSError *error){[weakSelf fail:error.localizedDescription];};
    self.playback.stateChanged=^(RBPlaybackState state){
        RBSpeedValidationController *s=weakSelf;[s publishMedia];[s observeSourceClock];[s recordTransition:@"state"];
        if(state==RBPlaybackPlaying||state==RBPlaybackPaused||state==RBPlaybackFinished||state==RBPlaybackFailed)[s endAssetTask];
    };
    self.playback.chapterFinished=^{weakSelf.phaseFinished=YES;};
    self.label.text=[NSString stringWithFormat:@"Muted playback-speed test %lu/%lu\n%@ at %.2f×%@",(unsigned long)index+1,(unsigned long)self.cases.count,test[@"backend"],self.phaseRate,[test[@"dynamic"] boolValue]?@"\nLive rate, seek and recovery":@""];
    [self.playback openCues:[self sourceCues:[test[@"fallback"] boolValue]] start:0 offset:0 autoplay:NO];
    [self writeProgress];
}
#if !RB_IOS6
- (BOOL)attachOutputCapture {
    if(![self.playback.backendName isEqual:@"AVAudioEngine"])return NO;
    AVAudioNode *output=self.playback.diagnosticOutputNode;
    if(!output)return NO;
    OSSpinLockLock(&RBSpeedCaptureLock);
    RBSpeedSampleCount=0;RBSpeedTapCallbacks=0;RBSpeedSampleRate=0;
    RBSpeedCaptureActive=YES;RBSpeedCaptureValid=YES;RBSpeedCaptureOverflow=NO;
    OSSpinLockUnlock(&RBSpeedCaptureLock);
    self.tappedNode=output;
    [output installTapOnBus:0 bufferSize:1024 format:[output outputFormatForBus:0] block:^(AVAudioPCMBuffer *buffer,AVAudioTime *when){
        OSSpinLockLock(&RBSpeedCaptureLock);
        if(RBSpeedCaptureActive){
            RBSpeedTapCallbacks++;
            if(buffer.format.commonFormat!=AVAudioPCMFormatFloat32||buffer.format.isInterleaved||buffer.format.channelCount!=2||!buffer.floatChannelData){RBSpeedCaptureValid=NO;}
            else{
                if(RBSpeedSampleRate>0&&fabs(buffer.format.sampleRate-RBSpeedSampleRate)>0.01)RBSpeedCaptureValid=NO;
                RBSpeedSampleRate=buffer.format.sampleRate;
                NSUInteger count=MIN((NSUInteger)buffer.frameLength,RBSpeedCaptureCapacity-RBSpeedSampleCount);
                if(count<buffer.frameLength)RBSpeedCaptureOverflow=YES;
                for(NSUInteger channel=0;channel<2;channel++)memcpy(RBSpeedSamples[channel]+RBSpeedSampleCount,buffer.floatChannelData[channel],count*sizeof(float));
                RBSpeedSampleCount+=count;
            }
        }
        OSSpinLockUnlock(&RBSpeedCaptureLock);
    }];
    return YES;
}
- (NSDictionary *)analyzeOutput {
    // Capture is inactive and its tap removed before this CPU-only analysis.
    NSMutableDictionary *result=[NSMutableDictionary dictionary];
    result[@"frames"]=@(RBSpeedSampleCount);result[@"sampleRate"]=@(RBSpeedSampleRate);result[@"callbacks"]=@(RBSpeedTapCallbacks);
    result[@"formatOK"]=@(RBSpeedCaptureValid);result[@"overflow"]=@(RBSpeedCaptureOverflow);
    NSMutableArray *channels=[NSMutableArray array];BOOL ok=RBSpeedCaptureValid&&!RBSpeedCaptureOverflow&&RBSpeedSampleRate>0;
    for(NSUInteger channel=0;channel<2;channel++){
        NSUInteger first=NSNotFound,last=0;
        for(NSUInteger i=0;i<RBSpeedSampleCount;i++)if(fabs(RBSpeedSamples[channel][i])>0.005){if(first==NSNotFound)first=i;last=i;}
        double duration=first==NSNotFound?0:(last-first+1)/RBSpeedSampleRate;
        NSUInteger margin=(NSUInteger)(0.5*RBSpeedSampleRate);
        NSUInteger begin=first==NSNotFound?0:MIN(first+margin,RBSpeedSampleCount),end=last>margin?last-margin:0;
        NSUInteger crossings=0;double firstCrossing=0,lastCrossing=0,power=0;
        if(end>begin+1){
            for(NSUInteger i=begin+1;i<=end;i++){
                double previous=RBSpeedSamples[channel][i-1],current=RBSpeedSamples[channel][i];power+=current*current;
                if(previous<=0&&current>0){
                    double crossing=(double)(i-1)-previous/(current-previous);
                    if(!crossings)firstCrossing=crossing;lastCrossing=crossing;crossings++;
                }
            }
        }
        double measured=crossings>1?(crossings-1)*RBSpeedSampleRate/(lastCrossing-firstCrossing):0;
        double expected=channel?660:440,rms=end>begin?sqrt(power/(end-begin)):0;
        double durationError=duration-8.0/self.phaseRate;
        BOOL channelOK=first!=NSNotFound&&fabs(measured-expected)<=expected*0.015&&fabs(durationError)<=0.25&&rms>0.05;
        ok=ok&&channelOK;
        [channels addObject:@{@"frequencyHz":@(measured),@"expectedHz":@(expected),@"frequencyErrorHz":@(measured-expected),
                              @"signalDurationSeconds":@(duration),@"expectedDurationSeconds":@(8.0/self.phaseRate),
                              @"durationErrorSeconds":@(durationError),@"rms":@(rms),@"positiveCrossings":@(crossings),@"ok":@(channelOK)}];
    }
    result[@"channels"]=channels;result[@"ok"]=@(ok);return result;
}
#endif
- (void)completeCase {
    NSDictionary *test=self.cases[self.phase];
    self.phaseReport[@"diagnostics"]=self.playback.diagnostics?:@{};
    if(![test[@"fallback"] boolValue]&&(![self.playback.backendName isEqual:test[@"backend"]]||[self.playback.diagnostics[@"fallbackCount"] unsignedIntegerValue]!=0)){
        [self fail:@"A speed case unexpectedly changed backend"];return;
    }
    self.phaseReport[@"maximumBackwardSourceStepSeconds"]=@(self.maxBackstep);
    if(![test[@"dynamic"] boolValue]){
        self.phaseReport[@"finalSourceSeconds"]=@(self.playback.chapterTime);
        self.phaseReport[@"finalResourceSeconds"]=@(self.playback.time);
        double expectedResourceEnd=[test[@"fallback"] boolValue]?2:8;
        if(fabs(self.playback.chapterTime-8)>0.02||fabs(self.playback.time-expectedResourceEnd)>0.02){[self fail:@"Rate playback did not retain coherent chapter and resource endpoints"];return;}
    }
    if([test[@"fallback"] boolValue]){
        BOOL fallback=[self.playback.backendName isEqual:@"AVAudioPlayer"]&&[self.playback.diagnostics[@"fallbackCount"] unsignedIntegerValue]==1&&
            fabs(self.playback.playbackRate-1.75)<0.0001&&fabs([self.playback.diagnostics[@"effectivePlayerRate"] doubleValue]-1.75)<0.0001;
        self.phaseReport[@"rateSurvivesActiveFormatFallback"]=@(fallback);
        if(!fallback){[self fail:@"Speed was not preserved through the mixed-format fallback"];return;}
    }else if(![test[@"dynamic"] boolValue]){
        double elapsed=self.steadyEnded-self.steadyBegan,source=self.steadyLast-self.steadyStart;
        double observed=elapsed>0?source/elapsed:0;
        self.phaseReport[@"steadyWallSeconds"]=@(elapsed);self.phaseReport[@"steadySourceSeconds"]=@(source);
        self.phaseReport[@"observedSourceRate"]=@(observed);
        BOOL clockOK=elapsed>1&&fabs(observed-self.phaseRate)<=self.phaseRate*0.05+0.01;
        self.phaseReport[@"sourceClockRateOK"]=@(clockOK);
        if(!clockOK){[self fail:@"Source sample-clock advance did not match selected playback speed"];return;}
#if !RB_IOS6
        if([test[@"backend"] isEqual:@"AVAudioEngine"]){
            [self detachTap];NSDictionary *capture=[self analyzeOutput];self.phaseReport[@"transformedOutput"]=capture;
            if(![capture[@"ok"] boolValue]){[self fail:@"Post-TimePitch output pitch or tempo did not match the source tone"];return;}
        }else
#endif
            self.phaseReport[@"pitchPCMMeasured"]=@NO;
    }
    if(self.maxBackstep>0.03){[self fail:@"Source clock moved backward during uninterrupted speed playback"];return;}
    self.phaseReport[@"ok"]=@YES;[self.results addObject:self.phaseReport];
    [self beginCase:self.phase+1];
}
- (void)tickDynamic:(double)now {
    double position=self.playback.chapterTime;
    if(self.step==1&&position>=1.2){
        double before=position;self.playback.playbackRate=2;
        double after=self.playback.chapterTime;
        self.phaseReport[@"liveRatePositionDeltaSeconds"]=@(after-before);
        if(fabs(after-before)>0.06){[self fail:@"Live speed change altered the source position"];return;}
        self.baseline=after;self.stepBegan=now;self.step=2;
    }else if(self.step==2&&now-self.stepBegan>=0.9){
        double observed=(position-self.baseline)/(now-self.stepBegan);self.phaseReport[@"liveRateObserved"]=@(observed);
        if(fabs(observed-2)>0.18){[self fail:@"Live 2× speed did not advance at the requested rate"];return;}
        [self.playback pause];self.playback.playbackRate=0.75;
        [self.playback seekToCue:4 offset:0.25 autoplay:NO];self.step=3;self.stepBegan=now;
    }else if(self.step==3&&self.playback.state==RBPlaybackPaused){
        double error=fabs(position-4.25);self.phaseReport[@"pausedSeekErrorSeconds"]=@(error);
        if(error>0.03||fabs(self.playback.playbackRate-0.75)>0.001){[self fail:@"Paused seek or its playback speed was incorrect"];return;}
        self.baseline=position;self.stepBegan=now;self.step=4;
    }else if(self.step==4&&now-self.stepBegan>=0.35){
        self.phaseReport[@"pausedClockDriftSeconds"]=@(fabs(position-self.baseline));
        if(fabs(position-self.baseline)>0.015){[self fail:@"Source clock advanced while paused after changing speed"];return;}
        [self.playback play];self.baseline=self.playback.chapterTime;self.stepBegan=now;self.step=5;
    }else if(self.step==5&&now-self.stepBegan>=0.9){
        double observed=(position-self.baseline)/(now-self.stepBegan);self.phaseReport[@"postSeekObservedRate"]=@(observed);
        if(fabs(observed-0.75)>0.10){[self fail:@"Speed was not retained across paused seeking and resume"];return;}
        [[NSNotificationCenter defaultCenter] postNotificationName:AVAudioSessionInterruptionNotification object:[AVAudioSession sharedInstance]
                                                         userInfo:@{AVAudioSessionInterruptionTypeKey:@(AVAudioSessionInterruptionTypeBegan)}];
        self.baseline=self.playback.chapterTime;self.stepBegan=now;self.step=6;
    }else if(self.step==6&&now-self.stepBegan>=0.35){
        if(self.playback.state!=RBPlaybackPaused||fabs(position-self.baseline)>0.02){[self fail:@"Speed playback failed to hold position during a synthetic interruption"];return;}
        [[NSNotificationCenter defaultCenter] postNotificationName:AVAudioSessionInterruptionNotification object:[AVAudioSession sharedInstance]
                                                         userInfo:@{AVAudioSessionInterruptionTypeKey:@(AVAudioSessionInterruptionTypeEnded),AVAudioSessionInterruptionOptionKey:@(AVAudioSessionInterruptionOptionShouldResume)}];
        self.stepBegan=now;self.step=7;
    }else if(self.step==7&&self.playback.state==RBPlaybackPlaying){
        self.baseline=position;self.stepBegan=now;self.step=8;
    }else if(self.step==8&&now-self.stepBegan>=1.0){
        double observed=(position-self.baseline)/(now-self.stepBegan);
        self.phaseReport[@"postInterruptionObservedRate"]=@(observed);
        BOOL ok=fabs(self.playback.playbackRate-0.75)<0.001&&fabs(observed-0.75)<0.10;
        self.phaseReport[@"rateSurvivesSyntheticInterruption"]=@(ok);
        if(!ok){[self fail:@"Speed was not restored after a synthetic interruption"];return;}
        [self.playback pause];[self.playback seekToCue:1 offset:0.125 autoplay:NO];
        self.stepBegan=now;self.step=9;
    }else if(self.step==9&&self.playback.state==RBPlaybackPaused){
        double error=fabs(position-1.125);self.phaseReport[@"backwardSeekErrorSeconds"]=@(error);
        if(error>0.03){[self fail:@"A backwards seek retained the preceding source-clock floor"];return;}
        self.baseline=position;self.stepBegan=now;self.step=10;
    }else if(self.step==10&&now-self.stepBegan>=0.35){
        if(fabs(position-1.125)>0.03||fabs(position-self.baseline)>0.015){[self fail:@"Paused backwards seek did not retain its requested source position"];return;}
        self.phaseReport[@"backwardSeekResetsSourceClockFloor"]=@YES;
        [self.playback play];self.baseline=self.playback.chapterTime;self.stepBegan=now;self.step=11;
    }else if(self.step==11&&self.playback.state==RBPlaybackPlaying&&position>self.baseline+0.2){
        [[NSNotificationCenter defaultCenter] postNotificationName:AVAudioSessionInterruptionNotification object:[AVAudioSession sharedInstance]
                                                         userInfo:@{AVAudioSessionInterruptionTypeKey:@(AVAudioSessionInterruptionTypeBegan)}];
        [self.playback seekToCue:2 offset:0.25 autoplay:NO];self.stepBegan=now;self.step=12;
    }else if(self.step==12&&self.playback.state==RBPlaybackPaused){
        if(fabs(position-2.25)>0.03||fabs(self.playback.playbackRate-0.75)>0.001){[self fail:@"Paused seek during interruption lost its target or playback speed"];return;}
        self.baseline=position;
        [[NSNotificationCenter defaultCenter] postNotificationName:AVAudioSessionInterruptionNotification object:[AVAudioSession sharedInstance]
                                                         userInfo:@{AVAudioSessionInterruptionTypeKey:@(AVAudioSessionInterruptionTypeEnded),AVAudioSessionInterruptionOptionKey:@(AVAudioSessionInterruptionOptionShouldResume)}];
        self.stepBegan=now;self.step=13;
    }else if(self.step==13&&now-self.stepBegan>=0.45){
        BOOL paused=self.playback.state==RBPlaybackPaused&&fabs(position-self.baseline)<0.015&&fabs(self.playback.playbackRate-0.75)<0.001;
        self.phaseReport[@"pausedSeekCancelsInterruptionResume"]=@(paused);
        if(!paused){[self fail:@"Interruption end ignored the user's paused seek intent"];return;}
        // Begin while already paused, then explicitly request playback by
        // seeking. This must replace the initial do-not-resume intent too.
        [[NSNotificationCenter defaultCenter] postNotificationName:AVAudioSessionInterruptionNotification object:[AVAudioSession sharedInstance]
                                                         userInfo:@{AVAudioSessionInterruptionTypeKey:@(AVAudioSessionInterruptionTypeBegan)}];
        [self.playback seekToCue:1 offset:0.5 autoplay:YES];self.stepBegan=now;self.step=14;
    }else if(self.step==14&&self.playback.state==RBPlaybackPaused){
        if(fabs(position-1.5)>0.03||fabs(self.playback.playbackRate-0.75)>0.001){[self fail:@"Autoplay seek during interruption lost its target or playback speed"];return;}
        [[NSNotificationCenter defaultCenter] postNotificationName:AVAudioSessionInterruptionNotification object:[AVAudioSession sharedInstance]
                                                         userInfo:@{AVAudioSessionInterruptionTypeKey:@(AVAudioSessionInterruptionTypeEnded),AVAudioSessionInterruptionOptionKey:@(AVAudioSessionInterruptionOptionShouldResume)}];
        self.stepBegan=now;self.step=15;
    }else if(self.step==15&&self.playback.state==RBPlaybackPlaying){
        self.baseline=position;self.stepBegan=now;self.step=16;
    }else if(self.step==16&&now-self.stepBegan>=1.0){
        double observed=(position-self.baseline)/(now-self.stepBegan);
        BOOL resumed=self.playback.state==RBPlaybackPlaying&&fabs(self.playback.playbackRate-0.75)<0.001&&fabs(observed-0.75)<0.10;
        self.phaseReport[@"autoplaySeekDuringInterruptionResumes"]=@(resumed);
        self.phaseReport[@"autoplaySeekRecoveryObservedRate"]=@(observed);
        if(!resumed){[self fail:@"Interruption end ignored the user's autoplay seek intent or rate"];return;}
        [self completeCase];
    }
}
- (void)tick:(NSTimer *)timer {
    if(self.done)return;double now=RBSpeedNow();NSDictionary *test=self.cases[self.phase];
    BOOL dynamic=[test[@"dynamic"] boolValue],fallback=[test[@"fallback"] boolValue];
    if(now-self.began>35){[self fail:@"Playback speed case timed out"];return;}
    if(now-self.lastProgress>=0.5){self.lastProgress=now;[self writeProgress];}
    if(self.step==0){
        if(self.playback.state!=RBPlaybackPaused)return;
        if(![self.playback.backendName isEqual:test[@"backend"]]){[self fail:@"The requested speed-test backend was not selected"];return;}
#if !RB_IOS6
        if(!dynamic&&!fallback&&[test[@"backend"] isEqual:@"AVAudioEngine"]&&![self attachOutputCapture]){[self fail:@"Post-effect output capture was unavailable"];return;}
#endif
        [self.playback play];self.step=1;self.stepBegan=now;return;
    }
    if(dynamic){[self tickDynamic:now];return;}
    double position=self.playback.chapterTime;
    [self observeSourceClock];
    if(self.playback.state==RBPlaybackPlaying&&position>=1.0&&position<=7.0){
        if(!self.steadyBegan){self.steadyBegan=now;self.steadyStart=position;}
        self.steadyLast=position;self.steadyEnded=now;
    }
    if(self.phaseFinished)[self completeCase];
}
@end

void RBRunSpeedValidation(UIViewController *host) {
    RBSpeedValidationController *controller=[RBSpeedValidationController new];
    controller.modalPresentationStyle=UIModalPresentationFullScreen;
    [host presentViewController:controller animated:NO completion:nil];
}
