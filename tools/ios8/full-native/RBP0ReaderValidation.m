#import "RBP0ReaderValidation.h"
#import "RBReadingPositionValidation.h"
#import "RBPlaybackControlsValidation.h"
#import "RBReadingPositionCoordinator.h"
#import "RBReadingStore.h"
#import "RBPlaybackSession.h"
#import "RBTextAudit.h"
#import "RBPageMap.h"
#import <objc/runtime.h>
#import <mach/mach.h>
#import <math.h>

@interface UIViewController (RBP0ReaderValidationEntryPoints)
- (NSUInteger)visibleTextAnchor;
- (void)setFollowPlayback:(BOOL)follow;
- (void)navigateToChapter:(NSInteger)chapter fragment:(NSString *)fragment;
- (void)playFromTextIndex:(NSUInteger)index;
- (void)playNarration;
- (void)seekToChapterTime:(double)seconds;
- (BOOL)savePosition;
- (void)openPublication:(NSString *)path;
- (void)enteredForeground:(NSNotification *)notification;
@end

static const char RBP0ReaderValidationKey;
static double RBP0Uptime(void) {return [NSProcessInfo processInfo].systemUptime;}
static NSString *RBP0Document(NSString *name) {
    return [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:name];
}
static BOOL RBP0EqualAudioAnchor(NSDictionary *a,NSDictionary *b) {
    if(!a||!b)return NO;
    for(NSString *key in @[@"chapter",@"fragment",@"resource",@"cue"])if(![a[key] isEqual:b[key]])return NO;
    return fabs([a[@"offset"] doubleValue]-[b[@"offset"] doubleValue])<0.15;
}

@interface RBP0ReaderValidation : NSObject
@property(nonatomic,weak) UIViewController *reader;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) NSMutableDictionary *report,*checks;
@property(nonatomic,strong) NSMutableArray *events;
@property(nonatomic,strong) NSDictionary *manualReading,*plainReading,*savedSnapshot,*savedListening,*legacySnapshot,*legacyReading;
@property(nonatomic,copy) NSString *bookPath,*initialChapter,*plainChapter,*nextAudioChapter,*phaseName;
@property(nonatomic) NSInteger initialIndex,plainIndex;
@property(nonatomic) NSUInteger phase,tapCue,tapTextIndex;
@property(nonatomic) double began,deadline,clockBefore,targetTime,tapBegin;
@property(nonatomic) BOOL done;
@end

