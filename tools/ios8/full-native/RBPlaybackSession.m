#import "RBPlaybackSession.h"
#import "RBAudioPlayerBackend.h"
#if !RB_IOS6
#import "RBScheduledPlaybackBackend.h"
#endif
#import <math.h>

@interface RBPlaybackSession ()
@property(nonatomic,strong) id<RBPlaybackBackend> backend;
@property(nonatomic,strong) id<RBPlaybackBackend> retiringFallbackBackend;
@property(nonatomic,strong) NSDictionary *fallbackPosition;
@property(nonatomic,strong) NSArray *cues;
@property(nonatomic) RBPlaybackBackendPreference installedPreference;
@property(nonatomic) NSUInteger backendGeneration;
@property(nonatomic) NSUInteger fallbackCount;
@property(nonatomic,copy) NSString *fallbackReason;
@property(nonatomic,strong) NSDictionary *previousBackendDiagnostics;
@property(nonatomic,copy) NSString *standbyResource;
@property(nonatomic,copy) NSString *standbyPath;
@end

@implementation RBPlaybackSession
- (instancetype)init {
    if((self=[super init]))_playbackRate=1.0;
    return self;
}
- (void)dealloc {
    _backend.cueChanged=nil;_backend.stateChanged=nil;_backend.chapterFinished=nil;_backend.failed=nil;
    [_backend stop];[_retiringFallbackBackend stop];
}
- (RBPlaybackState)state { return self.backend?self.backend.state:RBPlaybackIdle; }
- (NSUInteger)cueIndex { return self.fallbackPosition?[self.fallbackPosition[@"cue"] unsignedIntegerValue]:(self.backend?self.backend.cueIndex:NSNotFound); }
- (NSString *)resource { return self.fallbackPosition?self.fallbackPosition[@"resource"]:self.backend.resource; }
- (double)time { return self.fallbackPosition?[self.fallbackPosition[@"time"] doubleValue]:self.backend.time; }
- (double)chapterTime { return self.fallbackPosition?[self.fallbackPosition[@"chapterTime"] doubleValue]:self.backend.chapterTime; }
- (double)chapterDuration { return self.fallbackPosition?[self.fallbackPosition[@"duration"] doubleValue]:self.backend.chapterDuration; }
- (double)lastHandoffSeconds { return self.backend.lastHandoffSeconds; }
- (BOOL)lastHandoffPrepared { return self.backend.lastHandoffPrepared; }
- (NSString *)backendName { return self.backend?self.backend.backendName:@"Unopened"; }
#if !RB_IOS6
- (AVAudioPlayerNode *)diagnosticPlayerNode { return self.backend.diagnosticPlayerNode; }
- (AVAudioNode *)diagnosticOutputNode { return self.backend.diagnosticOutputNode; }
#endif
- (NSSet *)protectedResources { return self.backend.protectedResources?:[NSSet set]; }
- (NSDictionary *)diagnostics {
    NSMutableDictionary *result=[(self.backend.diagnostics?:@{}) mutableCopy];
    result[@"backend"]=self.backendName;result[@"preference"]=@(self.backendPreference);
    result[@"playbackRate"]=@(self.playbackRate);
    result[@"fallbackCount"]=@(self.fallbackCount);result[@"fallbackReason"]=self.fallbackReason?:@"";
    result[@"fallbackGraphPending"]=@(self.retiringFallbackBackend!=nil);
    result[@"fallbackPositionPending"]=@(self.fallbackPosition!=nil);
    result[@"fallbackGraphRunning"]=@([self.retiringFallbackBackend.diagnostics[@"retainsRunningGraphForFallback"] boolValue]);
    if(self.previousBackendDiagnostics)result[@"previousBackend"]=self.previousBackendDiagnostics;
    return result;
}
- (void)setMuted:(BOOL)muted { _muted=muted;self.backend.muted=muted; }
- (void)setPlaybackRate:(double)rate {
    _playbackRate=RBClampedPlaybackRate(rate);self.backend.playbackRate=_playbackRate;
}
- (void)setDiagnosticTailDrainSeconds:(double)seconds {
    _diagnosticTailDrainSeconds=isfinite(seconds)?MAX(0,MIN(1,seconds)):0;
    self.backend.diagnosticTailDrainSeconds=_diagnosticTailDrainSeconds;
}
- (void)retireFallbackBackend {
    id<RBPlaybackBackend> old=self.retiringFallbackBackend;
    self.retiringFallbackBackend=nil;
    [old stop];[old discardPreparation];
}
- (void)detachBackend {
    id<RBPlaybackBackend> old=self.backend;
    self.backendGeneration++;self.backend=nil;
    old.cueChanged=nil;old.stateChanged=nil;old.chapterFinished=nil;old.failed=nil;old.assetLoader=nil;
    if(old!=self.retiringFallbackBackend){[old stop];[old discardPreparation];}
}
- (void)installAudioPlayer:(BOOL)legacy {
    [self detachBackend];
#if RB_IOS6
    // The scheduler requires iOS 8, including for standby preparation.
    self.backend=[RBAudioPlayerBackend new];
#else
    self.backend=legacy?(id<RBPlaybackBackend>)[RBAudioPlayerBackend new]:(id<RBPlaybackBackend>)[RBScheduledPlaybackBackend new];
#endif
    self.installedPreference=self.backendPreference;self.backend.muted=self.muted;
    self.backend.playbackRate=self.playbackRate;
    self.backend.diagnosticTailDrainSeconds=self.diagnosticTailDrainSeconds;
    NSUInteger token=self.backendGeneration;
    __weak RBPlaybackSession *weakSelf=self;
    self.backend.assetLoader=^(NSString *member,RBAssetCompletion completion){
        RBPlaybackSession *s=weakSelf;
        if(!s||s.backendGeneration!=token)return;
        if(!s.assetLoader){
            completion(nil,[NSError errorWithDomain:@"Minstrel.NativePlayback" code:1 userInfo:@{NSLocalizedDescriptionKey:@"No archive audio loader"}]);
            return;
        }
        s.assetLoader(member,^(NSString *path,NSError *error){
            void (^deliver)(void)=^{
                RBPlaybackSession *current=weakSelf;
                if(current&&current.backendGeneration==token)completion(path,error);
            };
            if([NSThread isMainThread])deliver();else dispatch_async(dispatch_get_main_queue(),deliver);
        });
    };
    self.backend.cueChanged=^(NSUInteger index,NSDictionary *cue){
        RBPlaybackSession *s=weakSelf;
        if(s&&s.backendGeneration==token&&s.cueChanged)s.cueChanged(index,cue);
    };
    self.backend.stateChanged=^(RBPlaybackState state){
        RBPlaybackSession *s=weakSelf;
        if(!s||s.backendGeneration!=token)return;
        // An engine failure first enters the compatibility recovery path. Only
        // a failure of that path is presented to the reader as a terminal error.
        if(state==RBPlaybackFailed&&[s.backend.backendName isEqual:@"AVAudioEngine"])return;
        // Loading retains the silent predecessor. A started, paused or failed
        // replacement no longer needs it; user cancellation also retires it.
        if(state==RBPlaybackPlaying||state==RBPlaybackPaused||state==RBPlaybackFailed||state==RBPlaybackFinished){
            s.fallbackPosition=nil;[s retireFallbackBackend];
        }
        if(s.stateChanged)s.stateChanged(state);
    };
    self.backend.chapterFinished=^{
        RBPlaybackSession *s=weakSelf;
        if(s&&s.backendGeneration==token&&s.chapterFinished)s.chapterFinished();
    };
    self.backend.failed=^(NSError *error){
        RBPlaybackSession *s=weakSelf;
        if(s&&s.backendGeneration==token)[s backendFailed:error];
    };
    if(self.standbyResource&&self.standbyPath)[self.backend prepareResource:self.standbyResource path:self.standbyPath];
}
- (void)backendFailed:(NSError *)error {
    if(![self.backend.backendName isEqual:@"AVAudioEngine"]||!self.cues.count){
        self.fallbackPosition=nil;[self retireFallbackBackend];
        if([self.backend.backendName isEqual:@"AVAudioEngine"]&&self.stateChanged)self.stateChanged(RBPlaybackFailed);
        if(self.failed)self.failed(error);
        return;
    }
    NSUInteger index=MIN(self.backend.cueIndex,self.cues.count-1);
    double sourceTime=self.backend.time;
    double offset=MAX(0,sourceTime-[self.cues[index][@"begin"] doubleValue]);
    BOOL autoplay=[error.userInfo[@"RBPlaybackResumeIntent"] boolValue];
    // Engine fail resolved its cue from the final rendered frame before calling
    // here. Keep this coherent position throughout asynchronous decoder loading.
    self.fallbackPosition=@{@"cue":@(index),@"resource":self.backend.resource?:self.cues[index][@"audio"]?:@"",
                            @"time":@(sourceTime),@"chapterTime":@(self.backend.chapterTime),@"duration":@(self.backend.chapterDuration)};
    self.previousBackendDiagnostics=self.backend.diagnostics;
    self.fallbackReason=error.localizedDescription?:@"Scheduled playback was unavailable";self.fallbackCount++;
    NSArray *cues=self.cues;
    [self retireFallbackBackend];
    if(autoplay&&[error.userInfo[@"RBPlaybackRetainsRunningGraphForFallback"] boolValue]){
        self.retiringFallbackBackend=self.backend;
        __weak RBPlaybackSession *weakSelf=self;
        __weak id<RBPlaybackBackend> weakRetiring=self.backend;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(5*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            RBPlaybackSession *s=weakSelf;id<RBPlaybackBackend> expected=weakRetiring;
            if(expected&&s.retiringFallbackBackend==expected)[s retireFallbackBackend];
        });
    }
    // The predecessor has canceled its source queue and muted its mixer. Detach
    // its callbacks immediately, but retain healthy IO until replacement starts.
    [self installAudioPlayer:YES];
    [self.backend openCues:cues start:index offset:offset autoplay:autoplay];
}
- (BOOL)prepareResource:(NSString *)resource path:(NSString *)path {
    if(!resource.length||!path.length)return NO;
    if(!self.backend)[self installAudioPlayer:self.backendPreference==RBPlaybackBackendAudioPlayer];
    BOOL ready=[self.backend prepareResource:resource path:path];
    if(ready){self.standbyResource=resource;self.standbyPath=path;}
    return ready;
}
- (BOOL)hasPreparedResource:(NSString *)resource {
    return resource.length&&[self.backend hasPreparedResource:resource];
}
- (void)discardPreparation {
    self.standbyResource=nil;self.standbyPath=nil;[self.backend discardPreparation];
}
- (void)openCues:(NSArray *)cues start:(NSUInteger)index offset:(double)offset autoplay:(BOOL)autoplay {
    self.fallbackPosition=nil;[self retireFallbackBackend];
    self.cues=[cues copy];
    if(!self.backend||self.installedPreference!=self.backendPreference){
        self.fallbackReason=nil;self.previousBackendDiagnostics=nil;
        [self installAudioPlayer:self.backendPreference==RBPlaybackBackendAudioPlayer];
    }
    [self.backend openCues:cues start:index offset:offset autoplay:autoplay];
}
- (void)seekToCue:(NSUInteger)index offset:(double)offset autoplay:(BOOL)autoplay {
    self.fallbackPosition=nil;[self retireFallbackBackend];
    [self.backend seekToCue:index offset:offset autoplay:autoplay];
}
- (void)skipBySeconds:(double)seconds { if(self.backend.state==RBPlaybackLoading)return;self.fallbackPosition=nil;[self retireFallbackBackend];[self.backend skipBySeconds:seconds]; }
- (BOOL)resumeRewindingBySeconds:(double)seconds {
    if(self.fallbackPosition||self.retiringFallbackBackend)return NO;
    return [self.backend resumeRewindingBySeconds:seconds];
}
- (void)play { [self.backend play]; }
- (void)pause { [self.backend pause];[self retireFallbackBackend]; }
- (void)stop { self.cues=nil;self.fallbackPosition=nil;[self retireFallbackBackend];[self.backend stop]; }
@end
