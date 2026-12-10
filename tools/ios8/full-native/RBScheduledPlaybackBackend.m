#import "RBScheduledPlaybackBackend.h"
#import "RBAudioSessionCoordinator.h"
#import <math.h>
#import <stdint.h>
#import <AudioToolbox/AudioToolbox.h>

// File segments contain compressed source frames, not decoded chapter buffers.
// At most two files and 128 queued segments are retained. The usual window is
// two 15-second segments; short, discontinuous clips may need more segments.
static const double RBQueueSeconds=30.0;
static const double RBRefillSeconds=15.0;
static const NSUInteger RBMaximumSegments=128;
static NSError *RBEngineError(NSString *message) {
    return [NSError errorWithDomain:@"Minstrel.ScheduledPlayback" code:1
                          userInfo:@{NSLocalizedDescriptionKey:message?:@"Scheduled playback failed"}];
}
// Only an incompatible successor format may retain a healthy running graph
// briefly for backend replacement. Engine/configuration failures never do so.
static const NSInteger RBEngineSourceFormatUnsupported=2;
static NSError *RBEngineSourceFormatError(NSString *message) {
    return [NSError errorWithDomain:@"Minstrel.ScheduledPlayback" code:RBEngineSourceFormatUnsupported
                          userInfo:@{NSLocalizedDescriptionKey:message}];
}
@interface RBScheduledPlaybackBackend ()
@property(nonatomic,readwrite) RBPlaybackState state;
@property(nonatomic,readwrite) NSUInteger cueIndex;
@property(nonatomic,readwrite) NSString *resource;
@property(nonatomic,readwrite) double lastHandoffSeconds;
@property(nonatomic,readwrite) BOOL lastHandoffPrepared;
@property(nonatomic,strong) NSArray *cues;
@property(nonatomic,strong) NSArray *frameCues;
@property(nonatomic,strong) NSMutableDictionary *resourceLengths;
@property(nonatomic,strong) AVAudioEngine *engine;
@property(nonatomic,strong) AVAudioPlayerNode *node;
@property(nonatomic,strong) AVAudioUnitTimePitch *timePitch;
@property(nonatomic,strong) AVAudioFormat *format;
@property(nonatomic,strong) NSMutableDictionary *files;
@property(nonatomic,strong) NSMutableDictionary *paths;
@property(nonatomic,strong) NSMutableArray *segments;
@property(nonatomic,strong) AVAudioFile *preparedFile;
@property(nonatomic,copy) NSString *preparedResource;
@property(nonatomic,copy) NSString *preparedPath;
@property(nonatomic,copy) NSString *loadingResource;
@property(nonatomic,strong) NSTimer *clock;
@property(nonatomic) double sampleRate;
@property(nonatomic) AVAudioFramePosition totalFrames;
@property(nonatomic) AVAudioFramePosition originFrame;
@property(nonatomic) AVAudioFramePosition positionFrame;
@property(nonatomic) AVAudioFramePosition scheduledCursor;
@property(nonatomic) AVAudioFramePosition lastNodeSample;
@property(nonatomic) AVAudioFramePosition enqueuedFrames;
@property(nonatomic) AVAudioFramePosition endDrainFrames;
@property(nonatomic) double productionTailDrainSeconds;
@property(nonatomic) double routeTailDrainSeconds;
@property(nonatomic) double timePitchLatencySeconds;
@property(nonatomic) double timePitchTailSeconds;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) NSUInteger rebuildCount;
@property(nonatomic) NSUInteger seekCount;
@property(nonatomic) NSUInteger underrunCount;
@property(nonatomic) NSUInteger clockResetCount;
@property(nonatomic) NSUInteger scheduledSegments;
@property(nonatomic) NSUInteger maxQueueDepth;
@property(nonatomic) NSUInteger maxRetainedResources;
@property(nonatomic) NSUInteger clampedEndFrames;
@property(nonatomic) NSUInteger requestedIndex;
@property(nonatomic) double requestedOffset;
@property(nonatomic) double boundaryStart;
@property(nonatomic) BOOL wantsPlayback;
@property(nonatomic) BOOL interrupted;
@property(nonatomic) BOOL resumeAfterInterruption;
@property(nonatomic) BOOL needsInitialStart;
@property(nonatomic) BOOL needsRebuild;
@property(nonatomic) BOOL recoveryScheduled;
@property(nonatomic) BOOL everBuilt;
@end

