#import "RBAudiobookValidation.h"
#import "RBAudiobooks.h"
#import "RBABZController.h"
#import "RBStandaloneAudioSession.h"
#import "RBMediaControls.h"
#import "RBReaderStyle.h"
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <math.h>
#import <unistd.h>

static const char RBAudiobookValidationAssociation;
static double RBAudiobookUptime(void) {return [NSProcessInfo processInfo].systemUptime;}
static NSString *RBAudiobookDocument(NSString *name) {
    return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject stringByAppendingPathComponent:name];
}
static NSString *RBAudiobookArgument(NSString *prefix) {
    for(NSString *argument in [NSProcessInfo processInfo].arguments)
        if([argument hasPrefix:prefix])return [argument substringFromIndex:prefix.length];
    return nil;
}

@interface RBAudiobookValidation : NSObject
@property(nonatomic,weak) UIViewController *presenter;
@property(nonatomic,strong) RBMediaControls *media;
@property(nonatomic,strong) RBStandaloneAudioSession *session;
@property(nonatomic,strong) UINavigationController *navigation;
@property(nonatomic,strong) UIViewController *shell;
@property(nonatomic,strong) UILabel *status;
@property(nonatomic,strong) RBABZController *archiveController;
@property(nonatomic,weak) RBAudiobooks *removedPlayerScreen;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) NSMutableDictionary *report,*checks;
@property(nonatomic,strong) NSMutableArray *events,*backgroundSamples;
@property(nonatomic,strong) NSMutableSet *temporaryKeys;
@property(nonatomic,copy) NSDictionary *handoffReading,*persistenceFixtureIdentity,*persistenceSeedReceipt;
@property(nonatomic,copy) NSString *format,*directory,*fixturePath,*resumeKey,*loadedPath,*phaseName,*persistenceMode,*persistenceKey,*persistenceSeedPath;
@property(nonatomic) NSUInteger phase,backgroundTicks;
@property(nonatomic) double began,deadline,lastProgress,clockMark,savedPosition,backgroundAt,backgroundClock,backgroundLastClock,foregroundClock,minimumBackgroundSeconds;
@property(nonatomic) int initialProcessID;
@property(nonatomic) BOOL done,backgroundRequested,backgroundObserved,foregroundObserved,closeFinished,selectedArchiveRow,ownsValidationSession,handoffRequested,hostReadyRequested;
@end

