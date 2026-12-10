#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <mach/mach.h>
#import <math.h>
#import "RBPlaybackSession.h"
#import "RBMediaControls.h"

#define RATE 44100
#define CLIP 33075
#define SEGMENTS 160
#define AAC_CLIP 22050
#define AAC_SEGMENTS 8
#define AAC_CAPACITY (RATE*7)

typedef struct {
    NSUInteger callbacks, frames, leading, compared, errors[2], timestampDiscontinuities;
    double squaredError[2], maximumError[2];
    AVAudioFramePosition lastEnd;
    BOOL hasTimestamp, formatOK, found;
} PCMValidation;
static PCMValidation pcm;
static void ClearMemory(void *address,NSUInteger length){volatile unsigned char *p=address;while(length--)*p++=0;}
typedef struct {
    float frames[2][AAC_CAPACITY];
    NSUInteger count, callbacks, timestampDiscontinuities;
    AVAudioFramePosition lastEnd;
    BOOL hasTimestamp, formatOK;
} AACCapture;
static AACCapture aac;
static float references[2][2][AAC_CLIP];

static float Marker(NSUInteger file,NSUInteger channel,NSUInteger sourceFrame) {
    NSInteger v;
    if(file)v=channel?8192-(sourceFrame%241)*8:-8192+(sourceFrame%227)*8;
    else v=channel?-4096+(sourceFrame%239)*8:4096+(sourceFrame%251)*8;
    return (float)v/32768.f;
}
static NSString *ReportPath(NSString *name) {
    return [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:name];
}
@interface PlaybackValidationController : UIViewController
@property(nonatomic,strong) UILabel *label;
@property(nonatomic,strong) RBPlaybackSession *session;
@property(nonatomic,strong) RBMediaControls *media;
@property(nonatomic) UIBackgroundTaskIdentifier handoffTask;
@property(nonatomic,strong) AVAudioPlayerNode *tappedNode;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) NSMutableDictionary *report;
@property(nonatomic,strong) NSMutableDictionary *phaseReport;
@property(nonatomic,strong) NSArray *cues;
@property(nonatomic) NSUInteger phase, step, assetRequests, cueEvents, maxQueue, maxResources;
@property(nonatomic) double began, stepBegan, baseline, lastChapterTime, maxWallClockError, backgroundSeconds, lastTick;
@property(nonatomic) BOOL phaseFinished, done, backgroundObserved, clockMonotonic;
@property(nonatomic) BOOL validationStarted;
@property(nonatomic,strong) NSString *mode;
@property(nonatomic,copy) RBAssetCompletion handoffMismatchCompletion;
@property(nonatomic,copy) RBAssetCompletion handoffReplacementCompletion;
@property(nonatomic,copy) NSString *handoffMismatchPath;
@property(nonatomic,copy) NSString *handoffReplacementPath;
@property(nonatomic,strong) NSDictionary *handoffPosition;
@property(nonatomic) NSUInteger handoffCase, coldSeekCount;
@end

