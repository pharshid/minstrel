#import "RBAudioPlayerBackend.h"
#import "RBAudioSessionCoordinator.h"
#import "RBSMILTiming.h"

static NSError *RBPlaybackError(NSString *text) {
    return [NSError errorWithDomain:@"Minstrel.NativePlayback" code:1 userInfo:@{NSLocalizedDescriptionKey:text?:@"Playback failed"}];
}
@interface RBAudioPlayerBackend ()
@property(nonatomic,readwrite) RBPlaybackState state;
@property(nonatomic,readwrite) NSUInteger cueIndex;
@property(nonatomic,readwrite) NSString *resource;
@property(nonatomic,strong) NSArray *cues;
@property(nonatomic,strong) NSArray *chapterStarts;
@property(nonatomic,readwrite) double chapterDuration;
@property(nonatomic,strong) AVAudioPlayer *player;
@property(nonatomic) double heldSourceTime;
@property(nonatomic) double maximumSourceClockCorrectionSeconds;
@property(nonatomic,strong) AVAudioPlayer *preparedPlayer;
@property(nonatomic,copy) NSString *preparedResource;
@property(nonatomic,copy) NSString *preparedPath;
@property(nonatomic) double boundaryStart;
@property(nonatomic,readwrite) double lastHandoffSeconds;
@property(nonatomic,readwrite) BOOL lastHandoffPrepared;
@property(nonatomic,strong) NSTimer *clock;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) BOOL wantsPlayback;
@property(nonatomic) BOOL interrupted;
@property(nonatomic) BOOL resumeAfterInterruption;
@end
@implementation RBAudioPlayerBackend
- (NSString *)backendName { return @"AVAudioPlayer"; }
#if !RB_IOS6
- (AVAudioPlayerNode *)diagnosticPlayerNode { return nil; }
- (AVAudioNode *)diagnosticOutputNode { return nil; }
#endif
- (NSSet *)protectedResources {
    NSMutableSet *resources=[NSMutableSet set];
    if(self.player&&self.resource)[resources addObject:self.resource];
    if(self.preparedPlayer&&self.preparedResource)[resources addObject:self.preparedResource];
    return [resources copy];
}
- (NSDictionary *)diagnostics {
    return @{@"backend":self.backendName,@"audioSession":[RBAudioSessionCoordinator diagnostics],@"sampleRate":@(self.player?[self.player.settings[AVSampleRateKey] doubleValue]:0),
             @"playbackRate":@(self.playbackRate),@"effectivePlayerRate":@(self.player?self.player.rate:self.playbackRate),
             @"rateEnabled":@(self.player?self.player.enableRate:YES),@"pitchPreservation":@"AVAudioPlayer.enableRate/rate",
             @"positionHeldWithoutDecoder":@(!self.player&&self.cueIndex<self.cues.count),
             @"maximumSourceClockCorrectionSeconds":@(self.maximumSourceClockCorrectionSeconds),
             @"renderedFrames":@0,@"scheduledFrames":@0,@"queueDepth":@(self.player?1:0),
             @"retainedResourceCount":@((self.player?1:0)+(self.preparedPlayer?1:0)),
             @"underrunCount":@0,@"rebuildCount":@0,@"generation":@(self.generation),
             @"diagnosticTailDrainSeconds":@(self.diagnosticTailDrainSeconds),@"productionTailDrainSeconds":@0};
}
- (instancetype)init {
    if((self=[super init])){
        _cueIndex=NSNotFound;_playbackRate=1.0;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(interruption:) name:AVAudioSessionInterruptionNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(routeChanged:) name:AVAudioSessionRouteChangeNotification object:nil];
    }
    return self;
}
- (void)dealloc {
    [_clock invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}
- (double)time {
    if(self.cueIndex>=self.cues.count)return 0;
    NSDictionary *cue=self.cues[self.cueIndex];
    double begin=[cue[@"begin"] doubleValue],end=[cue[@"end"] doubleValue];
    if(self.state==RBPlaybackFinished)return end;
    if(self.player){
        double clock=self.player.currentTime;
        if(isfinite(clock)){
            // iOS 8 may briefly report a time before currentTime's requested
            // anchor while its rate processor primes. Within one seek epoch,
            // source progress can only advance. A paused or backwards seek
            // explicitly resets this floor before publishing its new position.
            if(self.player.isPlaying&&clock<self.heldSourceTime)
                self.maximumSourceClockCorrectionSeconds=MAX(self.maximumSourceClockCorrectionSeconds,self.heldSourceTime-clock);
            self.heldSourceTime=MAX(self.heldSourceTime,clock);
        }
    }
    return MAX(begin,MIN(end,self.heldSourceTime));
}
- (double)chapterTime {
    if(self.state==RBPlaybackFinished)return self.chapterDuration;
    if(self.cueIndex>=self.cues.count||self.cueIndex>=self.chapterStarts.count)return 0;
    NSDictionary *cue=self.cues[self.cueIndex];
    double begin=[cue[@"begin"] doubleValue],end=[cue[@"end"] doubleValue];
    return [self.chapterStarts[self.cueIndex] doubleValue]+MAX(0,MIN(end-begin,self.time-begin));
}
- (BOOL)seekRelativeSeconds:(double)seconds autoplay:(BOOL)autoplay {
    if(!isfinite(seconds)||!self.cues.count||!self.player||self.state==RBPlaybackLoading)return NO;
    double target=MAX(0,MIN(MAX(0,self.chapterDuration-0.01),self.chapterTime+seconds));
    NSUInteger lo=0,hi=self.chapterStarts.count;
    while(lo+1<hi){
        NSUInteger mid=lo+(hi-lo)/2;
        if([self.chapterStarts[mid] doubleValue]<=target)lo=mid;else hi=mid;
    }
    [self seekToCue:lo offset:target-[self.chapterStarts[lo] doubleValue] autoplay:autoplay];
    return YES;
}
- (void)skipBySeconds:(double)seconds {
    [self seekRelativeSeconds:seconds autoplay:self.state==RBPlaybackPlaying];
}
- (BOOL)resumeRewindingBySeconds:(double)seconds {
    // Explicit Play must still reacquire an interrupted session. Do not
    // replace that path with an asynchronous seek when interrupted.
    if(!isfinite(seconds)||seconds<=0||self.interrupted||
       (self.state!=RBPlaybackPaused&&self.state!=RBPlaybackFinished))return NO;
    return [self seekRelativeSeconds:-seconds autoplay:YES];
}
- (void)discardPreparation {
    [self.preparedPlayer stop];self.preparedPlayer=nil;self.preparedResource=nil;self.preparedPath=nil;
    self.boundaryStart=0;
}
- (BOOL)hasPreparedResource:(NSString *)resource {
    return self.preparedPlayer&&[self.preparedResource isEqual:resource];
}
- (BOOL)prepareResource:(NSString *)resource path:(NSString *)path {
    if(!resource.length||!path.length||[resource isEqual:self.resource])return NO;
    if([resource isEqual:self.preparedResource]&&[path isEqual:self.preparedPath]&&self.preparedPlayer)return YES;
    // Maintain one standby decoder. Preparation is never allowed to start audio.
    [self.preparedPlayer stop];self.preparedPlayer=nil;self.preparedResource=nil;self.preparedPath=nil;
    NSError *error=nil;
    AVAudioPlayer *player=[[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:path] error:&error];
    // Apple requires rate adjustment to be enabled before preparation.
    player.enableRate=YES;player.rate=self.playbackRate;
    if(!player||![player prepareToPlay])return NO;
    player.volume=self.muted?0:1;
    self.preparedPlayer=player;self.preparedResource=resource;self.preparedPath=path;
    return YES;
}
- (void)setMuted:(BOOL)muted { _muted=muted; self.player.volume=muted?0:1;self.preparedPlayer.volume=muted?0:1; }
- (void)setPlaybackRate:(double)rate {
    _playbackRate=RBClampedPlaybackRate(rate);
    self.player.rate=_playbackRate;self.preparedPlayer.rate=_playbackRate;
}
- (void)updateState:(RBPlaybackState)state {
    if(_state==state)return;
    _state=state;
    if(self.stateChanged)self.stateChanged(state);
}
- (void)stopClock { [self.clock invalidate];self.clock=nil; }
- (void)startClock {
    [self stopClock];
    self.clock=[NSTimer timerWithTimeInterval:0.05 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.clock forMode:NSRunLoopCommonModes];
}
- (void)fail:(NSError *)error {
    self.heldSourceTime=self.time;
    self.generation++;self.wantsPlayback=NO;self.resumeAfterInterruption=NO;[self stopClock];
    [self.player stop];self.player.delegate=nil;self.player=nil;
    [self discardPreparation];[self updateState:RBPlaybackFailed];
    if(self.failed)self.failed(error?:RBPlaybackError(@"Playback failed"));
}
- (void)stop {
    self.generation++;self.wantsPlayback=NO;self.resumeAfterInterruption=NO;[self stopClock];
    self.player.delegate=nil;[self.player stop];self.player=nil;
    self.resource=nil;self.cues=nil;self.chapterStarts=nil;self.chapterDuration=0;self.cueIndex=NSNotFound;self.heldSourceTime=0;
    [self updateState:RBPlaybackIdle];
}
- (void)openCues:(NSArray *)cues start:(NSUInteger)index offset:(double)offset autoplay:(BOOL)autoplay {
    [self stop];
    if(!cues.count||index>=cues.count){[self fail:RBPlaybackError(@"No playable SMIL cues")];return;}
    for(NSDictionary *cue in cues){
        double b=[cue[@"begin"] doubleValue],e=[cue[@"end"] doubleValue];
        if(![cue[@"audio"] length]||!isfinite(b)||!isfinite(e)||b<0||e<=b){
            [self fail:RBPlaybackError(@"Invalid or unsupported SMIL clip")];return;
        }
    }
    NSMutableArray *starts=[NSMutableArray arrayWithCapacity:cues.count];
    double duration=0;
    for(NSDictionary *cue in cues){
        [starts addObject:@(duration)];
        duration+=[cue[@"end"] doubleValue]-[cue[@"begin"] doubleValue];
    }
    self.chapterDuration=duration;self.chapterStarts=starts;
    self.cues=[cues copy];
    [self seekToCue:index offset:offset autoplay:autoplay];
}
- (void)announceCue {
    if(self.cueIndex<self.cues.count&&self.cueChanged)self.cueChanged(self.cueIndex,self.cues[self.cueIndex]);
}
- (void)startOrPause {
    if(self.wantsPlayback&&!self.interrupted){
        NSError *error=nil;
        self.player.rate=self.playbackRate;
        if(![RBAudioSessionCoordinator activatePlayback:&error]||![self.player play]){
            [RBAudioSessionCoordinator invalidate];
            [self fail:error?:RBPlaybackError(@"Audio could not start")];return;
        }
        if(self.boundaryStart>0){
            self.lastHandoffSeconds=[NSProcessInfo processInfo].systemUptime-self.boundaryStart;
            self.boundaryStart=0;
        }
        [self updateState:RBPlaybackPlaying];[self startClock];
    }else{
        [self.player pause];[self stopClock];[self updateState:RBPlaybackPaused];
    }
}
- (void)seekToCue:(NSUInteger)index offset:(double)offset autoplay:(BOOL)autoplay {
    if(index>=self.cues.count||!isfinite(offset))return;
    NSDictionary *cue=self.cues[index];
    NSString *member=cue[@"audio"];
    double begin=[cue[@"begin"] doubleValue],end=[cue[@"end"] doubleValue];
    double target=begin+MAX(0,MIN(offset,MAX(0,end-begin-0.01)));
    self.wantsPlayback=autoplay;
    // A user seek while interrupted replaces the earlier resume intent just
    // as it does in the scheduled backend. Paused seeks must remain paused;
    // an explicit autoplay seek may resume after a permitted interruption end.
    if(self.interrupted)self.resumeAfterInterruption=autoplay;
    [self stopClock];
    if(!autoplay)self.boundaryStart=0;
    if(self.player&&[self.resource isEqual:member]){
        [self.player pause];
        double position;
        if(!RBSMILPlayerSeek(begin,end,offset,self.player.duration,&position)){[self fail:RBPlaybackError(@"No playable audio in this clip")];return;}
        self.cueIndex=index;self.heldSourceTime=position;
        self.player.currentTime=self.heldSourceTime;
        [self announceCue];[self startOrPause];return;
    }
    NSUInteger token=++self.generation;
    self.player.delegate=nil;[self.player stop];self.player=nil;
    // Publish one coherent requested position during asynchronous loading.
    // Keeping the predecessor's cue with a nil decoder made chapterTime jump
    // back to that cue's beginning at every cross-resource handoff. A seek is
    // now immediately represented by its target cue, resource and source time;
    // an automatic handoff advances to the exact next logical boundary.
    self.resource=member;self.cueIndex=index;self.heldSourceTime=target;
    [self updateState:RBPlaybackLoading];
    if(!self.assetLoader){[self fail:RBPlaybackError(@"No archive audio loader")];return;}
    __weak RBAudioPlayerBackend *weakSelf=self;
    self.assetLoader(member,^(NSString *path,NSError *error){
        RBAudioPlayerBackend *s=weakSelf;
        if(!s||token!=s.generation)return;
        if(!path){[s fail:error?:RBPlaybackError(@"Missing audio resource")];return;}
        NSError *problem=nil;
        BOOL prepared=s.preparedPlayer&&[s.preparedResource isEqual:member]&&[s.preparedPath isEqual:path];
        AVAudioPlayer *player=prepared?s.preparedPlayer:[[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:path] error:&problem];
        if(!prepared)[s.preparedPlayer stop];
        s.preparedPlayer=nil;s.preparedResource=nil;s.preparedPath=nil;
        if(s.boundaryStart>0)s.lastHandoffPrepared=prepared;
        double position;
        if(!player||!RBSMILPlayerSeek(begin,end,offset,player.duration,&position)){
            [s fail:problem?:RBPlaybackError(@"No playable audio in this clip")];return;
        }
        s.player=player;player.delegate=s;player.volume=s.muted?0:1;
        if(!prepared)player.enableRate=YES;
        player.rate=s.playbackRate;
        s.resource=member;s.cueIndex=index;
        s.heldSourceTime=position;
        player.currentTime=s.heldSourceTime;
        if(!prepared)[player prepareToPlay];
        [s announceCue];[s startOrPause];
    });
}
- (void)play {
    self.wantsPlayback=YES;
    if(self.interrupted){
        self.resumeAfterInterruption=YES;
        if(!self.cues.count)return;
        NSError *activationError=nil;
        if(![RBAudioSessionCoordinator activatePlayback:&activationError])return;
        self.interrupted=NO;self.resumeAfterInterruption=NO;
    }
    if(self.state==RBPlaybackFinished){[self seekToCue:0 offset:0 autoplay:YES];return;}
    if(self.state==RBPlaybackPaused&&self.player)[self startOrPause];
}
- (void)pause {
    self.wantsPlayback=NO;self.resumeAfterInterruption=NO;self.boundaryStart=0;
    if(self.state==RBPlaybackPlaying){
        [self.player pause];[self stopClock];[self updateState:RBPlaybackPaused];
    }
}
- (void)finishChapter {
    BOOL advance=self.wantsPlayback;
    if(self.cueIndex<self.cues.count)self.heldSourceTime=[self.cues[self.cueIndex][@"end"] doubleValue];
    [self stopClock];[self.player pause];self.wantsPlayback=NO;
    [self updateState:RBPlaybackFinished];
    if(advance&&self.chapterFinished){
        self.boundaryStart=[NSProcessInfo processInfo].systemUptime;self.lastHandoffPrepared=NO;
        self.chapterFinished();
    }
}
- (void)advanceAtTime:(double)time {
    // Follow spine/SMIL order. A clock reset belongs to a new resource, not
    // an earlier cue with the same timestamp.
    while(self.cueIndex<self.cues.count){
        NSDictionary *cue=self.cues[self.cueIndex];
        double end=[cue[@"end"] doubleValue];
        if(time<end)return;
        NSUInteger next=self.cueIndex+1;
        if(next>=self.cues.count){[self finishChapter];return;}
        NSDictionary *following=self.cues[next];
        double begin=[following[@"begin"] doubleValue];
        if(![following[@"audio"] isEqual:self.resource]||fabs(begin-end)>0.015){
            self.boundaryStart=[NSProcessInfo processInfo].systemUptime;self.lastHandoffPrepared=NO;
            [self seekToCue:next offset:0 autoplay:self.wantsPlayback];return;
        }
        self.cueIndex=next;[self announceCue];
    }
}
- (void)tick:(NSTimer *)timer {
    if(self.state!=RBPlaybackPlaying||!self.player.isPlaying)return;
    [self advanceAtTime:self.player.currentTime];
}
- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)flag {
    if(player!=self.player||self.state!=RBPlaybackPlaying)return;
    if(!flag){[self fail:RBPlaybackError(@"Audio decode did not finish")];return;}
    // Encoded file durations may be a few frames shorter than the SMIL end.
    double end=[self.cues[self.cueIndex][@"end"] doubleValue];
    if(player.duration+0.25<end){[self fail:RBPlaybackError(@"Audio ended before its SMIL clip")];return;}
    [self advanceAtTime:MAX(end,player.duration)];
    if(player==self.player&&self.state==RBPlaybackPlaying&&!player.isPlaying)
        [self fail:RBPlaybackError(@"SMIL requests another clip beyond the end of this audio file")];
}
- (void)audioPlayerDecodeErrorDidOccur:(AVAudioPlayer *)player error:(NSError *)error {
    if(player==self.player)[self fail:error];
}
- (void)interruption:(NSNotification *)note {
    if(![NSThread isMainThread]){
        dispatch_async(dispatch_get_main_queue(),^{[self interruption:note];});return;
    }
    NSInteger type=[note.userInfo[AVAudioSessionInterruptionTypeKey] integerValue];
    if(type==AVAudioSessionInterruptionTypeBegan){
        [RBAudioSessionCoordinator invalidateForNotification:note];
        self.interrupted=YES;self.resumeAfterInterruption=self.wantsPlayback;
        [self.player pause];[self stopClock];
        if(self.state==RBPlaybackPlaying)[self updateState:RBPlaybackPaused];
    }else{
        // Ignore an end event after an explicit Play already reacquired audio.
        if(!self.interrupted)return;
        self.interrupted=NO;
        BOOL resume=self.resumeAfterInterruption&&([note.userInfo[AVAudioSessionInterruptionOptionKey] unsignedIntegerValue]&AVAudioSessionInterruptionOptionShouldResume);
        self.resumeAfterInterruption=NO;
        self.wantsPlayback=resume;
        if(resume&&self.state==RBPlaybackPaused&&self.player)[self startOrPause];
    }
}
- (void)routeChanged:(NSNotification *)note {
    if([note.userInfo[AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue]!=AVAudioSessionRouteChangeReasonOldDeviceUnavailable)return;
    if([NSThread isMainThread])[self pause];
    else dispatch_async(dispatch_get_main_queue(),^{[self pause];});
}
@end
