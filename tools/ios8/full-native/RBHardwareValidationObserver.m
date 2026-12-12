#import "RBHardwareValidationObserver.h"
#import "RBPlaybackSession.h"
#import "RBReadingPositionCoordinator.h"
#import "RBPageMap.h"
#import <AVFoundation/AVFoundation.h>
#import <dispatch/dispatch.h>
#import <math.h>

@interface UIViewController (RBHardwareSnapshotEntryPoints)
- (NSUInteger)visibleTextAnchor;
- (BOOL)preservesReflowAnchor;
- (NSUInteger)reflowAnchor;
- (NSString *)chapterPath;
- (NSString *)listeningChapterPath;
- (NSUInteger)pageIndex;
- (RBPageMap *)pageMap;
- (UIScrollView *)reader;
- (RBReadingPositionCoordinator *)positionCoordinator;
- (RBPlaybackSession *)playback;
@end

static NSString *RBHardwareString(id value,NSUInteger limit) {
    if(![value isKindOfClass:[NSString class]])return @"";
    if([value length]<=limit)return value;
    if(limit&&[value characterAtIndex:limit-1]>=0xD800&&[value characterAtIndex:limit-1]<=0xDBFF&&[value characterAtIndex:limit]>=0xDC00&&[value characterAtIndex:limit]<=0xDFFF)limit--;
    return [value substringToIndex:limit];
}
static id RBHardwareSafeValue(id value,NSUInteger depth) {
    if([value isKindOfClass:[NSString class]])return RBHardwareString(value,512);
    if([value isKindOfClass:[NSNumber class]])return isfinite([value doubleValue])?value:nil;
    if([value isKindOfClass:[NSDate class]])return value;
    if(depth>=3)return nil;
    if([value isKindOfClass:[NSDictionary class]]){
        NSMutableDictionary *safe=[NSMutableDictionary dictionary];
        for(id key in value){
            if(safe.count>=32)break;
            if(![key isKindOfClass:[NSString class]])continue;
            id item=RBHardwareSafeValue(value[key],depth+1);
            if(item)safe[RBHardwareString(key,80)]=item;
        }return safe;
    }
    if([value isKindOfClass:[NSArray class]]){
        NSMutableArray *safe=[NSMutableArray array];
        for(id item in value){if(safe.count>=32)break;id clean=RBHardwareSafeValue(item,depth+1);if(clean)[safe addObject:clean];}
        return safe;
    }return nil;
}
static NSString *RBHardwareDeviceOrientation(UIDeviceOrientation orientation) {
    switch(orientation){
        case UIDeviceOrientationPortrait:return @"portrait";
        case UIDeviceOrientationPortraitUpsideDown:return @"portraitUpsideDown";
        case UIDeviceOrientationLandscapeLeft:return @"landscapeLeft";
        case UIDeviceOrientationLandscapeRight:return @"landscapeRight";
        case UIDeviceOrientationFaceUp:return @"faceUp";
        case UIDeviceOrientationFaceDown:return @"faceDown";
        default:return @"unknown";
    }
}
static NSString *RBHardwareInterfaceOrientation(UIInterfaceOrientation orientation) {
    switch(orientation){
        case UIInterfaceOrientationPortrait:return @"portrait";
        case UIInterfaceOrientationPortraitUpsideDown:return @"portraitUpsideDown";
        case UIInterfaceOrientationLandscapeLeft:return @"landscapeLeft";
        case UIInterfaceOrientationLandscapeRight:return @"landscapeRight";
        default:return @"unknown";
    }
}
static NSString *RBHardwarePlaybackState(RBPlaybackState state) {
    switch(state){
        case RBPlaybackIdle:return @"idle";
        case RBPlaybackLoading:return @"loading";
        case RBPlaybackPaused:return @"paused";
        case RBPlaybackPlaying:return @"playing";
        case RBPlaybackFinished:return @"finished";
        case RBPlaybackFailed:return @"failed";
    }return @"unknown";
}
static NSString *RBHardwareApplicationState(void) {
    switch([UIApplication sharedApplication].applicationState){
        case UIApplicationStateActive:return @"active";
        case UIApplicationStateInactive:return @"inactive";
        case UIApplicationStateBackground:return @"background";
    }return @"unknown";
}
static NSArray *RBHardwareOutputTypes(AVAudioSessionRouteDescription *route) {
    NSMutableArray *types=[NSMutableArray array];
    for(AVAudioSessionPortDescription *output in route.outputs){if(types.count>=8)break;[types addObject:RBHardwareString(output.portType,80)];}
    return types;
}