@implementation PlaybackValidationController
- (void)viewDidLoad {
    [super viewDidLoad];self.view.backgroundColor=[UIColor whiteColor];
    self.handoffTask=UIBackgroundTaskInvalid;self.media=[RBMediaControls new];[self.media install];
    self.label=[[UILabel alloc] initWithFrame:CGRectInset(self.view.bounds,30,30)];
    self.label.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    self.label.numberOfLines=0;self.label.textAlignment=NSTextAlignmentCenter;
    self.label.text=@"Testing native audio, muted";[self.view addSubview:self.label];
    self.report=[NSMutableDictionary dictionary];
    self.report[@"runID"]=[[NSUUID UUID] UUIDString];
    self.report[@"startedAt"]=[NSDate date];
    NSArray *args=[NSProcessInfo processInfo].arguments;
    self.mode=[args containsObject:@"--handoff-controls"]?@"handoff-controls":[args containsObject:@"--controls-only"]?@"controls":[args containsObject:@"--aac-only"]?@"aac":[args containsObject:@"--sustained-only"]?@"sustained":[args containsObject:@"--retirement-only"]?@"retirement":[args containsObject:@"--background-fallback"]?@"background-fallback":@"all";
    self.report[@"mode"]=self.mode;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(background:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(startWhenActive) name:UIApplicationDidBecomeActiveNotification object:nil];
    dispatch_async(dispatch_get_main_queue(),^{[self startWhenActive];});
}
- (void)startWhenActive {
    if(self.validationStarted||[UIApplication sharedApplication].applicationState!=UIApplicationStateActive)return;
    self.validationStarted=YES;
    [self runPhase:[self.mode isEqual:@"handoff-controls"]?7:[self.mode isEqual:@"controls"]?2:[self.mode isEqual:@"aac"]?1:[self.mode isEqual:@"retirement"]?5:[self.mode isEqual:@"background-fallback"]?6:0];
}
- (void)background:(NSNotification *)note { self.backgroundObserved=YES; }
// Match the reader host: finite extraction/handoff work and native media state
// remain host responsibilities, outside the replaceable playback backend.
- (void)beginHandoffTask {
    if(self.handoffTask!=UIBackgroundTaskInvalid)return;
    __weak PlaybackValidationController *weakSelf=self;
    self.handoffTask=[[UIApplication sharedApplication] beginBackgroundTaskWithName:@"Playback test audio handoff" expirationHandler:^{
        PlaybackValidationController *r=weakSelf;[r.session pause];[r endHandoffTask];[r fail:@"Background handoff task expired"];
    }];
}
- (void)endHandoffTask {
    if(self.handoffTask==UIBackgroundTaskInvalid)return;
    UIBackgroundTaskIdentifier task=self.handoffTask;self.handoffTask=UIBackgroundTaskInvalid;
    [[UIApplication sharedApplication] endBackgroundTask:task];
}
- (void)publishMedia {
    if(self.session.state==RBPlaybackIdle||self.session.state==RBPlaybackFailed){[self.media clear];return;}
    [self.media publishTitle:@"Native playback validation" chapter:self.mode session:self.session chapterIndex:0 chapterCount:1];
}
- (NSArray *)markerCues {
    NSMutableArray *array=[NSMutableArray array];
    for(NSUInteger i=0;i<SEGMENTS;i++){
        double start=i%2?0.2:0.1;
        [array addObject:@{@"audio":i%2?@"marker-b.wav":@"marker-a.wav",@"fragment":[NSString stringWithFormat:@"cue-%lu",(unsigned long)i],@"begin":@(start),@"end":@(start+0.75)}];
    }
    return array;
}
- (void)detachTap {
    if(self.tappedNode){[self.tappedNode removeTapOnBus:0];self.tappedNode=nil;}
}
- (void)shutdown {
    [self.timer invalidate];self.timer=nil;
    [self.session pause];[self detachTap];[self.session stop];self.session=nil;
    self.handoffMismatchCompletion=nil;self.handoffReplacementCompletion=nil;
    self.handoffMismatchPath=nil;self.handoffReplacementPath=nil;self.handoffPosition=nil;
    [self endHandoffTask];[self.media clear];
}
- (void)fail:(NSString *)message {
    if(self.done)return;
    self.report[@"error"]=message?:@"Audio test failed";
    self.report[@"failedPhase"]=@(self.phase);self.report[@"failedStep"]=@(self.step);
    self.report[@"lastDiagnostics"]=self.session.diagnostics?:@{};
    if(self.phaseReport)self.report[@"partialPhase"]=self.phaseReport;
    [self finish:NO];
}
- (void)finish:(BOOL)ok {
    if(self.done)return;self.done=YES;[self shutdown];
    self.report[@"ok"]=@(ok);self.report[@"muted"]=@YES;self.report[@"finishedAt"]=[NSDate date];
    mach_task_basic_info_data_t info;mach_msg_type_number_t count=MACH_TASK_BASIC_INFO_COUNT;
    if(task_info(mach_task_self(),MACH_TASK_BASIC_INFO,(task_info_t)&info,&count)==KERN_SUCCESS)self.report[@"peakResidentBytes"]=@(info.resident_size_max);
    [self.report writeToFile:ReportPath(@"native-backend-result.plist") atomically:YES];
    self.label.text=ok?@"Playback backend tests passed":self.report[@"error"];
}
- (void)writeProgress {
    self.report[@"phase"]=@(self.phase);self.report[@"step"]=@(self.step);
    self.report[@"elapsed"]=@([NSProcessInfo processInfo].systemUptime-self.began);
    self.report[@"backend"]=self.session.backendName?:@"";
    self.report[@"diagnostics"]=self.session.diagnostics?:@{};
    [self.report writeToFile:ReportPath(@"native-backend-progress.plist") atomically:YES];
}
- (void)runPhase:(NSUInteger)phase {
    [self shutdown];if(self.done)return;
    self.phase=phase;self.step=0;self.assetRequests=0;self.cueEvents=0;self.maxQueue=0;self.maxResources=0;self.coldSeekCount=0;
    self.phaseFinished=NO;self.clockMonotonic=YES;self.lastChapterTime=-1;self.maxWallClockError=0;self.backgroundSeconds=0;
    self.began=[NSProcessInfo processInfo].systemUptime;self.stepBegan=self.began;self.lastTick=self.began;
    self.phaseReport=[NSMutableDictionary dictionary];self.session=[RBPlaybackSession new];self.session.muted=YES;
    self.session.backendPreference=phase==3?RBPlaybackBackendAudioPlayer:RBPlaybackBackendAutomatic;
    self.session.diagnosticTailDrainSeconds=phase<2?0.5:0;
    __weak PlaybackValidationController *weakSelf=self;
    self.session.assetLoader=^(NSString *member,RBAssetCompletion completion){
        PlaybackValidationController *r=weakSelf;if(!r)return;r.assetRequests++;[r beginHandoffTask];
        if(r.phase==5&&[member isEqual:@"marker-c.wav"]){NSSet *owned=r.session.protectedResources;r.phaseReport[@"protectedAtThirdLoad"]=owned.allObjects;r.phaseReport[@"retainsReusedSource"]=@([owned containsObject:@"marker-a.wav"]&&![owned containsObject:@"marker-b.wav"]);}
        NSString *path=[[NSBundle mainBundle] pathForResource:member.stringByDeletingPathExtension ofType:member.pathExtension];
        if(r.phase==7&&path){
            if([r.session.backendName isEqual:@"AVAudioEngine"]&&[member isEqual:@"marker-mixed.wav"]){
                r.handoffMismatchCompletion=completion;r.handoffMismatchPath=path;return;
            }
            if([r.session.backendName isEqual:@"AVAudioPlayer"]&&[member isEqual:@"marker-a.wav"]){
                r.handoffReplacementCompletion=completion;r.handoffReplacementPath=path;return;
            }
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.02*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            completion(path,path?nil:[NSError errorWithDomain:@"PlaybackValidation" code:1 userInfo:@{NSLocalizedDescriptionKey:@"Missing fixture audio"}]);
        });
    };
    self.session.cueChanged=^(NSUInteger index,NSDictionary *cue){ weakSelf.cueEvents++;[weakSelf publishMedia]; };
    self.session.stateChanged=^(RBPlaybackState state){
        PlaybackValidationController *r=weakSelf;[r publishMedia];
        if(state==RBPlaybackPlaying||state==RBPlaybackPaused||state==RBPlaybackFinished||state==RBPlaybackFailed)[r endHandoffTask];
    };
    self.session.failed=^(NSError *error){[weakSelf fail:error.localizedDescription];};
    self.session.chapterFinished=^{weakSelf.phaseFinished=YES;};
    if(phase==0||phase==2||phase==3)self.cues=[self markerCues];
    else if(phase==1){
        NSMutableArray *cues=[NSMutableArray array];
        for(NSUInteger i=0;i<AAC_SEGMENTS;i++){
            double start=i%2?0.2:0.1;
            [cues addObject:@{@"audio":i%2?@"compressed-b.m4a":@"compressed-a.m4a",@"fragment":[NSString stringWithFormat:@"aac-%lu",(unsigned long)i],@"begin":@(start),@"end":@(start+0.5)}];
        }
        self.cues=cues;
    }else if(phase==4)self.cues=@[@{@"audio":@"marker-a.wav",@"fragment":@"normal",@"begin":@0.1,@"end":@0.6},@{@"audio":@"marker-mixed.wav",@"fragment":@"mixed",@"begin":@0.2,@"end":@0.7}];
    else if(phase==6){NSMutableArray *cues=[NSMutableArray array];for(NSUInteger i=0;i<48;i++)[cues addObject:@{@"audio":@"marker-a.wav",@"fragment":[NSString stringWithFormat:@"before-fallback-%lu",(unsigned long)i],@"begin":@0.1,@"end":@0.85}];[cues addObject:@{@"audio":@"marker-mixed.wav",@"fragment":@"after-fallback",@"begin":@0.1,@"end":@0.85}];self.cues=cues;}
    else if(phase==7){
        NSMutableArray *cues=[NSMutableArray array];
        for(NSUInteger i=0;i<8;i++)[cues addObject:@{@"audio":@"marker-a.wav",@"fragment":[NSString stringWithFormat:@"held-%lu",(unsigned long)i],@"begin":@0.1,@"end":@0.85}];
        [cues addObject:@{@"audio":@"marker-mixed.wav",@"fragment":@"held-mixed",@"begin":@0.1,@"end":@0.85}];self.cues=cues;
    }
    else {NSMutableArray *cues=[NSMutableArray array];for(NSString *member in @[@"marker-a.wav",@"marker-b.wav",@"marker-a.wav",@"marker-c.wav"])[cues addObject:@{@"audio":member,@"fragment":[NSString stringWithFormat:@"retirement-%lu",(unsigned long)cues.count],@"begin":@0.1,@"end":@0.85}];self.cues=cues;}
    [self.session openCues:self.cues start:phase==2?7:0 offset:phase==2?0.25:0 autoplay:NO];
    self.timer=[NSTimer timerWithTimeInterval:0.1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
    [self writeProgress];
}
- (BOOL)attachPCMTap {
    ClearMemory(&pcm,sizeof(pcm));pcm.formatOK=YES;
    AVAudioPlayerNode *node=self.session.diagnosticPlayerNode;
    AVAudioFormat *format=[node outputFormatForBus:0];
    if(!node||format.sampleRate!=RATE||format.channelCount!=2||format.commonFormat!=AVAudioPCMFormatFloat32)return NO;
    [node installTapOnBus:0 bufferSize:1024 format:format block:^(AVAudioPCMBuffer *buffer,AVAudioTime *time){
        pcm.callbacks++;
        if(!buffer.floatChannelData||buffer.format.channelCount!=2){pcm.formatOK=NO;return;}
        if(time.isSampleTimeValid){
            if(pcm.hasTimestamp&&time.sampleTime!=pcm.lastEnd)pcm.timestampDiscontinuities++;
            pcm.hasTimestamp=YES;pcm.lastEnd=time.sampleTime+buffer.frameLength;
        }
        for(NSUInteger i=0;i<buffer.frameLength;i++){
            float values[2]={buffer.floatChannelData[0][i*buffer.stride],buffer.floatChannelData[1][i*buffer.stride]};
            if(!pcm.found){
                if(fabsf(values[0]-Marker(0,0,RATE/10))<1e-6&&fabsf(values[1]-Marker(0,1,RATE/10))<1e-6)pcm.found=YES;
                else {pcm.leading++;continue;}
            }
            if(pcm.compared>=CLIP*SEGMENTS)continue;
            NSUInteger file=(pcm.compared/CLIP)%2,offset=file?RATE/5:RATE/10;
            for(NSUInteger channel=0;channel<2;channel++){
                double delta=fabs((double)values[channel]-Marker(file,channel,offset+pcm.compared%CLIP));
                pcm.squaredError[channel]+=delta*delta;
                if(delta>pcm.maximumError[channel])pcm.maximumError[channel]=delta;
                if(delta>1e-6)pcm.errors[channel]++;
            }
            pcm.compared++;
        }
        pcm.frames+=buffer.frameLength;
    }];
    self.tappedNode=node;return YES;
}
- (BOOL)attachAACTap {
    ClearMemory(&aac,sizeof(aac));aac.formatOK=YES;
    for(NSUInteger index=0;index<2;index++){
        NSError *error=nil;
        NSString *name=index?@"compressed-b":@"compressed-a";
        AVAudioFile *file=[[AVAudioFile alloc] initForReading:[[NSBundle mainBundle] URLForResource:name withExtension:@"m4a"] error:&error];
        if(!file||file.processingFormat.sampleRate!=RATE||file.processingFormat.channelCount!=2)return NO;
        AVAudioPCMBuffer *buffer=[[AVAudioPCMBuffer alloc] initWithPCMFormat:file.processingFormat frameCapacity:AAC_CLIP];
        file.framePosition=index?RATE/5:RATE/10;
        if(![file readIntoBuffer:buffer frameCount:AAC_CLIP error:&error]||buffer.frameLength!=AAC_CLIP||!buffer.floatChannelData)return NO;
        for(NSUInteger c=0;c<2;c++)for(NSUInteger i=0;i<AAC_CLIP;i++)references[index][c][i]=buffer.floatChannelData[c][i*buffer.stride];
    }
    AVAudioPlayerNode *node=self.session.diagnosticPlayerNode;AVAudioFormat *format=[node outputFormatForBus:0];
    if(!node||format.sampleRate!=RATE||format.channelCount!=2)return NO;
    [node installTapOnBus:0 bufferSize:1024 format:format block:^(AVAudioPCMBuffer *buffer,AVAudioTime *time){
        aac.callbacks++;
        if(!buffer.floatChannelData||buffer.format.channelCount!=2){aac.formatOK=NO;return;}
        if(time.isSampleTimeValid){
            if(aac.hasTimestamp&&time.sampleTime!=aac.lastEnd)aac.timestampDiscontinuities++;
            aac.hasTimestamp=YES;aac.lastEnd=time.sampleTime+buffer.frameLength;
        }
        NSUInteger take=MIN((NSUInteger)buffer.frameLength,AAC_CAPACITY-aac.count);
        for(NSUInteger c=0;c<2;c++)for(NSUInteger i=0;i<take;i++)aac.frames[c][aac.count+i]=buffer.floatChannelData[c][i*buffer.stride];
        aac.count+=take;
    }];
    self.tappedNode=node;return YES;
}
- (void)completePCM {
    NSDictionary *diag=self.session.diagnostics;[self.session pause];[self detachTap];
    NSMutableArray *channels=[NSMutableArray array];
    for(NSUInteger c=0;c<2;c++)[channels addObject:@{@"mismatchedSamples":@(pcm.errors[c]),@"maximumError":@(pcm.maximumError[c]),@"rmsError":@(pcm.compared?sqrt(pcm.squaredError[c]/pcm.compared):0)}];
    BOOL ok=pcm.formatOK&&pcm.compared==CLIP*SEGMENTS&&pcm.errors[0]==0&&pcm.errors[1]==0&&pcm.timestampDiscontinuities==0&&self.clockMonotonic&&self.assetRequests==2&&self.maxResources<=2&&[diag[@"underrunCount"] unsignedIntegerValue]==0;
    [self.phaseReport addEntriesFromDictionary:@{@"ok":@(ok),@"expectedFrames":@(CLIP*SEGMENTS),@"comparedFrames":@(pcm.compared),@"leadingFrames":@(pcm.leading),@"callbacks":@(pcm.callbacks),@"channels":channels,@"timestampDiscontinuities":@(pcm.timestampDiscontinuities),@"sampleClockMonotonic":@(self.clockMonotonic),@"maximumWallClockErrorSeconds":@(self.maxWallClockError),@"actualBackgroundSeconds":@(self.backgroundSeconds),@"backgroundObserved":@(self.backgroundObserved),@"assetRequests":@(self.assetRequests),@"cueEvents":@(self.cueEvents),@"maximumQueueDepth":@(self.maxQueue),@"maximumRetainedResources":@(self.maxResources),@"diagnostics":diag?:@{}}];
    self.report[@"sustainedPCM"]=self.phaseReport;
    if(!ok){[self fail:@"Sustained stereo sample or sample-clock assertion failed"];return;}
    if([self.mode isEqual:@"sustained"]){[self finish:YES];return;}
    [self runPhase:1];
}
- (void)completeAAC {
    NSDictionary *diag=self.session.diagnostics;[self.session pause];[self detachTap];
    NSUInteger referenceOffset=0;
    double bestEnergy=0;
    for(NSUInteger j=0;j+128<AAC_CLIP;j+=128){
        double e=0;for(NSUInteger k=0;k<128;k++)e+=references[0][0][j+k]*references[0][0][j+k];
        if(e>bestEnergy){bestEnergy=e;referenceOffset=j;}
    }
    NSInteger alignment=-1;double best=HUGE_VAL;
    NSUInteger total=AAC_CLIP*AAC_SEGMENTS;
    for(NSUInteger start=0;start+total<=aac.count&&start<RATE*2;start++){
        double error=0;for(NSUInteger k=0;k<128;k++){double d=aac.frames[0][start+referenceOffset+k]-references[0][0][referenceOffset+k];error+=d*d;}
        if(error<best){best=error;alignment=start;if(error<1e-18)break;}
    }
    NSMutableArray *channels=[NSMutableArray array];BOOL ok=aac.formatOK&&alignment>=0&&bestEnergy>1e-8&&aac.timestampDiscontinuities==0;
    for(NSUInteger c=0;c<2;c++){
        double sum=0,boundary=0,signal=0,max=0;NSUInteger boundaryFrames=0;
        if(alignment>=0)for(NSUInteger i=0;i<total;i++){
            float expected=references[(i/AAC_CLIP)%2][c][i%AAC_CLIP];
            double d=aac.frames[c][alignment+i]-expected;sum+=d*d;signal+=expected*expected;max=MAX(max,fabs(d));
            if(i%AAC_CLIP<512||i%AAC_CLIP>AAC_CLIP-512){boundary+=d*d;boundaryFrames++;}
        }
        double rms=sqrt(sum/total),boundaryRMS=sqrt(boundary/MAX((NSUInteger)1,boundaryFrames));
        if(rms>1e-6||boundaryRMS>1e-6)ok=NO;
        [channels addObject:@{@"rmsError":@(rms),@"boundaryRmsError":@(boundaryRMS),@"maximumError":@(max),@"signalRms":@(sqrt(signal/total))}];
    }
    self.report[@"stereoAAC"]=@{@"ok":@(ok),@"expectedFrames":@(total),@"capturedFrames":@(aac.count),@"alignment":@(alignment),@"channels":channels,@"callbacks":@(aac.callbacks),@"timestampDiscontinuities":@(aac.timestampDiscontinuities),@"diagnostics":diag?:@{}};
    if(!ok){[self fail:@"Stereo AAC samples did not match independent decoding"];return;}
    if([self.mode isEqual:@"aac"]){[self finish:YES];return;}[self runPhase:2];
}
- (void)postInterruption:(BOOL)begin resume:(BOOL)resume {
    [[NSNotificationCenter defaultCenter] postNotificationName:AVAudioSessionInterruptionNotification object:[AVAudioSession sharedInstance] userInfo:@{AVAudioSessionInterruptionTypeKey:@(begin?AVAudioSessionInterruptionTypeBegan:AVAudioSessionInterruptionTypeEnded),AVAudioSessionInterruptionOptionKey:@(resume?AVAudioSessionInterruptionOptionShouldResume:0)}];
}
- (void)nextStep {self.step++;self.stepBegan=[NSProcessInfo processInfo].systemUptime;[self writeProgress];}
- (BOOL)assert:(BOOL)condition name:(NSString *)name {
    self.phaseReport[name]=@(condition);if(!condition)[self fail:name];return condition;
}
- (BOOL)handoffPositionMatches {
    if(!self.handoffPosition)return NO;
    return self.session.cueIndex==[self.handoffPosition[@"cue"] unsignedIntegerValue]&&
           [self.session.resource isEqual:self.handoffPosition[@"resource"]]&&
           fabs(self.session.time-[self.handoffPosition[@"time"] doubleValue])<=1.0/RATE&&
           fabs(self.session.chapterTime-[self.handoffPosition[@"chapterTime"] doubleValue])<=1.0/RATE&&
           fabs(self.session.chapterDuration-[self.handoffPosition[@"duration"] doubleValue])<=1.0/RATE;
}
- (void)deliverHeldReplacement:(NSError *)error {
    RBAssetCompletion completion=self.handoffReplacementCompletion;
    NSString *path=self.handoffReplacementPath;
    self.handoffReplacementCompletion=nil;self.handoffReplacementPath=nil;
    if(completion)completion(error?nil:path,error);
}
- (void)finishHandoffCase {
    NSArray *names=@[@"pause",@"stop",@"timeout",@"replacementFailure"];
    NSMutableDictionary *cases=[self.report[@"handoffControls"] mutableCopy]?:[NSMutableDictionary dictionary];
    self.phaseReport[@"ok"]=@YES;self.phaseReport[@"diagnostics"]=self.session.diagnostics?:@{};
    cases[names[self.handoffCase]]=[self.phaseReport copy];self.report[@"handoffControls"]=cases;
    self.handoffCase++;
    if(self.handoffCase<names.count)[self runPhase:7];else [self finish:YES];
}
- (void)handoffControlsTick:(double)now {
    double elapsed=now-self.stepBegan;
    if(elapsed>9){[self fail:@"Delayed handoff control timed out"];return;}
    RBPlaybackState state=self.session.state;NSDictionary *diag=self.session.diagnostics;
    switch(self.step){
    case 0:
        if(state!=RBPlaybackPaused)return;
        if(![self assert:[self.session.backendName isEqual:@"AVAudioEngine"]&&!self.handoffMismatchCompletion name:@"beginsWithEngine"])return;
        [self.session play];[self nextStep];break;
    case 1: {
        if(state!=RBPlaybackPlaying||self.session.chapterTime<0.25||!self.handoffMismatchCompletion)return;
        RBAssetCompletion completion=self.handoffMismatchCompletion;NSString *path=self.handoffMismatchPath;
        self.handoffMismatchCompletion=nil;self.handoffMismatchPath=nil;completion(path,nil);
        diag=self.session.diagnostics;
        if(![self assert:self.session.state==RBPlaybackLoading&&self.handoffReplacementCompletion&&[self.session.backendName isEqual:@"AVAudioPlayer"]&&[diag[@"fallbackGraphRunning"] boolValue]&&[diag[@"fallbackPositionPending"] boolValue] name:@"replacementLoadsWhileGraphHeld"])return;
        self.handoffPosition=@{@"cue":@(self.session.cueIndex),@"resource":self.session.resource?:@"",@"time":@(self.session.time),@"chapterTime":@(self.session.chapterTime),@"duration":@(self.session.chapterDuration)};
        self.phaseReport[@"frozenPosition"]=self.handoffPosition;[self nextStep];break;
    }
    case 2:
        if(elapsed<0.4)return;
        if(![self assert:state==RBPlaybackLoading&&[self handoffPositionMatches]&&[diag[@"fallbackGraphRunning"] boolValue] name:@"loadingPreservesCoherentPosition"])return;
        if(self.handoffCase==0){
            [self.session pause];diag=self.session.diagnostics;
            if(![self assert:self.session.state==RBPlaybackLoading&&[self handoffPositionMatches]&&[diag[@"fallbackPositionPending"] boolValue]&&![diag[@"fallbackGraphPending"] boolValue]&&![diag[@"fallbackGraphRunning"] boolValue] name:@"pauseRetiresGraphAndPreservesLoadingPosition"])return;
            [self deliverHeldReplacement:nil];self.baseline=self.session.chapterTime;
        }else if(self.handoffCase==1){
            [self.session stop];diag=self.session.diagnostics;
            if(![self assert:self.session.state==RBPlaybackIdle&&![diag[@"fallbackPositionPending"] boolValue]&&![diag[@"fallbackGraphPending"] boolValue] name:@"stopRetiresGraphAndPosition"])return;
            [self deliverHeldReplacement:nil];
        }else if(self.handoffCase==3){
            __weak PlaybackValidationController *weakSelf=self;
            self.session.failed=^(NSError *error){weakSelf.phaseReport[@"expectedFailureDelivered"]=@(error!=nil);};
            [self deliverHeldReplacement:[NSError errorWithDomain:@"PlaybackValidation" code:7 userInfo:@{NSLocalizedDescriptionKey:@"Expected replacement fixture failure"}]];
        }
        [self nextStep];break;
    case 3:
        if(self.handoffCase==2){
            if(elapsed<5.1)return;
            if(![self assert:state==RBPlaybackLoading&&[self handoffPositionMatches]&&[diag[@"fallbackPositionPending"] boolValue]&&![diag[@"fallbackGraphPending"] boolValue]&&![diag[@"fallbackGraphRunning"] boolValue] name:@"fiveSecondBoundRetiresOnlyGraph"])return;
            [self.session stop];[self deliverHeldReplacement:nil];[self nextStep];return;
        }
        if(elapsed<0.4)return;
        if(self.handoffCase==0){
            if(![self assert:state==RBPlaybackPaused&&fabs(self.session.chapterTime-self.baseline)<0.003&&fabs(self.session.chapterTime-[self.handoffPosition[@"chapterTime"] doubleValue])<0.003&&! [diag[@"fallbackPositionPending"] boolValue]&&![diag[@"fallbackGraphPending"] boolValue] name:@"lateLoadHonorsPauseWithoutClockLoss"])return;
        }else if(self.handoffCase==1){
            if(![self assert:state==RBPlaybackIdle&&self.session.cueIndex==NSNotFound&&![diag[@"fallbackGraphPending"] boolValue] name:@"lateLoadCannotReviveStoppedSession"])return;
        }else{
            if(![self assert:state==RBPlaybackFailed&&[self.phaseReport[@"expectedFailureDelivered"] boolValue]&&![diag[@"fallbackGraphPending"] boolValue]&&![diag[@"fallbackPositionPending"] boolValue] name:@"replacementFailureRetiresHeldGraph"])return;
        }
        [self finishHandoffCase];break;
    case 4:
        if(elapsed<0.3)return;
        if(![self assert:state==RBPlaybackIdle&&![diag[@"fallbackGraphPending"] boolValue]&&![diag[@"fallbackPositionPending"] boolValue] name:@"lateLoadAfterTimeoutAndStopIsIgnored"])return;
        [self finishHandoffCase];break;
    }
}
- (void)controlsTick:(double)now {
    RBPlaybackState state=self.session.state;double elapsed=now-self.stepBegan;
    if(elapsed>12){[self fail:@"Control phase timed out"];return;}
    switch(self.step){
    case 0: {
        if(state!=RBPlaybackPaused)return;
        NSUInteger n=self.coldSeekCount,index=n?(n*17)%SEGMENTS:7;
        double offset=n?0.125:0.25;
        if(![self assert:[self.session.backendName isEqual:@"AVAudioEngine"]&&self.session.cueIndex==index&&fabs(self.session.chapterTime-(index*0.75+offset))<0.002 name:@"pausedOpenAndFrameOffset"])return;
        NSDictionary *diag=self.session.diagnostics;
        if(![self assert:[diag[@"queueDepth"] unsignedIntegerValue]==0&&[diag[@"scheduledSegments"] unsignedIntegerValue]==0&&![diag[@"playIntent"] boolValue] name:@"coldPausedSeeksDoNotSchedule"])return;
        self.phaseReport[@"verifiedColdSeeks"]=@(n);
        if(n<24){self.coldSeekCount++;[self.session seekToCue:(self.coldSeekCount*17)%SEGMENTS offset:0.125 autoplay:NO];self.stepBegan=now;[self writeProgress];break;}
        [self.session seekToCue:10 offset:0.125 autoplay:NO];[self nextStep];break;
    }
    case 1:
        if(state!=RBPlaybackPaused)return;
        if(![self assert:self.session.cueIndex==10&&fabs(self.session.chapterTime-7.625)<0.002 name:@"pausedCrossResourceSeek"])return;
        self.baseline=self.session.chapterTime;[self.session play];[self nextStep];break;
    case 2: {
        // Initial Play now primes the previously empty file-command queue.
        // Measure the time to actual source advance separately from the warm
        // resume check below; do not lower the rendered-frame requirement.
        double advance=self.session.chapterTime-self.baseline;
        if(elapsed<2.0&&(state!=RBPlaybackPlaying||advance<=0.45))return;
        self.phaseReport[@"coldPlayWallSecondsToAdvance"]=@(elapsed);
        self.phaseReport[@"coldPlaySourceAdvance"]=@(advance);
        if(![self assert:state==RBPlaybackPlaying&&advance>0.45&&elapsed<=2.1 name:@"playAdvancesRenderedClock"])return;
        [self.session pause];self.baseline=self.session.chapterTime;[self nextStep];break;
    }
    case 3:
        if(elapsed<0.4)return;
        if(![self assert:state==RBPlaybackPaused&&fabs(self.session.chapterTime-self.baseline)<=1.0/RATE name:@"pauseFreezesSampleClock"])return;
        [self.session play];[self nextStep];break;
    case 4:
        if(elapsed<0.7)return;
        if(![self assert:state==RBPlaybackPlaying&&self.session.chapterTime>self.baseline+0.45 name:@"resumeAdvancesFromPause"])return;
        [self postInterruption:YES resume:NO];self.baseline=self.session.chapterTime;[self nextStep];break;
    case 5:
        if(elapsed<0.3)return;
        if(![self assert:state==RBPlaybackPaused&&fabs(self.session.chapterTime-self.baseline)<0.002 name:@"interruptionBeginPauses"])return;
        [self postInterruption:NO resume:NO];[self nextStep];break;
    case 6:
        if(elapsed<0.3)return;
        if(![self assert:state==RBPlaybackPaused name:@"interruptionWithoutResumeStaysPaused"])return;
        [self.session play];[self nextStep];break;
    case 7:
        if(elapsed<0.5||state!=RBPlaybackPlaying)return;
        [self postInterruption:YES resume:NO];self.baseline=self.session.chapterTime;
        [self postInterruption:NO resume:YES];[self nextStep];break;
    case 8:
        if(elapsed<0.6||state==RBPlaybackLoading)return;
        if(![self assert:state==RBPlaybackPlaying&&self.session.chapterTime>self.baseline+0.25 name:@"interruptionResumeRecoversClock"])return;
        [self postInterruption:YES resume:NO];[self.session pause];[self postInterruption:NO resume:YES];[self nextStep];break;
    case 9:
        if(elapsed<0.4)return;
        if(![self assert:state==RBPlaybackPaused name:@"manualPauseCancelsInterruptionResume"])return;
        [self.session play];[self nextStep];break;
    case 10:
        if(elapsed<0.4||state!=RBPlaybackPlaying)return;
        [[NSNotificationCenter defaultCenter] postNotificationName:AVAudioSessionRouteChangeNotification object:[AVAudioSession sharedInstance] userInfo:@{AVAudioSessionRouteChangeReasonKey:@(AVAudioSessionRouteChangeReasonOldDeviceUnavailable)}];
        [self nextStep];break;
    case 11:
        if(elapsed<0.3)return;
        if(![self assert:state==RBPlaybackPaused name:@"oldRouteRemovalPauses"])return;
        [self.session seekToCue:40 offset:0.2 autoplay:YES];
        [self.session seekToCue:101 offset:0.3 autoplay:NO];
        [self nextStep];break;
    case 12:
        if(elapsed<0.2||state==RBPlaybackLoading)return;
        if(![self assert:state==RBPlaybackPaused&&self.session.cueIndex==101&&fabs(self.session.chapterTime-(101*0.75+0.3))<0.003 name:@"seekGenerationDiscardsStaleLoads"])return;
        [self.session skipBySeconds:-15];
        [self nextStep];break;
    case 13:
        if(elapsed<0.2||state==RBPlaybackLoading)return;
        if(![self assert:state==RBPlaybackPaused&&fabs(self.session.chapterTime-(81*0.75+0.3))<0.003 name:@"logicalSkipAcrossResources"])return;
        [self.session play];[self nextStep];break;
    case 14:
        if(elapsed<0.4||state!=RBPlaybackPlaying)return;
        [self postInterruption:YES resume:NO];self.baseline=self.session.chapterTime;
        [self.session play];[self nextStep];break;
    case 15:
        if(elapsed<0.6||state==RBPlaybackLoading)return;
        if(![self assert:state==RBPlaybackPlaying&&self.session.chapterTime>self.baseline+0.25 name:@"explicitPlayRecoversWithoutInterruptionEnd"])return;
        [self postInterruption:NO resume:NO];self.baseline=self.session.chapterTime;[self nextStep];break;
    case 16:
        if(elapsed<0.4)return;
        if(![self assert:state==RBPlaybackPlaying&&self.session.chapterTime>self.baseline+0.2 name:@"lateInterruptionEndDoesNotPauseUserPlayback"])return;
        self.phaseReport[@"syntheticNotifications"]=@YES;
        self.phaseReport[@"diagnostics"]=self.session.diagnostics?:@{};
        self.phaseReport[@"ok"]=@YES;self.report[@"controls"]=self.phaseReport;
        [self runPhase:3];break;
    }
}
- (void)tick:(NSTimer *)timer {
    if(self.done)return;
    double now=[NSProcessInfo processInfo].systemUptime;
    double elapsed=now-self.began;
    if([UIApplication sharedApplication].applicationState==UIApplicationStateBackground)self.backgroundSeconds+=now-self.lastTick;
    self.lastTick=now;
    NSDictionary *diag=self.session.diagnostics;
    self.maxQueue=MAX(self.maxQueue,[diag[@"queueDepth"] unsignedIntegerValue]);
    self.maxResources=MAX(self.maxResources,[diag[@"retainedResourceCount"] unsignedIntegerValue]);
    if(elapsed>(self.phase==0?145:self.phase==6?65:40)){[self fail:@"Playback regression timed out"];return;}
    if(self.phase==7){[self handoffControlsTick:now];return;}
    if(self.phase==2){[self controlsTick:now];return;}
    if(self.step==0){
        if(self.session.state!=RBPlaybackPaused)return;
        if(self.phase<2){
            if(![self.session.backendName isEqual:@"AVAudioEngine"]){[self fail:@"Unexpected fallback in sample comparison"];return;}
            if(!(self.phase==0?[self attachPCMTap]:[self attachAACTap])){[self fail:@"Cannot attach stereo comparison tap"];return;}
        }else if(self.phase==3){if(![self assert:[self.session.backendName isEqual:@"AVAudioPlayer"] name:@"forcedFallbackSelected"])return;}
        else if(self.phase==4){if(![self assert:[self.session.backendName isEqual:@"AVAudioEngine"] name:@"mixedFormatStartsColdWithEngine"])return;}
        else if(![self assert:[self.session.backendName isEqual:@"AVAudioEngine"] name:@"retirementUsesEngine"])return;
        [self.session play];self.began=now;self.lastTick=now;self.step=1;
        self.report[@"readyForBackground"]=@NO;[self writeProgress];return;
    }
    if((self.phase==0||self.phase==6)&&![self.report[@"readyForBackground"] boolValue]&&
       self.session.state==RBPlaybackPlaying&&self.session.chapterTime>0.3&&
       [UIApplication sharedApplication].applicationState==UIApplicationStateActive){
        self.report[@"readyForBackground"]=@YES;[self writeProgress];
    }
    if(self.phase<2&&self.session.state==RBPlaybackPaused){[self fail:@"Sample comparison was interrupted; repeat from an active foreground launch"];return;}
    if(self.phase==0){
        double position=self.session.chapterTime;
        if(self.lastChapterTime>=0&&position+1.0/RATE<self.lastChapterTime)self.clockMonotonic=NO;
        self.lastChapterTime=position;
        if(self.session.state==RBPlaybackPlaying&&position<self.session.chapterDuration)self.maxWallClockError=MAX(self.maxWallClockError,fabs(position-elapsed));
        if(((NSUInteger)(elapsed*10))%50==0)[self writeProgress];
        if(self.phaseFinished||elapsed>121)[self completePCM];
    }else if(self.phase==1){
        if(self.phaseFinished||elapsed>5)[self completeAAC];
    }else if(self.phase==3){
        if(elapsed<0.6)return;
        BOOL ok=self.session.state==RBPlaybackPlaying&&self.session.chapterTime>0.4;
        self.phaseReport[@"advances"]=@(ok);self.phaseReport[@"diagnostics"]=self.session.diagnostics?:@{};self.phaseReport[@"ok"]=@(ok);self.report[@"explicitAudioPlayer"]=self.phaseReport;
        if(!ok){[self fail:@"Explicit AVAudioPlayer fallback did not advance"];return;}[self runPhase:4];
    }else if(self.phase==4){
        if(!self.phaseFinished&&elapsed<1.6)return;
        BOOL ok=self.phaseFinished&&[self.session.backendName isEqual:@"AVAudioPlayer"]&&[diag[@"fallbackCount"] unsignedIntegerValue]==1&&[diag[@"fallbackReason"] rangeOfString:@"Mixed channel counts or sample rates"].location!=NSNotFound;
        self.phaseReport[@"mixedSampleRateFallbackSelected"]=@([self.session.backendName isEqual:@"AVAudioPlayer"]);
        self.phaseReport[@"finishedBothFormats"]=@(ok);self.phaseReport[@"diagnostics"]=self.session.diagnostics?:@{};self.phaseReport[@"ok"]=@(ok);self.report[@"mixedSampleRates"]=self.phaseReport;
        if(!ok){[self fail:@"Mixed-format fallback did not finish"];return;}[self runPhase:5];
    }else if(self.phase==5){
        if(!self.phaseFinished&&elapsed<4)return;
        BOOL ok=self.phaseFinished&&[self.session.backendName isEqual:@"AVAudioEngine"]&&self.assetRequests==3&&self.maxResources<=2&&[diag[@"underrunCount"] unsignedIntegerValue]==0&&[self.phaseReport[@"retainsReusedSource"] boolValue];
        [self.phaseReport addEntriesFromDictionary:@{@"ok":@(ok),@"assetRequests":@(self.assetRequests),@"maximumRetainedResources":@(self.maxResources),@"cueEvents":@(self.cueEvents),@"diagnostics":diag?:@{}}];self.report[@"threeResourceRetirement"]=self.phaseReport;
        if(!ok){[self fail:@"Reused source or third-resource ownership failed"];return;}[self finish:YES];
    }else if(self.phase==6){
        if(!self.phaseFinished)return;
        BOOL ok=[self.session.backendName isEqual:@"AVAudioPlayer"]&&[diag[@"fallbackCount"] unsignedIntegerValue]==1&&[diag[@"fallbackReason"] rangeOfString:@"Mixed channel counts or sample rates"].location!=NSNotFound&&self.backgroundSeconds>5&&self.backgroundObserved&&self.session.chapterTime>36.7;
        self.report[@"backgroundFallback"]=@{@"ok":@(ok),@"actualBackgroundSeconds":@(self.backgroundSeconds),@"logicalSeconds":@(self.session.chapterTime),@"diagnostics":diag?:@{}};
        if(!ok){[self fail:@"Background compatibility fallback failed"];return;}[self finish:YES];
    }
}
@end