@implementation RBScheduledPlaybackBackend
- (instancetype)init {
    if((self=[super init])){
        _cueIndex=NSNotFound;_playbackRate=1.0;
        _files=[NSMutableDictionary dictionary];_paths=[NSMutableDictionary dictionary];
        _segments=[NSMutableArray array];_resourceLengths=[NSMutableDictionary dictionary];
        NSNotificationCenter *center=[NSNotificationCenter defaultCenter];
        [center addObserver:self selector:@selector(interruption:) name:AVAudioSessionInterruptionNotification object:nil];
        [center addObserver:self selector:@selector(routeChanged:) name:AVAudioSessionRouteChangeNotification object:nil];
        [center addObserver:self selector:@selector(configurationChanged:) name:AVAudioEngineConfigurationChangeNotification object:nil];
        [center addObserver:self selector:@selector(mediaServicesReset:) name:AVAudioSessionMediaServicesWereResetNotification object:nil];
    }
    return self;
}
- (void)dealloc {
    [_clock invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_node stop];[_engine stop];
}
- (NSString *)backendName { return @"AVAudioEngine"; }
- (AVAudioPlayerNode *)diagnosticPlayerNode { return self.node; }
- (AVAudioNode *)diagnosticOutputNode { return self.timePitch; }
- (NSSet *)protectedResources {
    NSMutableSet *resources=[NSMutableSet setWithArray:self.files.allKeys];
    if(self.preparedFile&&self.preparedResource)[resources addObject:self.preparedResource];
    return [resources copy];
}
- (void)trace:(NSString *)stage {
    if(![[NSProcessInfo processInfo].arguments containsObject:@"--backend-trace"])return;
    NSString *documents=[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject];
    [@{@"stage":stage,@"uptime":@([NSProcessInfo processInfo].systemUptime),@"sampleRate":@(self.sampleRate),
       @"scheduledCursor":@(self.scheduledCursor),@"segments":@(self.segments.count),@"resource":self.resource?:@""}
      writeToFile:[documents stringByAppendingPathComponent:@"native-backend-trace.plist"] atomically:YES];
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
- (void)stopGraph {
    AVAudioPlayerNode *node=self.node;AVAudioEngine *engine=self.engine;
    // Ignore configuration notifications from the graph being torn down.
    self.node=nil;self.engine=nil;self.timePitch=nil;
    self.routeTailDrainSeconds=0;self.timePitchLatencySeconds=0;self.timePitchTailSeconds=0;
    self.productionTailDrainSeconds=0;self.endDrainFrames=0;
    [node stop];[engine stop];
    [self.segments removeAllObjects];[self.files removeAllObjects];[self.paths removeAllObjects];
    self.loadingResource=nil;self.needsRebuild=NO;self.recoveryScheduled=NO;
}
- (void)refreshPosition {
    if(self.state!=RBPlaybackPlaying||!self.node)return;
    AVAudioTime *render=self.node.lastRenderTime;
    AVAudioTime *player=render?[self.node playerTimeForNodeTime:render]:nil;
    if(!player.isSampleTimeValid||player.sampleTime<0)return;
    // This is the source player clock, upstream of time stretching. Never
    // multiply it by playbackRate: the time effect already consumes source
    // frames at that rate. Schedule/cue/seek positions remain source frames.
    // A reset is handled by tick/configuration recovery, never interpreted as
    // a backwards user seek. Keep the last authoritative position meanwhile.
    if(player.sampleTime+1<self.lastNodeSample){self.needsRebuild=YES;return;}
    self.lastNodeSample=player.sampleTime;
    self.positionFrame=MIN(MIN(self.totalFrames,self.scheduledCursor),MAX(self.positionFrame,self.originFrame+player.sampleTime));
}
- (NSUInteger)indexForFrame:(AVAudioFramePosition)frame {
    if(!self.frameCues.count)return NSNotFound;
    NSUInteger lo=0,hi=self.frameCues.count;
    while(lo+1<hi){
        NSUInteger mid=lo+(hi-lo)/2;
        if([self.frameCues[mid][@"start"] longLongValue]<=frame)lo=mid;else hi=mid;
    }
    return lo;
}
- (double)chapterDuration {
    if(self.sampleRate>0)return (double)self.totalFrames/self.sampleRate;
    double total=0;for(NSDictionary *cue in self.cues)total+=[cue[@"end"] doubleValue]-[cue[@"begin"] doubleValue];
    return total;
}
- (double)chapterTime { [self refreshPosition];return self.sampleRate>0?(double)self.positionFrame/self.sampleRate:0; }
- (double)time {
    [self refreshPosition];
    if(self.cueIndex>=self.cues.count)return 0;
    NSDictionary *cue=self.cues[self.cueIndex];
    if(self.cueIndex>=self.frameCues.count||self.sampleRate<=0)return [cue[@"begin"] doubleValue]+self.requestedOffset;
    NSDictionary *frame=self.frameCues[self.cueIndex];
    AVAudioFramePosition delta=MAX(0,MIN([frame[@"end"] longLongValue]-[frame[@"start"] longLongValue],self.positionFrame-[frame[@"start"] longLongValue]));
    return (double)([frame[@"sourceBegin"] longLongValue]+delta)/self.sampleRate;
}
- (NSDictionary *)diagnostics {
    [self refreshPosition];
    return @{@"backend":self.backendName,@"audioSession":[RBAudioSessionCoordinator diagnostics],@"sampleRate":@(self.sampleRate),@"channels":@(self.format.channelCount),
             @"playbackRate":@(self.playbackRate),@"effectiveTimePitchRate":@(self.timePitch?self.timePitch.rate:self.playbackRate),
             @"timePitchBypassed":@(self.timePitch?self.timePitch.bypass:YES),
             @"timePitchLatencySeconds":@(self.timePitchLatencySeconds),@"timePitchTailSeconds":@(self.timePitchTailSeconds),
             @"pitchCents":@(self.timePitch?self.timePitch.pitch:0),@"clockDomain":@"source-player-sample-frames",
             @"retainsRunningGraphForFallback":@(self.state==RBPlaybackFailed&&self.engine.isRunning),
             @"renderedFrames":@(self.positionFrame),@"playerSampleFrames":@(self.lastNodeSample),
             @"scheduledFrames":@(self.scheduledCursor),@"enqueuedFrames":@(self.enqueuedFrames),
             @"totalFrames":@(self.totalFrames),@"queueDepth":@(self.segments.count),
             @"retainedResourceCount":@(self.files.count+(self.preparedFile?1:0)),
             @"pendingResources":self.loadingResource?@[self.loadingResource]:@[],
             @"maxQueueDepth":@(self.maxQueueDepth),@"maxRetainedResources":@(self.maxRetainedResources),
             @"scheduledSegments":@(self.scheduledSegments),@"underrunCount":@(self.underrunCount),
             @"rebuildCount":@(self.rebuildCount),@"seekCount":@(self.seekCount),
             @"generation":@(self.generation),@"clockResetCount":@(self.clockResetCount),
             @"clampedEndFrames":@(self.clampedEndFrames),@"playIntent":@(self.wantsPlayback&&!self.interrupted),
             @"productionTailDrainSeconds":@(self.productionTailDrainSeconds),
             @"diagnosticTailDrainSeconds":@(self.diagnosticTailDrainSeconds),@"endDrainFrames":@(self.endDrainFrames)};
}
- (void)setMuted:(BOOL)muted {
    _muted=muted;self.engine.mainMixerNode.outputVolume=muted?0:1;
}
- (void)updateDrainFrames {
    // AVAudioNode.latency is newer than iOS 8. Query the underlying v2 unit.
    self.timePitchLatencySeconds=0;self.timePitchTailSeconds=0;
    if(self.timePitch&&!self.timePitch.bypass){
        Float64 latency=0,tail=0;UInt32 size=sizeof(Float64);
        if(AudioUnitGetProperty(self.timePitch.audioUnit,kAudioUnitProperty_Latency,kAudioUnitScope_Global,0,&latency,&size)==noErr&&isfinite(latency)&&latency>=0)
            self.timePitchLatencySeconds=latency;
        size=sizeof(Float64);
        if(AudioUnitGetProperty(self.timePitch.audioUnit,kAudioUnitProperty_TailTime,kAudioUnitScope_Global,0,&tail,&size)==noErr&&isfinite(tail)&&tail>=0)
            self.timePitchTailSeconds=tail;
    }
    self.productionTailDrainSeconds=self.routeTailDrainSeconds+self.timePitchLatencySeconds+self.timePitchTailSeconds;
    // Drain allowances are wall seconds; the upstream clock runs at source
    // frames consumed by the effect, so this conversion includes playbackRate.
    self.endDrainFrames=(AVAudioFramePosition)ceil((self.productionTailDrainSeconds+self.diagnosticTailDrainSeconds)*self.sampleRate*self.playbackRate);
}
- (void)setPlaybackRate:(double)rate {
    [self refreshPosition];
    _playbackRate=RBClampedPlaybackRate(rate);
    @try {
        self.timePitch.rate=_playbackRate;self.timePitch.pitch=0;
        // A graph opened at 1× bypasses the effect, preserving the verified PCM
        // path. Once enabled, keep processing even on a live return to 1× so a
        // bypass toggle cannot discard the effect's buffered source audio.
        if(_playbackRate!=1.0)self.timePitch.bypass=NO;
        [self updateDrainFrames];
    }@catch(NSException *exception){
        if(self.cues.count)[self fail:RBEngineError(exception.reason?:@"Playback speed could not be applied")];
    }
}
- (void)setDiagnosticTailDrainSeconds:(double)seconds {
    _diagnosticTailDrainSeconds=isfinite(seconds)?MAX(0,MIN(1,seconds)):0;
    [self updateDrainFrames];
}
- (void)announceCue {
    if(self.cueIndex<self.cues.count&&self.cueChanged)self.cueChanged(self.cueIndex,self.cues[self.cueIndex]);
}
- (void)synchronizeCue {
    NSUInteger index=[self indexForFrame:self.positionFrame];
    if(index==NSNotFound||index==self.cueIndex)return;
    NSString *previous=self.resource;
    self.cueIndex=index;self.resource=self.cues[index][@"audio"];
    if(![previous isEqual:self.resource]){
        // This is a prequeued sample boundary, not a main-thread decoder start.
        self.lastHandoffSeconds=0;self.lastHandoffPrepared=YES;
    }
    [self pruneFiles];
    [self announceCue];
}
- (void)fail:(NSError *)error {
    [self refreshPosition];
    // Freeze a matching cue and source offset before tearing down the clock.
    NSUInteger index=[self indexForFrame:self.positionFrame];
    if(index!=NSNotFound&&index<self.cues.count){self.cueIndex=index;self.resource=self.cues[index][@"audio"];}
    BOOL intent=self.wantsPlayback&&!self.interrupted;
    BOOL retainGraph=intent&&self.failed&&self.engine.isRunning&&
        [error.domain isEqual:@"Minstrel.ScheduledPlayback"]&&error.code==RBEngineSourceFormatUnsupported;
    self.generation++;self.wantsPlayback=NO;self.resumeAfterInterruption=NO;self.needsInitialStart=NO;
    [self stopClock];
    if(retainGraph){
        @try {
            // Cancel narration and queued file work, but preserve already-running
            // IO until the replacement player has acquired playback. No source
            // audio remains scheduled in this graph during the handoff.
            self.engine.mainMixerNode.outputVolume=0;[self.node stop];
            [self.segments removeAllObjects];[self.files removeAllObjects];[self.paths removeAllObjects];
            self.loadingResource=nil;self.needsRebuild=NO;self.recoveryScheduled=NO;
            retainGraph=self.engine.isRunning;
        }@catch(NSException *exception){retainGraph=NO;}
    }
    if(!retainGraph)[self stopGraph];
    [self discardPreparation];
    NSMutableDictionary *info=[(error.userInfo?:@{}) mutableCopy];
    if(!info[NSLocalizedDescriptionKey])info[NSLocalizedDescriptionKey]=@"Scheduled playback failed";
    info[@"RBPlaybackResumeIntent"]=@(intent);
    // Private backend-to-facade contract; no public playback API depends on it.
    info[@"RBPlaybackRetainsRunningGraphForFallback"]=@(retainGraph);
    NSError *reported=[NSError errorWithDomain:error.domain?:@"Minstrel.ScheduledPlayback" code:error?error.code:1 userInfo:info];
    if(retainGraph){
        NSUInteger token=self.generation;
        __weak RBScheduledPlaybackBackend *weakSelf=self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(5*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            RBScheduledPlaybackBackend *s=weakSelf;
            // A missing/slow replacement callback must not leave silent IO alive.
            // Stop/open increments generation, so this cannot affect a later use.
            if(s&&s.generation==token&&s.state==RBPlaybackFailed)[s stopGraph];
        });
    }
    [self updateState:RBPlaybackFailed];
    if(self.failed)self.failed(reported);
}
- (void)stop {
    self.generation++;self.wantsPlayback=NO;self.resumeAfterInterruption=NO;self.needsInitialStart=NO;
    [self stopClock];[self stopGraph];
    self.cues=nil;self.frameCues=nil;[self.resourceLengths removeAllObjects];self.format=nil;
    self.sampleRate=0;self.totalFrames=0;self.originFrame=0;self.positionFrame=0;self.scheduledCursor=0;self.lastNodeSample=0;
    self.productionTailDrainSeconds=0;self.endDrainFrames=0;
    self.cueIndex=NSNotFound;self.resource=nil;
    [self updateState:RBPlaybackIdle];
}
- (void)discardPreparation {
    self.preparedFile=nil;self.preparedResource=nil;self.preparedPath=nil;
}
- (BOOL)hasPreparedResource:(NSString *)resource {
    return (self.preparedFile&&[self.preparedResource isEqual:resource])||self.files[resource]!=nil;
}
- (void)recordRetainedCount {
    self.maxRetainedResources=MAX(self.maxRetainedResources,self.files.count+(self.preparedFile?1:0));
}
- (BOOL)prepareResource:(NSString *)resource path:(NSString *)path {
    if(!resource.length||!path.length||[resource isEqual:self.resource])return NO;
    if(self.files[resource])return YES;
    if(self.preparedFile&&[self.preparedResource isEqual:resource]&&[self.preparedPath isEqual:path])return YES;
    [self pruneFiles];
    if(self.files.count>=2)return NO;
    NSError *error=nil;
    AVAudioFile *file=nil;
    @try { file=[[AVAudioFile alloc] initForReading:[NSURL fileURLWithPath:path] error:&error]; }
    @catch(NSException *exception){return NO;}
    if(!file||file.length<=0)return NO;
    // A differently formatted next chapter is allowed here. Its own graph will
    // use that format; a same-chapter incompatibility safely triggers fallback.
    self.preparedFile=file;self.preparedResource=resource;self.preparedPath=path;
    [self recordRetainedCount];return YES;
}
- (BOOL)rebuildFrameMap:(NSError **)error {
    NSMutableArray *map=[NSMutableArray arrayWithCapacity:self.cues.count];
    AVAudioFramePosition logical=0;NSUInteger clamped=0;
    for(NSDictionary *cue in self.cues){
        double b=[cue[@"begin"] doubleValue]*self.sampleRate,e=[cue[@"end"] doubleValue]*self.sampleRate;
        if(!isfinite(b)||!isfinite(e)||b<0||e>(double)INT64_MAX/8){if(error)*error=RBEngineError(@"SMIL frame range is too large");return NO;}
        AVAudioFramePosition begin=llround(b),end=llround(e);
        NSNumber *known=self.resourceLengths[cue[@"audio"]];
        if(known&&end>known.longLongValue){
            AVAudioFramePosition extra=end-known.longLongValue;
            if(extra>llround(self.sampleRate*0.25)){if(error)*error=RBEngineError(@"Audio ends before its SMIL clip");return NO;}
            clamped+=(NSUInteger)extra;end=known.longLongValue;
        }
        if(end<=begin||logical>INT64_MAX/8-(end-begin)){if(error)*error=RBEngineError(@"SMIL clip has no playable source frames");return NO;}
        AVAudioFramePosition length=end-begin;
        [map addObject:@{@"sourceBegin":@(begin),@"sourceEnd":@(end),@"start":@(logical),@"end":@(logical+length),@"audio":cue[@"audio"]}];
        logical+=length;
    }
    self.frameCues=map;self.totalFrames=logical;self.clampedEndFrames=clamped;
    return YES;
}
- (BOOL)acceptFile:(AVAudioFile *)file resource:(NSString *)resource error:(NSError **)error {
    AVAudioFormat *format=file.processingFormat;
    if(file.length<=0||format.commonFormat!=AVAudioPCMFormatFloat32||format.isInterleaved||
       format.channelCount<1||format.channelCount>2||!isfinite(format.sampleRate)||format.sampleRate<8000||format.sampleRate>192000){
        if(error)*error=RBEngineSourceFormatError(@"Source format is unsupported by the scheduled backend");return NO;
    }
    if(self.format&&(format.channelCount!=self.format.channelCount||fabs(format.sampleRate-self.sampleRate)>0.001)){
        if(error)*error=RBEngineSourceFormatError(@"Mixed channel counts or sample rates require the AudioPlayer compatibility backend");return NO;
    }
    if(!self.format){self.format=format;self.sampleRate=format.sampleRate;}
    self.resourceLengths[resource]=@(file.length);
    return [self rebuildFrameMap:error];
}
- (BOOL)buildGraph:(NSError **)error {
    @try {
        [self trace:@"creating-graph"];
        self.engine=[AVAudioEngine new];self.node=[AVAudioPlayerNode new];
        self.timePitch=[AVAudioUnitTimePitch new];self.timePitch.pitch=0;self.timePitch.rate=self.playbackRate;
        self.timePitch.bypass=self.playbackRate==1.0;
        [self.engine attachNode:self.node];[self.engine attachNode:self.timePitch];
        [self trace:@"connecting-graph"];
        [self.engine connect:self.node to:self.timePitch format:self.format];
        [self.engine connect:self.timePitch to:self.engine.mainMixerNode format:self.format];
        self.engine.mainMixerNode.outputVolume=self.muted?0:1;
        // Do not prepare/activate the audio session when merely opening a book.
        // On iOS 8, graph preparation belongs after session activation at play.
        [self trace:@"connected-graph"];
        if(self.everBuilt)self.rebuildCount++;self.everBuilt=YES;
        return YES;
    }@catch(NSException *exception){
        if(error)*error=RBEngineError(exception.reason?:@"Could not construct an audio graph");return NO;
    }
}
- (void)loadResource:(NSString *)member initial:(BOOL)initial {
    if(self.loadingResource||!member.length)return;
    if(!self.assetLoader){[self fail:RBEngineError(@"No archive audio loader")];return;}
    // A seek reopens its current file with an otherwise empty graph. Preserve
    // the already prepared successor when requested + standby still fit two slots.
    if(self.preparedFile&&![self.preparedResource isEqual:member]&&self.files.count>=1)[self discardPreparation];
    self.loadingResource=member;[self trace:@"requesting-resource"];
    NSUInteger token=self.generation;
    __weak RBScheduledPlaybackBackend *weakSelf=self;
    self.assetLoader(member,^(NSString *path,NSError *error){
        void (^complete)(void)=^{
            RBScheduledPlaybackBackend *s=weakSelf;
            if(!s||s.generation!=token)return;
            s.loadingResource=nil;
            if(!path){[s fail:error?:RBEngineError(@"Missing audio resource")];return;}
            NSError *problem=nil;AVAudioFile *file=nil;
            BOOL prepared=s.preparedFile&&[s.preparedResource isEqual:member]&&[s.preparedPath isEqual:path];
            [s trace:@"opening-file"];
            @try { file=prepared?s.preparedFile:[[AVAudioFile alloc] initForReading:[NSURL fileURLWithPath:path] error:&problem]; }
            @catch(NSException *exception){problem=RBEngineError(exception.reason);}
            [s trace:@"opened-file"];
            if(prepared)[s discardPreparation];
            if(!file||![s acceptFile:file resource:member error:&problem]){[s fail:problem?:RBEngineError(@"Could not open scheduled source")];return;}
            // A prepared resource is the second slot, never a third decoder.
            if(s.preparedFile&&s.files.count>=1)[s discardPreparation];
            s.files[member]=file;s.paths[member]=path;[s recordRetainedCount];
            if(initial){
                NSDictionary *cue=s.frameCues[s.requestedIndex];
                AVAudioFramePosition length=[cue[@"end"] longLongValue]-[cue[@"start"] longLongValue];
                AVAudioFramePosition offset=MAX(0,MIN(length-1,llround(s.requestedOffset*s.sampleRate)));
                s.positionFrame=[cue[@"start"] longLongValue]+offset;
                s.originFrame=s.positionFrame;s.scheduledCursor=s.positionFrame;s.lastNodeSample=0;
                s.cueIndex=s.requestedIndex;s.resource=member;
                if(s.boundaryStart>0)s.lastHandoffPrepared=prepared;
                if(![s buildGraph:&problem]){[s fail:problem];return;}
                [s announceCue];
            }
            [s fillSchedule];
        };
        if([NSThread isMainThread])complete();else dispatch_async(dispatch_get_main_queue(),complete);
    });
}
- (void)pruneFiles {
    AVAudioFramePosition rendered=self.positionFrame;
    while(self.segments.count&&[self.segments[0][@"end"] longLongValue]<=rendered)[self.segments removeObjectAtIndex:0];
    NSMutableSet *required=[NSMutableSet set];
    if(self.resource)[required addObject:self.resource];
    for(NSDictionary *segment in self.segments)[required addObject:segment[@"audio"]];
    // A just-loaded successor has no scheduled segment yet. Keep the resource
    // at the enqueue cursor until fillSchedule can enqueue it; otherwise pruning
    // here would discard it and repeatedly request the same file forever.
    if(self.scheduledCursor<self.totalFrames){
        NSUInteger pending=[self indexForFrame:self.scheduledCursor];
        if(pending<self.frameCues.count)[required addObject:self.frameCues[pending][@"audio"]];
    }
    for(NSString *key in [self.files.allKeys copy]){
        if(![required containsObject:key]){[self.files removeObjectForKey:key];[self.paths removeObjectForKey:key];}
    }
}
- (void)fillSchedule {
    if(!self.node||self.state==RBPlaybackFailed||self.state==RBPlaybackIdle)return;
    // Resolve the source and frame map while paused, but do not submit file
    // commands to a cold player node. iOS 8 can dispose of those commands
    // asynchronously when a paused seek replaces the graph. Defer the initial
    // queue until explicit playback intent; ordinary running refills are unchanged.
    if(self.needsInitialStart&&(!self.wantsPlayback||self.interrupted)){
        [self updateState:RBPlaybackPaused];return;
    }
    [self pruneFiles];
    AVAudioFramePosition ahead=self.scheduledCursor-self.positionFrame;
    if(!self.needsInitialStart&&ahead>=llround(RBRefillSeconds*self.sampleRate))return;
    AVAudioFramePosition target=MIN(self.totalFrames,self.positionFrame+llround(RBQueueSeconds*self.sampleRate));
    while(self.scheduledCursor<target&&self.segments.count<RBMaximumSegments){
        NSUInteger index=[self indexForFrame:self.scheduledCursor];
        if(index==NSNotFound)break;
        NSDictionary *cue=self.frameCues[index];NSString *member=cue[@"audio"];
        AVAudioFile *file=self.files[member];
        if(!file){
            if(!self.loadingResource&&self.files.count<2)[self loadResource:member initial:NO];
            break;
        }
        AVAudioFramePosition source=[cue[@"sourceBegin"] longLongValue]+self.scheduledCursor-[cue[@"start"] longLongValue];
        AVAudioFramePosition end=[cue[@"end"] longLongValue],sourceEnd=[cue[@"sourceEnd"] longLongValue];
        // Join contiguous source clips without losing individual cue boundaries.
        for(NSUInteger i=index+1;i<self.frameCues.count;i++){
            NSDictionary *following=self.frameCues[i];
            if(![following[@"audio"] isEqual:member]||[following[@"sourceBegin"] longLongValue]!=sourceEnd)break;
            end=[following[@"end"] longLongValue];sourceEnd=[following[@"sourceEnd"] longLongValue];
        }
        AVAudioFramePosition count=MIN(end-self.scheduledCursor,MIN(target-self.scheduledCursor,llround(RBRefillSeconds*self.sampleRate)));
        if(count<=0||count>UINT32_MAX||source<0||source+count>file.length){[self fail:RBEngineError(@"Invalid scheduled source frame range")];return;}
        @try {
            // Nil time queues after the predecessor. Completion callbacks may run
            // before rendering on iOS 8, so neither lifetimes nor EOS use them.
            if(self.scheduledSegments<3)[self trace:@"scheduling-segment"];
            [self.node scheduleSegment:file startingFrame:source frameCount:(AVAudioFrameCount)count atTime:nil completionHandler:nil];
            if(self.scheduledSegments<3)[self trace:@"scheduled-segment"];
        }@catch(NSException *exception){[self fail:RBEngineError(exception.reason)];return;}
        AVAudioFramePosition endFrame=self.scheduledCursor+count;
        [self.segments addObject:@{@"start":@(self.scheduledCursor),@"end":@(endFrame),@"audio":member,@"file":file}];
        self.scheduledCursor=endFrame;self.enqueuedFrames+=count;self.scheduledSegments++;
        self.maxQueueDepth=MAX(self.maxQueueDepth,self.segments.count);
    }
    if(self.needsInitialStart&&self.scheduledCursor>self.positionFrame){
        // Prime at least one second when extraction is pending. With a two-file
        // queue of very short clips, begin rendering so the first slot can retire.
        BOOL enough=self.scheduledCursor-self.positionFrame>=llround(self.sampleRate)||
                    self.scheduledCursor>=self.totalFrames||!self.loadingResource;
        if(enough){self.needsInitialStart=NO;[self startOrPause];}
    }
}
- (void)openCues:(NSArray *)cues start:(NSUInteger)index offset:(double)offset autoplay:(BOOL)autoplay {
    [self stop];
    if(!cues.count||index>=cues.count){[self fail:RBEngineError(@"No playable SMIL cues")];return;}
    for(NSDictionary *cue in cues){
        double begin=[cue[@"begin"] doubleValue],end=[cue[@"end"] doubleValue];
        if(![cue[@"audio"] length]||!isfinite(begin)||!isfinite(end)||begin<0||end<=begin){
            [self fail:RBEngineError(@"Invalid or unsupported SMIL clip")];return;
        }
    }
    self.cues=[cues copy];
    [self seekToCue:index offset:offset autoplay:autoplay];
}
- (void)seekToCue:(NSUInteger)index offset:(double)offset autoplay:(BOOL)autoplay {
    if(index>=self.cues.count||!isfinite(offset))return;
    self.generation++;self.seekCount++;self.wantsPlayback=autoplay;self.needsInitialStart=YES;
    if(self.interrupted)self.resumeAfterInterruption=autoplay;
    [self stopClock];[self stopGraph];
    if(!autoplay)self.boundaryStart=0;
    self.requestedIndex=index;self.requestedOffset=MAX(0,MIN(offset,MAX(0,[self.cues[index][@"end"] doubleValue]-[self.cues[index][@"begin"] doubleValue]-0.0001)));
    self.cueIndex=index;self.resource=self.cues[index][@"audio"];
    // Keep the established format/frame map across seeks within this chapter.
    if(self.frameCues.count&&self.sampleRate>0){
        NSDictionary *cue=self.frameCues[index];
        self.positionFrame=[cue[@"start"] longLongValue]+llround(self.requestedOffset*self.sampleRate);
    }
    self.lastNodeSample=0;self.scheduledCursor=self.positionFrame;self.originFrame=self.positionFrame;
    [self updateState:RBPlaybackLoading];
    [self loadResource:self.resource initial:YES];
}
- (void)startOrPause {
    if(!self.node||self.needsInitialStart)return;
    if(self.wantsPlayback&&!self.interrupted){
        if(self.needsRebuild){[self rebuildAtCurrentPosition:YES];return;}
        NSError *error=nil;
        AVAudioSession *session=[AVAudioSession sharedInstance];
        @try {
            [self trace:@"activating-session"];
            if(![RBAudioSessionCoordinator activatePlayback:&error]){
                [self fail:error?:RBEngineError(@"The audio session could not activate")];return;
            }
            [self trace:@"preparing-engine"];
            [self.engine prepare];
            [self trace:@"starting-engine"];
            if(!self.engine.isRunning&&![self.engine startAndReturnError:&error]){
                [RBAudioSessionCoordinator invalidate];
                [self fail:error?:RBEngineError(@"The audio engine could not start")];return;
            }
            double latency=MAX(self.engine.outputNode.presentationLatency,session.outputLatency);
            double buffers=2*session.IOBufferDuration;
            if(!isfinite(latency)||latency<0||!isfinite(buffers)||buffers<0){
                [self fail:RBEngineError(@"The output route did not report a valid drain latency")];return;
            }
            self.routeTailDrainSeconds=latency+buffers;
            [self updateDrainFrames];
            [self.node play];[self trace:@"playing"];
        }@catch(NSException *exception){[self fail:RBEngineError(exception.reason)];return;}
        if(self.boundaryStart>0){self.lastHandoffSeconds=[NSProcessInfo processInfo].systemUptime-self.boundaryStart;self.boundaryStart=0;}
        [self updateState:RBPlaybackPlaying];if(self.state==RBPlaybackPlaying&&self.wantsPlayback)[self startClock];
    }else{
        [self.node pause];[self.engine pause];[self stopClock];
        [self updateState:RBPlaybackPaused];
    }
}
- (void)play {
    self.wantsPlayback=YES;
    if(self.interrupted){
        self.resumeAfterInterruption=YES;
        if(!self.cues.count)return;
        NSError *activationError=nil;
        // A begin notification need not have an end. Explicit user Play may
        // reacquire the session; an ongoing higher-priority interruption keeps
        // the reader paused without becoming a terminal playback failure.
        if(![RBAudioSessionCoordinator activatePlayback:&activationError])return;
        self.interrupted=NO;self.resumeAfterInterruption=NO;
        [self rebuildAtCurrentPosition:YES];return;
    }
    if(self.state==RBPlaybackFinished){[self seekToCue:0 offset:0 autoplay:YES];return;}
    if(self.state==RBPlaybackPaused&&self.node){
        if(self.needsRebuild)[self rebuildAtCurrentPosition:YES];
        else if(self.needsInitialStart){
            // A short first clip may wait for asynchronous lookahead. Treat
            // that pending Play as Loading so Pause can cancel the intent.
            [self updateState:RBPlaybackLoading];[self fillSchedule];
        }
        else [self startOrPause];
    }
    else if(self.state==RBPlaybackPaused&&self.cues.count)[self seekToCue:MIN(self.cueIndex,self.cues.count-1) offset:self.requestedOffset autoplay:YES];
}
- (void)pause {
    [self refreshPosition];self.wantsPlayback=NO;self.resumeAfterInterruption=NO;self.boundaryStart=0;
    [self.node pause];[self.engine pause];[self stopClock];
    if(self.state==RBPlaybackPlaying)[self updateState:RBPlaybackPaused];
}
- (BOOL)seekRelativeSeconds:(double)seconds autoplay:(BOOL)autoplay {
    if(!isfinite(seconds)||!self.frameCues.count||!isfinite(self.sampleRate)||self.sampleRate<=0||self.state==RBPlaybackLoading)return NO;
    [self refreshPosition];
    double targetSeconds=MAX(0,MIN(MAX(0,(double)(self.totalFrames-1)/self.sampleRate),(double)self.positionFrame/self.sampleRate+seconds));
    AVAudioFramePosition target=llround(targetSeconds*self.sampleRate);
    NSUInteger index=[self indexForFrame:target];
    [self seekToCue:index offset:(double)(target-[self.frameCues[index][@"start"] longLongValue])/self.sampleRate autoplay:autoplay];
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
- (void)finishChapter {
    BOOL advance=self.wantsPlayback;
    self.positionFrame=self.totalFrames;
    [self stopClock];[self.node pause];[self.engine pause];self.wantsPlayback=NO;
    [self updateState:RBPlaybackFinished];
    if(advance&&self.chapterFinished){
        self.boundaryStart=[NSProcessInfo processInfo].systemUptime;self.lastHandoffPrepared=NO;
        self.chapterFinished();
    }
}
- (void)rebuildAtCurrentPosition:(BOOL)autoplay {
    [self refreshPosition];
    NSUInteger index=[self indexForFrame:self.positionFrame];
    if(index==NSNotFound)index=MIN(self.requestedIndex,self.cues.count?self.cues.count-1:0);
    double offset=self.requestedOffset;
    if(index<self.frameCues.count&&self.sampleRate>0)offset=(double)MAX(0,self.positionFrame-[self.frameCues[index][@"start"] longLongValue])/self.sampleRate;
    self.needsRebuild=NO;self.recoveryScheduled=NO;
    [self seekToCue:index offset:offset autoplay:autoplay];
}
- (void)tick:(NSTimer *)timer {
    if(self.state!=RBPlaybackPlaying)return;
    [self refreshPosition];
    if(self.needsRebuild||!self.engine.isRunning){
        self.clockResetCount++;
        [self rebuildAtCurrentPosition:self.wantsPlayback];return;
    }
    // A node clock continues through starvation. Never map that silence to book
    // progress or append a new segment onto an already missed logical boundary.
    if(self.originFrame+self.lastNodeSample>self.scheduledCursor+128&&self.scheduledCursor<self.totalFrames){
        self.positionFrame=self.scheduledCursor;[self synchronizeCue];self.underrunCount++;
        [self fail:RBEngineError(@"Scheduled source queue ran dry; continuing with compatibility playback")];return;
    }
    if(self.positionFrame>=self.totalFrames){
        [self synchronizeCue];
        // lastRenderTime precedes presentation. Keep the graph running through
        // the route/effect's reported latency, tail and two IO buffers before retiring it.
        // Diagnostic taps may request an additional bounded delivery drain;
        // that allowance is zero in the reader and never changes book progress.
        if(self.originFrame+self.lastNodeSample>=self.totalFrames+self.endDrainFrames)[self finishChapter];
        return;
    }
    [self synchronizeCue];[self pruneFiles];[self fillSchedule];
}
- (void)interruption:(NSNotification *)note {
    if(![NSThread isMainThread]){dispatch_async(dispatch_get_main_queue(),^{[self interruption:note];});return;}
    NSInteger type=[note.userInfo[AVAudioSessionInterruptionTypeKey] integerValue];
    if(type==AVAudioSessionInterruptionTypeBegan){
        [RBAudioSessionCoordinator invalidateForNotification:note];
        if(!self.cues.count||self.state==RBPlaybackFinished||self.state==RBPlaybackFailed)return;
        [self refreshPosition];self.interrupted=YES;self.resumeAfterInterruption=self.wantsPlayback;
        self.wantsPlayback=NO;self.generation++;self.loadingResource=nil;
        [self.node pause];[self.engine pause];[self stopClock];self.needsRebuild=YES;
        if(self.cues.count)[self updateState:RBPlaybackPaused];
    }else{
        if(!self.interrupted)return;
        self.interrupted=NO;
        BOOL resume=self.resumeAfterInterruption&&([note.userInfo[AVAudioSessionInterruptionOptionKey] unsignedIntegerValue]&AVAudioSessionInterruptionOptionShouldResume);
        self.resumeAfterInterruption=NO;self.wantsPlayback=resume;
        if(self.cues.count)[self rebuildAtCurrentPosition:resume];
    }
}
- (void)routeChanged:(NSNotification *)note {
    if(![NSThread isMainThread]){dispatch_async(dispatch_get_main_queue(),^{[self routeChanged:note];});return;}
    if([note.userInfo[AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue]==AVAudioSessionRouteChangeReasonOldDeviceUnavailable){
        [self pause];self.needsRebuild=YES;
    }
}
- (void)configurationChanged:(NSNotification *)note {
    if(![NSThread isMainThread]){dispatch_async(dispatch_get_main_queue(),^{[self configurationChanged:note];});return;}
    if(note.object!=self.engine||self.interrupted||self.state==RBPlaybackIdle||self.state==RBPlaybackFailed||self.state==RBPlaybackFinished)return;
    self.needsRebuild=YES;
    if(self.state!=RBPlaybackPlaying||self.recoveryScheduled)return;
    [self refreshPosition];[self.node pause];[self stopClock];self.recoveryScheduled=YES;
    NSUInteger token=self.generation;
    dispatch_async(dispatch_get_main_queue(),^{
        if(token==self.generation&&self.recoveryScheduled){
            self.clockResetCount++;[self rebuildAtCurrentPosition:self.wantsPlayback];
        }
    });
}
- (void)mediaServicesReset:(NSNotification *)note {
    if(![NSThread isMainThread]){dispatch_async(dispatch_get_main_queue(),^{[self mediaServicesReset:note];});return;}
    [RBAudioSessionCoordinator invalidateForNotification:note];
    if(self.cues.count&&!self.interrupted&&(self.state==RBPlaybackPlaying||self.state==RBPlaybackPaused||self.state==RBPlaybackLoading))[self rebuildAtCurrentPosition:self.wantsPlayback];
}
@end