@interface RBHardwareValidationObserver ()
@property(nonatomic,readwrite) BOOL active;
@property(nonatomic,readwrite,copy) NSString *runID,*reportPath;
@property(nonatomic,weak) UIViewController *reader;
@property(nonatomic,strong) NSMutableDictionary *report;
@property(nonatomic,strong) NSMutableArray *events;
@property(nonatomic,strong) NSDictionary *pendingRotation;
@property(nonatomic) NSUInteger sequence,droppedEvents,writeFailureCount;
@property(nonatomic) double lastDeviceOrientationUptime;
@property(nonatomic) BOOL generatingOrientation;
@end
@implementation RBHardwareValidationObserver
- (BOOL)startWithReader:(UIViewController *)reader {
    NSAssert([NSThread isMainThread],@"Hardware observation starts on the main thread");
    if(self.active)return YES;
    if(![[[NSProcessInfo processInfo] arguments] containsObject:@"--observe-native-hardware"])return NO;
    self.reader=reader;self.runID=[NSUUID UUID].UUIDString;
    self.reportPath=[[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:@"native-hardware-observation.plist"];
    self.events=[NSMutableArray array];self.sequence=0;self.droppedEvents=0;self.writeFailureCount=0;self.pendingRotation=nil;self.lastDeviceOrientationUptime=0;
    NSDictionary *bundle=[NSBundle mainBundle].infoDictionary?:@{};
    self.report=[@{@"schema":@1,@"mode":@"native-hardware-observation",@"runID":self.runID,@"startedAt":[NSDate date],@"appVersion":bundle[@"CFBundleShortVersionString"]?:@"",@"appBuild":bundle[@"CFBundleVersion"]?:@"",@"bundleIdentifier":[NSBundle mainBundle].bundleIdentifier?:@"",@"deviceModel":[UIDevice currentDevice].model?:@"",@"systemVersion":[UIDevice currentDevice].systemVersion?:@"",@"eventLimit":@200,@"manualVerificationRequired":@YES,@"verificationStatus":@"Observation only; physical and accessibility outcomes require the user's report",@"manualChecks":@{@"physicalRotation":@"pending user observation",@"headphoneControls":@"pending identified accessory and user observation",@"voiceOverGesturesAndSpeech":@"pending user observation"},@"interpretation":@[@"Device-orientation notifications and interface transitions are recorded separately.",@"A system remote event alone cannot establish the input device.",@"Accessibility handler calls and VoiceOver status do not prove a physical gesture or correct speech.",@"This opt-in observer writes diagnostic evidence and is not an uninstrumented performance measurement."]} mutableCopy];
    self.active=YES;
    NSNotificationCenter *center=[NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(deviceOrientationChanged:) name:UIDeviceOrientationDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(voiceOverStatusChanged:) name:UIAccessibilityVoiceOverStatusChanged object:nil];
    [center addObserver:self selector:@selector(routeChanged:) name:AVAudioSessionRouteChangeNotification object:nil];
    for(NSString *name in @[UIApplicationDidBecomeActiveNotification,UIApplicationWillResignActiveNotification,UIApplicationDidEnterBackgroundNotification,UIApplicationWillEnterForegroundNotification,UIApplicationWillTerminateNotification])
        [center addObserver:self selector:@selector(applicationStateChanged:) name:name object:nil];
    [[UIDevice currentDevice] beginGeneratingDeviceOrientationNotifications];self.generatingOrientation=YES;
    self.report[@"initialSnapshot"]=[self snapshot];[self recordEvent:@"observationStarted" details:@{@"launchFlag":@"--observe-native-hardware"}];return YES;
}
- (NSDictionary *)snapshot {
    UIViewController *reader=self.reader;RBPlaybackSession *playback=[reader respondsToSelector:@selector(playback)]?[reader playback]:nil;
    NSUInteger visible=[reader respondsToSelector:@selector(visibleTextAnchor)]?[reader visibleTextAnchor]:0;
    BOOL retains=[reader respondsToSelector:@selector(preservesReflowAnchor)]&&[reader preservesReflowAnchor];
    NSUInteger stable=retains&&[reader respondsToSelector:@selector(reflowAnchor)]?[reader reflowAnchor]:visible;
    NSUInteger pageIndex=[reader respondsToSelector:@selector(pageIndex)]?[reader pageIndex]:0;
    RBPageMap *map=[reader respondsToSelector:@selector(pageMap)]?[reader pageMap]:nil;
    NSDictionary *page=[map pageAtIndex:pageIndex]?:@{};
    UIScrollView *text=[reader respondsToSelector:@selector(reader)]?[reader reader]:nil;
    RBReadingPositionCoordinator *positions=[reader respondsToSelector:@selector(positionCoordinator)]?[reader positionCoordinator]:nil;
    CGRect bounds=reader.isViewLoaded?reader.view.bounds:CGRectZero;
    NSMutableDictionary *snapshot=[@{@"uptime":@([NSProcessInfo processInfo].systemUptime),@"applicationState":RBHardwareApplicationState(),@"deviceOrientation":RBHardwareDeviceOrientation([UIDevice currentDevice].orientation),@"interfaceOrientation":RBHardwareInterfaceOrientation(reader.interfaceOrientation),@"viewWidth":@(bounds.size.width),@"viewHeight":@(bounds.size.height),@"voiceOverRunning":@(UIAccessibilityIsVoiceOverRunning()),@"displayedChapter":[reader respondsToSelector:@selector(chapterPath)]?RBHardwareString([reader chapterPath],512):@"",@"listeningChapter":[reader respondsToSelector:@selector(listeningChapterPath)]?RBHardwareString([reader listeningChapterPath],512):@"",@"visibleTextAnchor":@(visible),@"stableTextAnchor":@(stable),@"preservesReflowAnchor":@(retains),@"pageIndex":@(pageIndex),@"pageStart":page[@"start"]?:@0,@"pageEnd":page[@"end"]?:@0,@"paginated":@(map!=nil&&text!=nil&&!text.scrollEnabled),@"following":@(positions.followsPlayback),@"outputPortTypes":RBHardwareOutputTypes([AVAudioSession sharedInstance].currentRoute)} mutableCopy];
    if(playback){
        [snapshot addEntriesFromDictionary:@{@"playbackState":RBHardwarePlaybackState(playback.state),@"backend":playback.backendName?:@"",@"playbackRate":@(playback.playbackRate),@"sourceResource":RBHardwareString(playback.resource,512),@"sourceTime":@(playback.time),@"chapterTime":@(playback.chapterTime),@"chapterDuration":@(playback.chapterDuration),@"cueIndex":playback.cueIndex==NSNotFound?@(-1):@(playback.cueIndex)}];
    }
    return RBHardwareSafeValue(snapshot,0)?:@{};
}
- (void)writeReport {
    if(!self.reportPath.length||!self.report)return;
    self.report[@"events"]=[self.events copy];self.report[@"eventCount"]=@(self.events.count);self.report[@"totalEvents"]=@(self.sequence);self.report[@"droppedOldestEvents"]=@(self.droppedEvents);self.report[@"writeFailureCount"]=@(self.writeFailureCount);self.report[@"updatedAt"]=[NSDate date];self.report[@"active"]=@(self.active);
    if(![self.report writeToFile:self.reportPath atomically:YES])self.writeFailureCount++;
}
- (void)recordEvent:(NSString *)name details:(NSDictionary *)details {
    if(![NSThread isMainThread]){__weak RBHardwareValidationObserver *weakSelf=self;NSString *copiedName=[name copy];NSDictionary *copiedDetails=[details copy];dispatch_async(dispatch_get_main_queue(),^{[weakSelf recordEvent:copiedName details:copiedDetails];});return;}
    if(!self.active)return;
    self.sequence++;
    NSDictionary *event=@{@"sequence":@(self.sequence),@"name":RBHardwareString(name,120),@"at":[NSDate date],@"uptime":@([NSProcessInfo processInfo].systemUptime),@"details":RBHardwareSafeValue(details?:@{},0)?:@{},@"snapshot":[self snapshot]};
    if(self.events.count>=200){[self.events removeObjectAtIndex:0];self.droppedEvents++;}
    [self.events addObject:event];[self writeReport];
}
- (void)rotationWillChangeToSize:(CGSize)size {
    NSAssert([NSThread isMainThread],@"Interface rotation hooks require the main thread");
    if(!self.active)return;
    if(self.pendingRotation)[self recordEvent:@"interfaceRotationSuperseded" details:@{@"rotationID":self.pendingRotation[@"rotationID"]?:@""}];
    self.pendingRotation=@{@"rotationID":[NSUUID UUID].UUIDString,@"before":[self snapshot],@"targetWidth":@(size.width),@"targetHeight":@(size.height)};
    [self recordEvent:@"interfaceRotationWillChange" details:self.pendingRotation];
}
- (void)rotationDidChange {
    NSAssert([NSThread isMainThread],@"Interface rotation hooks require the main thread");
    if(!self.active)return;
    NSDictionary *after=[self snapshot],*before=self.pendingRotation[@"before"];
    NSMutableDictionary *details=[self.pendingRotation mutableCopy]?:[NSMutableDictionary dictionary];details[@"after"]=after;
    details[@"pairedWillChange"]=@(before!=nil);
    if(before){
        BOOL sameChapter=[before[@"displayedChapter"] length]&&[before[@"displayedChapter"] isEqual:after[@"displayedChapter"]];
        details[@"sameDisplayedChapter"]=@(sameChapter);details[@"stableAnchorEqual"]=@([before[@"stableTextAnchor"] isEqual:after[@"stableTextAnchor"]]);
        details[@"wallSeconds"]=@([after[@"uptime"] doubleValue]-[before[@"uptime"] doubleValue]);
        if(sameChapter&&[after[@"paginated"] boolValue]){
            NSUInteger anchor=[before[@"stableTextAnchor"] unsignedIntegerValue],start=[after[@"pageStart"] unsignedIntegerValue],end=[after[@"pageEnd"] unsignedIntegerValue];
            details[@"newPageContainsPreviousAnchor"]=@(anchor>=start&&anchor<end);
        }
        if([before[@"listeningChapter"] length]&&[before[@"listeningChapter"] isEqual:after[@"listeningChapter"]]&&before[@"chapterTime"]&&after[@"chapterTime"])
            details[@"chapterClockDelta"]=@([after[@"chapterTime"] doubleValue]-[before[@"chapterTime"] doubleValue]);
        if([before[@"sourceResource"] length]&&[before[@"sourceResource"] isEqual:after[@"sourceResource"]]&&before[@"sourceTime"]&&after[@"sourceTime"])
            details[@"sourceClockDelta"]=@([after[@"sourceTime"] doubleValue]-[before[@"sourceTime"] doubleValue]);
    }
    if(self.lastDeviceOrientationUptime>0)details[@"secondsSinceDeviceOrientationNotification"]=@([NSProcessInfo processInfo].systemUptime-self.lastDeviceOrientationUptime);
    details[@"physicalCauseVerified"]=@NO;
    [self recordEvent:@"interfaceRotationDidChange" details:details];self.pendingRotation=nil;
}
- (void)recordRemoteCommand:(NSString *)name event:(RBRemoteControlEvent *)event {
    if(![NSThread isMainThread]){__weak RBHardwareValidationObserver *weakSelf=self;NSString *copiedName=[name copy];dispatch_async(dispatch_get_main_queue(),^{[weakSelf recordRemoteCommand:copiedName event:event];});return;}
    if(!self.active)return;
#if RB_IOS6
    BOOL systemEvent=[event isKindOfClass:[UIEvent class]]&&event.type==UIEventTypeRemoteControl;
#else
    BOOL systemEvent=[event isKindOfClass:[MPRemoteCommandEvent class]];
#endif
    NSString *commandID=[NSUUID UUID].UUIDString;
    NSMutableDictionary *details=[@{@"commandID":commandID,@"command":RBHardwareString(name,80),@"eventPresent":@(event!=nil),@"eventClass":event?NSStringFromClass([event class]):@"nil",@"isSystemRemoteCommandEvent":@(systemEvent),@"origin":systemEvent?@"OS remote event; accessory versus Control Center origin unverified":event?@"Unexpected event object; origin unverified":@"Direct handler invocation without an OS event"} mutableCopy];
    if(systemEvent&&isfinite(event.timestamp))details[@"eventTimestamp"]=@(event.timestamp);
#if RB_IOS6
    if(systemEvent)details[@"remoteControlSubtype"]=@(event.subtype);
#else
    if([event isKindOfClass:[MPSkipIntervalCommandEvent class]])details[@"skipInterval"]=@([(MPSkipIntervalCommandEvent *)event interval]);
    if([event isKindOfClass:[MPChangePlaybackRateCommandEvent class]])details[@"requestedRate"]=@([(MPChangePlaybackRateCommandEvent *)event playbackRate]);
#endif
    [self recordEvent:@"remoteCommandHandler" details:details];
    __weak RBHardwareValidationObserver *weakSelf=self;NSString *observedRun=self.runID;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if(![weakSelf.runID isEqual:observedRun])return;
        [weakSelf recordEvent:@"remoteCommandLaterSnapshot" details:@{@"commandID":commandID,@"requestedDelaySeconds":@0.35,@"interpretation":@"Later state only; not an isolated command outcome or latency measurement"}];
    });
}
- (void)recordAccessibilityAction:(NSString *)name target:(NSString *)target {
    [self recordEvent:@"accessibilityActionHandler" details:@{@"action":RBHardwareString(name,80),@"target":RBHardwareString(target,160),@"gestureOriginVerified":@NO}];
}
- (void)deviceOrientationChanged:(NSNotification *)notification {
    if(![NSThread isMainThread]){__weak RBHardwareValidationObserver *weakSelf=self;dispatch_async(dispatch_get_main_queue(),^{[weakSelf deviceOrientationChanged:notification];});return;}
    self.lastDeviceOrientationUptime=[NSProcessInfo processInfo].systemUptime;
    [self recordEvent:@"deviceOrientationNotification" details:@{@"orientation":RBHardwareDeviceOrientation([UIDevice currentDevice].orientation)}];
}
- (void)voiceOverStatusChanged:(NSNotification *)notification {[self recordEvent:@"voiceOverStatusNotification" details:@{}];}
- (void)routeChanged:(NSNotification *)notification {
    AVAudioSessionRouteDescription *previous=notification.userInfo[AVAudioSessionRouteChangePreviousRouteKey];
    [self recordEvent:@"audioRouteNotification" details:@{@"reason":notification.userInfo[AVAudioSessionRouteChangeReasonKey]?:@0,@"previousOutputPortTypes":RBHardwareOutputTypes(previous)}];
}
- (void)applicationStateChanged:(NSNotification *)notification {[self recordEvent:@"applicationLifecycleNotification" details:@{@"notification":notification.name?:@""}];}
- (void)stopObserving {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if(self.generatingOrientation){self.generatingOrientation=NO;if([NSThread isMainThread])[[UIDevice currentDevice] endGeneratingDeviceOrientationNotifications];else dispatch_async(dispatch_get_main_queue(),^{[[UIDevice currentDevice] endGeneratingDeviceOrientationNotifications];});}
}
- (void)finish {
    if(![NSThread isMainThread]){__weak RBHardwareValidationObserver *weakSelf=self;dispatch_async(dispatch_get_main_queue(),^{[weakSelf finish];});return;}
    if(!self.active)return;[self recordEvent:@"observationFinished" details:@{}];self.active=NO;self.report[@"finishedAt"]=[NSDate date];[self stopObserving];[self writeReport];
}
- (void)dealloc {[self stopObserving];}
@end