@implementation RBP0ReaderValidation
- (RBPlaybackSession *)playback {return [self.reader valueForKey:@"playback"];}
- (RBReadingPositionCoordinator *)positions {return [self.reader valueForKey:@"positionCoordinator"];}
- (BOOL)pageContains:(NSUInteger)anchor {
    RBPageMap *map=[self.reader valueForKey:@"pageMap"];
    return map&&map.pages.count&&[map pageForTextOffset:anchor]==[[self.reader valueForKey:@"pageIndex"] unsignedIntegerValue];
}
- (BOOL)displayIs:(NSString *)chapter anchor:(NSDictionary *)anchor {
    return [[self.reader valueForKey:@"chapterPath"] isEqual:chapter]&&[self pageContains:[anchor[@"textAnchor"] unsignedIntegerValue]];
}
- (BOOL)displayFollowsCue {
    if(![[self.reader valueForKey:@"chapterPath"] isEqual:[self.reader valueForKey:@"listeningChapterPath"]])return NO;
    NSArray *cues=[self.reader valueForKey:@"listeningCues"];
    NSUInteger index=self.playback.cueIndex;if(index>=cues.count)return NO;
    NSDictionary *chapter=[self.reader valueForKey:@"chapter"];
    NSValue *range=chapter[@"ranges"][cues[index][@"fragment"]];
    return range&&[self pageContains:range.rangeValue.location];
}
- (void)writeProgress {
    self.report[@"phase"]=self.phaseName?:@"";self.report[@"phaseIndex"]=@(self.phase);
    self.report[@"displayChapter"]=[self.reader valueForKey:@"chapterPath"]?:@"";
    self.report[@"listeningChapter"]=[self.reader valueForKey:@"listeningChapterPath"]?:@"";
    self.report[@"positionSnapshot"]=self.positions.snapshot?:@{};
    self.report[@"backend"]=self.playback.backendName?:@"";
    self.report[@"diagnostics"]=self.playback.diagnostics?:@{};
    [self.report writeToFile:RBP0Document(@"native-p0-reader-progress.plist") atomically:YES];
}
- (void)moveTo:(NSUInteger)phase name:(NSString *)name timeout:(double)timeout {
    self.phase=phase;self.phaseName=name;self.began=RBP0Uptime();self.deadline=self.began+timeout;
    [self.events addObject:@{@"phase":name,@"uptime":@(self.began),@"chapterTime":@(self.playback.chapterTime),@"displayChapter":[self.reader valueForKey:@"chapterPath"]?:@"",@"listeningChapter":[self.reader valueForKey:@"listeningChapterPath"]?:@""}];
    [self writeProgress];
}
- (void)finish:(BOOL)ok error:(NSString *)error {
    if(self.done)return;self.done=YES;[self.timer invalidate];self.timer=nil;
    [self.playback pause];[self.reader savePosition];
    self.report[@"ok"]=@(ok);self.report[@"finishedAt"]=[NSDate date];self.report[@"checkCount"]=@(self.checks.count);
    if(error.length)self.report[@"error"]=error;
    mach_task_basic_info_data_t info;mach_msg_type_number_t count=MACH_TASK_BASIC_INFO_COUNT;
    if(task_info(mach_task_self(),MACH_TASK_BASIC_INFO,(task_info_t)&info,&count)==KERN_SUCCESS)self.report[@"peakResidentBytes"]=@(info.resident_size_max);
    [self writeProgress];[self.report writeToFile:RBP0Document(@"native-p0-reader-result.plist") atomically:YES];
    UILabel *label=[self.reader valueForKey:@"status"];label.text=ok?@"Playback and position tests passed":error;
    objc_setAssociatedObject(self.reader,&RBP0ReaderValidationKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (BOOL)check:(BOOL)value name:(NSString *)name {
    self.checks[name]=@(value);if(!value)[self finish:NO error:name];return value;
}
- (void)start:(UIViewController *)reader {
    self.reader=reader;self.checks=[NSMutableDictionary dictionary];self.events=[NSMutableArray array];
    self.report=[@{@"runID":[NSUUID UUID].UUIDString,@"mode":@"p0-reader-integration",@"startedAt":[NSDate date],@"checks":self.checks,@"events":self.events,@"actionMethod":@"Programmatic reader action methods on physical device",@"physicalRotationTested":@NO,@"headphoneButtonsTested":@NO,@"voiceOverGesturesTested":@NO,@"touchDeliveryTested":@NO} mutableCopy];
    [[NSFileManager defaultManager] removeItemAtPath:RBP0Document(@"native-p0-reader-progress.plist") error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:RBP0Document(@"native-p0-reader-result.plist") error:nil];
    self.playback.muted=YES;self.playback.playbackRate=1.0;self.report[@"playbackRate"]=@1;
    self.timer=[NSTimer timerWithTimeInterval:0.1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
    [self moveTo:0 name:@"waiting-for-active-reader" timeout:60];
}
- (void)tick:(NSTimer *)timer {
    if(self.done)return;
    UIViewController *r=self.reader;if(!r){[self finish:NO error:@"Reader released during P0 validation"];return;}
    if(RBP0Uptime()>self.deadline){[self finish:NO error:[NSString stringWithFormat:@"P0 phase timed out: %@",self.phaseName]];return;}
    if([[r valueForKey:@"busy"] boolValue]||[[r valueForKey:@"typographyRendering"] boolValue])return;
    RBPlaybackSession *playback=self.playback;RBReadingPositionCoordinator *positions=self.positions;
    double elapsed=RBP0Uptime()-self.began;
    switch(self.phase){
    case 0:{
        if([UIApplication sharedApplication].applicationState!=UIApplicationStateActive||playback.state!=RBPlaybackPaused)return;
        NSDictionary *storage=[RBReadingPositionValidation runInDirectory:[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject]];
        self.report[@"positionStorageValidation"]=storage;
        if(![self check:[storage[@"ok"] boolValue] name:@"positionStorageAndMigration"])return;
        NSDictionary *controls=RBValidatePlaybackControls();self.report[@"playbackControlsValidation"]=controls;
        if(![self check:[controls[@"ok"] boolValue] name:@"playbackControlsAndHitTesting"])return;
        RBTextAudit *publication=[r valueForKey:@"publication"];self.bookPath=publication.bookPath;
        self.initialChapter=[r valueForKey:@"chapterPath"];self.initialIndex=[[r valueForKey:@"chapterIndex"] integerValue];
        NSDictionary *chapter=[r valueForKey:@"chapter"];NSArray *cues=chapter[@"cues"];
        if(![self check:positions!=nil&&cues.count>=8 name:@"timedReaderAndPositionModelReady"])return;
        self.plainIndex=NSNotFound;
        for(NSUInteger i=0;i<publication.chapterPaths.count;i++)if(![publication.cuesByChapter[publication.chapterPaths[i]] count]){self.plainIndex=(NSInteger)i;self.plainChapter=publication.chapterPaths[i];break;}
        if(![self check:self.plainIndex!=NSNotFound name:@"untimedSectionAvailable"])return;
        self.tapCue=NSNotFound;
        for(NSUInteger i=cues.count/3;i+1<cues.count;i++){
            NSDictionary *cue=cues[i];NSValue *range=chapter[@"ranges"][cue[@"fragment"]];
            if(range&&range.rangeValue.length&&[cue[@"end"] doubleValue]-[cue[@"begin"] doubleValue]>2){self.tapCue=i;self.tapTextIndex=range.rangeValue.location;self.tapBegin=[cue[@"begin"] doubleValue];break;}
        }
        if(![self check:self.tapCue!=NSNotFound name:@"tapTargetHasNarration"])return;
        RBPageMap *map=[r valueForKey:@"pageMap"];NSDictionary *firstCue=cues[0];
        NSValue *firstRange=chapter[@"ranges"][firstCue[@"fragment"]];
        NSUInteger firstPage=firstRange?[map pageForTextOffset:firstRange.rangeValue.location]:NSNotFound;
        NSDictionary *readingPage=firstPage!=NSNotFound?[map pageAtIndex:firstPage+1]:nil;
        NSUInteger readingStart=[readingPage[@"start"] unsignedIntegerValue],readingEnd=[readingPage[@"end"] unsignedIntegerValue];
        if(readingPage&&readingEnd>readingStart)
            self.legacySnapshot=@{@"chapter":self.initialChapter,@"textAnchor":@(readingStart+(readingEnd-readingStart)/2),@"fragment":firstCue[@"fragment"],@"resource":firstCue[@"audio"],@"cue":@0,@"offset":@0};
        [r setFollowPlayback:NO];[r navigateToChapter:self.initialIndex fragment:cues[1][@"fragment"]];
        [self moveTo:1 name:@"saving-independent-reading-anchor" timeout:20];break;
    }
    case 1:{
        if(![[r valueForKey:@"chapterPath"] isEqual:self.initialChapter])return;
        if(![self check:[r savePosition] name:@"manualReadingPositionSaved"])return;
        self.manualReading=positions.readingPosition;
        if(![self check:[self displayIs:self.initialChapter anchor:self.manualReading]&&!positions.followsPlayback name:@"manualReadingAnchorVisible"])return;
        [r playFromTextIndex:self.tapTextIndex];
        [self moveTo:2 name:@"tap-text-starts-narration" timeout:20];break;
    }
    case 2:{
        if(playback.state!=RBPlaybackPlaying)return;
        if(![self check:playback.cueIndex==self.tapCue&&fabs(playback.time-self.tapBegin)<2 name:@"tapStartsSelectedCue"])return;
        if(![self check:positions.followsPlayback&&[positions.readingPosition isEqual:self.manualReading] name:@"tapEnablesFollowWithoutOverwritingReading"])return;
        self.clockBefore=playback.chapterTime;[r setFollowPlayback:NO];
        [self moveTo:3 name:@"reading-resume-preserves-active-audio" timeout:20];break;
    }
    case 3:{
        if(elapsed<1.2)return;
        if(![self check:[self displayIs:self.initialChapter anchor:self.manualReading]&&!positions.followsPlayback name:@"followOffRestoresSavedManualAnchor"])return;
        if(![self check:playback.state==RBPlaybackPlaying&&playback.chapterTime>self.clockBefore+0.5&&playback.chapterTime-self.clockBefore<elapsed+1.5&&[positions.readingPosition isEqual:self.manualReading] name:@"followOffDoesNotPauseOrSeekAudio"])return;
        self.clockBefore=playback.chapterTime;[r navigateToChapter:self.plainIndex fragment:@""];
        [self moveTo:4 name:@"reading-untimed-section-during-narration" timeout:25];break;
    }
    case 4:{
        if(![[r valueForKey:@"chapterPath"] isEqual:self.plainChapter]||elapsed<1)return;
        if(![self check:playback.state==RBPlaybackPlaying&&playback.chapterTime>self.clockBefore+0.3&&playback.chapterTime-self.clockBefore<elapsed+1.5&&[[r valueForKey:@"listeningChapterPath"] isEqual:self.initialChapter] name:@"untimedNavigationKeepsListeningSession"])return;
        if(![self check:[positions.readingPosition[@"chapter"] isEqual:self.plainChapter]&&!positions.followsPlayback name:@"untimedReadingAnchorIsIndependent"])return;
        self.plainReading=positions.readingPosition;
        [playback pause];self.targetTime=MIN(playback.chapterDuration-5,MAX(8,playback.chapterDuration*0.15));
        [r seekToChapterTime:self.targetTime];
        [self moveTo:5 name:@"paused-seek-with-independent-text" timeout:20];break;
    }
    case 5:{
        if(playback.state!=RBPlaybackPaused)return;
        if(![self check:fabs(playback.chapterTime-self.targetTime)<0.15 name:@"seekUsesLogicalChapterTime"])return;
        if(![self check:[self displayIs:self.plainChapter anchor:self.plainReading]&&[positions.readingPosition isEqual:self.plainReading] name:@"seekPreservesIndependentReading"])return;
        self.clockBefore=playback.chapterTime;[r setFollowPlayback:YES];
        [self moveTo:6 name:@"follow-reveals-cue-without-seek" timeout:25];break;
    }
    case 6:{
        if(![[r valueForKey:@"chapterPath"] isEqual:self.initialChapter])return;
        if(![self check:playback.state==RBPlaybackPaused&&fabs(playback.chapterTime-self.clockBefore)<0.15 name:@"followDoesNotRestartPausedAudio"])return;
        if(![self check:positions.followsPlayback&&[self displayFollowsCue]&&[positions.readingPosition isEqual:self.plainReading] name:@"followRevealsCueAndKeepsReadingAnchor"])return;
        [r setFollowPlayback:NO];[self moveTo:7 name:@"follow-off-restores-independent-text" timeout:25];break;
    }
    case 7:{
        if(![[r valueForKey:@"chapterPath"] isEqual:self.plainChapter])return;
        if(![self check:[self displayIs:self.plainChapter anchor:self.plainReading]&&playback.state==RBPlaybackPaused name:@"readingResumePreservesPausedAudio"])return;
        self.clockBefore=playback.chapterTime;[r setFollowPlayback:YES];
        // Chapter reveal is an asynchronous reader handoff. Assert immediately
        // that Follow On itself did not autoplay or overwrite the manual anchor,
        // then Play starts the saved listening position.
        if(![self check:playback.state==RBPlaybackPaused&&positions.followsPlayback&&[positions.readingPosition isEqual:self.plainReading] name:@"followOnDoesNotAutoplayOrOverwriteReading"])return;
        [r playNarration];
        [self moveTo:8 name:@"follow-on-then-play-from-saved-audio" timeout:25];break;
    }
    case 8:{
        if(playback.state!=RBPlaybackPlaying||elapsed<1)return;
        if(![self check:playback.chapterTime>self.clockBefore+0.3&&playback.chapterTime-self.clockBefore<elapsed+1.5&&[self displayFollowsCue]&&positions.followsPlayback&&[positions.readingPosition isEqual:self.plainReading] name:@"followOnThenPlayRestoresAudioAndFollow"])return;
        [r setFollowPlayback:NO];[self moveTo:9 name:@"follow-off-restores-reading-before-handoff" timeout:25];break;
    }
    case 9:{
        if(![[r valueForKey:@"chapterPath"] isEqual:self.plainChapter])return;
        RBTextAudit *publication=[r valueForKey:@"publication"];
        NSInteger next=[[r valueForKey:@"listeningChapterIndex"] integerValue]+1;
        while(next<(NSInteger)publication.chapterPaths.count&&[publication.nonlinearChapters containsObject:publication.chapterPaths[next]])next++;
        if(![self check:next<(NSInteger)publication.chapterPaths.count&&[publication.cuesByChapter[publication.chapterPaths[next]] count]>0 name:@"nextLinearAudioChapterAvailable"])return;
        self.nextAudioChapter=publication.chapterPaths[next];
        if(![self check:!positions.followsPlayback&&[positions.readingPosition isEqual:self.plainReading] name:@"readingModeBeforeAudioHandoff"])return;
        [r seekToChapterTime:MAX(0,playback.chapterDuration-1.5)];
        [self moveTo:10 name:@"audio-chapter-handoff-with-follow-off" timeout:35];break;
    }
    case 10:{
        if(![[r valueForKey:@"listeningChapterPath"] isEqual:self.nextAudioChapter]||playback.state!=RBPlaybackPlaying||playback.chapterTime<0.4)return;
        if(![self check:[self displayIs:self.plainChapter anchor:self.plainReading]&&[positions.readingPosition isEqual:self.plainReading]&&!positions.followsPlayback name:@"audioHandoffPreservesIndependentReading"])return;
        [playback pause];
        if(![self check:[r savePosition] name:@"independentChapterAnchorsSaved"])return;
        self.savedSnapshot=positions.snapshot;self.savedListening=positions.listeningPosition;
        NSError *error=nil;RBReadingStore *store=[r valueForKey:@"readingStore"];
        NSDictionary *saved=[store positionForBook:[r valueForKey:@"readingKey"] error:&error];
        if(![self check:!error&&[saved isEqual:self.savedSnapshot]&&![saved[@"chapter"] isEqual:saved[@"listeningChapter"]] name:@"databaseContainsDifferentReadingAndListeningChapters"])return;
        [r openPublication:self.bookPath];
        [self moveTo:11 name:@"reopening-independent-positions" timeout:60];break;
    }
    case 11:{
        if(playback.state!=RBPlaybackPaused)return;
        if(![self check:[self displayIs:self.plainChapter anchor:self.plainReading]&&[positions.readingPosition isEqual:self.plainReading] name:@"reopenRestoresIndependentReading"])return;
        NSArray *cues=[r valueForKey:@"listeningCues"];
        double actualOffset=playback.cueIndex<cues.count?playback.time-[cues[playback.cueIndex][@"begin"] doubleValue]:INFINITY;
        if(![self check:RBP0EqualAudioAnchor(positions.listeningPosition,self.savedListening)&&[[r valueForKey:@"listeningChapterPath"] isEqual:self.nextAudioChapter]&&playback.cueIndex==[self.savedListening[@"cue"] unsignedIntegerValue]&&[playback.resource isEqual:self.savedListening[@"resource"]]&&fabs(actualOffset-[self.savedListening[@"offset"] doubleValue])<0.15 name:@"reopenRestoresIndependentPausedAudio"])return;
        if(![self check:!positions.followsPlayback&&[positions.resumeMode isEqual:@"reading"] name:@"reopenRetainsFollowAndResumeMode"])return;
        self.clockBefore=playback.chapterTime;[r setFollowPlayback:YES];
        if(![self check:playback.state==RBPlaybackPaused&&positions.followsPlayback&&[positions.readingPosition isEqual:self.plainReading] name:@"reopenedFollowOnDoesNotAutoplayOrOverwriteReading"])return;
        [r playNarration];
        [self moveTo:12 name:@"follow-on-then-play-after-reopen" timeout:25];break;
    }
    case 12:{
        if(playback.state!=RBPlaybackPlaying||elapsed<1)return;
        if(![self check:playback.chapterTime>self.clockBefore+0.3&&playback.chapterTime-self.clockBefore<elapsed+1.5&&[self displayFollowsCue]&&[positions.readingPosition isEqual:self.plainReading] name:@"reopenedListeningResumesAndFollows"])return;
        self.report[@"savedIndependentSnapshot"]=self.savedSnapshot;
        RBTextAudit *publication=[r valueForKey:@"publication"];
        NSInteger next=[[r valueForKey:@"listeningChapterIndex"] integerValue]+1;
        while(next<(NSInteger)publication.chapterPaths.count&&[publication.nonlinearChapters containsObject:publication.chapterPaths[next]])next++;
        if(![self check:next<(NSInteger)publication.chapterPaths.count&&[publication.cuesByChapter[publication.chapterPaths[next]] count]>0 name:@"foregroundFollowSuccessorAvailable"])return;
        self.nextAudioChapter=publication.chapterPaths[next];
        [r seekToChapterTime:MAX(0,playback.chapterDuration-1.5)];
        [self moveTo:13 name:@"foreground-automatic-follow-handoff" timeout:35];break;
    }
    case 13:{
        if(![[r valueForKey:@"listeningChapterPath"] isEqual:self.nextAudioChapter]||playback.state!=RBPlaybackPlaying||![[r valueForKey:@"chapterPath"] isEqual:self.nextAudioChapter])return;
        if(![self check:[UIApplication sharedApplication].applicationState==UIApplicationStateActive&&[self displayFollowsCue]&&positions.followsPlayback&&[positions.readingPosition isEqual:self.plainReading]&&![[r valueForKey:@"pendingFollowChapterPath"] length] name:@"readyAudioThenAutomaticForegroundFollow"])return;
        self.report[@"foregroundFollowHandoff"]=@{@"chapter":self.nextAudioChapter,@"chapterTime":@(playback.chapterTime),@"lastHandoffSeconds":@(playback.lastHandoffSeconds),@"lastHandoffPrepared":@(playback.lastHandoffPrepared)};
        self.clockBefore=playback.chapterTime;
        [self moveTo:14 name:@"narration-continues-after-follow-layout" timeout:15];break;
    }
    case 14:{
        if(elapsed<1)return;
        if(![self check:playback.state==RBPlaybackPlaying&&playback.chapterTime>self.clockBefore+0.3&&playback.chapterTime-self.clockBefore<elapsed+1.5&&[self displayFollowsCue]&&[positions.readingPosition isEqual:self.plainReading] name:@"followLayoutKeepsNarrationAndReadingAnchor"])return;
        // Recreate the legacy combination: manual text is on a later page,
        // audio remains at cue zero, and follow is enabled for later playback.
        [playback stop];
        RBReadingPositionCoordinator *legacy=[[RBReadingPositionCoordinator alloc] initWithSnapshot:self.legacySnapshot defaultChapter:self.initialChapter];
        [r setValue:legacy forKey:@"positionCoordinator"];
        self.legacyReading=legacy.readingPosition;
        NSError *error=nil;RBReadingStore *store=[r valueForKey:@"readingStore"];
        BOOL saved=self.legacySnapshot!=nil&&[self.legacyReading[@"textAnchor"] unsignedIntegerValue]>0&&[r savePosition];
        NSDictionary *row=saved?[store positionForBook:[r valueForKey:@"readingKey"] error:&error]:nil;
        if(![self check:saved&&!error&&[row isEqual:legacy.snapshot]&&[row[@"followPlayback"] boolValue]&&[row[@"resumeMode"] isEqual:@"reading"]&&[row[@"chapter"] isEqual:row[@"listeningChapter"]] name:@"legacyPausedReadingSnapshotSaved"])return;
        self.report[@"legacyPausedRestoreSnapshot"]=row;
        [r openPublication:self.bookPath];
        [self moveTo:15 name:@"legacy-paused-reading-restoration" timeout:60];break;
    }
    case 15:{
        if(playback.state!=RBPlaybackPaused||elapsed<1)return;
        if(![self check:[self displayIs:self.initialChapter anchor:self.legacyReading]&&[positions.readingPosition isEqual:self.legacyReading]&&positions.followsPlayback&&[positions.resumeMode isEqual:@"reading"]&&playback.cueIndex==0&&fabs(playback.chapterTime)<0.15&&![self displayFollowsCue] name:@"legacyPausedReadingAnchorRestored"])return;
        // Exercise the foreground handler and a real backend cue publication
        // while paused. This invokes app actions, not a physical app switch.
        [r enteredForeground:nil];[playback seekToCue:0 offset:0 autoplay:NO];
        self.report[@"legacyForegroundActionProgrammatic"]=@YES;
        [self moveTo:16 name:@"legacy-reading-survives-foreground-and-cue" timeout:20];break;
    }
    case 16:{
        if(playback.state!=RBPlaybackPaused||elapsed<1)return;
        if(![self check:[self displayIs:self.initialChapter anchor:self.legacyReading]&&[positions.readingPosition isEqual:self.legacyReading]&&positions.followsPlayback&&[positions.resumeMode isEqual:@"reading"]&&playback.cueIndex==0&&fabs(playback.chapterTime)<0.15 name:@"legacyPausedReadingSurvivesForegroundAndCue"])return;
        [r setFollowPlayback:YES];
        [self moveTo:17 name:@"explicit-follow-after-legacy-reading-restore" timeout:20];break;
    }
    case 17:{
        if(playback.state!=RBPlaybackPaused||elapsed<0.5)return;
        if(![self check:[self displayFollowsCue]&&positions.followsPlayback&&[positions.resumeMode isEqual:@"listening"]&&[positions.readingPosition isEqual:self.legacyReading]&&playback.cueIndex==0&&fabs(playback.chapterTime)<0.15 name:@"explicitFollowAfterLegacyReadingReveal"])return;
        [self finish:YES error:nil];break;
    }
    }
}
@end

void RBRunP0ReaderValidation(UIViewController *reader) {
    if(objc_getAssociatedObject(reader,&RBP0ReaderValidationKey))return;
    RBP0ReaderValidation *validation=[RBP0ReaderValidation new];
    objc_setAssociatedObject(reader,&RBP0ReaderValidationKey,validation,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [validation start:reader];
}