@implementation RBAudiobookValidation
- (BOOL)writeProgress {
    self.report[@"phase"]=self.phaseName?:@"starting";
    self.report[@"phaseNumber"]=@(self.phase);
    self.report[@"updatedAt"]=[NSDate date];
    self.report[@"applicationState"]=@([UIApplication sharedApplication].applicationState);
    self.report[@"currentTime"]=@(self.session.currentTime);
    self.report[@"playing"]=@(self.session.playing);
    self.report[@"diagnostics"]=self.session.diagnostics?:@{};
    self.report[@"backgroundTicks"]=@(self.backgroundTicks);
    return [self.report writeToFile:RBAudiobookDocument(@"native-audiobook-progress.plist") atomically:YES];
}
- (void)advance:(NSUInteger)phase name:(NSString *)name timeout:(double)timeout {
    self.phase=phase;self.phaseName=name;self.began=RBAudiobookUptime();self.deadline=self.began+timeout;
    self.status.text=name;
    [self.events addObject:@{@"phase":name,@"uptime":@(self.began),@"position":@(self.session.currentTime),@"playing":@(self.session.playing)}];
    [self writeProgress];
}
- (void)finish:(BOOL)ok error:(NSString *)error {
    if(self.done)return;self.done=YES;
    [self.timer invalidate];self.timer=nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    self.report[@"ok"]=@(ok);self.report[@"finishedAt"]=[NSDate date];
    self.report[@"readyForBackground"]=@NO;self.report[@"readyForForeground"]=@NO;
    if(self.hostReadyRequested)self.report[@"awaitingHostForeground"]=@NO;
    self.report[@"backgroundObserved"]=@(self.backgroundObserved);self.report[@"foregroundObserved"]=@(self.foregroundObserved);
    self.report[@"finalProcessID"]=@(getpid());self.report[@"finalDiagnostics"]=self.session.diagnostics?:@{};
    if(error.length)self.report[@"error"]=error;
    if(self.ownsValidationSession){[self.media pause:nil];[self.session pause];[self.session close];}
    BOOL preserveSeed=ok&&[self.persistenceMode isEqual:@"seed"]&&[self.temporaryKeys containsObject:self.persistenceKey?:@""];
    NSUserDefaults *settings=[NSUserDefaults standardUserDefaults];
    NSMutableArray *removedKeys=[NSMutableArray array];
    for(NSString *key in self.temporaryKeys){
        if(preserveSeed&&[key isEqual:self.persistenceKey])continue;
        [settings removeObjectForKey:key];[settings removeObjectForKey:[key stringByAppendingString:@"/rate"]];
        [removedKeys addObject:key];[removedKeys addObject:[key stringByAppendingString:@"/rate"]];
    }
    if(self.persistenceMode.length){
        self.report[@"preservedPreferenceKeys"]=preserveSeed?@[self.persistenceKey,[self.persistenceKey stringByAppendingString:@"/rate"]]:@[];
        self.report[@"removedPreferenceKeys"]=removedKeys;
        if(!preserveSeed){
            BOOL clean=[settings synchronize];
            for(NSString *key in removedKeys)clean=clean&&[settings objectForKey:key]==nil;
            self.checks[@"persistencePreferenceCleanupSynchronized"]=@(clean);
            if(!clean){self.report[@"ok"]=@NO;self.report[@"error"]=@"Could not synchronize persistence test preference cleanup";self.report[@"processRelaunchTested"]=@NO;}
        }
    }
    [self writeProgress];
    [self.report writeToFile:RBAudiobookDocument(@"native-audiobook-result.plist") atomically:YES];
    if(self.navigation.presentingViewController)[self.navigation dismissViewControllerAnimated:NO completion:nil];
    UIViewController *presenter=self.presenter;
    if(presenter)objc_setAssociatedObject(presenter,&RBAudiobookValidationAssociation,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (BOOL)check:(BOOL)value name:(NSString *)name {
    self.checks[name]=@(value);if(!value)[self finish:NO error:name];return value;
}
- (void)showSourceForPhase:(NSUInteger)phase {
    self.selectedArchiveRow=NO;self.archiveController=nil;
    if([self.format isEqual:@"abz"]){
        self.archiveController=[[RBABZController alloc] initWithArchivePath:self.fixturePath];
        [self.navigation pushViewController:self.archiveController animated:NO];
    }else{
        RBAudiobooks *player=[[RBAudiobooks alloc] initWithFilePath:self.fixturePath resumeKey:self.resumeKey validateSource:nil released:nil];
        [self.navigation pushViewController:player animated:NO];
    }
    [self advance:phase name:phase==1?@"opening-synthetic-audiobook":@"reopening-source-with-fresh-player" timeout:25];
}
- (BOOL)sourceReady {
    if([self.format isEqual:@"abz"]&&!self.selectedArchiveRow){
        if([self.archiveController.tableView numberOfRowsInSection:0]<1)return NO;
        self.selectedArchiveRow=YES;
        [self.archiveController tableView:self.archiveController.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
        return NO;
    }
    if(![self.navigation.topViewController isKindOfClass:[RBAudiobooks class]]||self.session.loading||!self.session.ready)return NO;
    self.loadedPath=[self.session.path copy];
    if(self.session.resumeKey.length)[self.temporaryKeys addObject:self.session.resumeKey];
    return YES;
}
- (void)simulateInterruption:(AVAudioSessionInterruptionType)type options:(NSUInteger)options {
    NSDictionary *info=@{AVAudioSessionInterruptionTypeKey:@(type),AVAudioSessionInterruptionOptionKey:@(options)};
    [self.session handleAudioNotification:[NSNotification notificationWithName:AVAudioSessionInterruptionNotification object:[AVAudioSession sharedInstance] userInfo:info]];
}
- (void)simulateRoute:(AVAudioSessionRouteChangeReason)reason {
    [self.session handleAudioNotification:[NSNotification notificationWithName:AVAudioSessionRouteChangeNotification object:[AVAudioSession sharedInstance] userInfo:@{AVAudioSessionRouteChangeReasonKey:@(reason)}]];
}
- (id<RBAudiobookValidationHost>)readerHost {return (id<RBAudiobookValidationHost>)self.presenter;}
- (BOOL)standaloneAppMetadataMatchesPlaying:(BOOL)playing {
    NSDictionary *expected=self.session.nowPlayingInfo,*published=self.media.lastPublishedInfo;
    return expected&&published&&[expected[MPMediaItemPropertyTitle] isEqual:published[MPMediaItemPropertyTitle]]&&
        fabs([published[MPMediaItemPropertyPlaybackDuration] doubleValue]-self.session.duration)<.1&&
        published[MPNowPlayingInfoPropertyPlaybackRate]!=nil&&
        fabs([published[MPNowPlayingInfoPropertyPlaybackRate] doubleValue]-(playing?self.session.playbackRate:0))<.01;
}
- (BOOL)standaloneMetadataMatchesPlaying:(BOOL)playing {
    NSDictionary *expected=self.session.nowPlayingInfo,*published=[MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
    BOOL titleMatches=expected&&published&&[expected[MPMediaItemPropertyTitle] isEqual:published[MPMediaItemPropertyTitle]];
    BOOL durationMatches=published&&fabs([published[MPMediaItemPropertyPlaybackDuration] doubleValue]-self.session.duration)<.1;
    BOOL rateMatches=published&&published[MPNowPlayingInfoPropertyPlaybackRate]!=nil&&fabs([published[MPNowPlayingInfoPropertyPlaybackRate] doubleValue]-(playing?self.session.playbackRate:0))<.01;
    NSDictionary *receipt=@{@"phase":self.phaseName?:@"",@"phaseNumber":@(self.phase),@"uptime":@(RBAudiobookUptime()),@"phaseElapsedSeconds":@(RBAudiobookUptime()-self.began),@"expected":expected?:@{},@"published":published?:@{},@"appPublished":self.media.lastPublishedInfo?:@{},@"appMetadataMatches":@([self standaloneAppMetadataMatchesPlaying:playing]),@"expectedPlaying":@(playing),@"actualPlaying":@(self.session.playing),@"ownsPlayback":@(self.session.ownsPlayback),@"titleMatches":@(titleMatches),@"durationMatches":@(durationMatches),@"rateMatches":@(rateMatches),@"readerSnapshot":[self.readerHost audiobookValidationReaderSnapshot]?:@{}};
    if(!self.report[@"metadataReceipts"])self.report[@"metadataReceipts"]=[NSMutableArray array];
    [self.report[@"metadataReceipts"] addObject:receipt];self.report[@"lastMetadataReceipt"]=receipt;
    return titleMatches&&durationMatches&&rateMatches;
}
- (BOOL)handoffReadingUnchanged {
    return [self.handoffReading isEqual:[self.readerHost audiobookValidationReaderSnapshot][@"readingPosition"]];
}
- (void)beginRemoteChecks {
    RBAudiobooks *returned=[RBAudiobooks currentPlayerController];
    if(![self check:returned!=nil name:@"currentPlayerCanBeReopened"])return;
    [self.navigation pushViewController:returned animated:NO];
    if(![self check:self.session.playing&&[self.session.path isEqual:self.loadedPath] name:@"reopeningPlayerScreenPreservesLiveSession"])return;
    if(![self check:[self.media pause:nil]==MPRemoteCommandHandlerStatusSuccess name:@"syntheticRemotePauseDispatchAccepted"])return;
    self.clockMark=self.session.currentTime;[self advance:7 name:@"checking-remote-pause" timeout:4];
}
- (void)closeForFinalRelease {
    self.report[@"beforeFinalCloseDiagnostics"]=self.session.diagnostics?:@{};self.closeFinished=NO;
    __weak RBAudiobookValidation *weakSelf=self;
    [self.session closeWithCompletion:^{weakSelf.closeFinished=YES;}];
    [self.navigation popToRootViewControllerAnimated:NO];self.archiveController=nil;
    [self advance:21 name:@"checking-final-source-release" timeout:12];
}
- (BOOL)preparePersistence {
    self.report[@"persistenceMode"]=self.persistenceMode;
    self.report[@"persistenceMethod"]=@"Host terminates the completed seed process and launches restore; production termination handler is invoked synthetically to flush saved preferences";
    self.persistenceSeedPath=RBAudiobookDocument([NSString stringWithFormat:@"native-audiobook-persistence-%@-seed.plist",self.format]);
    self.report[@"seedReceiptFile"]=self.persistenceSeedPath.lastPathComponent;
    NSDictionary *attributes=[[NSFileManager defaultManager] attributesOfItemAtPath:self.fixturePath error:nil];
    if(![self check:[attributes[NSFileType] isEqual:NSFileTypeRegular]&&[attributes[NSFileSize] unsignedLongLongValue]>0&&attributes[NSFileModificationDate]!=nil name:@"persistenceFixtureHasStableFileAttributes"])return NO;
    self.persistenceFixtureIdentity=@{@"path":self.fixturePath.stringByStandardizingPath,@"size":attributes[NSFileSize],@"modifiedTime":@([attributes[NSFileModificationDate] timeIntervalSince1970]),@"fileNumber":attributes[NSFileSystemFileNumber]?:@0};
    self.report[@"persistenceFixtureIdentity"]=self.persistenceFixtureIdentity;
    if([self.persistenceMode isEqual:@"seed"]){
        if([[NSFileManager defaultManager] fileExistsAtPath:self.persistenceSeedPath]&&![self check:[[NSFileManager defaultManager] removeItemAtPath:self.persistenceSeedPath error:nil] name:@"oldPersistenceSeedReceiptRemoved"])return NO;
        return YES;
    }
    NSDictionary *seed=[NSDictionary dictionaryWithContentsOfFile:self.persistenceSeedPath];
    self.persistenceSeedReceipt=seed;
    if(![self check:[seed[@"receiptVersion"] integerValue]==1&&[seed[@"seedComplete"] boolValue]&&[seed[@"sourceReleased"] boolValue]&&[seed[@"format"] isEqual:self.format]&&[seed[@"bundleIdentifier"] isEqual:[NSBundle mainBundle].bundleIdentifier]&&[seed[@"bundleVersion"] isEqual:[[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleVersion"]?:@""]&&[seed[@"fixtureIdentity"] isEqual:self.persistenceFixtureIdentity] name:@"matchingPersistenceSeedReceiptRequired"])return NO;
    if(![self check:[seed[@"resumeKey"] isKindOfClass:[NSString class]]&&[seed[@"resumeKey"] length]>0&&isfinite([seed[@"position"] doubleValue])&&fabs([seed[@"position"] doubleValue]-8)<=.2&&fabs([seed[@"rate"] doubleValue]-1.25)<.01 name:@"seedReceiptContainsBoundedPositionAndRate"])return NO;
    if(![self check:[seed[@"processID"] intValue]>0&&[seed[@"processID"] intValue]!=self.initialProcessID&&[seed[@"runID"] isKindOfClass:[NSString class]]&&[seed[@"runID"] length]>0&&![seed[@"runID"] isEqual:self.report[@"runID"]]&&[seed[@"sessionID"] isKindOfClass:[NSString class]]&&[seed[@"sessionID"] length]>0&&![seed[@"sessionID"] isEqual:self.session.diagnostics[@"sessionID"]] name:@"restoreUsesDifferentProcessAndAudioSession"])return NO;
    self.report[@"seedReceipt"]=seed;
    NSUserDefaults *settings=[NSUserDefaults standardUserDefaults];NSString *key=seed[@"resumeKey"];
    id position=[settings objectForKey:key],rate=[settings objectForKey:[key stringByAppendingString:@"/rate"]];
    BOOL positionPresent=[position isKindOfClass:[NSNumber class]],ratePresent=[rate isKindOfClass:[NSNumber class]];
    self.report[@"restorePreferencesBeforeLoad"]=@{@"positionPresent":@(positionPresent),@"ratePresent":@(ratePresent),@"position":@(positionPresent?[position doubleValue]:0),@"rate":@(ratePresent?[rate doubleValue]:0)};
    return YES;
}
- (void)beginPersistenceCheck {
    RBStandaloneAudioSession *s=self.session;self.persistenceKey=[s.resumeKey copy];
    BOOL keyMatches=[self.format isEqual:@"abz"]?[self.persistenceKey hasPrefix:@"RBABZ/v1/"]:[self.persistenceKey isEqual:self.resumeKey];
    if(![self check:keyMatches&&self.temporaryKeys.count==1 name:@"persistenceUsesOnlySelectedSyntheticKey"])return;
    if([self.persistenceMode isEqual:@"restore"]){
        if(![self check:[self.persistenceSeedReceipt[@"resumeKey"] isEqual:self.persistenceKey] name:@"productionResumeKeyMatchesSeedReceipt"])return;
        NSDictionary *preferences=self.report[@"restorePreferencesBeforeLoad"];
        if(![self check:[preferences[@"positionPresent"] boolValue]&&[preferences[@"ratePresent"] boolValue]&&fabs([preferences[@"position"] doubleValue]-8)<=.2&&fabs([preferences[@"rate"] doubleValue]-1.25)<.01 name:@"diskPreferencesPresentBeforePlayerLoad"])return;
    }else{
        // A seed retry must prove a new persistence write, never reuse values
        // left by an interrupted earlier seed. This key is already constrained
        // above to the selected synthetic file in the isolated test bundle.
        NSUserDefaults *settings=[NSUserDefaults standardUserDefaults];
        NSString *rateKey=[self.persistenceKey stringByAppendingString:@"/rate"];
        [settings removeObjectForKey:self.persistenceKey];[settings removeObjectForKey:rateKey];
        BOOL cleared=[settings synchronize]&&[settings objectForKey:self.persistenceKey]==nil&&[settings objectForKey:rateKey]==nil;
        if(![self check:cleared name:@"seedPreferencesClearedBeforeMutation"])return;
        [s seekTo:8];s.playbackRate=1.25;[s pause];
    }
    self.clockMark=s.currentTime;
    [self advance:100 name:[self.persistenceMode isEqual:@"seed"]?@"checking-persistence-seed-paused-state":@"checking-restored-state-without-seek-or-rate-mutation" timeout:4];
}
- (BOOL)completePersistence {
    if([self.persistenceMode isEqual:@"seed"]){
        NSDictionary *seed=@{@"receiptVersion":@1,@"seedComplete":@YES,@"format":self.format,@"bundleIdentifier":[NSBundle mainBundle].bundleIdentifier?:@"",@"bundleVersion":[[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleVersion"]?:@"",@"fixtureIdentity":self.persistenceFixtureIdentity,@"runID":self.report[@"runID"],@"processID":@(self.initialProcessID),@"sessionID":self.report[@"initialDiagnostics"][@"sessionID"]?:@"",@"resumeKey":self.persistenceKey,@"position":self.report[@"persistenceObservedPosition"],@"rate":self.report[@"persistenceObservedRate"],@"createdAt":[NSDate date],@"sourceReleased":@YES,@"flushMethod":@"Synthetic invocation of production UIApplicationWillTerminateNotification handler"};
        if(![self check:[seed writeToFile:self.persistenceSeedPath atomically:YES] name:@"persistenceSeedReceiptWritten"])return NO;
        self.report[@"seedReceipt"]=seed;self.report[@"readyForProcessTermination"]=@YES;
    }else self.report[@"processRelaunchTested"]=@YES;
    return YES;
}
- (void)beginValidationNavigation {
    // Leave the waiting phase before any session or source action starts.
    [self advance:0 name:@"presenting-real-audiobook-navigation" timeout:10];
    if(self.persistenceMode.length&&![self preparePersistence])return;
    if(![self check:self.presenter.isViewLoaded&&self.presenter.view.window&&!self.presenter.presentedViewController name:@"validationPresenterStillAvailable"])return;
    self.ownsValidationSession=YES;[self.session close];
    self.shell=[UIViewController new];self.shell.title=@"Audiobook verification";self.shell.view.backgroundColor=[UIColor whiteColor];
    self.status=[[UILabel alloc] initWithFrame:CGRectMake(24,100,650,150)];self.status.numberOfLines=0;self.status.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.status.text=self.phaseName;
    self.status.autoresizingMask=UIViewAutoresizingFlexibleWidth;[self.shell.view addSubview:self.status];
    self.navigation=[[UINavigationController alloc] initWithRootViewController:self.shell];
    RBStyleNavigationController(self.navigation);self.navigation.modalPresentationStyle=UIModalPresentationFormSheet;
    __weak RBAudiobookValidation *weakSelf=self;
    [self.presenter presentViewController:self.navigation animated:NO completion:^{[weakSelf showSourceForPhase:1];}];
}
- (void)start:(UIViewController *)presenter media:(RBMediaControls *)media {
    NSAssert([NSThread isMainThread],@"Standalone audio validation starts on main");
    self.presenter=presenter;self.media=media;self.session=[RBStandaloneAudioSession sharedSession];
    self.checks=[NSMutableDictionary dictionary];self.events=[NSMutableArray array];self.backgroundSamples=[NSMutableArray array];self.temporaryKeys=[NSMutableSet set];
    self.initialProcessID=getpid();self.minimumBackgroundSeconds=60;
    self.format=RBAudiobookArgument(@"--audiobook-format=");
    self.persistenceMode=RBAudiobookArgument(@"--audiobook-persistence=");
    self.backgroundRequested=[[NSProcessInfo processInfo].arguments containsObject:@"--audiobook-background"];
    self.handoffRequested=[[NSProcessInfo processInfo].arguments containsObject:@"--audiobook-handoff"];
    self.hostReadyRequested=[[NSProcessInfo processInfo].arguments containsObject:@"--audiobook-host-ready"];
    NSString *seconds=RBAudiobookArgument(@"--audiobook-background-seconds=");
    if(seconds.length)self.minimumBackgroundSeconds=seconds.doubleValue;
    NSString *runID=[NSUUID UUID].UUIDString;
    self.report=[@{@"runID":runID,@"mode":@"native-standalone-audiobook",@"validationVersion":@1,@"format":self.format?:@"",@"startedAt":[NSDate date],@"processID":@(self.initialProcessID),@"checks":self.checks,@"events":self.events,@"backgroundSamples":self.backgroundSamples,@"backgroundRequested":@(self.backgroundRequested),@"minimumBackgroundSeconds":@(self.minimumBackgroundSeconds),@"readyForBackground":@NO,@"readyForForeground":@NO,@"usesBackgroundTask":@NO,@"physicalAccessoryInputTested":@NO,@"physicalInterruptionTested":@NO,@"manualTouchDeliveryTested":@NO,@"processRelaunchTested":@NO,@"persistenceMethod":@"Close decoder and source lease, reopen within the same process, compare saved offset and rate",@"syntheticEventMethod":@"Invoke the production notification handler and remote-command handlers directly; no claim of OS interruption or accessory delivery"} mutableCopy];
    [[NSFileManager defaultManager] removeItemAtPath:RBAudiobookDocument(@"native-audiobook-progress.plist") error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:RBAudiobookDocument(@"native-audiobook-result.plist") error:nil];
    if(![self check:[[[NSBundle mainBundle] bundleIdentifier] hasSuffix:@".validation"] name:@"isolatedValidationBundleRequired"])return;
    self.report[@"hostReadyRequested"]=@(self.hostReadyRequested);
    if(self.hostReadyRequested){
        NSString *readyPath=RBAudiobookDocument(@"native-audiobook-host-ready.plist");
        BOOL removed=![[NSFileManager defaultManager] fileExistsAtPath:readyPath]||[[NSFileManager defaultManager] removeItemAtPath:readyPath error:nil];
        if(![self check:removed name:@"staleHostReadyReceiptRemoved"])return;
        self.report[@"hostReadyAcknowledged"]=@NO;self.report[@"hostReadyWaitLimitSeconds"]=@30;
        self.report[@"startupBackgroundNotificationCount"]=@0;
    }
    if(![self check:[@[@"mp3",@"m4b",@"abz"] containsObject:self.format?:@""] name:@"knownSyntheticFormatRequired"])return;
    if(self.persistenceMode){
        if(![self check:[@[@"seed",@"restore"] containsObject:self.persistenceMode] name:@"knownPersistenceModeRequired"])return;
        if(![self check:!self.backgroundRequested&&!self.handoffRequested name:@"persistenceRunIsSeparateFromBackgroundAndHandoffGates"])return;
    }
    if(![self check:isfinite(self.minimumBackgroundSeconds)&&self.minimumBackgroundSeconds>=12&&self.minimumBackgroundSeconds<=90 name:@"boundedBackgroundInterval"])return;
    if(![self check:media&&media.registered&&!presenter.presentedViewController name:@"normalRemoteAdapterAndPresentationAvailable"])return;
    self.directory=RBAudiobookArgument(@"--audiobook-fixtures=")?:NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    NSString *name=[NSString stringWithFormat:@"Minstrel-audiobook-%@.%@",self.format,self.format];
    self.fixturePath=[self.directory stringByAppendingPathComponent:name];
    if(![self check:[[NSFileManager defaultManager] fileExistsAtPath:self.fixturePath] name:@"syntheticFixturePresent"])return;
    self.report[@"handoffRequested"]=@(self.handoffRequested);
    if(self.handoffRequested){
        if(![self check:[self.format isEqual:@"mp3"]&&[presenter respondsToSelector:@selector(audiobookValidationOpenPublication:)]&&[presenter respondsToSelector:@selector(audiobookValidationPlayReader)]&&[presenter respondsToSelector:@selector(audiobookValidationReaderSnapshot)] name:@"explicitReaderHandoffHooksAvailable"])return;
        for(NSString *fixture in @[@"Minstrel-reader-fixture.epub",@"Minstrel-audiobook-handoff.epub"])
            if(![self check:[[NSFileManager defaultManager] fileExistsAtPath:[self.directory stringByAppendingPathComponent:fixture]] name:[@"handoffFixturePresent/" stringByAppendingString:fixture]])return;
    }
    self.resumeKey=[@"RBAudiobookValidation/" stringByAppendingString:runID];
    self.report[@"fixtureName"]=name;
    if(self.persistenceMode.length)self.resumeKey=[@"RBAudiobookValidation/Persistence/v1/" stringByAppendingString:self.format];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(enteredBackground:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(becameActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
    self.timer=[NSTimer timerWithTimeInterval:.1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
    if(self.hostReadyRequested){
        self.report[@"awaitingHostForeground"]=@YES;
        [self advance:900 name:@"awaiting-host-foreground" timeout:30];
    }else [self beginValidationNavigation];
}
- (void)tick:(NSTimer *)timer {
    if(self.done)return;
    double now=RBAudiobookUptime();RBStandaloneAudioSession *s=self.session;
    if(now>self.deadline){[self finish:NO error:[NSString stringWithFormat:@"Timed out during %@: %@",self.phaseName,s.errorMessage?:@""]];return;}
    if(!isfinite(s.currentTime)||!isfinite(s.duration)){[self finish:NO error:@"Nonfinite standalone playback time"];return;}
    switch(self.phase){
    case 900:{
        if([UIApplication sharedApplication].applicationState!=UIApplicationStateActive)break;
        NSString *readyPath=RBAudiobookDocument(@"native-audiobook-host-ready.plist");
        NSDictionary *receipt=[NSDictionary dictionaryWithContentsOfFile:readyPath];
        if(![receipt[@"runID"] isEqual:self.report[@"runID"]]||![receipt[@"processID"] isEqual:@(self.initialProcessID)])break;
        if(![self check:[[NSFileManager defaultManager] removeItemAtPath:readyPath error:nil] name:@"matchingHostReadyReceiptConsumed"])return;
        self.report[@"hostReadyReceipt"]=receipt;self.report[@"hostReadyAcknowledged"]=@YES;
        self.report[@"hostReadyAcceptedAt"]=[NSDate date];self.report[@"hostReadyWaitSeconds"]=@(now-self.began);
        self.report[@"awaitingHostForeground"]=@NO;
        [self beginValidationNavigation];break;
    }
    case 0:break;
    case 1:
        if(![self sourceReady])break;
        if(![self check:!s.playing name:@"initialOpenDoesNotAutoplay"])return;
        if(![self check:s.duration>=149&&s.duration<=301 name:@"realDecoderAcceptsBoundedFixture"])return;
        if([self.format isEqual:@"m4b"]&&![self check:s.chapters.count==3 name:@"m4bChapterMetadataLoaded"])return;
        self.report[@"duration"]=@(s.duration);self.report[@"initialDiagnostics"]=s.diagnostics?:@{};
        if(self.persistenceMode.length){[self beginPersistenceCheck];break;}
        [s seekTo:8];s.playbackRate=1.25;[s pause];self.savedPosition=s.currentTime;
        [self advance:2 name:@"checking-paused-seek-and-rate" timeout:4];break;
    case 2:
        if(now-self.began<.6)break;
        if(![self check:!s.playing&&fabs(s.currentTime-8)<.2&&fabs(s.playbackRate-1.25)<.01 name:@"pausedSeekAndRateDoNotAutoplay"])return;
        self.report[@"savedPosition"]=@(self.savedPosition);self.report[@"beforeReopenDiagnostics"]=s.diagnostics?:@{};
        self.closeFinished=NO;
        {__weak RBAudiobookValidation *weakSelf=self;[s closeWithCompletion:^{weakSelf.closeFinished=YES;}];}
        [self.navigation popToRootViewControllerAnimated:NO];self.archiveController=nil;
        [self advance:3 name:@"waiting-for-decoder-and-source-release" timeout:12];break;
    case 3:
        if(!self.closeFinished||s.ready||s.loading)break;
        if([self.format isEqual:@"abz"]&&[[NSFileManager defaultManager] fileExistsAtPath:self.loadedPath])break;
        if(![self check:!s.ready&&!s.playing name:@"firstDecoderClosedBeforeReopen"])return;
        if([self.format isEqual:@"abz"]&&![self check:![[NSFileManager defaultManager] fileExistsAtPath:self.loadedPath] name:@"abzFirstLeaseReleasedBeforeReopen"])return;
        [self showSourceForPhase:4];break;
    case 4:
        if(![self sourceReady])break;
        if(![self check:!s.playing&&fabs(s.currentTime-self.savedPosition)<.3&&fabs(s.playbackRate-1.25)<.01 name:@"freshSourceRestoresOffsetAndRateWithoutAutoplay"])return;
        self.report[@"reopenedDiagnostics"]=s.diagnostics?:@{};
        self.clockMark=s.currentTime;
        if(![self check:[s play] name:@"explicitPlayStartsStandaloneDecoder"])return;
        [self advance:5 name:@"observing-real-foreground-playback" timeout:8];break;
    case 5:
        if(!s.playing||s.currentTime-self.clockMark<.35)break;
        if(![self check:s.ownsPlayback&&[s.nowPlayingInfo[MPMediaItemPropertyPlaybackDuration] doubleValue]>0 name:@"standaloneOwnsPlaybackAndPublishesMetadata"])return;
        self.removedPlayerScreen=(RBAudiobooks *)self.navigation.topViewController;
        self.clockMark=s.currentTime;[self.navigation popToRootViewControllerAnimated:NO];self.archiveController=nil;
        [self advance:6 name:@"playing-after-player-screen-is-removed" timeout:8];break;
    case 6:
        if(now-self.began<.7||self.removedPlayerScreen)break;
        if(![self check:s.playing&&s.currentTime-self.clockMark>.3 name:@"playbackOutlivesDeallocatedPlayerScreen"])return;
        if(![self check:[[NSFileManager defaultManager] fileExistsAtPath:self.loadedPath] name:@"sourceLeaseSurvivesNavigationAway"])return;
        if(self.handoffRequested){
            [self.readerHost audiobookValidationOpenPublication:[self.directory stringByAppendingPathComponent:@"Minstrel-reader-fixture.epub"]];
            [self advance:22 name:@"opening-plain-epub-while-audiobook-plays" timeout:30];
        }else [self beginRemoteChecks];
        break;
    case 7:
        if(now-self.began<.5)break;
        if(![self check:!s.playing&&fabs(s.currentTime-self.clockMark)<.1 name:@"syntheticRemotePauseStopsTimeWithoutAutoplay"])return;
        if(![self check:[self.media play:nil]==MPRemoteCommandHandlerStatusSuccess name:@"syntheticRemotePlayDispatchAccepted"])return;
        [self advance:8 name:@"checking-remote-play-and-skip" timeout:8];break;
    case 8:
        if(!s.playing||s.currentTime-self.clockMark<.25)break;
        {double before=s.currentTime;
         if(![self check:[self.media forward:nil]==MPRemoteCommandHandlerStatusSuccess&&fabs(s.currentTime-before-30)<.25 name:@"syntheticRemoteForwardMovesThirtySeconds"])return;
         before=s.currentTime;
         if(![self check:[self.media backward:nil]==MPRemoteCommandHandlerStatusSuccess&&fabs(s.currentTime-before+15)<.25 name:@"syntheticRemoteBackMovesFifteenSeconds"])return;}
        [s seekTo:10];s.playbackRate=1;
        [self simulateRoute:AVAudioSessionRouteChangeReasonNewDeviceAvailable];
        [self advance:9 name:@"checking-synthetic-new-route" timeout:4];break;
    case 9:
        if(now-self.began<.4)break;
        if(![self check:s.playing name:@"syntheticNewRouteKeepsPlaying"])return;
        [self simulateRoute:AVAudioSessionRouteChangeReasonOldDeviceUnavailable];self.clockMark=s.currentTime;
        [self advance:10 name:@"checking-synthetic-route-loss" timeout:4];break;
    case 10:
        if(now-self.began<.4)break;
        if(![self check:!s.playing&&fabs(s.currentTime-self.clockMark)<.1 name:@"syntheticRouteLossPauses"])return;
        if(![self check:[s play] name:@"explicitPlayRecoversAfterRouteLoss"])return;
        [self simulateInterruption:AVAudioSessionInterruptionTypeBegan options:0];
        [self advance:11 name:@"checking-synthetic-interruption-began" timeout:4];break;
    case 11:
        if(now-self.began<.4)break;
        if(![self check:!s.playing name:@"syntheticInterruptionBeganPauses"])return;
        self.clockMark=s.currentTime;[self simulateInterruption:AVAudioSessionInterruptionTypeEnded options:AVAudioSessionInterruptionOptionShouldResume];
        [self advance:12 name:@"checking-eligible-interruption-resume" timeout:8];break;
    case 12:
        if(!s.playing||s.currentTime-self.clockMark<.25)break;
        if(![self check:s.playing name:@"syntheticEligibleInterruptionResumes"])return;
        [self simulateInterruption:AVAudioSessionInterruptionTypeBegan options:0];[s pause];
        [self simulateInterruption:AVAudioSessionInterruptionTypeEnded options:AVAudioSessionInterruptionOptionShouldResume];
        [self advance:13 name:@"checking-user-pause-vetoes-resume" timeout:4];break;
    case 13:
        if(now-self.began<.4)break;
        if(![self check:!s.playing name:@"userPauseDuringSyntheticInterruptionPreventsAutoplay"])return;
        if(![self check:[s play] name:@"explicitPlayAfterInterruptionVeto"])return;
        [self simulateInterruption:AVAudioSessionInterruptionTypeBegan options:0];
        [self simulateInterruption:AVAudioSessionInterruptionTypeEnded options:0];
        [self advance:14 name:@"checking-interruption-without-resume-option" timeout:4];break;
    case 14:
        if(now-self.began<.4)break;
        if(![self check:!s.playing name:@"syntheticInterruptionWithoutResumeOptionStaysPaused"])return;
        [s seekTo:11];s.playbackRate=1.5;
        if(![self check:[s play] name:@"explicitPlayBeforeSyntheticMediaReset"])return;
        [s handleAudioNotification:[NSNotification notificationWithName:AVAudioSessionMediaServicesWereResetNotification object:[AVAudioSession sharedInstance]]];
        [self advance:15 name:@"reloading-after-synthetic-media-reset" timeout:25];break;
    case 15:
        if(s.loading||!s.ready)break;
        if(![self check:!s.playing&&fabs(s.currentTime-11)<.35&&fabs(s.playbackRate-1.5)<.01 name:@"syntheticMediaResetRestoresPausedPositionAndRate"])return;
        if(![self check:[[NSFileManager defaultManager] fileExistsAtPath:self.loadedPath] name:@"sourceLeaseSurvivesMediaReset"])return;
        [s seekTo:10];s.playbackRate=1;self.clockMark=s.currentTime;
        if(![self check:[s play] name:@"explicitPlayAfterMediaReset"])return;
        [self advance:16 name:@"preparing-real-background-playback" timeout:8];break;
    case 16:
        if(!s.playing||s.currentTime-self.clockMark<.3)break;
        if(!self.backgroundRequested){self.clockMark=s.currentTime;[s pause];[self advance:20 name:@"checking-final-explicit-pause" timeout:4];break;}
        self.report[@"readyForBackground"]=@YES;self.report[@"readyAt"]=[NSDate date];
        [self advance:17 name:@"ready-for-settings-background" timeout:90];break;
    case 17:break;
    case 18:
        if([UIApplication sharedApplication].applicationState!=UIApplicationStateBackground)break;
        if(![self check:s.playing name:@"actualBackgroundPlaybackRemainsPlaying"])return;
        if(![self check:s.currentTime>=self.backgroundLastClock-.05 name:@"actualBackgroundClockMonotonic"])return;
        if(![self check:[[NSFileManager defaultManager] fileExistsAtPath:self.loadedPath] name:@"actualBackgroundRetainsSourceLease"])return;
        self.backgroundTicks++;self.backgroundLastClock=s.currentTime;
        if(self.backgroundSamples.count==0||now-self.backgroundAt>=[self.backgroundSamples.lastObject[@"elapsedSeconds"] doubleValue]+10)
            [self.backgroundSamples addObject:@{@"elapsedSeconds":@(now-self.backgroundAt),@"position":@(s.currentTime),@"processID":@(getpid())}];
        if(now-self.backgroundAt>=self.minimumBackgroundSeconds&&s.currentTime-self.backgroundClock>=self.minimumBackgroundSeconds*.8){
            self.report[@"readyForForeground"]=@YES;self.report[@"backgroundSecondsSoFar"]=@(now-self.backgroundAt);
        }
        break;
    case 19:
        if(now-self.began<.6)break;
        if(![self check:s.playing&&s.currentTime-self.foregroundClock>.25 name:@"playbackContinuesAfterActualForegroundReturn"])return;
        if(![self check:[self.navigation.topViewController isKindOfClass:[RBAudiobooks class]]&&self.navigation.topViewController.view.window!=nil name:@"actualPlayerScreenVisibleAfterReturn"])return;
        self.clockMark=s.currentTime;[s pause];[self advance:20 name:@"checking-final-explicit-pause" timeout:4];break;
    case 20:
        if(now-self.began<.5)break;
        if(![self check:!s.playing&&fabs(s.currentTime-self.clockMark)<.1 name:@"finalExplicitPauseDoesNotAutoplay"])return;
        self.report[@"sleepTimerChecksRun"]=@([self.format isEqual:@"mp3"]);
        if([self.format isEqual:@"mp3"]){
            [s seekTo:10];s.playbackRate=1;self.clockMark=s.currentTime;
            if(![self check:[s configureSleepMode:RBSleepCountdown duration:2]&&[s play] name:@"realStandaloneSleepCountdownArmed"])return;
            [self advance:30 name:@"waiting-for-real-sleep-countdown" timeout:8];
        }else [self closeForFinalRelease];
        break;
    case 21:
        if(!self.closeFinished||s.ready||s.loading)break;
        if([self.format isEqual:@"abz"]&&[[NSFileManager defaultManager] fileExistsAtPath:self.loadedPath])break;
        if(![self check:!s.playing&&!s.ready name:@"finalDecoderClosed"])return;
        if([self.format isEqual:@"abz"]){
            if(![self check:![[NSFileManager defaultManager] fileExistsAtPath:self.loadedPath] name:@"abzLeaseReleasedOnlyAfterPlaybackEnds"])return;
        }
        if(![self check:[[NSFileManager defaultManager] fileExistsAtPath:self.fixturePath] name:@"originalSyntheticSourcePreserved"])return;
        if(self.persistenceMode.length&&![self completePersistence])return;
        [self finish:YES error:nil];return;
    case 22:
        if(now-self.began<.2||![[self.readerHost audiobookValidationReaderSnapshot][@"ready"] boolValue])break;
        if(![self check:s.playing&&[self standaloneMetadataMatchesPlaying:YES] name:@"openingPlainEPUBPreservesPlayingAudiobookAndMetadata"])return;
        [s pause];
        [self.readerHost audiobookValidationOpenPublication:[self.directory stringByAppendingPathComponent:@"Minstrel-reader-fixture.epub"]];
        [self advance:23 name:@"opening-plain-epub-while-audiobook-paused" timeout:30];break;
    case 23:
        if(now-self.began<.3||![[self.readerHost audiobookValidationReaderSnapshot][@"ready"] boolValue])break;
        if(![self check:!s.playing&&s.ownsPlayback&&[self standaloneMetadataMatchesPlaying:NO] name:@"openingPlainEPUBPreservesPausedAudiobookAndMetadata"])return;
        if(![self check:[s play] name:@"standaloneResumesBeforeTimedEPUBOpen"])return;
        self.report[@"immediateStandaloneResumeReceipt"]=@{@"playAccepted":@YES,@"uptime":@(RBAudiobookUptime()),@"diagnostics":s.diagnostics?:@{},@"expected":s.nowPlayingInfo?:@{},@"published":[MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo?:@{},@"appPublished":self.media.lastPublishedInfo?:@{},@"readerSnapshot":[self.readerHost audiobookValidationReaderSnapshot]?:@{}};
        if(![self check:[self standaloneAppMetadataMatchesPlaying:YES] name:@"standaloneResumeImmediatelyPublishesActiveMetadata"])return;
        [self.readerHost audiobookValidationOpenPublication:[self.directory stringByAppendingPathComponent:@"Minstrel-audiobook-handoff.epub"]];
        self.report[@"systemMetadataAcknowledgementLimitSeconds"]=@3;
        [self advance:24 name:@"opening-timed-epub-without-stealing-audio" timeout:30];break;
    case 24:{
        // On this iOS 8 device the system getter has retained the former paused
        // dictionary briefly despite a correct setter call. Never republish from
        // the test: retain every observed receipt and bound acknowledgement.
        BOOL acknowledged=[self standaloneMetadataMatchesPlaying:YES];
        if(![self check:s.playing&&s.ownsPlayback name:@"openingTimedEPUBPreservesStandalonePlayback"])return;
        if(![self check:[self standaloneAppMetadataMatchesPlaying:YES] name:@"openingTimedEPUBKeepsAppPublishedMetadata"])return;
        double elapsed=now-self.began;
        if(!acknowledged){
            if(elapsed>=3){[self check:NO name:@"openingTimedEPUBSystemMetadataSettles"];return;}
            break;
        }
        if(!self.report[@"systemMetadataFirstAcknowledgedAfterSeconds"]){
            if(![self check:elapsed<=3 name:@"systemMetadataAcknowledgedWithinBound"])return;
            self.report[@"systemMetadataFirstAcknowledgedAfterSeconds"]=@(elapsed);
        }
        if(elapsed<.2||![[self.readerHost audiobookValidationReaderSnapshot][@"ready"] boolValue])break;
        self.report[@"systemMetadataAcknowledgedAfterSeconds"]=@(elapsed);
        if(![self check:YES name:@"openingTimedEPUBSystemMetadataSettles"])return;
        self.handoffReading=[[self.readerHost audiobookValidationReaderSnapshot][@"readingPosition"] copy];
        if(![self check:self.handoffReading.count>0 name:@"handoffStartsWithRealReadingAnchor"])return;
        self.report[@"handoffReadingBefore"]=self.handoffReading;
        [self.readerHost audiobookValidationPlayReader];
        [self advance:25 name:@"explicit-epub-play-takes-audio-ownership" timeout:10];break;}
    case 25:
        if(![[self.readerHost audiobookValidationReaderSnapshot][@"playing"] boolValue])break;
        if(![self check:!s.playing&&!s.ownsPlayback name:@"explicitEPUBPlayPausesStandalone"])return;
        if(![self check:[self handoffReadingUnchanged] name:@"epubHandoffPreservesReadingAnchor"])return;
        if(![self check:[s play] name:@"standalonePlayAfterEPUBHandoff"])return;
        [self advance:26 name:@"explicit-standalone-play-pauses-epub" timeout:10];break;
    case 26:
        if(!s.playing||[[self.readerHost audiobookValidationReaderSnapshot][@"playing"] boolValue])break;
        if(![self check:[self handoffReadingUnchanged] name:@"standaloneHandoffPreservesReadingAnchor"])return;
        self.checks[@"explicitStandalonePlayPausesEPUB"]=@YES;
        [self simulateInterruption:AVAudioSessionInterruptionTypeBegan options:0];
        if(![self check:[s.diagnostics[@"resumeAfterInterruption"] boolValue] name:@"syntheticHandoffInterruptionHasPendingResumeIntent"])return;
        [self.readerHost audiobookValidationPlayReader];
        [self advance:27 name:@"epub-play-cancels-standalone-interruption-intent" timeout:10];break;
    case 27:
        if(![[self.readerHost audiobookValidationReaderSnapshot][@"playing"] boolValue])break;
        if(![self check:!s.playing&&!s.ownsPlayback name:@"epubOwnsAudioAfterStandaloneInterruption"])return;
        [self simulateInterruption:AVAudioSessionInterruptionTypeEnded options:AVAudioSessionInterruptionOptionShouldResume];
        [self advance:28 name:@"checking-no-stale-standalone-autoresume" timeout:4];break;
    case 28:
        if(now-self.began<.4)break;
        if(![self check:!s.playing&&!s.ownsPlayback&&[[self.readerHost audiobookValidationReaderSnapshot][@"playing"] boolValue] name:@"staleStandaloneInterruptionIntentCannotStealEPUBPlayback"])return;
        if(![self check:[s play] name:@"explicitStandalonePlayAfterCanceledInterruption"])return;
        [self advance:29 name:@"returning-to-standalone-after-handoff-checks" timeout:10];break;
    case 29:
        if(!s.playing||[[self.readerHost audiobookValidationReaderSnapshot][@"playing"] boolValue])break;
        if(![self check:[self handoffReadingUnchanged] name:@"allAudioHandoffsPreserveReadingAnchor"])return;
        self.report[@"handoffReadingAfter"]=[self.readerHost audiobookValidationReaderSnapshot][@"readingPosition"]?:@{};
        [self beginRemoteChecks];break;
    case 30:
        if(s.playing)break;
        if(![self check:now-self.began>=1.7&&s.sleepMode==RBSleepOff&&s.currentTime-self.clockMark>=1.2&&s.currentTime-self.clockMark<3.5 name:@"realStandaloneSleepCountdownPausesDecoder"])return;
        self.clockMark=s.currentTime;[self advance:31 name:@"checking-no-autoplay-after-sleep-expiry" timeout:4];break;
    case 31:
        if(now-self.began<.5)break;
        if(![self check:!s.playing&&fabs(s.currentTime-self.clockMark)<.1 name:@"realSleepExpiryStaysPaused"])return;
        [s seekTo:s.duration-.5];
        if(![self check:[s configureSleepMode:RBSleepSectionEnd duration:0]&&[s play] name:@"realEndOfTrackSleepArmed"])return;
        [self advance:32 name:@"waiting-for-real-decoder-track-end" timeout:8];break;
    case 32:
        if(!s.finished||s.playing)break;
        if(![self check:s.sleepMode==RBSleepOff&&fabs(s.currentTime-s.duration)<.1&&fabs([[NSUserDefaults standardUserDefaults] doubleForKey:s.resumeKey]-s.duration)<.1 name:@"realEndOfTrackSleepSavesFinishedPosition"])return;
        [self closeForFinalRelease];break;
    case 100:
        if(now-self.began<.6)break;
        if(![self check:!s.playing&&fabs(s.currentTime-8)<=.2&&fabs(s.currentTime-self.clockMark)<.1&&fabs(s.playbackRate-1.25)<.01 name:[self.persistenceMode isEqual:@"seed"]?@"persistenceSeedHasExpectedPausedPositionAndRate":@"freshProcessRestoresPositionAndRateWithoutAutoplay"])return;
        self.report[@"persistenceObservedPosition"]=@(s.currentTime);self.report[@"persistenceObservedRate"]=@(s.playbackRate);
        self.report[@"persistenceObservedDiagnostics"]=s.diagnostics?:@{};
        if([self.persistenceMode isEqual:@"seed"]){
            // Exercise the real persistence handler without broadcasting an OS event.
            [s handleAudioNotification:[NSNotification notificationWithName:UIApplicationWillTerminateNotification object:[UIApplication sharedApplication]]];
            self.report[@"syntheticPersistenceFlush"]=@YES;
            NSUserDefaults *settings=[NSUserDefaults standardUserDefaults];
            if(![self check:fabs([settings doubleForKey:self.persistenceKey]-8)<=.2&&fabs([settings doubleForKey:[self.persistenceKey stringByAppendingString:@"/rate"]]-1.25)<.01 name:@"productionPersistenceHandlerSavedPositionAndRate"])return;
        }
        [self closeForFinalRelease];break;
    default:[self finish:NO error:@"Unknown audiobook validation phase"];return;
    }
    if(!self.done&&now-self.lastProgress>=1){self.lastProgress=now;if(![self writeProgress])[self finish:NO error:@"Could not write fresh audiobook progress"];}
}
- (void)enteredBackground:(NSNotification *)note {
    if(self.done)return;
    if(self.hostReadyRequested&&self.phase==900&&!self.ownsValidationSession){
        self.report[@"startupBackgroundNotificationCount"]=@([self.report[@"startupBackgroundNotificationCount"] unsignedIntegerValue]+1);
        [self.events addObject:@{@"phase":@"awaiting-host-foreground",@"event":@"startup-background-before-test-actions",@"uptime":@(RBAudiobookUptime()),@"applicationState":@([UIApplication sharedApplication].applicationState)}];
        if(![self writeProgress])[self finish:NO error:@"Could not record startup background while awaiting host foreground"];
        return;
    }
    if(self.phase!=17){[self finish:NO error:@"App entered background before audiobook readiness"];return;}
    if(![self check:self.session.playing name:@"actualBackgroundEntryWhilePlaying"])return;
    self.backgroundObserved=YES;self.backgroundAt=RBAudiobookUptime();self.backgroundClock=self.session.currentTime;self.backgroundLastClock=self.backgroundClock;
    self.report[@"readyForBackground"]=@NO;self.report[@"backgroundObserved"]=@YES;
    self.report[@"backgroundEnteredAt"]=[NSDate date];self.report[@"backgroundStartPosition"]=@(self.backgroundClock);
    self.report[@"backgroundProcessID"]=@(getpid());
    [self advance:18 name:@"actual-background-playback" timeout:self.minimumBackgroundSeconds+90];
}
- (void)becameActive:(NSNotification *)note {
    if(self.done||self.phase!=18||!self.backgroundObserved)return;
    self.foregroundObserved=YES;self.foregroundClock=self.session.currentTime;
    double elapsed=RBAudiobookUptime()-self.backgroundAt,advance=self.foregroundClock-self.backgroundClock;
    self.report[@"readyForForeground"]=@NO;self.report[@"foregroundObserved"]=@YES;
    self.report[@"foregroundReturnedAt"]=[NSDate date];self.report[@"backgroundSeconds"]=@(elapsed);self.report[@"backgroundSourceAdvance"]=@(advance);
    self.report[@"foregroundProcessID"]=@(getpid());self.report[@"foregroundPosition"]=@(self.foregroundClock);
    if(![self check:getpid()==self.initialProcessID name:@"actualBackgroundAndReturnUseSameProcess"])return;
    if(![self check:elapsed>=self.minimumBackgroundSeconds&&elapsed<self.minimumBackgroundSeconds+90 name:@"actualBackgroundMeetsRequestedDuration"])return;
    if(![self check:advance>=elapsed*.75&&advance<=elapsed*1.25+3 name:@"actualBackgroundAudioAdvancedWithWallTime"])return;
    [self advance:19 name:@"checking-actual-foreground-continuity" timeout:8];
}
- (void)dealloc {[_timer invalidate];[[NSNotificationCenter defaultCenter] removeObserver:self];}
@end

void RBRunAudiobookValidation(UIViewController *presenter,RBMediaControls *media) {
    if(!presenter||objc_getAssociatedObject(presenter,&RBAudiobookValidationAssociation))return;
    RBAudiobookValidation *validation=[RBAudiobookValidation new];
    objc_setAssociatedObject(presenter,&RBAudiobookValidationAssociation,validation,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [validation start:presenter media:media];
}