// Separate non-mixing session used only to provoke genuine system interruption
// notifications in the reader application. Its output remains muted.
@interface InterruptionProbeController : UIViewController
@property(nonatomic,strong) AVAudioPlayer *player;
@property(nonatomic,strong) NSMutableDictionary *report;
@property(nonatomic,strong) UILabel *label;
@end
@implementation InterruptionProbeController
- (void)viewDidLoad {
    [super viewDidLoad];self.view.backgroundColor=[UIColor whiteColor];
    self.label=[[UILabel alloc] initWithFrame:CGRectInset(self.view.bounds,30,30)];
    self.label.numberOfLines=0;self.label.textAlignment=NSTextAlignmentCenter;self.label.text=@"Testing an audio-session interruption, muted";
    [self.view addSubview:self.label];
    self.report=[@{@"runID":[NSUUID UUID].UUIDString,@"startedAt":[NSDate date],@"muted":@YES} mutableCopy];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/4),dispatch_get_main_queue(),^{[self beginProbe];});
}
- (void)beginProbe {
    NSError *error=nil;AVAudioSession *session=[AVAudioSession sharedInstance];
    BOOL ok=[session setCategory:AVAudioSessionCategoryPlayback error:&error]&&[session setActive:YES error:&error];
    self.player=[[AVAudioPlayer alloc] initWithContentsOfURL:[[NSBundle mainBundle] URLForResource:@"marker-a" withExtension:@"wav"] error:&error];
    self.player.volume=0;self.player.numberOfLoops=-1;
    ok=ok&&[self.player prepareToPlay]&&[self.player play];
    self.report[@"activated"]=@(ok);self.report[@"activatedAt"]=[NSDate date];
    if(error)self.report[@"activationError"]=error.localizedDescription;
    [self.report writeToFile:ReportPath(@"native-interruptor-progress.plist") atomically:YES];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,3*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        [self.player stop];self.player=nil;NSError *failure=nil;
        BOOL deactivated=[[AVAudioSession sharedInstance] setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:&failure];
        self.report[@"deactivated"]=@(deactivated);self.report[@"finishedAt"]=[NSDate date];self.report[@"ok"]=@([self.report[@"activated"] boolValue]&&deactivated);
        if(failure)self.report[@"deactivationError"]=failure.localizedDescription;
        [self.report writeToFile:ReportPath(@"native-interruptor-result.plist") atomically:YES];
        self.label.text=[self.report[@"ok"] boolValue]?@"Interruption session released":@"Interruption probe failed";
    });
}
@end

@interface PlaybackValidationApp : UIResponder<UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation PlaybackValidationApp
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window=[[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.rootViewController=[[NSProcessInfo processInfo].arguments containsObject:@"--interrupt-other-audio"]?[InterruptionProbeController new]:[PlaybackValidationController new];[self.window makeKeyAndVisible];return YES;
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass([PlaybackValidationApp class]));}}
