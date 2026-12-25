#import <UIKit/UIKit.h>
#import "RBClassicFoundation.h"
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
#import <DTCoreText/DTAttributedTextView.h>
#import <DTCoreText/DTCoreTextLayoutFrame.h>
#import <DTCoreText/DTCoreTextLayoutLine.h>
#import "RBTextAudit.h"
#import "RBRenderedFind.h"
#import "RBSMILValidation.h"
#import "RBPlaybackSession.h"
#import "RBPageMap.h"
#import "RBReadingStore.h"
#import "RBReadingPositionCoordinator.h"
#import "RBPlaybackControls.h"
#import "RBListeningPolicy.h"
#import "RBListeningValidation.h"
#import "RBP0ReaderValidation.h"
#import "RBNarrationGapValidation.h"
#import "RBSpeedValidation.h"
#import "RBHardwareValidationObserver.h"
#import "RBMediaControls.h"
#import "RBLocalLibrary.h"
#import "RBLibraryCatalog.h"
#import "RBReadingProgressIndexer.h"
#import "RBLibraryController.h"
#import "RBAudiobooks.h"
#import "RBStandaloneAudioSession.h"
#import "RBAudiobookValidation.h"
#import "RBOPDSController.h"
#import "RBRemotePublication.h"
#import "RBOnlineReadingWindow.h"
#import "RBOnlineOpen.h"
#import "RBComics.h"
#import "RBComicValidation.h"
#import "RBABZValidation.h"
#import "RBLibraryValidation.h"
#import "RBReliabilityValidation.h"
#import "RBValidationArguments.h"
#import "RBValidationMailbox.h"
#ifdef RB_VALIDATION_MAILBOX
#import "RBValidationBackground.h"
#endif

#ifdef RB_VALIDATION_MAILBOX
// One suite at a time. Only flags from the bundled suite list reach readers.
static NSArray *RBActiveValidationArguments;
NSArray *RBValidationArguments(void) {
    @synchronized([NSBundle mainBundle]){
        return RBActiveValidationArguments ?: [NSProcessInfo processInfo].arguments;
    }
}
static void RBSetValidationArguments(NSArray *arguments) {
    @synchronized([NSBundle mainBundle]){
        RBActiveValidationArguments=[arguments copy];
    }
}
#endif
#import "RBUserGuide.h"
#import "RBWelcome.h"
#import "RBLocalization.h"
#import "RBStudy.h"
#import "RBTransferManager.h"
#import "RBPublicationWorkspace.h"
#import "RBPublicationModel.h"
#import "RBPersonalBackup.h"
#import "RBPortableLocation.h"
#import "RBSourceAnchor.h"
#import "RBWebDAV.h"
#import "RBStudyMerge.h"
#import "RBBookBackupController.h"
#import "RBBookDetails.h"
#import "RBID3Metadata.h"
#import "RBReadingUI.h"
#import "RBReaderStyle.h"
#import "RBCaptionsView.h"
#import "RBAnnotationUI.h"
#import "RBAnnotationPresentation.h"
#import "RBBookAppearance.h"
#import "RBAppearanceValidation.h"
#import "RBReaderUIValidation.h"
#import "RBStorytellerConnectivity.h"
#import "RBStorytellerLiveValidation.h"
#ifdef RB_VALIDATION_MAILBOX
#import "RBOnlineLiveValidation.h"
#endif
#import "RBStorytellerLiveReaderValidation.h"
#import "RBStorytellerReader.h"
#import "RBStorytellerLogin.h"
#import "RBStorytellerAcquisition.h"
#import "RBStorytellerPosition.h"
#ifdef RB_VALIDATION_MAILBOX
#import "RBStorytellerJournalValidation.h"
#endif
#import "RBArchiveService.h"
#import "RBRealInterruptionValidation.h"
#import "RBBackgroundFallbackValidation.h"
#import <DTCoreText/DTLinkButton.h>
#import <DTFoundation/DTTiledLayerWithoutFade.h>

typedef NS_ENUM(NSInteger,RBChapterDisplayIntent) {
    RBChapterDisplayExplicit,RBChapterDisplayFollow,RBChapterDisplayStoppedReading
};

static NSString *RBReportPath(NSString *file) {
    return [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:file];
}
static NSDictionary *RBMemory(void) {
    mach_task_basic_info_data_t info;mach_msg_type_number_t count=MACH_TASK_BASIC_INFO_COUNT;
    if(task_info(mach_task_self(),MACH_TASK_BASIC_INFO,(task_info_t)&info,&count)!=KERN_SUCCESS)return @{};
    return @{@"residentBytes":@(info.resident_size),@"peakResidentBytes":@(info.resident_size_max)};
}
// Transient feedback occupies an overlay, never a permanent row in the book.
@interface RBReaderStatusLabel : UILabel
@property(nonatomic,copy) void (^textChanged)(void);
@end
@implementation RBReaderStatusLabel
- (void)setText:(NSString *)text {
    BOOL changed=![(self.text?:@"") isEqual:(text?:@"")];
    [super setText:text];if(changed&&self.textChanged)self.textChanged();
}
@end
@interface RBContinuousTextContent : DTAttributedTextContentView
@end
@implementation RBContinuousTextContent
+ (Class)layerClass {return [DTTiledLayerWithoutFade class];}
@end

@interface RBContinuousStrip : UIView
@property(nonatomic,strong) NSDictionary *chapter;
@property(nonatomic,copy) NSString *chapterPath;
@property(nonatomic) NSInteger chapterIndex;
@property(nonatomic,strong) RBContinuousTextContent *text;
@property(nonatomic,strong) UIView *clip,*rule;
@property(nonatomic,strong) UILabel *title;
@property(nonatomic) CGFloat sliceStart,sliceEnd,textOriginY,attachmentOffsetDelta;
@end
@implementation RBContinuousStrip
@end

// Layout lines are ordered by their vertical positions. This avoids scanning
// an entire long section on every native scroll callback.
static NSUInteger RBContinuousLineIndex(NSArray *lines,CGFloat y) {
    if(!lines.count)return NSNotFound;
    NSUInteger low=0,high=lines.count;
    while(low<high){
        NSUInteger middle=low+(high-low)/2;
        if(CGRectGetMaxY([(DTCoreTextLayoutLine *)lines[middle] frame])<=y)low=middle+1;else high=middle;
    }
    return MIN(low,lines.count-1);
}

@interface RBReader : UIViewController<DTAttributedTextContentViewDelegate,UIScrollViewDelegate,UIGestureRecognizerDelegate>
@property(nonatomic,strong) RBAccessibleTextView *reader;
@property(nonatomic,strong) UIButton *typographyButton;
@property(nonatomic,strong) UIButton *textButton;
@property(nonatomic,strong) UIButton *resourcesButton;
@property(nonatomic,strong) UIButton *moreButton,*captionsButton,*statusDismissButton,*emptyLibraryButton;
@property(nonatomic,strong) UILabel *chapterLabel,*emptyTitle,*emptyDescription;
@property(nonatomic,strong) UIView *topDivider,*footerDivider,*statusBanner;
@property(nonatomic,strong) UIActivityIndicatorView *loadingIndicator;
@property(nonatomic,strong) RBCaptionsView *captionsView;
@property(nonatomic) BOOL captionsMode;
@property(nonatomic,copy) NSString *captionsChapterPath,*captionsLoadingPath;
@property(nonatomic,copy) NSDictionary *captionsTexts;
@property(nonatomic) NSUInteger captionsGeneration,statusMessageGeneration;
@property(nonatomic,copy) NSDictionary *typographyOptions;
@property(nonatomic,strong) RBBookAppearanceStore *appearanceStore;
@property(nonatomic,strong) RBBrightnessSession *brightnessSession;
@property(nonatomic,strong) UIButton *fullscreenButton;
@property(nonatomic) UIInterfaceOrientationMask lockedOrientationMask;
@property(nonatomic) BOOL fullscreen;
@property(nonatomic) BOOL smilTesting;
@property(nonatomic) BOOL listeningTesting;
@property(nonatomic) BOOL listeningBackgroundTesting;
@property(nonatomic) BOOL listeningTestStarted;
@property(nonatomic) BOOL appearanceTesting;
@property(nonatomic) BOOL appearanceTestStarted;
@property(nonatomic) BOOL typographyRendering;
@property(nonatomic) NSUInteger renderGeneration;
@property(nonatomic) NSUInteger chapterRequestGeneration;
@property(nonatomic) NSUInteger annotationRequestGeneration;
@property(nonatomic) BOOL readerUITesting,storytellerLiveReaderTesting;
@property(nonatomic,strong) NSURL *launchStorytellerOrigin;
@property(nonatomic) BOOL comicTesting,comicTestStarted;
@property(nonatomic) BOOL abzTesting,abzTestStarted;
@property(nonatomic) BOOL readerUITestStarted;
@property(nonatomic) BOOL realInterruptionTesting;
@property(nonatomic) BOOL backgroundFallbackTesting;
@property(nonatomic) BOOL backgroundFallbackTestStarted;
@property(nonatomic) BOOL realInterruptionTestStarted;
@property(nonatomic) BOOL rotating;
@property(nonatomic) NSUInteger rotationAnchor;
@property(nonatomic) BOOL preservesReflowAnchor;
@property(nonatomic) NSUInteger reflowAnchor;
@property(nonatomic,strong) UILabel *header;
@property(nonatomic,strong) UIButton *libraryButton;
@property(nonatomic,strong) UIButton *contentsButton;
@property(nonatomic) BOOL libraryTesting;
@property(nonatomic) BOOL catalogTesting;
@property(nonatomic) BOOL catalogObservation;
@property(nonatomic) BOOL catalogObservationStarted;
@property(nonatomic,copy) NSString *catalogObservationRunID;
@property(nonatomic) BOOL textLibraryTesting;
@property(nonatomic,copy) NSString *pendingNavFragment;
@property(nonatomic) NSUInteger openRequest;
@property(nonatomic,copy) NSString *plainFixturePath;
@property(nonatomic,strong) NSDictionary *plainSaved;
@property(nonatomic,strong) NSMutableDictionary *plainReport;
@property(nonatomic) NSUInteger libraryPhase;
@property(nonatomic,strong) NSDictionary *librarySaved;
@property(nonatomic,strong) NSString *fixturePath;
@property(nonatomic,strong) NSMutableDictionary *libraryReport;
@property(nonatomic,strong) UILabel *status;
@property(nonatomic,strong) UIButton *playButton;
@property(nonatomic,strong) UIButton *previousButton;
@property(nonatomic,strong) UIButton *nextButton;
@property(nonatomic,strong) UIButton *previousPageButton;
@property(nonatomic,strong) UIButton *nextPageButton;
@property(nonatomic,strong) UILabel *pageLabel;
@property(nonatomic,strong) UIView *pageMask,*pageTopMask;
@property(nonatomic,strong) RBPageMap *pageMap;
@property(nonatomic) NSUInteger pageIndex;
@property(nonatomic) CGSize pageViewport;
@property(nonatomic,strong) RBContinuousStrip *continuousPrevious,*continuousNext;
@property(nonatomic,strong) NSMutableDictionary *continuousPrepared;
@property(nonatomic,strong) NSMutableSet *continuousRequests;
@property(nonatomic,strong) UILabel *continuousLoadingLabel;
@property(nonatomic) NSUInteger continuousGeneration;
@property(nonatomic) BOOL continuousUpdating,continuousPromoting;
@property(nonatomic) CGFloat continuousLeadingExtent;
@property(nonatomic) BOOL continuousManualMotion;
@property(nonatomic,strong) RBReadingStore *readingStore;
@property(nonatomic,strong) dispatch_queue_t catalogWork,onlineAudioWork,artworkWork;
@property(atomic) NSUInteger artworkGeneration;
@property(nonatomic,strong) RBReadingProgressIndexer *progressIndexer;
@property(nonatomic,strong) RBReadingPositionCoordinator *positionCoordinator;
@property(nonatomic,strong) RBStorytellerSession *storytellerSession;
@property(nonatomic,strong) NSMutableSet *storytellerPullRequired;
@property(nonatomic) BOOL storytellerApplying;
@property(nonatomic,strong) RBPlaybackControls *playbackControls;
@property(nonatomic,strong) RBHardwareValidationObserver *hardwareObserver;
@property(nonatomic,strong) NSTimer *playbackUITimer;
@property(nonatomic,copy) NSString *listeningChapterPath;
@property(nonatomic) NSInteger listeningChapterIndex;
@property(nonatomic,copy) NSArray *listeningCues;
@property(nonatomic,copy) NSString *pendingFollowChapterPath;
@property(nonatomic,copy) NSString *pendingStoppedReadingChapterPath;
@property(nonatomic) BOOL displayLoading;
@property(nonatomic) BOOL openingListening;
@property(nonatomic) BOOL p0Testing;
@property(nonatomic) BOOL gapTesting;
@property(nonatomic) BOOL p0TestStarted;
@property(nonatomic) BOOL speedTesting;
@property(nonatomic) BOOL speedTestStarted;
@property(nonatomic) double enduranceSeconds;
@property(nonatomic) double enduranceRate;
@property(nonatomic,strong) NSDictionary *pendingPosition;
@property(nonatomic,strong) NSString *readingKey;
@property(nonatomic,strong) NSTimer *positionTimer;
@property(nonatomic) BOOL storageWriteTest;
@property(nonatomic) BOOL storageRestoreTest;
@property(nonatomic) BOOL storageTestDone;
@property(nonatomic) BOOL storageFailed;
@property(nonatomic) BOOL cacheRepairTest;
@property(nonatomic,strong) NSDictionary *lastSavedPosition;
@property(nonatomic,strong) NSDictionary *restoreEvidence;
@property(nonatomic,strong) RBTextAudit *publication;
@property(nonatomic,strong) NSDictionary *chapter;
@property(nonatomic,strong) RBPlaybackSession *playback;
@property(nonatomic,strong) RBMediaControls *media;
@property(nonatomic,weak) RBAudiobooks *audiobookBrowser;
@property(nonatomic) BOOL audiobookTesting,audiobookTestStarted;
@property(nonatomic,copy) NSString *prefetchRequestedFor;
@property(nonatomic,copy) NSString *prefetchReady;
@property(nonatomic,copy) NSString *preparedChapterPath;
@property(nonatomic,strong) NSDictionary *preparedChapter;
@property(nonatomic) NSUInteger preparedChapterHits;
@property(nonatomic,strong) RBOnlineReadingWindow *pagedWindow;
@property(nonatomic) NSUInteger preparedDecoderCount;
@property(nonatomic) NSUInteger prefetchCompleted;
@property(nonatomic) NSUInteger prefetchHits;
@property(nonatomic) BOOL lastAssetPrefetchHit;
@property(nonatomic) NSUInteger lastAudioCacheCount;
@property(nonatomic) UIBackgroundTaskIdentifier handoffTask;
@property(nonatomic) BOOL lifecycleTesting;
@property(nonatomic) BOOL enduranceTesting;
@property(nonatomic) BOOL lifecycleStarted;
@property(nonatomic) BOOL forceAudioPlayerFallback;
@property(nonatomic) NSUInteger lifecyclePhase;
@property(nonatomic,copy) NSString *lifecyclePhaseName;
@property(nonatomic) double lifecyclePhaseStart;
@property(nonatomic) double lifecycleExpectedTime;
@property(nonatomic) double lifecycleStableTime;
@property(nonatomic) double lifecycleLastProgress;
@property(nonatomic) BOOL lifecycleDone;
@property(nonatomic) BOOL backgroundObserved;
@property(nonatomic) double backgroundStart;
@property(nonatomic) double backgroundAudioStart;
@property(nonatomic) NSInteger backgroundChapter;
@property(nonatomic) double lifecycleDeadline;
@property(nonatomic,strong) NSMutableDictionary *lifecycleReport;
@property(nonatomic,strong) NSTimer *lifecycleTimer;
@property(nonatomic,strong) NSMutableArray *highlightLayers;
@property(nonatomic,strong) NSMutableArray *findLayers;
@property(nonatomic,strong) NSMutableArray *annotationLayers;
@property(nonatomic,strong) NSArray *annotationRanges;
@property(nonatomic,weak) NSDictionary *annotationChapter;
@property(nonatomic,strong) RBAnnotationLayout *annotationLayout;
@property(nonatomic) BOOL annotationRefreshQueued;
@property(nonatomic,weak) RBRenderedFind *findController;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) NSString *chapterPath;

@property(nonatomic,strong) NSString *currentID;
@property(nonatomic) NSInteger chapterIndex;

@property(nonatomic) BOOL busy;
@property(nonatomic) BOOL testing;
@property(nonatomic) BOOL transitionTesting;
@property(nonatomic) BOOL preparedBoundaryTesting;
@property(nonatomic) NSUInteger testPhase;
@property(nonatomic) NSInteger initialChapter;
@property(nonatomic) double phaseStart;
@property(nonatomic) double pauseTime;
@property(nonatomic,strong) NSString *initialResource;
@property(nonatomic,strong) NSArray *boundaryCases;
@property(nonatomic,strong) NSMutableArray *boundaryResults;
@property(nonatomic) NSUInteger boundaryIndex;
@property(nonatomic) NSUInteger expectedCue;
@property(nonatomic,strong) NSString *expectedResource;
@property(nonatomic) double expectedBegin;
@property(nonatomic) double seekRequested;
@property(nonatomic,strong) NSMutableDictionary *transitionReport;
@property(nonatomic) BOOL testStarted;
@property(nonatomic) BOOL testDone;
@property(nonatomic) BOOL auditRunning;
@property(nonatomic) NSUInteger testSamples;
@property(nonatomic) NSUInteger geometryCount;
@property(nonatomic) double beforeTime;
@property(nonatomic,strong) NSString *beforeID;
@property(nonatomic) NSUInteger beforeRects;
#ifdef RB_VALIDATION_MAILBOX
@property(nonatomic,copy) NSString *validationReport;
- (void)retireValidationReader:(void (^)(void))finished;
#endif
@property(nonatomic) double beginUptime;
@property(nonatomic,strong) NSMutableDictionary *testReport;
@property(nonatomic,strong) dispatch_queue_t work;
@end

static double RBListeningWall(void){return [NSDate timeIntervalSinceReferenceDate];}
static double RBListeningUptime(void){return [NSProcessInfo processInfo].systemUptime;}
@implementation RBReader {
    RBListeningPolicy _listeningPolicy;
}
- (UIButton *)button:(NSString *)title action:(SEL)action {
    UIButton *b=[UIButton buttonWithType:UIButtonTypeCustom];[b setTitle:title forState:UIControlStateNormal];[b setTitleColor:RBReaderAccent(nil) forState:UIControlStateNormal];[b setTitleColor:RBReaderSecondary(nil) forState:UIControlStateDisabled];
    b.titleLabel.font=[UIFont systemFontOfSize:20];[b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];return b;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    NSArray *args=RBValidationArguments();
#ifdef RB_IOS6
    // A Home Screen launch can run the packaged corpus without developer
    // tools. Only the isolated validation bundle reads this short mode file.
    if(args.count<=1 && [[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"]){
        NSString *modePath=RBReportPath(@"validation-mode.txt");
        NSDictionary *info=[[NSFileManager defaultManager] attributesOfItemAtPath:modePath error:nil];
        NSString *mode=info && info.fileSize<64 ? [[NSString stringWithContentsOfFile:modePath encoding:NSUTF8StringEncoding error:nil]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : nil;
        NSArray *modes=@[@"interactive-reading",@"verify-native-reader-ui",@"verify-native-reliability",
                         @"verify-native-catalog",@"verify-native-appearance",@"verify-native-speed",
                         @"verify-native-smil",@"verify-native-p0",@"verify-native-listening"];
        if(!mode || ![modes containsObject:mode])mode=@"verify-native-reliability";
        args=@[@"NativeText", [@"--" stringByAppendingString:mode]];
    }
#endif
    self.smilTesting=[args containsObject:@"--verify-native-smil"];
    self.listeningBackgroundTesting=[args containsObject:@"--verify-native-listening-background"];
    self.listeningTesting=self.listeningBackgroundTesting||[args containsObject:@"--verify-native-listening"];
    self.appearanceTesting=[args containsObject:@"--verify-native-appearance"];
    self.catalogTesting=[args containsObject:@"--verify-native-catalog"];
    self.catalogObservation=[args containsObject:@"--observe-native-library"];
    self.catalogObservationRunID=[NSUUID UUID].UUIDString;
    // The isolated Minstrel Checks app can run its reader suite from a normal
    // SpringBoard launch when the host DVT service is unavailable. Explicit
    // command-line test modes continue to take precedence.
    BOOL validationBundle=[[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"];
    BOOL reliabilityValidation=validationBundle&&[args containsObject:@"--verify-native-reliability"];
    if(reliabilityValidation)self.catalogTesting=YES; // No application reading store or saved preferences.
    BOOL manualValidationLaunch=validationBundle&&args.count<=1;
    self.readerUITesting=[args containsObject:@"--verify-native-reader-ui"]||manualValidationLaunch;
    self.storytellerLiveReaderTesting=[[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"]&&[args containsObject:@"--verify-storyteller-reader-live"];
    self.comicTesting=[args containsObject:@"--verify-native-comics"];
    self.abzTesting=[args containsObject:@"--verify-native-abz"];
    self.audiobookTesting=[[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"]&&[args containsObject:@"--verify-native-audiobook"];
    self.p0Testing=[args containsObject:@"--verify-native-p0"];
    self.gapTesting=[args containsObject:@"--verify-native-gaps"];
    self.speedTesting=[args containsObject:@"--verify-native-speed"];
    self.enduranceSeconds=180;self.enduranceRate=1;
    for(NSString *arg in args)if([arg hasPrefix:@"--endurance-rate="])self.enduranceRate=RBClampedPlaybackRate([[arg substringFromIndex:17] doubleValue]);
    for(NSString *arg in args)if([arg hasPrefix:@"--endurance-seconds="]){double value=[[arg substringFromIndex:20] doubleValue];if(isfinite(value))self.enduranceSeconds=MAX(180,MIN(7200,value));}
    self.realInterruptionTesting=[args containsObject:@"--verify-native-real-interruption"];
    self.backgroundFallbackTesting=[args containsObject:@"--verify-native-background-fallback"];
    self.testing=[args containsObject:@"--verify-native-text"];
    self.preparedBoundaryTesting=[args containsObject:@"--verify-native-prepared"];
    self.transitionTesting=self.preparedBoundaryTesting||[args containsObject:@"--verify-native-playback"];
    self.enduranceTesting=[args containsObject:@"--verify-native-endurance"];
    self.lifecycleTesting=self.enduranceTesting||[args containsObject:@"--verify-native-lifecycle"];
    self.handoffTask=UIBackgroundTaskInvalid;
    self.textLibraryTesting=[args containsObject:@"--verify-native-plain-books"];
    self.libraryTesting=[args containsObject:@"--verify-native-library"];
    self.plainReport=[NSMutableDictionary dictionary];
    self.libraryReport=[NSMutableDictionary dictionary];
    self.storageWriteTest=[args containsObject:@"--verify-native-storage-write"];
    self.storageRestoreTest=[args containsObject:@"--verify-native-storage-restore"];
    self.cacheRepairTest=[args containsObject:@"--verify-native-cache-repair"];
    if(![self isTestLaunch]){
        // An explicitly requested developer launch may open the ordinary
        // interactive sign-in UI. No token, code or password is accepted or
        // returned by this argument; the origin is not persisted.
        NSString *prefix=@"--storyteller-sign-in=";
        for(NSString *arg in args)if([arg hasPrefix:prefix]){
            self.launchStorytellerOrigin=RBStorytellerOrigin([arg substringFromIndex:prefix.length]);break;
        }
    }
    NSUserDefaults *preferences=[self isTestLaunch]?nil:[NSUserDefaults standardUserDefaults];
    if(self.appearanceTesting){
        NSString *suite=@"local.dev.minstreltext.appearance-test";
        [[NSUserDefaults standardUserDefaults] removePersistentDomainForName:suite];
        preferences=RBDefaultsForTests(suite);
    }
    self.appearanceStore=[[RBBookAppearanceStore alloc] initWithDefaults:preferences fallback:[self isTestLaunch]?nil:[preferences dictionaryForKey:@"RBReadingAppearance"]];
    self.typographyOptions=self.appearanceStore.defaultOptions;
    self.brightnessSession=[[RBBrightnessSession alloc] initWithTarget:(id<RBBrightnessTarget>)[UIScreen mainScreen]];
    self.lockedOrientationMask=UIInterfaceOrientationMaskAll;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(restoreBookBrightness:) name:UIApplicationWillResignActiveNotification object:nil];
    self.view.backgroundColor=RBReadingBackground(self.typographyOptions);
    NSError *storeError=nil;
    NSString *database=self.audiobookTesting?@"native-audiobook-reader-test.sqlite":self.storytellerLiveReaderTesting?@"native-storyteller-reader-live.sqlite":self.listeningTesting?@"native-listening-test.sqlite":self.appearanceTesting?@"native-appearance-test.sqlite":self.p0Testing?@"native-p0-test.sqlite":self.gapTesting?@"native-gaps-test.sqlite":self.readerUITesting?@"native-reader-ui-test.sqlite":self.textLibraryTesting?@"native-plain-test.sqlite":self.libraryTesting?@"native-library-test.sqlite":((self.storageWriteTest||self.storageRestoreTest)?@"native-reading-test.sqlite":@"native-reading.sqlite");
    // Independent validation launches always begin at their fixture's initial
    // chapter. Reopening books within a run still exercises saved positions.
    if(self.audiobookTesting||self.p0Testing||self.gapTesting||self.readerUITesting||self.appearanceTesting||self.listeningTesting||self.storytellerLiveReaderTesting)[[NSFileManager defaultManager] removeItemAtPath:RBReportPath(database) error:nil];
    if(!self.abzTesting&&!self.comicTesting&&!self.smilTesting&&!self.catalogTesting&&!self.testing&&!self.transitionTesting&&!self.cacheRepairTest&&!self.lifecycleTesting&&!self.realInterruptionTesting&&!self.backgroundFallbackTesting&&!self.speedTesting)
        self.readingStore=[[RBReadingStore alloc] initWithPath:RBReportPath(database) error:&storeError];
    self.storageFailed=storeError!=nil;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(saveBeforeBackground:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    self.work=dispatch_queue_create("minstrel.text.prototype",DISPATCH_QUEUE_SERIAL);
    self.onlineAudioWork=dispatch_queue_create("minstrel.online.audio",DISPATCH_QUEUE_SERIAL);
    self.artworkWork=dispatch_queue_create("minstrel.online.visible-art",DISPATCH_QUEUE_SERIAL);
    self.catalogWork=dispatch_queue_create("minstrel.library.catalog",DISPATCH_QUEUE_SERIAL);
    if(![self isTestLaunch])[[NSNotificationCenter defaultCenter] addObserver:self
        selector:@selector(onlineCopySaved:) name:RBTransferSavedNotification object:nil];
    self.publication=[RBTextAudit new];self.highlightLayers=[NSMutableArray array];
    self.playback=[RBPlaybackSession new];
#ifdef RB_IOS6
    self.forceAudioPlayerFallback=YES;
#else
    self.forceAudioPlayerFallback=[args containsObject:@"--audio-player-fallback"];
#endif
    self.playback.backendPreference=self.forceAudioPlayerFallback?RBPlaybackBackendAudioPlayer:RBPlaybackBackendAutomatic;
    self.playback.muted=[self isTestLaunch];
    NSNumber *savedRate=[self isTestLaunch]?nil:[[NSUserDefaults standardUserDefaults] objectForKey:@"RBPlaybackRate"];
    self.playback.playbackRate=savedRate?savedRate.doubleValue:1.0;
    NSInteger rewind=[self isTestLaunch]?0:[[NSUserDefaults standardUserDefaults] integerForKey:@"RBAutomaticRewindSeconds"];
    RBRewindSet(&_listeningPolicy,rewind>=0&&rewind<=30?(unsigned)rewind:0);
    self.media=[RBMediaControls new];
    self.lifecycleReport=[NSMutableDictionary dictionary];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(enteredForeground:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(annotationsDidChange:) name:RBAnnotationsDidChangeNotification object:self.readingStore];
    self.transitionReport=[NSMutableDictionary dictionaryWithDictionary:@{@"runID":[NSUUID UUID].UUIDString,@"startedAt":[NSDate date]}];
    __weak RBReader *weakSelf=self;
    self.media.playRequested=^{RBStandaloneAudioSession *audio=[RBStandaloneAudioSession sharedSession];if(audio.ownsPlayback)[audio play];else [weakSelf playNarration];};
    self.media.pauseRequested=^{RBStandaloneAudioSession *audio=[RBStandaloneAudioSession sharedSession];if(audio.ownsPlayback)[audio pause];else [weakSelf pauseNarration];};
    self.media.toggleRequested=^{RBStandaloneAudioSession *audio=[RBStandaloneAudioSession sharedSession];if(audio.ownsPlayback)[audio toggle];else [weakSelf toggle];};
    self.media.skipRequested=^(double seconds){RBStandaloneAudioSession *audio=[RBStandaloneAudioSession sharedSession];if(audio.ownsPlayback)[audio skipBy:seconds];else [weakSelf skipNarrationBySeconds:seconds];};
    self.media.rateRequested=^(double rate){RBStandaloneAudioSession *audio=[RBStandaloneAudioSession sharedSession];if(audio.ownsPlayback)audio.playbackRate=rate;else [weakSelf setPlaybackRate:rate];};
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(standaloneAudioWillPlay:) name:RBStandaloneAudioSessionWillPlayNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(standaloneAudioChanged:) name:RBStandaloneAudioSessionDidChangeNotification object:nil];
    self.media.commandObserved=^(NSString *name,RBRemoteControlEvent *event){[weakSelf.hardwareObserver recordRemoteCommand:name event:event];};
    [self.media install];
    self.playback.assetLoader=^(NSString *member,RBAssetCompletion completion){
        RBReader *reader=weakSelf;
        if(!reader)return;
        [reader beginHandoffTask];
        RBTextAudit *publication=reader.publication;
        NSSet *protectedResources=reader.playback.protectedResources;
        dispatch_async(publication.online?reader.onlineAudioWork:reader.work,^{@autoreleasepool{
            NSError *error=nil;
            NSString *path=[publication extractAudio:member protecting:protectedResources error:&error];
            BOOL prefetched=publication.audioPrefetchHit;
            NSUInteger cacheCount=publication.audioCacheCount;
            dispatch_async(dispatch_get_main_queue(),^{
                if(reader.publication!=publication)return;
                reader.lastAssetPrefetchHit=prefetched;
                reader.lastAudioCacheCount=cacheCount;
                if(prefetched)reader.prefetchHits++;
                completion(path,error);
            });
        }});
    };
    self.playback.cueChanged=^(NSUInteger index,NSDictionary *cue){
        RBReader *r=weakSelf;if(!r)return;
        [r recordListeningPosition];
        if(!r.displayLoading&&[r.chapterPath isEqual:r.listeningChapterPath]){
            if([UIApplication sharedApplication].applicationState==UIApplicationStateBackground){
                r.currentID=cue[@"fragment"];
                NSValue *range=r.chapter[@"ranges"][r.currentID];
                if([r shouldFollowListeningPosition]&&range)r.pageIndex=[r.pageMap pageForTextOffset:range.rangeValue.location];
            }else [r highlight:cue[@"fragment"] scroll:[r shouldFollowListeningPosition]];
        }
        [r publishMedia];[r prefetchIfNeeded];[r updatePlaybackControls];[r updateCaptions];
        if(!r.captionsMode)[r applyPendingAutomaticChapterDisplay];
    };
    self.playback.stateChanged=^(RBPlaybackState state){[weakSelf playbackState:state];};
    self.playback.failed=^(NSError *error){[weakSelf failure:error.localizedDescription];};
    self.playback.chapterFinished=^{[weakSelf advanceListeningChapter];};
    self.libraryButton=[self button:@"Library" action:@selector(showLibrary)];
    self.contentsButton=[self button:@"Contents" action:@selector(showContents)];
    self.header=[UILabel new];self.header.backgroundColor=[UIColor clearColor];self.header.font=[UIFont boldSystemFontOfSize:18];self.header.text=@"Minstrel Text";
    self.header.accessibilityTraits=UIAccessibilityTraitHeader;
    self.header.lineBreakMode=NSLineBreakByTruncatingTail;
    self.chapterLabel=[UILabel new];self.chapterLabel.backgroundColor=[UIColor clearColor];self.chapterLabel.font=[UIFont systemFontOfSize:14];self.chapterLabel.lineBreakMode=NSLineBreakByTruncatingTail;
    self.moreButton=[self button:nil action:@selector(showMore)];
    self.captionsButton=[self button:nil action:@selector(toggleCaptions)];
    RBStyleActionButton(self.libraryButton,@"library",@"Library",@"Library");
    RBStyleActionButton(self.contentsButton,@"contents",nil,@"Table of contents");
    RBStyleActionButton(self.moreButton,@"more",nil,@"Reading tools");
    self.moreButton.accessibilityHint=@"Search, bookmarks, notes, full screen, and other reading actions.";
    RBStyleActionButton(self.captionsButton,@"caption",nil,@"Read-along captions");
    self.typographyButton=[self button:nil action:@selector(showTypography)];RBStyleActionButton(self.typographyButton,@"appearance",nil,@"Reading appearance");
    self.fullscreenButton=[self button:nil action:@selector(toggleFullscreen)];
    RBStyleActionButton(self.fullscreenButton,@"collapse",nil,@"Exit full screen");
    self.fullscreenButton.accessibilityHint=@"Returns to the reader controls.";
    self.textButton=[self button:@"Select" action:@selector(showSelectableText)];self.textButton.accessibilityLabel=@"Select text on this page";
    self.resourcesButton=[self button:@"Links & media" action:@selector(showPageResources)];self.resourcesButton.accessibilityLabel=@"Links, notes, images and tables";
    self.status=[RBReaderStatusLabel new];self.status.backgroundColor=[UIColor clearColor];self.status.font=[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];self.status.numberOfLines=0;
    self.statusBanner=[UIView new];self.statusBanner.hidden=YES;self.statusBanner.layer.cornerRadius=10;
    self.statusDismissButton=[self button:nil action:@selector(dismissStatus)];
    RBStyleActionButton(self.statusDismissButton,@"close",nil,@"Dismiss message");
    [self.statusBanner addSubview:self.status];[self.statusBanner addSubview:self.statusDismissButton];
    ((RBReaderStatusLabel *)self.status).textChanged=^{[weakSelf updateStatusPresentation];};
    self.topDivider=[UIView new];self.footerDivider=[UIView new];
    self.topDivider.accessibilityElementsHidden=YES;self.footerDivider.accessibilityElementsHidden=YES;
    self.emptyTitle=[UILabel new];self.emptyTitle.backgroundColor=[UIColor clearColor];self.emptyTitle.text=@"Your next read starts here";self.emptyTitle.font=[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];self.emptyTitle.textAlignment=NSTextAlignmentCenter;self.emptyTitle.numberOfLines=0;self.emptyTitle.accessibilityTraits=UIAccessibilityTraitHeader;
    self.emptyDescription=[UILabel new];self.emptyDescription.backgroundColor=[UIColor clearColor];self.emptyDescription.text=@"Open your library to choose a book or browse an online catalog.";self.emptyDescription.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];self.emptyDescription.textAlignment=NSTextAlignmentCenter;self.emptyDescription.numberOfLines=0;
    self.emptyLibraryButton=[self button:@"Open Library" action:@selector(showLibrary)];
    self.loadingIndicator=[[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];self.loadingIndicator.hidesWhenStopped=YES;self.loadingIndicator.accessibilityLabel=@"Loading book";
    self.captionsView=[RBCaptionsView new];self.captionsView.hidden=YES;
    self.reader=[[RBAccessibleTextView alloc] initWithFrame:CGRectZero];self.reader.backgroundColor=self.view.backgroundColor;
    self.reader.contentInset=RBReadingMargins(self.typographyOptions);self.reader.scrollEnabled=NO;self.reader.showsVerticalScrollIndicator=NO;
    self.reader.textDelegate=self;self.reader.delegate=self;self.reader.shouldDrawLinks=YES;self.reader.shouldDrawImages=YES;
    self.reader.isAccessibilityElement=NO;self.reader.accessibilityTraits=UIAccessibilityTraitStaticText;
    self.reader.accessibilityHint=@"Long press text to select it in place. Drag selection handles to extend. Swipe with three fingers to turn the page.";
    self.reader.pageTurn=^BOOL(BOOL forward){RBReader *r=weakSelf;BOOL available=forward?r.nextPageButton.enabled:r.previousPageButton.enabled;if(forward)[r nextPage];else [r previousPage];return available;};
#ifndef RB_IOS6
    self.reader.accessibilityCustomActions=@[[[UIAccessibilityCustomAction alloc] initWithName:@"Next page" target:self selector:@selector(accessibleNextPage:)],[[UIAccessibilityCustomAction alloc] initWithName:@"Previous page" target:self selector:@selector(accessiblePreviousPage:)],[[UIAccessibilityCustomAction alloc] initWithName:@"Select and read text" target:self selector:@selector(accessibleSelectText:)],[[UIAccessibilityCustomAction alloc] initWithName:@"Links and media" target:self selector:@selector(accessibleResources:)]];
#endif
    self.reader.canSelect=^BOOL{RBReader *r=weakSelf;return r&&r.chapter&&!r.busy&&!r.auditRunning&&!r.presentedViewController;};
    self.reader.selectionBegan=^{RBReader *r=weakSelf;[r beginManualReading];[r savePosition];};
    self.reader.studyAction=^(NSString *action,NSRange range,NSString *quote){
        RBReader *r=weakSelf;
        if(!r||r.busy||r.presentedViewController||!r.readingKey)return;
        RBStudySelection(r,action,r.readingKey,r.publication.bookTitle,r.chapterPath,RBAnnotationText(r.chapter),range,quote);
    };
    self.reader.defineText=^(NSString *term){[weakSelf defineReaderTerm:term];};
    self.reader.highlightText=^(NSRange range,NSString *quote){[weakSelf highlightReaderSelection:range quote:quote];};
    self.reader.canListenFromText=^BOOL(NSUInteger index){RBReader *r=weakSelf;return r&&!r.busy&&RBNarrationCueAtTextIndex(index,r.chapter[@"cues"],r.chapter[@"ranges"])!=NSNotFound;};
    self.reader.listenFromText=^(NSUInteger index){[weakSelf playFromTextIndex:index];};
    UILongPressGestureRecognizer *selectionGesture=[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(selectPassage:)];
    selectionGesture.delegate=self;[self.reader addGestureRecognizer:selectionGesture];
    UITapGestureRecognizer *narrationTap=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapPassage:)];
    narrationTap.delegate=self;[narrationTap requireGestureRecognizerToFail:selectionGesture];[self.reader addGestureRecognizer:narrationTap];
    self.playbackControls=[RBPlaybackControls new];self.playButton=self.playbackControls.playButton;
    self.playbackControls.playPause=^{[weakSelf toggle];};
    self.playbackControls.skipBySeconds=^(double seconds){[weakSelf skipNarrationBySeconds:seconds];};
    self.playbackControls.seekToChapterTime=^(double seconds){[weakSelf seekToChapterTime:seconds];};
    self.playbackControls.chooseRate=^{[weakSelf showPlaybackRate];};
    self.playbackControls.chooseListeningOptions=^{[weakSelf showListeningOptions];};
    self.playbackControls.followChanged=^(BOOL following){[weakSelf setFollowPlayback:following];};
    self.previousButton=[self button:@"Previous section" action:@selector(previous)];self.nextButton=[self button:@"Next section" action:@selector(next)];
    self.previousPageButton=[self button:@"Previous page" action:@selector(previousPage)];
    self.nextPageButton=[self button:@"Next page" action:@selector(nextPage)];
    RBStyleActionButton(self.previousPageButton,@"back",nil,@"Previous page");
    RBStyleActionButton(self.nextPageButton,@"forward",nil,@"Next page");
    self.pageLabel=[UILabel new];self.pageLabel.backgroundColor=[UIColor clearColor];self.pageLabel.font=[UIFont systemFontOfSize:15];self.pageLabel.textAlignment=NSTextAlignmentCenter;
    self.pageMask=[UIView new];self.pageTopMask=[UIView new];
    for(UIView *mask in @[self.pageTopMask,self.pageMask]){
        mask.backgroundColor=self.view.backgroundColor;mask.hidden=YES;
        mask.isAccessibilityElement=NO;mask.accessibilityElementsHidden=YES;
        // These scroll-view children cover the neighboring page ink and any
        // invisible link views, but selection handles are drawn above them.
        mask.userInteractionEnabled=YES;[self.reader addSubview:mask];
    }
    for(UIView *v in @[self.reader,self.captionsView,self.libraryButton,self.contentsButton,self.header,self.chapterLabel,self.typographyButton,self.textButton,self.resourcesButton,self.fullscreenButton,self.playbackControls,self.previousButton,self.nextButton,self.previousPageButton,self.nextPageButton,self.pageLabel,self.moreButton,self.captionsButton,self.topDivider,self.footerDivider,self.emptyTitle,self.emptyDescription,self.emptyLibraryButton,self.loadingIndicator,self.statusBanner])[self.view addSubview:v];
    self.textButton.hidden=YES;self.resourcesButton.hidden=YES;self.previousButton.hidden=YES;self.nextButton.hidden=YES;
    self.previousButton.accessibilityLabel=@"Previous section";self.nextButton.accessibilityLabel=@"Next section";
    self.previousPageButton.accessibilityHint=@"Moves to the previous page or section and turns page following off. Narration continues.";
    self.nextPageButton.accessibilityHint=@"Moves to the next page or section and turns page following off. Narration continues.";
    [self applyReadingColors];
    self.positionTimer=[NSTimer scheduledTimerWithTimeInterval:10 target:self selector:@selector(periodicSave:) userInfo:nil repeats:YES];
    self.playbackUITimer=[NSTimer timerWithTimeInterval:0.25 target:self selector:@selector(playbackUITick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.playbackUITimer forMode:NSRunLoopCommonModes];
    for(NSNumber *direction in @[@(UISwipeGestureRecognizerDirectionLeft),@(UISwipeGestureRecognizerDirectionRight)]){
        UISwipeGestureRecognizer *swipe=[[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(turnPage:)];
        swipe.direction=[direction unsignedIntegerValue];swipe.delegate=self;[swipe requireGestureRecognizerToFail:selectionGesture];[self.reader addGestureRecognizer:swipe];[narrationTap requireGestureRecognizerToFail:swipe];
    }
    if(self.audiobookTesting){self.status.text=@"Preparing audiobook playback verification…";[self controls];return;}
    if(self.abzTesting){self.status.text=@"Preparing audiobook archive verification…";[self controls];return;}
    if(self.comicTesting){self.status.text=@"Preparing comic verification…";[self controls];return;}
    if(self.smilTesting){RBRunSMILValidation(self);return;}
    if(self.gapTesting){RBRunNarrationGapValidation(self);return;}
    if(reliabilityValidation){
        self.status.text=@"Checking EPUB and reading progress fixtures…";
        NSDictionary *study=RBStudyValidation(),*webDAV=RBWebDAVValidation(),*merge=RBStudyMergeValidation(),*language=RBLocalizationValidation();
        dispatch_async(self.work,^{@autoreleasepool{
            NSMutableDictionary *result=[RBRunReliabilityValidation() mutableCopy];
            NSDictionary *features=@{@"vocabulary":study,@"merge":merge,@"language":language,@"personalServer":webDAV,@"id3":RBID3Validation(),
                @"assets":RBAssetIndexValidation(),@"restore":RBPortableValidation(),@"snapshots":RBBackupValidation(),
                @"sourceAnchors":RBSourceAnchorValidation()};
            NSMutableDictionary *checks=[result[@"checks"] mutableCopy];
            NSUInteger passed=[result[@"passed"] unsignedIntegerValue];
            for(NSString *name in features){
                BOOL ok=[features[name][@"ok"] boolValue];checks[name]=@(ok);
                if(ok)passed++;else result[@"ok"]=@NO;
            }
            result[@"passed"]=@(passed);result[@"checks"]=checks;result[@"features"]=features;
            result[@"finishedAt"]=[NSDate date];
            BOOL saved=[result writeToFile:RBReportPath(@"native-reliability-result.plist") atomically:YES];
            dispatch_async(dispatch_get_main_queue(),^{
                self.status.text=!saved?@"Could not save reliability report.":([result[@"ok"] boolValue]?
                    @"Reliability checks passed.":@"Reliability checks failed. See the report.");
            });
        }});
        return;
    }
    if(self.catalogTesting){RBRunLibraryValidation(self);return;}
    // The authenticated validation handoff opens only the already verified
    // synthetic publication; do not discover or auto-open any other book.
    if(self.storytellerLiveReaderTesting){self.status.text=@"Preparing acquired test publication…";[self controls];return;}
    NSString *path=nil;
    if(self.readerUITesting||self.appearanceTesting)path=RBReportPath(@"Minstrel-reader-fixture.epub");
    else if(self.backgroundFallbackTesting)path=RBReportPath(@"Minstrel-background-fallback-fixture.epub");
    else {
        if(![self isTestLaunch])path=[RBLocalLibrary currentPathForSavedPath:[[NSUserDefaults standardUserDefaults] stringForKey:@"RBLastPublicationPath"]];
        if(![RBLocalLibrary containsPath:path])path=[RBLocalLibrary legacyBookPath];
        if(![RBLocalLibrary containsPath:path])path=[[RBLocalLibrary books] firstObject][@"path"];
    }
    if([args containsObject:@"--observe-native-hardware"]){self.hardwareObserver=[RBHardwareValidationObserver new];[self.hardwareObserver startWithReader:self];}
    if(path)[self openPublication:path];
#ifdef RB_VALIDATION_MAILBOX
    else if(self.validationReport)[self failure:@"Required publication not found."];
#endif
    else {[self controls];}
}
- (void)closeLaunchCatalog {
    [self dismissViewControllerAnimated:YES completion:nil];
}
#ifdef RB_IOS6
- (BOOL)canBecomeFirstResponder {return YES;}
- (void)remoteControlReceivedWithEvent:(UIEvent *)event {
    if(![self.media handleRemoteControlEvent:event])[super remoteControlReceivedWithEvent:event];
}
#endif
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
#ifdef RB_IOS6
    [self becomeFirstResponder];
#endif
#ifndef RB_VALIDATION_MAILBOX
    if(![self isTestLaunch]&&!self.launchStorytellerOrigin&&!self.presentedViewController&&
       RBValidationArguments().count<=1&&[RBWelcomeController shouldPresent]){
        [self presentReaderController:[RBWelcomeController new]];
    }
#endif
    if(self.launchStorytellerOrigin&&!self.presentedViewController){
        NSURL *origin=self.launchStorytellerOrigin;self.launchStorytellerOrigin=nil;
        RBOPDSController *catalog=[RBOPDSController new];
        [self configureOnlineCatalog:catalog];
        catalog.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(closeLaunchCatalog)];
        UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:catalog];nav.modalPresentationStyle=UIModalPresentationFormSheet;
        [self presentViewController:nav animated:YES completion:^{[catalog signInToStorytellerOrigin:origin];}];
    }
    [self startAudiobookValidationIfNeeded];
    if(self.abzTesting&&!self.abzTestStarted){
        self.abzTestStarted=YES;
        NSString *directory=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
        __weak RBReader *weakSelf=self;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
            NSMutableDictionary *report=[RBRunABZValidation(directory) mutableCopy];
            report[@"finishedAt"]=[NSDate date];
            BOOL saved=[report writeToFile:RBReportPath(@"native-abz-result.plist") atomically:YES];
            dispatch_async(dispatch_get_main_queue(),^{
                weakSelf.status.text=!saved?@"Could not save audiobook archive verification":([report[@"ok"] boolValue]?@"Audiobook archive verification passed":@"Audiobook archive verification failed; see report");
            });
        }});
    }
    if(self.comicTesting&&!self.comicTestStarted&&!self.presentedViewController){
        self.comicTestStarted=YES;RBRunComicValidation(self);
    }
}
- (void)startAudiobookValidationIfNeeded {
    if(!self.audiobookTesting||self.audiobookTestStarted||!self.isViewLoaded||!self.view.window||self.presentedViewController||[UIApplication sharedApplication].applicationState!=UIApplicationStateActive)return;
    self.audiobookTestStarted=YES;RBRunAudiobookValidation(self,self.media);
}
- (void)audiobookValidationOpenPublication:(NSString *)path {
    if(self.audiobookTesting)[self openPublication:path];
}
- (void)audiobookValidationPlayReader {
    if(self.audiobookTesting){[self setFollowPlayback:NO];[self playNarration];}
}
- (NSDictionary *)audiobookValidationReaderSnapshot {
    if(!self.audiobookTesting)return @{};
    BOOL ready=self.chapter&&!self.busy&&!self.displayLoading&&!self.typographyRendering&&self.playback.state!=RBPlaybackLoading;
    return @{@"ready":@(ready),@"playing":@(self.playback.state==RBPlaybackPlaying),@"readingPosition":self.positionCoordinator.readingPosition?:@{}};
}
- (void)discardPagedWindow {
    [self.pagedWindow invalidate];self.pagedWindow=nil;
}
- (void)didReceiveMemoryWarning {
    [self.publication.online cancelWarmup];
    [self discardPagedWindow];
    [self.progressIndexer cancel];
    [super didReceiveMemoryWarning];[self commitContinuousBoundaryIfNeeded];[self discardContinuousWindow];
}
- (void)dealloc {[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (BOOL)isTestLaunch {
    return self.audiobookTesting||self.storytellerLiveReaderTesting||self.abzTesting||self.comicTesting||self.smilTesting||self.listeningTesting||self.appearanceTesting||self.catalogTesting||self.p0Testing||self.gapTesting||self.speedTesting||self.testing||self.transitionTesting||self.lifecycleTesting||self.libraryTesting||self.textLibraryTesting||self.storageWriteTest||self.storageRestoreTest||self.cacheRepairTest||self.readerUITesting||self.realInterruptionTesting||self.backgroundFallbackTesting;
}
- (BOOL)hasNarration {return self.publication.timedChapterCount>0||self.listeningCues.count>0;}
// First narrated section at or after an index. Supplements and sections
// without audio are passed over; NSNotFound means nothing is left to hear.
- (NSInteger)narratedIndexFrom:(NSInteger)index {
    NSArray *chapters=self.publication.chapterPaths;
    if(index<0||!self.publication.timedChapterCount)return NSNotFound;
    for(;index<(NSInteger)chapters.count;index++){
        NSString *path=chapters[index];
        if(![self.publication.nonlinearChapters containsObject:path]&&[self.publication.cuesByChapter[path] count])return index;
    }
    return NSNotFound;
}
// A cover or another silent page has nothing to play itself. Before any
// listening place exists, Play starts the next narrated section instead.
- (NSInteger)narrationStartIndex {
    if(!self.chapter||self.listeningCues.count||self.positionCoordinator.listeningPosition||[self.chapter[@"cues"] count])return NSNotFound;
    return [self narratedIndexFrom:self.chapterIndex+1];
}
- (void)clearReaderSelection {
    [self.reader clearSelection];
    self.captionsView.textView.selectedRange=NSMakeRange(0,0);[self.captionsView.textView resignFirstResponder];
}
- (UIEdgeInsets)readingInsetsForWidth:(CGFloat)width {
    UIEdgeInsets margins=RBReadingMargins(self.typographyOptions);
    // On iPad, the page arrows live in the side margins instead of a full-width
    // footer. Preserve a clear 4-point gutter around their 44-point targets.
    CGFloat inset=MAX(margins.left,(width-760)/2);
    if(width>=600)inset=MAX(inset,56);
    inset=MIN(inset,MAX(16,(width-180)/2));
    margins.left=inset;margins.right=inset;
    if(!self.fullscreen&&[self hasNarration])margins.bottom=MAX(margins.bottom,24);
    // Full-screen keeps its page counter inside the existing lower reading margin.
    if(self.fullscreen&&width>=600){margins.top=MAX(margins.top,52);margins.bottom=MAX(margins.bottom,36);}
    return margins;
}
- (void)dismissStatus {self.statusMessageGeneration++;self.statusBanner.hidden=YES;}
- (void)updateStatusPresentation {
    NSString *message=self.status.text?:@"";
    BOOL routine=!message.length;
    for(NSString *prefix in @[@"Ready to read",@"Reading aloud",@"Text only",@"Opening local EPUB",@"Preparing native text",@"Preparing audio resource",@"Updating reading appearance"])
        if([message hasPrefix:prefix])routine=YES;
    NSUInteger generation=++self.statusMessageGeneration;
    self.statusBanner.hidden=routine;
    if(!routine){
        self.status.hidden=NO;self.status.accessibilityElementsHidden=NO;
        [self.view bringSubviewToFront:self.statusBanner];[self.view setNeedsLayout];
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,message);
        // Errors stay visible until dismissed. Ordinary feedback expires.
        NSString *lower=message.lowercaseString;
        BOOL problem=[lower rangeOfString:@"could not"].location!=NSNotFound||[lower rangeOfString:@"unavailable"].location!=NSNotFound||[lower rangeOfString:@"failed"].location!=NSNotFound||[lower hasPrefix:@"no "];
        if(!problem){__weak RBReader *weakSelf=self;dispatch_after(dispatch_time(DISPATCH_TIME_NOW,8*NSEC_PER_SEC),dispatch_get_main_queue(),^{if(weakSelf.statusMessageGeneration==generation)weakSelf.statusBanner.hidden=YES;});}
    }
}
- (void)updateReaderChrome {
    if(!self.reader)return;
    BOOL hasBook=self.chapter!=nil,full=self.fullscreen,audio=[self hasNarration];
    BOOL oldTransportHidden=self.playbackControls.hidden,oldCaptionHidden=self.captionsButton.hidden,oldChapterHidden=self.chapterLabel.hidden;
    for(UIView *view in @[self.libraryButton,self.contentsButton,self.header,self.chapterLabel,self.typographyButton,self.moreButton,self.topDivider]){
        view.hidden=full;view.accessibilityElementsHidden=full;
    }
    // Captions already name their current chapter above the narrated passage.
    self.chapterLabel.hidden=full||self.captionsMode;
    self.chapterLabel.accessibilityElementsHidden=self.chapterLabel.hidden;
    for(UIView *view in @[self.textButton,self.resourcesButton,self.previousButton,self.nextButton]){view.hidden=YES;view.accessibilityElementsHidden=YES;}
    self.captionsButton.hidden=full||!audio;self.captionsButton.accessibilityElementsHidden=self.captionsButton.hidden;
    self.captionsButton.accessibilityValue=self.captionsMode?@"On":@"Off";
    RBStyleToggleButton(self.captionsButton,self.captionsMode,self.typographyOptions);
    self.captionsButton.accessibilityHint=self.captionsMode?@"Returns to book pages without changing playback.":@"Shows only the current narrated passage without changing playback.";
    self.captionsButton.accessibilityTraits=UIAccessibilityTraitButton|(self.captionsMode?UIAccessibilityTraitSelected:0);
    self.playbackControls.hidden=full||!audio;self.playbackControls.accessibilityElementsHidden=self.playbackControls.hidden;
    self.fullscreenButton.hidden=!hasBook;self.fullscreenButton.accessibilityElementsHidden=!hasBook;
    self.reader.hidden=!hasBook||self.captionsMode;self.reader.accessibilityElementsHidden=self.reader.hidden;
    self.captionsView.hidden=!hasBook||!self.captionsMode;self.captionsView.accessibilityElementsHidden=self.captionsView.hidden;
    self.pageMask.hidden=self.pageTopMask.hidden=!hasBook||self.captionsMode||self.reader.scrollEnabled||!self.pageMap;
    BOOL continuous=self.reader.scrollEnabled;
    [self.previousPageButton setImage:RBReaderIconForOptions(continuous?@"scroll-up":@"back",24,self.typographyOptions) forState:UIControlStateNormal];
    [self.nextPageButton setImage:RBReaderIconForOptions(continuous?@"scroll-down":@"forward",24,self.typographyOptions) forState:UIControlStateNormal];
#ifndef RB_IOS6
    self.reader.accessibilityCustomActions=@[[[UIAccessibilityCustomAction alloc] initWithName:continuous?@"Next screen":@"Next page" target:self selector:@selector(accessibleNextPage:)],[[UIAccessibilityCustomAction alloc] initWithName:continuous?@"Previous screen":@"Previous page" target:self selector:@selector(accessiblePreviousPage:)],[[UIAccessibilityCustomAction alloc] initWithName:@"Select and read text" target:self selector:@selector(accessibleSelectText:)],[[UIAccessibilityCustomAction alloc] initWithName:@"Links and media" target:self selector:@selector(accessibleResources:)]];
#endif
    self.previousPageButton.hidden=!hasBook||self.captionsMode;self.nextPageButton.hidden=self.previousPageButton.hidden;
    self.previousPageButton.accessibilityElementsHidden=self.previousPageButton.hidden;self.nextPageButton.accessibilityElementsHidden=self.nextPageButton.hidden;
    self.pageLabel.hidden=!hasBook;self.footerDivider.hidden=!hasBook||self.view.bounds.size.width>=600;
    if(self.captionsMode)self.pageLabel.text=@"Read-along captions";
    else if([self.typographyOptions[@"continuousReading"] boolValue])self.pageLabel.text=[NSString stringWithFormat:@"Continuous • %ld of %lu",(long)self.chapterIndex+1,(unsigned long)self.publication.chapterPaths.count];
    else if(self.reader.scrollEnabled)self.pageLabel.text=@"Continuous scrolling";
    else if(self.pageMap.pages.count)self.pageLabel.text=[NSString stringWithFormat:@"Page %lu of %lu",(unsigned long)self.pageIndex+1,(unsigned long)self.pageMap.pages.count];
    self.emptyTitle.hidden=hasBook||self.busy;self.emptyDescription.hidden=self.emptyTitle.hidden;self.emptyLibraryButton.hidden=self.emptyTitle.hidden;
    self.emptyLibraryButton.enabled=self.libraryButton.enabled;
    if(self.busy)[self.loadingIndicator startAnimating];else [self.loadingIndicator stopAnimating];
    NSString *path=self.captionsMode?self.listeningChapterPath:self.chapterPath;
    self.header.text=self.publication.bookTitle.length?self.publication.bookTitle:@"Minstrel Text";
    self.chapterLabel.text=self.busy?@"Loading…":(path.length?self.publication.chapterTitles[path]:nil)?:@"";
    if(oldTransportHidden!=self.playbackControls.hidden||oldCaptionHidden!=self.captionsButton.hidden||oldChapterHidden!=self.chapterLabel.hidden)[self.view setNeedsLayout];
}
- (void)setCaptionsEnabled:(BOOL)enabled {
    if(enabled&&![self hasNarration])return;
    if(self.captionsMode==enabled)return;
    if(enabled)[self discardContinuousWindow];
    [self clearReaderSelection];self.annotationRequestGeneration++;
    NSMutableDictionary *options=[self.typographyOptions mutableCopy];options[@"captions"]=@(enabled);
    self.typographyOptions=RBValidatedReadingOptions(options);
    // Presentation preference only: no seek, autoplay, follow, or position write.
    [self applyDisplayOptions];[self persistBookAppearance];
    if(enabled){for(CALayer *layer in self.highlightLayers)[layer removeFromSuperlayer];[self.highlightLayers removeAllObjects];self.geometryCount=0;}
    else {self.captionsGeneration++;self.captionsLoadingPath=nil;self.captionsChapterPath=nil;self.captionsTexts=nil;[self.captionsView clear];if(self.currentID)[self highlight:self.currentID scroll:NO];}
    [self updateCaptions];[self controls];
    UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification,enabled?self.captionsView:self.reader);
}
- (void)toggleCaptions {if(!self.busy&&!self.auditRunning)[self setCaptionsEnabled:!self.captionsMode];}
- (void)updateCaptions {
    if(!self.captionsMode||!self.captionsView||[UIApplication sharedApplication].applicationState==UIApplicationStateBackground)return;
    NSString *path=self.listeningChapterPath;
    NSString *title=(path.length?self.publication.chapterTitles[path]:nil)?:@"Read-along captions";
    if(!path.length||!self.listeningCues.count){[self.captionsView showMessage:@"This passage has no synchronized narration. Return to book pages to keep reading." chapterTitle:title];return;}
    if(![self.captionsChapterPath isEqual:path]){
        NSDictionary *rendered=([self.chapterPath isEqual:path]?self.chapter:([self.preparedChapterPath isEqual:path]?self.preparedChapter:nil));
        if(rendered){self.captionsChapterPath=path;self.captionsTexts=rendered[@"logicalTextByFragment"]?:@{};}
        else{
            [self.captionsView showMessage:@"Loading narrated text…" chapterTitle:title];
            if([self.captionsLoadingPath isEqual:path])return;
            self.captionsLoadingPath=path;NSUInteger generation=++self.captionsGeneration;
            RBTextAudit *publication=self.publication;NSDictionary *options=[self effectiveRenderOptions];
            dispatch_async(self.work,^{@autoreleasepool{
                NSDictionary *previousOptions=publication.renderOptions;publication.renderOptions=options;
                NSDictionary *chapter=[publication renderChapter:path error:nil];publication.renderOptions=previousOptions;
                NSDictionary *texts=[chapter[@"logicalTextByFragment"] copy]?:@{};
                dispatch_async(dispatch_get_main_queue(),^{
                    if(self.publication!=publication||self.captionsGeneration!=generation)return;
                    if([self.captionsLoadingPath isEqual:path])self.captionsLoadingPath=nil;
                    if(!self.captionsMode||![self.listeningChapterPath isEqual:path])return;
                    self.captionsChapterPath=path;self.captionsTexts=texts;[self updateCaptions];
                });
            }});return;
        }
    }
    NSUInteger index=self.playback.cueIndex;
    NSString *fragment=index<self.listeningCues.count?self.listeningCues[index][@"fragment"]:nil;
    NSString *text=fragment?self.captionsTexts[fragment]:nil;
    if([text isKindOfClass:[NSString class]]&&text.length){
        NSString *identity=[NSString stringWithFormat:@"%@|%@|%lu",self.publication.publicationIdentity?:@"",path,(unsigned long)index];
        [self.captionsView showText:text cueIdentifier:identity chapterTitle:title];
    }else [self.captionsView showMessage:@"Synchronized text is unavailable for this passage. Audio can continue; return to book pages at any time." chapterTitle:title];
}
- (void)openPublication:(NSString *)path {[self openPublication:path target:nil];}
- (void)openPublication:(NSString *)path target:(NSDictionary *)target {
    if([self isTestLaunch]||![RBLocalLibrary containsPath:path]){
        [self openReflowable:path target:target];return;
    }
    // Returning from Library should preserve the live page, selection and
    // audio. A replaced file or a request for a specific passage must reopen.
    if(!target&&self.chapter&&!self.busy&&!self.publication.online&&
       [self.publication.bookPath isEqual:path]&&
       [self.publication.publicationIdentity isEqual:RBPublicationFileIdentity(path)])return;
    // Probe before retiring the current reader. A spread opens in a separate
    // workspace, so closing the workspace always returns to the previous book.
    self.busy=YES;[self controls];NSUInteger request=++self.openRequest;
    dispatch_async(self.work,^{@autoreleasepool{
        BOOL separate=[RBPublicationWorkspace requiresWorkspace:path];
        dispatch_async(dispatch_get_main_queue(),^{
            if(request!=self.openRequest)return;
            self.busy=NO;
            if(!separate){[self openReflowable:path target:target];return;}
            [self controls];
            NSUInteger index=target[@"index"]?[target[@"index"] unsignedIntegerValue]:NSNotFound;
            UIViewController *workspace=[RBPublicationWorkspace controllerForPath:path chapter:index fragment:target[@"fragment"]];
            if(self.presentedViewController){self.status.text=@"Open the book again from Library to view its pages.";return;}
            [self presentViewController:workspace animated:YES completion:nil];
        });
    }});
}
- (void)openReflowable:(NSString *)path target:(NSDictionary *)target {
    [self openReflowable:path target:target prepared:nil];
}
- (void)openReflowable:(NSString *)path target:(NSDictionary *)target prepared:(RBTextAudit *)prepared {
    if(prepared&&(!prepared.online||![path isEqual:prepared.online.structurePath]||prepared.online.cancelled))return;
    if(!prepared&&![RBLocalLibrary containsPath:path]){self.status.text=@"Local EPUB is no longer available.";return;}
    [self.progressIndexer cancel];self.progressIndexer=nil;
    [self.findController invalidate];
    self.captionsGeneration++;self.captionsChapterPath=nil;self.captionsLoadingPath=nil;self.captionsTexts=nil;[self.captionsView clear];[self dismissStatus];
    [self savePosition];RBListeningBookChanged(&_listeningPolicy);[self.brightnessSession restore];[self cancelAutomaticChapterDisplay];self.busy=YES;self.typographyRendering=NO;self.renderGeneration++;self.chapterRequestGeneration++;[self.playback stop];[self.playback discardPreparation];if(![RBStandaloneAudioSession sharedSession].ownsPlayback)[self.media clear];
    [self discardContinuousWindow];
    self.chapter=nil;self.pageMap=nil;self.preservesReflowAnchor=NO;self.currentID=nil;self.pendingPosition=nil;self.pendingNavFragment=nil;self.lastSavedPosition=nil;
    self.positionCoordinator=nil;self.listeningChapterPath=nil;self.listeningCues=nil;self.listeningChapterIndex=NSNotFound;self.displayLoading=NO;self.openingListening=NO;
    self.preparedChapter=nil;self.preparedChapterPath=nil;self.prefetchReady=nil;self.prefetchRequestedFor=nil;
    self.reader.attributedString=nil;self.pageMask.hidden=self.pageTopMask.hidden=YES;
    for(CALayer *layer in self.highlightLayers)[layer removeFromSuperlayer];[self.highlightLayers removeAllObjects];
    self.readingKey=nil;self.pageLabel.text=@"";
    [self refreshPersonalHighlights];
    self.typographyOptions=self.appearanceStore.defaultOptions;
    [self applyDisplayOptions];[self applyReadingColors];
    self.artworkGeneration++;
    [self discardPagedWindow];
    [self.publication.online cancel];
    self.publication=prepared?:[RBTextAudit new];RBTextAudit *publication=self.publication;
    if(prepared)[self onlineCopySaved:nil];
    publication.renderOptions=[self effectiveRenderOptions];
    self.beginUptime=[NSProcessInfo processInfo].systemUptime;self.testReport=[NSMutableDictionary dictionaryWithDictionary:@{@"runID":[NSUUID UUID].UUIDString,@"startedAt":[NSDate date]}];
    self.status.text=prepared?@"Opening your page…":@"Opening local EPUB…";[self controls];
    dispatch_async(self.work,^{@autoreleasepool{
        NSError *error=nil;
        if(self.cacheRepairTest){
            NSString *cache=[RBTextAudit currentCacheDirectory];
            NSString *css=[cache stringByAppendingPathComponent:@"epub/Styles/storyteller-readaloud.css"];
            if(!css||![[NSFileManager defaultManager] removeItemAtPath:css error:&error]){
                dispatch_async(dispatch_get_main_queue(),^{[self failure:@"Cache repair requires a previously cached stylesheet."];});
                return;
            }
        }
        BOOL ok=prepared!=nil||[publication prepareBookAtPath:path error:&error];
        NSArray *chapters=publication.chapterPaths;
        __block NSInteger index=0;
        BOOL legacy=[path isEqual:[RBLocalLibrary legacyBookPath]];
        if(legacy)for(NSUInteger i=0;i<chapters.count;i++)if([[chapters[i] lastPathComponent] isEqual:@"chapter-1.xhtml"]){index=(NSInteger)i;break;}
        dispatch_async(dispatch_get_main_queue(),^{
            if(self.publication!=publication)return;
            self.testReport[@"indexSeconds"]=@([NSProcessInfo processInfo].systemUptime-self.beginUptime);
            if(!ok||!chapters.count){[self failure:error.localizedDescription?:@"No readable chapters found"];return;}
            self.testReport[@"structureCacheHit"]=@(publication.structureCacheHit);
            self.testReport[@"indexCacheHit"]=@(publication.indexCacheHit);
            self.readingKey=publication.online.readingKey?:[RBLocalLibrary readingKeyForPath:path identity:publication.publicationIdentity];
            self.typographyOptions=[self.appearanceStore optionsForBook:self.readingKey];
            if(![self isTestLaunch]&&!publication.online){
                __weak RBReader *weakReader=self;
                self.progressIndexer=[[RBReadingProgressIndexer alloc] initWithPublication:publication
                    renderWorker:self.work catalogWorker:self.catalogWork canMeasure:^BOOL{
                        RBReader *reader=weakReader;
                        return reader&&reader.chapter&&!reader.busy&&!reader.auditRunning&&!reader.displayLoading&&
                            !reader.presentedViewController&&!reader.reader.dragging&&!reader.reader.decelerating&&
                            reader.playback.state!=RBPlaybackPlaying&&reader.playback.state!=RBPlaybackLoading&&
                            ![RBStandaloneAudioSession sharedSession].playing&&
                            [UIApplication sharedApplication].applicationState==UIApplicationStateActive;
                    }];
            }
            [self applyDisplayOptions];[self applyReadingColors];
            NSDictionary *saved=nil;
            if(self.readingStore&&!self.storageWriteTest){
                NSError *readError=nil;saved=[self.readingStore positionForBook:self.readingKey error:&readError];
                if(!saved&&!readError&&!publication.online&&![self isTestLaunch]){
                    // A legacy filename receipt cannot establish identity after
                    // a replacement. Only a previous full-file match suffices.
                    NSString *onlineKey=[RBLocalLibrary verifiedOnlineKeyForPath:path identity:publication.publicationIdentity];
                    if(onlineKey&&![onlineKey isEqual:self.readingKey]&&
                       [onlineKey isEqual:[RBRemotePublication readingKeyForBinding:[self storytellerBinding]]])
                        saved=[self.readingStore positionForBook:onlineKey error:&readError];
                }
                if(readError)self.storageFailed=YES;
                else if(![self isTestLaunch])RBReconcileRestore(self.readingKey,saved);
            }
            self.positionCoordinator=[[RBReadingPositionCoordinator alloc] initWithSnapshot:saved defaultChapter:chapters[index]];
            NSDictionary *reading=self.positionCoordinator.readingPosition,*listening=self.positionCoordinator.listeningPosition;
            NSDictionary *display=([self.positionCoordinator.resumeMode isEqual:@"listening"]&&listening)?listening:reading;
            NSUInteger found=[chapters indexOfObject:display[@"chapter"]?:@""];
            if(found!=NSNotFound)index=(NSInteger)found;
            else {display=@{@"chapter":chapters[index],@"textAnchor":@0};[self.positionCoordinator recordReadingChapter:chapters[index] textAnchor:0];}
            NSUInteger targetIndex=[chapters indexOfObject:target[@"path"]?:@""];
            if(targetIndex!=NSNotFound){
                index=(NSInteger)targetIndex;
                self.pendingNavFragment=target[@"fragment"]?:@"";
                display=@{@"chapter":chapters[index],@"textAnchor":@0};
            }
            self.initialChapter=index;self.pendingPosition=targetIndex!=NSNotFound?nil:saved;
            NSUInteger anchor=[display[@"textAnchor"] unsignedIntegerValue];
            [self displayChapter:index anchor:anchor completion:^{
                if(targetIndex!=NSNotFound){
                    NSString *fragment=target[@"fragment"];
                    NSValue *range=fragment.length?self.chapter[@"ranges"][fragment]:nil;
                    if(fragment.length&&!range){
                        self.pendingNavFragment=nil;
                        [self openReflowable:path target:nil];
                        UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Passage unavailable" message:@"The requested passage could not be located. Your saved place has been kept." preferredStyle:UIAlertControllerStyleAlert];
                        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                        [self presentViewController:a animated:YES completion:nil];return;
                    }
                    self.positionCoordinator.followsPlayback=NO;
                    [self applyPendingNavigation];
                    [self.positionCoordinator recordReadingChapter:chapters[index] textAnchor:range?range.rangeValue.location:0];
                }
                [self.progressIndexer startWithOptions:[self effectiveRenderOptions]];
                NSUInteger audioIndex=[chapters indexOfObject:listening[@"chapter"]?:@""];
                if(publication.online){[self textOnlyReadyAtAnchor:anchor];[self updatePlaybackControls];}
                else if(audioIndex!=NSNotFound)[self openListeningChapter:(NSInteger)audioIndex cue:[listening[@"cue"] unsignedIntegerValue] offset:[listening[@"offset"] doubleValue] autoplay:NO];
                else if([self.publication.cuesByChapter[chapters[index]] count])
                    [self openListeningChapter:index cue:0 offset:0 autoplay:NO];
                else [self textOnlyReadyAtAnchor:anchor];
            }];
        });
    }});
}
- (void)presentSelection:(NSString *)title entries:(NSArray *)entries action:(void(^)(NSDictionary *))action {
    [self clearReaderSelection];self.annotationRequestGeneration++;
    RBSelectionController *list=[[RBSelectionController alloc] initWithTitle:title entries:entries selection:action];
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:list];
    RBStyleNavigationController(nav);
    nav.modalPresentationStyle=UIModalPresentationFormSheet;
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)showAudiobooks {
    if(self.audiobookBrowser||![self.presentedViewController isKindOfClass:[UINavigationController class]])return;
    // Browsing does not interrupt narration. Explicit standalone Play owns
    // the audio handoff, even after this navigation stack is dismissed.
    RBAudiobooks *browser=[RBAudiobooks new];self.audiobookBrowser=browser;
    __weak RBReader *weakSelf=self;
    browser.closed=^{RBReader *reader=weakSelf;reader.audiobookBrowser=nil;[reader publishMedia];};
    [(UINavigationController *)self.presentedViewController pushViewController:browser animated:YES];
}
- (void)showCurrentAudiobook {
    RBAudiobooks *player=[RBAudiobooks currentPlayerController];
    if(!player)return;
    if([self.presentedViewController isKindOfClass:[UINavigationController class]]){
        UINavigationController *nav=(UINavigationController *)self.presentedViewController;
        if(!nav.presentedViewController)[nav pushViewController:player animated:YES];
        return;
    }
    if(self.presentedViewController)return;
    player.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(closeLaunchCatalog)];
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:player];
    RBStyleNavigationController(nav);nav.modalPresentationStyle=UIModalPresentationFormSheet;
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)configureOnlineCatalog:(RBOPDSController *)catalog {
    __weak RBReader *weakSelf=self;
    RBTransferManager *downloads=[RBTransferManager sharedManager];
    [downloads refreshCatalogCopies];
    NSString *(^local)(NSURL *,RBStorytellerSession *)=^NSString *(NSURL *url,RBStorytellerSession *account){
        return [downloads catalogPathForURL:url session:account];
    };
    catalog.offlinePath=local;
    catalog.readOnline=^(NSURL *url,NSString *title,RBStorytellerSession *account){
        RBReader *reader=weakSelf;
        UINavigationController *nav=(UINavigationController *)reader.presentedViewController;
        if(![nav isKindOfClass:UINavigationController.class]||![nav.topViewController isKindOfClass:RBOPDSController.class])return;
        NSString *path=local(url,account);
        // Returning to the open stream should preserve playback, selection
        // and the live scroll anchor. A new session must open its own copy.
        RBRemotePublication *active=reader.publication.online;
        NSString *linked=[reader libraryPathReturningIdentity:NULL];
        if((!path||[linked isEqual:path])&&reader.chapter&&!reader.busy&&[active.fileURL isEqual:url]&&
           active.account==account&&(!account||account.valid)&&!active.cancelled){
            [reader dismissViewControllerAnimated:YES completion:nil];return;
        }
        if(path&&[RBLocalLibrary containsPath:path]){
            [reader dismissViewControllerAnimated:YES completion:^{
                [reader openPublication:path];
            }];return;
        }
        RBOnlineOpen *page=[[RBOnlineOpen alloc] initWithURL:url title:title session:account opened:^(RBTextAudit *publication){
            RBReader *r=weakSelf;
            if(!r||!r.presentedViewController)return;
            [r dismissViewControllerAnimated:YES completion:^{
                [r openReflowable:publication.bookPath target:nil prepared:publication];
            }];
        }];
        page.offlinePath=local;
        page.openSaved=^BOOL(NSString *saved){
            RBReader *r=weakSelf;
            if(!r.presentedViewController||![RBLocalLibrary containsPath:saved])return NO;
            [r dismissViewControllerAnimated:YES completion:^{[r openPublication:saved];}];
            return YES;
        };
        page.preview=[(RBOPDSController *)nav.topViewController takePreviewForURL:url];
        [nav pushViewController:page animated:YES];
    };
    catalog.storytellerSessionChanged=^(RBStorytellerSession *account){[weakSelf replaceStorytellerSession:account];};
}
- (void)storytellerLibrary {
    UINavigationController *nav=(UINavigationController *)self.presentedViewController;
    if(![nav isKindOfClass:UINavigationController.class]||![nav.topViewController isKindOfClass:RBLibraryController.class])return;
    RBOPDSController *catalog=[RBOPDSController new];
    [self configureOnlineCatalog:catalog];
    if(self.storytellerSession.isValid)[catalog openAllBooksWithSession:self.storytellerSession];
    else{
        NSString *origin=[[NSUserDefaults standardUserDefaults] stringForKey:@"RBLastStorytellerOrigin"]?:[self storytellerBinding][@"origin"];
        [catalog connectStorytellerAtOrigin:origin?RBStorytellerOrigin(origin):nil];
    }
    [nav pushViewController:catalog animated:YES];
}
- (void)showLibrarySources:(UIBarButtonItem *)sender {
    if(![self.presentedViewController isKindOfClass:[UINavigationController class]])return;
    UINavigationController *nav=(UINavigationController *)self.presentedViewController;
    if(nav.presentedViewController||![nav.topViewController isKindOfClass:[RBLibraryController class]])return;
    UIAlertController *menu=[UIAlertController alertControllerWithTitle:@"Library" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak RBReader *weakSelf=self;
    if([RBStandaloneAudioSession sharedSession].path.length)
        [menu addAction:[UIAlertAction actionWithTitle:@"Now playing" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){[weakSelf showCurrentAudiobook];}]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Audiobooks" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){[weakSelf showAudiobooks];}]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Comics (CBZ)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        if(weakSelf.presentedViewController==nav)[nav pushViewController:[RBComics new] animated:YES];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Book backups" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        if(weakSelf.presentedViewController!=nav)return;
        __weak RBLibraryController *library=(RBLibraryController *)nav.topViewController;
        RBBookBackupController *books=[[RBBookBackupController alloc] initWithStyle:UITableViewStyleGrouped];
        books.restored=^{[library refreshCatalog];};
        [nav pushViewController:books animated:YES];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Downloads & streams" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        if(weakSelf.presentedViewController!=nav)return;
        [nav pushViewController:[[RBTransferController alloc] initWithImportCompletion:nil] animated:YES];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Online catalogs" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        RBReader *r=weakSelf;
        if(r.presentedViewController!=nav)return;
        RBOPDSController *catalog=[RBOPDSController new];
        [catalog useReaderSession:r.storytellerSession];
        [r configureOnlineCatalog:catalog];
        [nav pushViewController:catalog animated:YES];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"User guide" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        if(weakSelf.presentedViewController==nav)[nav pushViewController:[RBUserGuideController new] animated:YES];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
#ifndef RB_IOS6
    menu.popoverPresentationController.barButtonItem=sender;
#endif
    [nav presentViewController:menu animated:YES completion:nil];
}
// A remote structure package is disposable. It never appears in Library.
- (NSString *)libraryPathReturningIdentity:(NSString **)identity {
    RBTextAudit *publication=self.publication;
    if(!publication.online){
        if(identity)*identity=publication.publicationIdentity;
        return publication.bookPath;
    }
    NSString *path=publication.online.offlinePath;
    NSString *current=path?RBPublicationFileIdentity(path):nil;
    if(!current||![[RBLocalLibrary readingKeyForPath:path identity:current] isEqual:publication.online.readingKey])return nil;
    if(identity)*identity=current;
    return path;
}
- (void)showLibrary {
    if(self.busy||self.playback.state==RBPlaybackLoading)return;
    [self clearReaderSelection];self.annotationRequestGeneration++;
    __weak RBReader *weakSelf=self;
    __block __weak RBLibraryController *observedLibrary=nil;
    RBLibraryController *list=[[RBLibraryController alloc] initWithLoader:^(RBLibraryLoadCompletion completion){
        RBReader *r=weakSelf;if(!r)return;
        [r savePosition];
        NSArray *inventory=[RBLocalLibrary books];
        NSMutableArray *keys=[NSMutableArray arrayWithCapacity:inventory.count];
        for(NSDictionary *entry in inventory){NSString *key=[RBLocalLibrary readingKeyForPath:entry[@"path"] identity:entry[@"identity"]];if(key)[keys addObject:key];}
        NSError *readError=nil;NSDictionary *activities=[r.readingStore libraryActivitiesForBooks:keys error:&readError]?:@{};
        if(readError){completion(nil,nil,readError);return;}
        RBTextAudit *publication=r.publication;
        NSString *identity=nil,*selected=[r libraryPathReturningIdentity:&identity];
        NSArray *chapters=publication.chapterPaths;NSDictionary *cues=publication.cuesByChapter;
        NSDictionary *position=r.readingKey?activities[r.readingKey][@"position"]:nil;
        NSDictionary *profile=[r effectiveRenderOptions];
        NSSet *supplements=publication.nonlinearChapters;
        dispatch_async(r.catalogWork,^{@autoreleasepool{
            NSError *error=nil;NSDictionary *stats=nil;
            RBLibraryCatalog *catalog=[[RBLibraryCatalog alloc] initWithPath:[RBLibraryCatalog defaultPath] error:&error];
            NSDictionary *summary=RBCatalogListeningSummary(position,chapters,cues);
            if(summary)[catalog recordListeningSummary:summary path:selected identity:identity error:nil];
            if(position&&selected&&identity)
                [catalog recordReadingPosition:position path:selected identity:identity options:profile
                    nonlinear:supplements complete:NO error:nil];
            NSArray *records=[catalog scanInventory:inventory statistics:&stats error:&error];
            NSArray *rows=records?RBCatalogRows(records,activities,selected):nil;
            dispatch_async(dispatch_get_main_queue(),^{
                completion(rows,stats,error);
                if(r.catalogObservation){
                    NSDictionary *row=nil;
                    for(NSDictionary *candidate in rows)if([candidate[@"path"] isEqual:selected]){row=candidate;break;}
                    BOOL timed=[position[@"resource"] length]>0;
                    RBLibraryController *library=observedLibrary;
                    NSUInteger actions=0;
                    for(UIBarButtonItem *item in library.navigationItem.rightBarButtonItems){
                        if([item.accessibilityIdentifier isEqual:@"library-storyteller"]&&item.enabled&&
                           item.target==library&&item.action&&[library respondsToSelector:item.action])actions++;
                    }
                    BOOL direct=actions==1&&library.storytellerRequested!=nil;
                    NSDictionary *report=@{@"mode":@"catalog-observation",@"storytellerButtonReady":@(direct),@"runID":r.catalogObservationRunID,@"finishedAt":[NSDate date],@"ok":@(direct&&row&&[row[@"metadataOK"] boolValue]&&[row[@"selected"] boolValue]&&(!timed||[row[@"listeningExact"] boolValue])&&!error),@"statistics":stats?:@{},@"title":row[@"title"]?:@"",@"author":row[@"author"]?:@"",@"coverBytes":@([row[@"cover"] length]),@"readingText":row[@"readingText"]?:@"",@"listeningText":row[@"listeningText"]?:@"",@"readingProgress":row[@"readingProgress"]?:@0,@"listeningProgress":row[@"listeningProgress"]?:@0,@"listeningExact":@([row[@"listeningExact"] boolValue]),@"positionSnapshot":position?:@{},@"backend":r.playback.backendName?:@"",@"paused":@(r.playback.state==RBPlaybackPaused||r.playback.state==RBPlaybackIdle),@"memory":RBMemory()};
                    [report writeToFile:RBReportPath(@"native-catalog-observation.plist") atomically:YES];
                }
            });
        }});
    } selection:^(NSDictionary *row){[weakSelf openPublication:row[@"path"] target:row[@"target"]];}];
    observedLibrary=list;
    list.sortMode=[[NSUserDefaults standardUserDefaults] stringForKey:@"RBLocalLibrarySort"]?:@"recent";
    list.sortModeChanged=^(NSString *mode){[[NSUserDefaults standardUserDefaults] setObject:mode forKey:@"RBLocalLibrarySort"];};
    list.sourcesRequested=^(UIBarButtonItem *sender){[weakSelf showLibrarySources:sender];};
    list.storytellerRequested=^{[weakSelf storytellerLibrary];};
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:list];
    RBStyleNavigationController(nav);
    nav.modalPresentationStyle=UIModalPresentationFormSheet;
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)observeLibraryIfReady {
    if(!self.catalogObservation||self.catalogObservationStarted||self.busy||!self.chapter||self.pendingPosition||
       self.playback.state==RBPlaybackLoading||!self.testReport[@"readySeconds"]||
       [UIApplication sharedApplication].applicationState!=UIApplicationStateActive)return;
    self.catalogObservationStarted=YES;
    dispatch_async(dispatch_get_main_queue(),^{[self showLibrary];});
}
static NSUInteger RBBookmarkAnchor(NSString *text, NSUInteger anchor) {
    if(anchor>=text.length)return NSNotFound;
    return [text rangeOfComposedCharacterSequencesForRange:NSMakeRange(anchor,1)].location;
}
static NSString *RBBookmarkExcerpt(NSString *text, NSUInteger anchor) {
    if(anchor>=text.length)return nil;
    NSRange range=NSMakeRange(anchor,MIN((NSUInteger)80,text.length-anchor));
    return [text substringWithRange:[text rangeOfComposedCharacterSequencesForRange:range]];
}
- (void)jumpToBookmark:(NSDictionary *)bookmark {
    NSUInteger index=[self.publication.chapterPaths indexOfObject:bookmark[@"chapter"]];
    NSUInteger anchor=[bookmark[@"textAnchor"] unsignedIntegerValue];
    NSString *excerpt=bookmark[@"excerpt"];
    if(index==NSNotFound){self.status.text=@"Bookmark location unavailable";return;}
    if(index!=(NSUInteger)self.chapterIndex){
        [self displayChapter:index anchor:anchor intent:RBChapterDisplayExplicit expectedExcerpt:excerpt completion:^{[self recordReadingPosition];}];
        return;
    }
    if(![RBBookmarkExcerpt([self.chapter[@"text"] string],anchor) isEqual:excerpt]){
        self.status.text=@"Bookmark location unavailable";return;
    }
    [self beginManualReading];
    [self rebuildPagesAtOffset:anchor];self.preservesReflowAnchor=YES;self.reflowAnchor=anchor;
    [self recordReadingPosition];[self savePosition];[self controls];
}
- (void)showBookmarks:(NSString *)message {
    NSString *book=self.readingKey;
    if(!book)return;
    NSError *error=nil;
    NSArray *records=[self.readingStore bookmarksForBook:book error:&error];
    NSMutableArray *entries=[NSMutableArray array];
    NSUInteger anchor=RBBookmarkAnchor([self.chapter[@"text"] string],[self visibleTextAnchor]);
    NSString *path=self.chapterPath;
    NSString *excerpt=RBBookmarkExcerpt([self.chapter[@"text"] string],anchor);
    NSUInteger generation=self.chapterRequestGeneration;
    if(!self.busy&&!self.displayLoading&&excerpt&&path)
        [entries addObject:@{@"title":@"Add Bookmark",@"detail":excerpt,@"add":@YES}];
    for(NSDictionary *record in records){
        NSString *chapter=record[@"chapter"];
        BOOL current=[chapter isEqual:path]&&[record[@"textAnchor"] unsignedIntegerValue]==anchor;
        [entries addObject:@{@"title":self.publication.chapterTitles[chapter]?:chapter.lastPathComponent,
            @"detail":record[@"excerpt"],@"selected":@(current),@"record":record}];
    }
    NSString *title=message?:error.localizedDescription?:(records.count?@"Bookmarks":@"No bookmarks yet");
    [self presentSelection:title entries:entries action:^(NSDictionary *row){
        if(![book isEqual:self.readingKey])return;
        if(row[@"add"]){
            NSError *failure=nil;
            if(self.busy||generation!=self.chapterRequestGeneration){[self showBookmarks:@"Reading location changed"];return;}
            [self.readingStore addBookmarkForBook:book chapter:path anchor:anchor excerpt:excerpt error:&failure];
            [self showBookmarks:failure.localizedDescription];return;
        }
        NSDictionary *record=row[@"record"];
        UIAlertController *alert=[UIAlertController alertControllerWithTitle:row[@"title"] message:record[@"excerpt"] preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Jump to Bookmark" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            if([book isEqual:self.readingKey]&&!self.busy)[self jumpToBookmark:record];
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"Delete Bookmark" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
            if(![book isEqual:self.readingKey])return;
            NSError *failure=nil;
            RBStudyDeleteMark(self.readingStore,book,record,&failure);
            [self showBookmarks:failure.localizedDescription];
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action){[self showBookmarks:nil];}]];
        [self presentViewController:alert animated:YES completion:nil];
    }];
}
- (void)showRenderedFind {
    if(self.busy||!self.chapter)return;
    RBTextAudit *publication=self.publication;
    NSDictionary *options=[[self effectiveRenderOptions] copy];
    RBRenderedFind *find=[[RBRenderedFind alloc] initWithPublication:publication options:options current:self.chapterIndex worker:self.work select:^(NSDictionary *hit){
        if(self.busy||self.publication!=publication||![options isEqual:[self effectiveRenderOptions]]){
            self.status.text=@"Search location changed. Search again.";return;
        }
        NSUInteger anchor=[hit[@"range"] rangeValue].location;
        [self displayChapter:[hit[@"index"] integerValue] anchor:anchor intent:RBChapterDisplayExplicit expectedExcerpt:nil findHit:hit completion:^{
            self.findLayers=[NSMutableArray array];
            CGRect rect=[self drawRange:[hit[@"range"] rangeValue] layers:self.findLayers color:[UIColor colorWithRed:0.2 green:0.65 blue:1 alpha:0.4]];
            if(self.reader.scrollEnabled&&!CGRectIsNull(rect)){
                CGRect target=[self.reader.attributedTextContentView convertRect:rect toView:self.reader];
                [self scrollReaderRectToVisible:target];
            }
            [self recordReadingPosition];
        }];
    }];
    self.findController=find;
    [self presentReaderController:find];
}
- (void)replaceStorytellerSession:(RBStorytellerSession *)account {
    if(self.storytellerSession!=account){
        if(self.storytellerSession)[[RBTransferManager sharedManager] forgetSession:self.storytellerSession];
        [self.storytellerSession invalidate];
    }
    self.storytellerSession=account.isValid?account:nil;
    if(self.storytellerSession&&!self.isTestLaunch)[[NSUserDefaults standardUserDefaults] setObject:account.origin.absoluteString forKey:@"RBLastStorytellerOrigin"];
}
- (NSDictionary *)storytellerBinding {
    NSString *path=self.publication.bookPath;
    NSString *documents=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    if(!path||![path.stringByDeletingLastPathComponent isEqual:documents])return nil;
    return RBSTLoadAcquiredBinding(RBSTBindingDirectory(),path.lastPathComponent);
}
- (BOOL)storytellerReaderReady {
    RBPlaybackState state=self.playback.state;
    return !self.busy&&!self.auditRunning&&!self.displayLoading&&!self.typographyRendering&&!self.openingListening&&!self.storytellerApplying&&
        self.chapter&&self.positionCoordinator&&self.readingStore&&self.readingKey.length&&
        state!=RBPlaybackPlaying&&state!=RBPlaybackLoading&&[UIApplication sharedApplication].applicationState==UIApplicationStateActive;
}
- (BOOL)applyStorytellerResult:(NSDictionary *)result chapter:(NSString *)chapter rendered:(NSDictionary *)rendered
    listening:(BOOL)listening expectedSnapshot:(NSDictionary *)snapshot {
    if(![self storytellerReaderReady]||![self.positionCoordinator.snapshot isEqual:snapshot])return NO;
    NSDictionary *binding=[self storytellerBinding];
    RBStorytellerEdition *proof=[result[@"edition"] isKindOfClass:[RBStorytellerEdition class]]?result[@"edition"]:nil;
    if(!binding||![binding isEqual:result[@"metadata"]]||![proof.localPath isEqual:self.publication.bookPath]||
       ![proof matchesLocalFileAndMetadata:binding])return NO;
    NSUInteger index=[self.publication.chapterPaths indexOfObject:chapter?:@""];
    if(index==NSNotFound||[self.publication.chapterPaths[index] compare:chapter options:NSLiteralSearch]!=NSOrderedSame)return NO;
    NSDictionary *preview=RBSTPreviewRemote(result[@"remote"],proof,binding,chapter,rendered);
    if(!preview)return NO;
    NSUInteger cueIndex=[preview[@"cue"] unsignedIntegerValue];
    NSArray *cues=self.publication.cuesByChapter[chapter];
    NSDictionary *cue=cueIndex<cues.count?cues[cueIndex]:nil;
    if(!cue||![cue[@"fragment"] isEqual:preview[@"fragment"]]||![cue[@"audio"] isEqual:preview[@"audio"]]||
       ![cue[@"begin"] isEqual:preview[@"begin"]]||![cue[@"end"] isEqual:preview[@"end"]])return NO;
    NSDictionary *next=RBSTSnapshotWithSharedSentence(snapshot,preview[@"locator"],chapter,rendered,listening);
    if(!next)return NO;
    return [self applyVerifiedPosition:next rendered:rendered listening:listening prior:snapshot];
}
- (void)showPersonalBackup {
    if(![self storytellerReaderReady]||![self savePosition]){
        self.status.text=@"Pause reading aloud and wait for the book to finish loading before making a backup.";return;
    }
    NSDictionary *snapshot=self.positionCoordinator.snapshot;NSString *book=self.readingKey;
    RBTextAudit *publication=self.publication;
    RBPersonalBackup *controller=[[RBPersonalBackup alloc] initWithStore:self.readingStore book:book publication:publication
        options:[self effectiveRenderOptions] worker:self.work position:snapshot];
    __weak RBReader *weakSelf=self;
    controller.apply=^BOOL(NSDictionary *position,NSDictionary *rendered,BOOL audio,NSDictionary *location){
        RBReader *reader=weakSelf;
        if(!reader||reader.publication!=publication||![reader.readingKey isEqual:book]||
           ![reader storytellerReaderReady]||![reader.positionCoordinator.snapshot isEqual:snapshot]||
           ![publication.publicationIdentity isEqual:RBPublicationFileIdentity(publication.bookPath)])return NO;
        NSDictionary *next=RBRestoreOneAnchor(snapshot,position,audio);
        if(!next||!RBStageRestore(book,next,location))return NO;
        BOOL ok=[reader applyVerifiedPosition:next rendered:rendered listening:audio prior:snapshot];
        RBReconcileRestore(book,ok?next:snapshot);
        if(ok)[reader dismissViewControllerAnimated:YES completion:nil];
        return ok;
    };
    controller.appearance=^(NSDictionary *options){
        if(weakSelf.publication==publication)[weakSelf dismissViewControllerAnimated:YES completion:^{[weakSelf applyTypographyOptions:options];}];
    };
    [self presentReaderController:controller];
}
- (BOOL)applyVerifiedPosition:(NSDictionary *)next rendered:(NSDictionary *)rendered listening:(BOOL)listening prior:(NSDictionary *)snapshot {
    NSString *chapter=next[listening?@"listeningChapter":@"chapter"];
    NSUInteger index=[self.publication.chapterPaths indexOfObject:chapter?:@""];
    if(index==NSNotFound||(!listening&&!rendered))return NO;
    // Store first. No visual or audio changes on a failed SQLite commit.
    if(![self persistPositionSnapshot:next])return NO;
    self.storytellerApplying=YES;self.annotationRequestGeneration++;
    [self cancelAutomaticChapterDisplay];
    self.positionCoordinator=[[RBReadingPositionCoordinator alloc] initWithSnapshot:next defaultChapter:nil];
    if(listening){
        // Keep the new cue as the durable, paused resume target. Deferred
        // decoder loading on the next explicit Play avoids a failed decoder
        // replacement changing the saved target or starting narration.
        RBListeningSeeked(&_listeningPolicy);
        if(_listeningPolicy.mode==RBSleepSectionEnd&&![snapshot[@"listeningChapter"] isEqual:chapter])RBSleepCancel(&_listeningPolicy);
        self.openingListening=YES;
        self.listeningChapterPath=nil;self.listeningChapterIndex=NSNotFound;self.listeningCues=nil;
        self.prefetchRequestedFor=nil;self.prefetchReady=nil;[self.playback stop];[self.playback discardPreparation];if(![RBStandaloneAudioSession sharedSession].ownsPlayback)[self.media clear];
        [self endHandoffTask];self.openingListening=NO;
        self.currentID=nil;self.geometryCount=0;
        for(CALayer *layer in self.highlightLayers)[layer removeFromSuperlayer];[self.highlightLayers removeAllObjects];
        self.status.text=@"Listening position saved. Press Play to resume. Your reading position is unchanged.";
    }else{
        // Already prepared and verified on the publication worker. The
        // existing display path consumes it synchronously, with follow off.
        self.preparedChapter=rendered;self.preparedChapterPath=chapter;
        [self displayChapter:(NSInteger)index anchor:[next[@"textAnchor"] unsignedIntegerValue]
            intent:RBChapterDisplayExplicit completion:nil];
        self.status.text=@"Reading position saved. Your listening position is unchanged.";
    }
    self.storytellerApplying=NO;[self controls];return YES;
}
- (void)showStorytellerSync {
    if(self.presentedViewController)return;
    NSDictionary *binding=[self storytellerBinding];
    if(!binding)return;
    if(![self storytellerReaderReady]){
        self.status.text=@"Pause narration and finish loading before Storyteller Sync.";return;
    }
    [self recordReadingPosition];
    if(![self savePosition]){self.status.text=@"Save the current position before Storyteller Sync.";return;}
    RBTextAudit *publication=self.publication;
    NSDictionary *snapshot=self.positionCoordinator.snapshot,*options=[self effectiveRenderOptions];
    NSString *key=self.readingKey;
    NSUInteger request=self.chapterRequestGeneration,render=self.renderGeneration,intent=++self.annotationRequestGeneration;
    if(!self.storytellerPullRequired){
        NSArray *saved=[[NSUserDefaults standardUserDefaults] arrayForKey:@"RBStorytellerPullRequired-v1"];
        self.storytellerPullRequired=[NSMutableSet setWithArray:[saved isKindOfClass:[NSArray class]]?saved:@[]];
    }
    // Position state is keyed by account and book, not by EPUB edition.
    // Persist only the conservative requirement to pull after an uncertain
    // write; never persist an account credential or edition-specific key.
    NSString *pullKey=[[NSArray arrayWithObjects:binding[@"origin"],binding[@"userID"],binding[@"bookUUID"],nil] componentsJoinedByString:@"|"];
    __weak RBReader *weakSelf=self;
    BOOL (^current)(void)=^BOOL{
        RBReader *r=weakSelf;
        if(!r||![r storytellerReaderReady]||r.publication!=publication||![r.readingKey isEqual:key]||
           r.chapterRequestGeneration!=request||r.renderGeneration!=render||r.annotationRequestGeneration!=intent||
           ![[r effectiveRenderOptions] isEqual:options]||![[r storytellerBinding] isEqual:binding])return NO;
        [r recordListeningPosition];
        return [r.positionCoordinator.snapshot isEqual:snapshot]&&
            [publication.publicationIdentity isEqual:RBPublicationFileIdentity(publication.bookPath)];
    };
    RBStorytellerReaderController *controller=[[RBStorytellerReaderController alloc] initWithPublication:publication
        binding:binding snapshot:snapshot options:options worker:self.work account:self.storytellerSession current:current
        sessionChanged:^(RBStorytellerSession *account){[weakSelf replaceStorytellerSession:account];}
        requiresPull:[self.storytellerPullRequired containsObject:pullKey]
        pullRequiredChanged:^(BOOL required){
            RBReader *reader=weakSelf;if(!reader)return;
            if(required)[reader.storytellerPullRequired addObject:pullKey];else [reader.storytellerPullRequired removeObject:pullKey];
            if(reader.storytellerPullRequired.count>128){
                // Bound preference growth. Preserve the active binding first.
                NSMutableArray *values=[[reader.storytellerPullRequired allObjects] mutableCopy];
                [values removeObject:pullKey];
                while(values.count>127){
                    [reader.storytellerPullRequired removeObject:values.lastObject];
                    [values removeLastObject];
                }
            }
            NSUserDefaults *defaults=[NSUserDefaults standardUserDefaults];
            [defaults setObject:[reader.storytellerPullRequired allObjects] forKey:@"RBStorytellerPullRequired-v1"];
            [defaults synchronize];
        }
        apply:^BOOL(NSDictionary *result,NSString *chapter,NSDictionary *rendered,BOOL listening){
            return current()&&[weakSelf applyStorytellerResult:result chapter:chapter rendered:rendered listening:listening expectedSnapshot:snapshot];
        }];
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:controller];
    nav.modalPresentationStyle=UIModalPresentationFormSheet;
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)showContents {
    if(self.busy||!self.chapter||self.playback.state==RBPlaybackLoading)return;
    NSMutableArray *entries=[NSMutableArray array];
    for(NSDictionary *item in self.publication.navigationEntries){
        NSString *path=item[@"chapter"];
        NSUInteger index=[self.publication.chapterPaths indexOfObject:path];
        if(index==NSNotFound)continue;
        NSString *prefix=[@"" stringByPaddingToLength:MIN((NSUInteger)12,[item[@"depth"] unsignedIntegerValue]*2) withString:@" " startingAtIndex:0];
        BOOL timed=[self.publication.cuesByChapter[path] count]>0;
        NSString *detail=[NSString stringWithFormat:@"%@ • Section %lu%@",timed?@"Read along":@"Text only",(unsigned long)index+1,[self.publication.nonlinearChapters containsObject:path]?@" • Supplement":@""];
        [entries addObject:@{@"title":[prefix stringByAppendingString:item[@"title"]],@"detail":detail,@"index":@(index),@"fragment":item[@"fragment"],@"selected":@(index==(NSUInteger)self.chapterIndex)}];
    }
    __weak RBReader *weakSelf=self;
    [self presentSelection:@"Contents" entries:entries action:^(NSDictionary *row){if(row[@"find"]){[weakSelf showRenderedFind];return;}if(row[@"bookmarks"]){[weakSelf showBookmarks:nil];return;}if(row[@"annotations"]){[weakSelf showAnnotations];return;}if(row[@"storyteller"]){[weakSelf showStorytellerSync];return;}[weakSelf navigateToChapter:[row[@"index"] integerValue] fragment:row[@"fragment"]];}];
}
// The last range can finish while the reader is being presented. Check both
// then and on publication, without replacing the open page or its audio source.
- (void)onlineCopySaved:(NSNotification *)event {
    RBRemotePublication *edition=self.publication.online;
    if(!edition||edition.offlinePath||!edition.account.valid||edition.cancelled)return;
    NSString *saved=[[RBTransferManager sharedManager] savedPathForURL:edition.fileURL session:edition.account];
    if(!saved)return;
    dispatch_async(self.catalogWork,^{@autoreleasepool{
        if(![edition adoptVerifiedOfflinePath:saved])return;
        dispatch_async(dispatch_get_main_queue(),^{
            if(self.publication.online!=edition||edition.cancelled||!edition.offlinePath)return;
            // Relaunch the complete edition after a successful handoff. Its
            // verified binding restores this online place on the first open.
            if(!self.isTestLaunch)[NSUserDefaults.standardUserDefaults setObject:saved forKey:@"RBLastPublicationPath"];
            if(self.chapter){[self.publication warmAroundChapter:self.chapterIndex];[self loadVisibleArtwork];}
            if(event&&!self.busy&&!self.presentedViewController){
                self.status.text=@"Saved on this iPad. You can keep reading offline.";
                UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,self.status.text);
            }
        });
    }});
}
// Older local editions keep their own reading and study identities. If a
// digest completes after Read now, offer the verified copy explicitly.
- (NSString *)matchingOlderCopy:(RBRemotePublication *)edition {
    if(!edition.account.valid||edition.offlinePath)return nil;
    RBTransferManager *manager=RBTransferManager.sharedManager;
    NSString *path=[manager catalogPathForURL:edition.fileURL session:edition.account];
    if(!path)return nil;
    NSString *identity=RBPublicationFileIdentity(path);
    NSString *key=[RBLocalLibrary verifiedOnlineKeyForPath:path identity:identity];
    return [edition.readingKey isEqual:key]?path:nil;
}
- (void)saveOnlineEdition:(NSDictionary *)intent {
    RBRemotePublication *edition=self.publication.online;
    if(!edition||intent[@"edition"]!=edition)return;
    if(edition.account&&!edition.account.valid){self.status.text=@"Sign in again from Library to download this book.";return;}
    RBTransferManager *manager=RBTransferManager.sharedManager;
    RBTransferController *queue=[[RBTransferController alloc] initWithImportCompletion:nil];
    if(edition.offlinePath||[manager statusForURL:edition.fileURL session:edition.account]){
        [self presentReaderController:queue];return;
    }
    // A snapshot of More can outlive a disk check. Never turn a tap on a
    // status row into a transfer or a move to a different reading place.
    NSString *saved=[self matchingOlderCopy:edition];
    if(saved){
        if([intent[@"savedPath"] isEqual:saved]&&[RBLocalLibrary containsPath:saved]){
            [self openPublication:saved];return;
        }
        self.status.text=RBL(@"Saved copy available. Choose Open saved copy in More.");
    }else if([manager checkingCopyForURL:edition.fileURL session:edition.account]){
        self.status.text=RBL(@"Checking the saved copy on this iPad. You can read now.");
    }else if([intent[@"allowDownload"] boolValue]){
        [queue enqueueURL:edition.fileURL kind:RBOPDSEPUB title:self.publication.bookTitle session:edition.account];
        self.status.text=queue.navigationItem.prompt?:@"Downloading for offline reading…";
    }else self.status.text=RBL(@"No saved copy is available. Choose Download in More to save this book.");
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,self.status.text);
}
- (void)showMore {
    if(self.busy||self.presentedViewController)return;
    if(!self.chapter){[self showCurrentAudiobook];return;}
    NSMutableArray *entries=[NSMutableArray arrayWithArray:@[
        @{@"title":@"Search this book",@"icon":@"search",@"find":@YES},
        @{@"title":@"Bookmarks",@"icon":@"bookmark",@"bookmarks":@YES},
        @{@"title":@"Notes & highlights",@"icon":@"highlight",@"annotations":@YES},
        @{@"title":RBL(@"Vocabulary & export"),@"icon":@"vocabulary",@"study":@YES},
        @{@"title":RBL(@"Parallel & facing pages"),@"icon":@"parallel",@"parallel":@YES},
        @{@"title":RBL(@"Backup & restore"),@"icon":@"backup",@"backup":@YES}]];
    RBRemotePublication *online=self.publication.online;
    if(online){
        NSString *state=[RBTransferManager.sharedManager statusForURL:online.fileURL session:online.account];
        // The temporary package is never offered to whole-file tools.
        [entries removeObjectsAtIndexes:[entries indexesOfObjectsPassingTest:^BOOL(NSDictionary *entry,NSUInteger i,BOOL *stop){
            return entry[@"parallel"]!=nil||entry[@"backup"]!=nil;
        }]];
        NSString *older=state?nil:[self matchingOlderCopy:online];
        BOOL checking=!state&&!older&&!online.offlinePath&&[RBTransferManager.sharedManager checkingCopyForURL:online.fileURL session:online.account];
        NSString *action=online.offlinePath?@"Saved on this iPad • Downloads":state?@"Downloads":
            older?RBL(@"Open saved copy"):checking?RBL(@"Checking the saved copy…"):@"Download for offline reading";
        NSString *detail=online.offlinePath?@"Available without Wi-Fi":state?state:
            older?RBL(@"Use the reading place already saved on this iPad."):checking?RBL(@"Keep reading while this iPad checks your existing file."):@"Keep reading while this book is saved";
        [entries insertObject:@{@"title":action,@"detail":detail,@"icon":@"download",@"saveOffline":@YES,
            @"edition":online,@"savedPath":older?:@"",@"allowDownload":@(!checking&&!older&&!state&&!online.offlinePath)} atIndex:0];
    }
    RBStandaloneAudioSession *standalone=[RBStandaloneAudioSession sharedSession];
    if(standalone.path.length)[entries insertObject:@{@"title":@"Now playing",@"detail":standalone.title?:@"Audiobook",@"icon":@"play",@"standalone":@YES} atIndex:0];
    if([self hasNarration])[entries addObject:@{@"title":self.captionsMode?@"Return to book pages":@"Read-along captions",@"detail":@"Show the current narrated passage",@"icon":@"caption",@"captions":@YES,@"selected":@(self.captionsMode)}];
    if(!self.captionsMode)[entries addObject:@{@"title":@"Select text",@"detail":@"Or long press a word on the page",@"icon":@"select",@"select":@YES}];
    if(self.resourcesButton.enabled)[entries addObject:@{@"title":@"Links & media",@"detail":@"Notes, illustrations, and tables in this section",@"icon":@"media",@"resources":@YES}];
    [entries addObject:@{@"title":self.fullscreen?@"Exit full screen":@"Full screen",@"icon":self.fullscreen?@"collapse":@"expand",@"fullscreen":@YES}];
    [entries addObject:@{@"title":@"Continuous reading",@"detail":@"Scroll through adjacent sections without page turns",@"icon":@"continuous",@"continuousReading":@YES,@"selected":@([self.typographyOptions[@"continuousReading"] boolValue])}];
    if([self.typographyOptions[@"continuousReading"] boolValue])
        [entries addObject:@{@"title":[self.typographyOptions[@"scrollControlsLeft"] boolValue]?@"Move scroll controls to right":@"Move scroll controls to left",@"detail":@"Keep both screen-step buttons within reach of one thumb",@"icon":@"swap",@"scrollControlsLeft":@YES}];
    if(self.previousButton.enabled)[entries addObject:@{@"title":@"Previous section",@"icon":@"back",@"previous":@YES}];
    if(self.nextButton.enabled)[entries addObject:@{@"title":@"Next section",@"icon":@"forward",@"next":@YES}];
    if([self storytellerBinding])[entries addObject:@{@"title":@"Storyteller sync",@"detail":@"Review shared reading or listening progress",@"icon":@"sync",@"storyteller":@YES}];
    if([self atFinalReadingPage])
        [entries addObject:@{@"title":@"Mark as finished",@"detail":@"Save this last page as your reading place. Listening stays separate.",@"icon":@"finish",@"finish":@YES}];
    [entries addObject:@{@"title":@"Reading help",@"icon":@"help",@"help":@YES}];
    [entries addObject:@{@"title":@"User guide",@"icon":@"guide",@"guide":@YES}];
    __weak RBReader *weakSelf=self;
    [self presentSelection:@"Reading tools" entries:entries action:^(NSDictionary *row){
        RBReader *r=weakSelf;
        if(row[@"saveOffline"])[r saveOnlineEdition:row];
        else if(row[@"standalone"])[r showCurrentAudiobook];
        else if(row[@"guide"])[r presentReaderController:[RBUserGuideController new]];
        else if(row[@"finish"])[r markReadingFinished];
        else if(row[@"find"])[r showRenderedFind];
        else if(row[@"bookmarks"])[r showBookmarks:nil];
        else if(row[@"annotations"])[r showAnnotations];
        else if(row[@"study"]&&r.readingKey&&r.readingStore&&!r.busy)
            [r presentReaderController:[[RBStudyController alloc] initWithStore:r.readingStore book:r.readingKey publication:r.publication options:[r effectiveRenderOptions] worker:r.work]];
        else if(row[@"parallel"]&&r.publication.bookPath&&!r.busy){
            [r savePosition];
            [r presentViewController:[RBPublicationWorkspace controllerForPath:r.publication.bookPath chapter:r.chapterIndex] animated:YES completion:nil];
        }
        else if(row[@"backup"]&&r.readingKey&&r.readingStore&&!r.busy)[r showPersonalBackup];
        else if(row[@"captions"])[r toggleCaptions];
        else if(row[@"select"])[r showSelectableText];
        else if(row[@"resources"])[r showPageResources];
        else if(row[@"fullscreen"])[r toggleFullscreen];
        else if(row[@"continuousReading"]){NSMutableDictionary *options=[r.typographyOptions mutableCopy];options[@"continuousReading"]=@(![options[@"continuousReading"] boolValue]);[r applyTypographyOptions:options];}
        else if(row[@"scrollControlsLeft"]){NSMutableDictionary *options=[r.typographyOptions mutableCopy];options[@"scrollControlsLeft"]=@(![options[@"scrollControlsLeft"] boolValue]);[r applyTypographyOptions:options];}
        else if(row[@"previous"])[r previous];
        else if(row[@"next"])[r next];
        else if(row[@"storyteller"])[r showStorytellerSync];
        else [r presentReaderController:[RBUserGuideController helpForTopic:r.captionsMode?@"audio":@"reading"]];
    }];
}
- (void)navigateToChapter:(NSInteger)index fragment:(NSString *)fragment {
    if(self.busy||index<0||index>=(NSInteger)self.publication.chapterPaths.count)return;
    [self beginManualReading];self.pendingNavFragment=fragment?:@"";
    void (^navigated)(void)=^{
        [self applyPendingNavigation];[self recordReadingPosition];[self savePosition];
        // Fragment navigation only changes the display. No audio state
        // change will arrive to advance a text-only validation.
        if(self.textLibraryTesting&&self.libraryPhase==2)
            dispatch_async(dispatch_get_main_queue(),^{if(self.libraryPhase==2)[self plainBookTestStep];});
    };
    if(index==self.chapterIndex&&self.chapter)navigated();
    else [self displayChapter:index anchor:0 completion:navigated];
}
- (BOOL)applyPendingNavigation {
    if(self.displayLoading||!self.pendingNavFragment)return NO;
    NSString *fragment=self.pendingNavFragment;self.pendingNavFragment=nil;
    NSValue *range=fragment.length?self.chapter[@"ranges"][fragment]:nil;
    if(fragment.length&&!range){
        self.status.text=@"Section anchor is not available in the native rendering";
        return NO;
    }
    self.preservesReflowAnchor=NO;
    if(self.pageMap&&!self.reader.scrollEnabled)
        [self showPage:[self.pageMap pageForTextOffset:range?range.rangeValue.location:0] persist:NO];
    else if(!fragment.length)[self.reader setContentOffset:CGPointMake(-self.reader.contentInset.left,CGRectGetMinY(self.reader.attributedTextContentView.frame)-[self readingInsetsForWidth:self.view.bounds.size.width].top) animated:NO];
    else{
        for(DTCoreTextLayoutLine *line in self.reader.attributedTextContentView.layoutFrame.lines){
            if(NSIntersectionRange(line.stringRange,range.rangeValue).length){
                CGRect rect=[self.reader.attributedTextContentView convertRect:line.frame toView:self.reader];
                [self scrollReaderRectToVisible:rect];break;
            }
        }
    }
    return YES;
}
- (NSDictionary *)effectiveRenderOptions {
    NSMutableDictionary *options=[self.typographyOptions mutableCopy]?:[RBValidatedReadingOptions(nil) mutableCopy];
    CGSize screen=[UIScreen mainScreen].bounds.size;
    CGFloat narrow=MIN(screen.width,screen.height);
    UIEdgeInsets inset=RBReadingMargins(options);
    if(screen.width>=600){CGFloat horizontal=MAX(inset.left,56);inset.left=horizontal;inset.right=horizontal;}
    if([options[@"fullscreen"] boolValue]&&screen.width>=600)inset.bottom=MAX(inset.bottom,32);
    options[@"maximumImageWidth"]=@(MAX(160,narrow-inset.left-inset.right));
    options[@"maximumImageHeight"]=@(MAX(160,narrow-248-inset.top-inset.bottom));
    return options;
}
- (void)scrollReaderRectToVisible:(CGRect)rect {
    if(!self.reader.scrollEnabled){[self.reader scrollRectToVisible:rect animated:NO];return;}
    UIEdgeInsets base=[self readingInsetsForWidth:self.view.bounds.size.width];
    CGFloat y=self.reader.contentOffset.y,top=y+base.top,bottom=y+self.reader.bounds.size.height-base.bottom;
    if(CGRectGetMinY(rect)<top)y=CGRectGetMinY(rect)-base.top;
    else if(CGRectGetMaxY(rect)>bottom)y=CGRectGetMaxY(rect)-self.reader.bounds.size.height+base.bottom;
    CGFloat minimum=-base.top,maximum=MAX(minimum,self.reader.contentSize.height-self.reader.bounds.size.height+base.bottom);
    [self.reader setContentOffset:CGPointMake(-base.left,MAX(minimum,MIN(maximum,y))) animated:NO];
}
- (NSUInteger)visibleTextAnchor {
    if(!self.chapter)return 0;
    NSUInteger anchor=[[self.pageMap pageAtIndex:self.pageIndex][@"start"] unsignedIntegerValue];
    if(self.reader.scrollEnabled){
        CGFloat top=self.reader.contentOffset.y+[self readingInsetsForWidth:self.view.bounds.size.width].top-self.reader.attributedTextContentView.frame.origin.y;
        NSArray *lines=self.reader.attributedTextContentView.layoutFrame.lines;
        NSUInteger index=RBContinuousLineIndex(lines,top);
        if(index!=NSNotFound)anchor=[(DTCoreTextLayoutLine *)lines[index] stringRange].location;
    }
    return MIN(anchor,[self.chapter[@"text"] length]);
}
- (void)applyReadingColors {
    UIColor *background=RBReadingBackground(self.typographyOptions),*foreground=RBReadingForeground(self.typographyOptions);
    self.view.backgroundColor=background;self.reader.backgroundColor=background;self.reader.attributedTextContentView.backgroundColor=background;self.pageMask.backgroundColor=self.pageTopMask.backgroundColor=background;
    for(UILabel *label in @[self.header,self.status,self.emptyTitle])label.textColor=foreground;
    for(UILabel *label in @[self.chapterLabel,self.pageLabel,self.emptyDescription])label.textColor=RBReaderSecondary(self.typographyOptions);
    UIColor *accent=RBReaderAccent(self.typographyOptions);
    self.view.tintColor=accent;[self.playbackControls applyReadingOptions:self.typographyOptions];
#ifdef RB_IOS6
    [self.libraryButton setImage:RBReaderIconForOptions(@"library",24,self.typographyOptions) forState:UIControlStateNormal];
    [self.contentsButton setImage:RBReaderIconForOptions(@"contents",24,self.typographyOptions) forState:UIControlStateNormal];
    [self.moreButton setImage:RBReaderIconForOptions(@"more",24,self.typographyOptions) forState:UIControlStateNormal];
    [self.typographyButton setImage:RBReaderIconForOptions(@"appearance",24,self.typographyOptions) forState:UIControlStateNormal];
    [self.captionsButton setImage:RBReaderIconForOptions(@"caption",24,self.typographyOptions) forState:UIControlStateNormal];
    [self.statusDismissButton setImage:RBReaderIconForOptions(@"close",24,self.typographyOptions) forState:UIControlStateNormal];
#endif
    for(UIButton *button in @[self.libraryButton,self.contentsButton,self.typographyButton,self.moreButton,self.previousPageButton,self.nextPageButton]){
        RBStyleInsetButton(button,RBReaderButtonQuiet,self.typographyOptions);
    }
    [self.captionsView applyReadingOptions:self.typographyOptions];
    self.topDivider.backgroundColor=[RBReaderSeparator(self.typographyOptions) colorWithAlphaComponent:.6];self.footerDivider.backgroundColor=self.topDivider.backgroundColor;
    UIColor *pageControlBackground=[background colorWithAlphaComponent:1];
    RBStyleToggleButton(self.fullscreenButton,self.fullscreen,self.typographyOptions);
    self.emptyLibraryButton.backgroundColor=accent;self.emptyLibraryButton.layer.cornerRadius=10;
    [self.emptyLibraryButton setTitleColor:background forState:UIControlStateNormal];
    for(UIButton *button in @[self.previousPageButton,self.nextPageButton])
        RBStyleInsetButton(button,RBReaderButtonChip,self.typographyOptions);
    BOOL floatingPageCounter=self.fullscreen&&self.view.bounds.size.width>=600;
    self.pageLabel.backgroundColor=floatingPageCounter?pageControlBackground:[UIColor clearColor];
    self.pageLabel.layer.cornerRadius=floatingPageCounter?12:0;self.pageLabel.clipsToBounds=floatingPageCounter;
    self.statusBanner.backgroundColor=background;self.statusBanner.layer.borderWidth=1/[UIScreen mainScreen].scale;self.statusBanner.layer.borderColor=self.topDivider.backgroundColor.CGColor;
    self.loadingIndicator.color=accent;
}
- (void)restoreBookBrightness:(NSNotification *)note {[self clearReaderSelection];[self.brightnessSession restore];}
- (void)applyBookBrightness {
    [self.brightnessSession applyOptions:self.typographyOptions active:self.readingKey.length&&[UIApplication sharedApplication].applicationState==UIApplicationStateActive];
}
- (void)applyDisplayOptions {
    UIEdgeInsets margins=[self readingInsetsForWidth:self.view.bounds.size.width];margins.top+=self.continuousLeadingExtent;
    if(!UIEdgeInsetsEqualToEdgeInsets(self.reader.contentInset,margins))self.reader.contentInset=margins;
    BOOL locked=[self.typographyOptions[@"rotationLocked"] boolValue]&&self.readingKey.length;
    UIInterfaceOrientationMask prior=self.lockedOrientationMask;
    if(!locked)self.lockedOrientationMask=UIInterfaceOrientationMaskAll;
    else if(prior==UIInterfaceOrientationMaskAll||!prior)
        self.lockedOrientationMask=RBReadingOrientationMask(YES,[UIApplication sharedApplication].statusBarOrientation);
    self.fullscreen=[self.typographyOptions[@"fullscreen"] boolValue]&&self.readingKey.length;
    self.captionsMode=[self.typographyOptions[@"captions"] boolValue]&&self.readingKey.length&&[self hasNarration];
    self.fullscreenButton.accessibilityLabel=self.fullscreen?@"Exit full screen":@"Enter full screen";
    self.fullscreenButton.accessibilityValue=self.fullscreen?@"On":@"Off";
    [self.fullscreenButton setImage:RBReaderIconForOptions(self.fullscreen?@"collapse":@"expand",24,self.typographyOptions) forState:UIControlStateNormal];
    RBStyleToggleButton(self.fullscreenButton,self.fullscreen,self.typographyOptions);
    self.fullscreenButton.accessibilityHint=self.fullscreen?@"Restores the library and audio controls.":@"Hides the toolbars. An exit button remains available.";
    self.status.hidden=self.fullscreen;self.status.accessibilityElementsHidden=self.fullscreen;
    if(self.fullscreen)[self dismissStatus];
    [self updateReaderChrome];[self.captionsView applyReadingOptions:self.typographyOptions];
    [self applyBookBrightness];
    [self.view setNeedsLayout];
    if(prior!=UIInterfaceOrientationMaskAll&&self.lockedOrientationMask==UIInterfaceOrientationMaskAll)
        [UIViewController attemptRotationToDeviceOrientation];
}
- (void)persistBookAppearance {
    if(![self isTestLaunch]||self.appearanceTesting)[self.appearanceStore saveOptions:self.typographyOptions forBook:self.readingKey];
}
// Image bytes and layouts are separate jobs. Do not block chapter navigation,
// the audio worker or search while the network catches up with the page.
- (void)applyArtwork:(NSDictionary *)page generation:(NSUInteger)generation
             options:(NSDictionary *)options attempts:(unsigned)remaining {
    if(generation!=self.artworkGeneration||!page||!self.publication.online||self.publication.online.cancelled||
       UIApplication.sharedApplication.applicationState!=UIApplicationStateActive||
       ![[self effectiveRenderOptions] isEqual:options]||
       ![[page[@"text"] string] isEqual:[self.chapter[@"text"] string]]||
       ![page[@"ranges"] isEqual:self.chapter[@"ranges"]]||
       ![page[@"logicalTextByFragment"] isEqual:self.chapter[@"logicalTextByFragment"]])return;
    if(self.reader.dragging||self.reader.decelerating||self.reader.tracking||self.continuousManualMotion||
       self.rotating||self.busy||self.continuousPromoting||self.displayLoading){
        // Finish a gesture before changing the layout. Never reschedule a
        // stale section or keep the controller alive waiting for interaction.
        if(remaining){
            __weak RBReader *weakSelf=self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/4),dispatch_get_main_queue(),^{
                [weakSelf applyArtwork:page generation:generation options:options attempts:remaining-1];
            });
        }
        return;
    }
    // A later batch may already have redrawn the complete chapter while a
    // gesture delayed this callback. Do not regress to older placeholders.
    NSUInteger before=0,after=0;
    for(NSDictionary *image in self.chapter[@"images"])if([image[@"pending"] boolValue])before++;
    for(NSDictionary *image in page[@"images"])if([image[@"pending"] boolValue])after++;
    if(after>=before)return;
    NSUInteger anchor=self.preservesReflowAnchor?self.reflowAnchor:[self visibleTextAnchor];
    self.chapter=page;self.reader.attributedString=page[@"text"];
    [self rebuildPagesAtOffset:anchor];
    if(self.currentID)[self highlight:self.currentID scroll:NO];
    [self refreshPersonalHighlights];[self updatePageAccessibility];
}
- (void)loadVisibleArtwork {
    RBTextAudit *publication=self.publication;
    if(!publication.online||publication.online.cancelled||!self.chapter)return;
    NSUInteger generation=++self.artworkGeneration;
    NSMutableOrderedSet *images=[NSMutableOrderedSet orderedSet];
    for(NSDictionary *image in self.chapter[@"images"])
        if([image[@"pending"] boolValue]&&[image[@"source"] length])[images addObject:image[@"source"]];
    if(!images.count)return;
    NSString *chapter=self.chapterPath;
    NSDictionary *options=[self effectiveRenderOptions];
    dispatch_async(self.artworkWork,^{@autoreleasepool{
        // Two at a time leaves room for an explicit chapter request. Refresh
        // the opening illustrations promptly and batch any remaining layout.
        NSUInteger failures=0,loaded=0;
        for(NSUInteger i=0;i<images.count&&failures<2;i+=2){
            if(generation!=self.artworkGeneration||publication.online.cancelled)return;
            NSUInteger width=MIN((NSUInteger)2,images.count-i);
            __block NSUInteger successes=0;
            dispatch_apply(width,dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^(size_t j){@autoreleasepool{
                if(generation==self.artworkGeneration&&
                   [publication.online materialize:[images objectAtIndex:i+j] inFolder:publication.cache error:nil])
                    @synchronized(images){successes++;}
            }});
            failures=successes?0:failures+1;loaded+=successes;
            if(loaded&&(i==0||i+width==images.count||failures>=2)){
                loaded=0;
                dispatch_async(self.work,^{@autoreleasepool{
                    if(generation!=self.artworkGeneration||publication.online.cancelled)return;
                    NSDictionary *prior=publication.renderOptions;publication.renderOptions=options;
                    NSDictionary *page=[publication renderChapter:chapter error:nil];
                    publication.renderOptions=prior;
                    dispatch_async(dispatch_get_main_queue(),^{
                        if(publication==self.publication&&[self.chapterPath isEqual:chapter])
                            [self applyArtwork:page generation:generation options:options attempts:32];
                    });
                }});
            }
        }
    }});
}
- (void)finishAppearanceChangeAtAnchor:(NSUInteger)anchor {
    self.preservesReflowAnchor=YES;self.reflowAnchor=anchor;
    [self applyDisplayOptions];[self applyReadingColors];
    [self.view layoutIfNeeded];
    [self rebuildPagesAtOffset:anchor];self.preservesReflowAnchor=YES;self.reflowAnchor=anchor;
    if(self.currentID)[self highlight:self.currentID scroll:NO];
    [self persistBookAppearance];[self loadVisibleArtwork];
    [self.progressIndexer startWithOptions:[self effectiveRenderOptions]];
    if(self.lastSavedPosition)[self cacheManualReading:self.lastSavedPosition finished:NO];
    self.status.text=[NSString stringWithFormat:@"%@ • Section %ld of %lu",self.playback.state==RBPlaybackPlaying?@"Reading aloud":@"Ready to read",(long)self.chapterIndex+1,(unsigned long)self.publication.chapterPaths.count];
    [self controls];[self savePosition];[self prefetchIfNeeded];[self refreshContinuousWindow];[self applyPendingAutomaticChapterDisplay];
    UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification,nil);
}
- (void)toggleFullscreen {
    if(self.busy||!self.chapter||self.auditRunning)return;
    NSMutableDictionary *options=[self.typographyOptions mutableCopy];options[@"fullscreen"]=@(!self.fullscreen);
    [self applyTypographyOptions:options];
}
- (void)applyTypographyOptions:(NSDictionary *)options {
    if(self.busy||!self.chapter||self.auditRunning)return;
    NSDictionary *previous=self.typographyOptions,*validated=RBValidatedReadingOptions(options);
    if([previous isEqual:validated])return;
    [self discardPagedWindow];
    NSUInteger anchor=self.preservesReflowAnchor?self.reflowAnchor:[self visibleTextAnchor];
    if(!RBReadingRenderOptionsDiffer(previous,validated)){
        if([previous[@"continuousReading"] boolValue]!=[validated[@"continuousReading"] boolValue])[self discardContinuousWindow];
        BOOL changesViewport=[previous[@"fullscreen"] boolValue]!=[validated[@"fullscreen"] boolValue]||[previous[@"continuousReading"] boolValue]!=[validated[@"continuousReading"] boolValue];
        self.typographyOptions=validated;
        if(changesViewport)[self finishAppearanceChangeAtAnchor:anchor];
        else{[self applyDisplayOptions];[self persistBookAppearance];[self controls];[self savePosition];}
        return;
    }
    NSUInteger generation=++self.renderGeneration;
    RBTextAudit *publication=self.publication;NSString *path=self.chapterPath;
    // Render with the proposed preferences, but commit/persist only on success.
    self.typographyOptions=validated;NSDictionary *renderOptions=[self effectiveRenderOptions];self.typographyOptions=previous;
    self.preparedChapter=nil;self.preparedChapterPath=nil;self.prefetchRequestedFor=nil;
    [self discardContinuousWindow];
    self.typographyRendering=YES;self.busy=YES;self.status.text=@"Updating reading appearance…";[self controls];
    dispatch_async(self.work,^{@autoreleasepool{
        publication.renderOptions=renderOptions;NSError *error=nil;
        NSDictionary *rendered=[publication renderChapter:path error:&error];
        dispatch_async(dispatch_get_main_queue(),^{
            if(self.publication!=publication||self.renderGeneration!=generation||![self.chapterPath isEqual:path])return;
            self.typographyRendering=NO;self.busy=NO;
            if(!rendered||![[rendered[@"text"] string] isEqual:[self.chapter[@"text"] string]]||
               ![(rendered[@"ranges"]?:@{}) isEqual:(self.chapter[@"ranges"]?:@{})]||
               ![(rendered[@"logicalTextByFragment"]?:@{}) isEqual:(self.chapter[@"logicalTextByFragment"]?:@{})]){
                NSDictionary *restored=[self effectiveRenderOptions];dispatch_async(self.work,^{publication.renderOptions=restored;});
                self.status.text=@"The appearance could not be changed. Your current page is retained.";
                [self controls];[self applyPendingAutomaticChapterDisplay];return;
            }
            self.typographyOptions=validated;self.chapter=rendered;self.reader.attributedString=rendered[@"text"];
            [self finishAppearanceChangeAtAnchor:anchor];
        });
    }});
}
- (void)presentReaderController:(UIViewController *)controller {
    if(self.presentedViewController||!controller)return;
    [self clearReaderSelection];self.annotationRequestGeneration++;
    UINavigationController *navigation=[[UINavigationController alloc] initWithRootViewController:controller];
    RBStyleNavigationController(navigation);
    navigation.modalPresentationStyle=UIModalPresentationFormSheet;
    [self presentViewController:navigation animated:YES completion:nil];
}
- (void)showTypography {
    if(self.busy||!self.chapter||self.auditRunning)return;
    __weak RBReader *weakSelf=self;
    RBReadingSettingsController *settings=[[RBReadingSettingsController alloc] initWithOptions:self.typographyOptions defaults:self.appearanceStore.defaultOptions changed:^(NSDictionary *options){[weakSelf applyTypographyOptions:options];}];
    [self presentReaderController:settings];
}
- (void)showSelectableTextAtAnchor:(NSUInteger)anchor {
    if(self.busy||!self.chapter||self.auditRunning||self.presentedViewController)return;
    // The toolbar action selects the first visible word in place. It never
    // opens a duplicate text controller. Saved-note management remains a
    // separate, explicit Contents action.
    NSString *text=self.reader.selectionText;NSRange scope=self.reader.selectionScope;
    NSUInteger end=MIN(text.length,NSMaxRange(scope));
    for(NSUInteger i=MAX(anchor,scope.location);i<end&&i-MAX(anchor,scope.location)<512;i++){
        if([self.reader selectWordAtIndex:i]){[self.reader showSelectionMenu];return;}
    }
    self.status.text=@"Long press a visible word to select it.";
}
- (void)defineReaderTerm:(NSString *)term {
    if(self.busy||self.presentedViewController||!term.length)return;
    if([UIReferenceLibraryViewController dictionaryHasDefinitionForTerm:term]){
        UIReferenceLibraryViewController *definition=[[UIReferenceLibraryViewController alloc] initWithTerm:term];
        definition.modalPresentationStyle=UIModalPresentationFormSheet;
        [self presentViewController:definition animated:YES completion:nil];
    }else{
        // The native dictionary depends on the installed iOS dictionaries.
        // No web lookup or copy of the user's selection is sent anywhere.
        self.status.text=@"No installed dictionary definition for this selection.";
    }
}
- (void)highlightReaderSelection:(NSRange)range quote:(NSString *)quote {
    if(self.busy||self.presentedViewController||!self.readingKey||!self.readingStore)return;
    NSString *text=RBAnnotationText(self.chapter);
    if(!RBAnnotationMatches(text,range,quote))return;
    NSError *error=nil;
    if([self.readingStore addAnnotationForBook:self.readingKey chapter:self.chapterPath text:text range:range quote:quote note:@"" error:&error]){
        self.status.text=@"Highlight saved. Edit its note in Notes & Highlights.";
    }else self.status.text=error.localizedDescription?:@"Could not save highlight.";
}
- (void)presentPassage:(NSString *)text chapter:(NSString *)chapter anchor:(NSUInteger)anchor selection:(NSRange)range {
    RBAnnotatedTextController *controller=[[RBAnnotatedTextController alloc] initWithTitle:@"Select and read text" text:text anchor:anchor options:self.typographyOptions];
    controller.store=self.readingStore;controller.book=self.readingKey;controller.chapter=chapter;
    controller.openingSelection=range;
    [self presentReaderController:controller];
}
- (void)openAnnotationRecord:(NSDictionary *)record {
    if(self.busy||self.auditRunning||!self.readingKey)return;
    RBTextAudit *publication=self.publication;
    NSString *book=[self.readingKey copy],*path=record[@"chapter"];
    NSRange range=RBStoredAnnotationRange(record);
    NSUInteger generation=self.chapterRequestGeneration,render=self.renderGeneration,request=++self.annotationRequestGeneration;
    NSDictionary *options=[[self effectiveRenderOptions] copy];
    __weak RBReader *weakSelf=self;
    void (^open)(NSDictionary *)=^(NSDictionary *chapter){
        RBReader *current=weakSelf;
        if(!current||current.publication!=publication||current.chapterRequestGeneration!=generation||
           current.renderGeneration!=render||current.annotationRequestGeneration!=request||current.busy||current.auditRunning||
           current.presentedViewController||![book isEqual:current.readingKey]||![options isEqual:[current effectiveRenderOptions]])return;
        NSString *text=RBAnnotationText(chapter);
        if(![RBAnnotationFingerprint(text) isEqual:record[@"fingerprint"]]||!RBAnnotationMatches(text,range,record[@"quote"])){
            UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Saved passage unavailable"
                message:@"The chapter could not be loaded or no longer matches the saved text. Your highlight and note are still kept in Notes & Highlights."
                preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
            [current presentViewController:alert animated:YES completion:nil];return;
        }
        [current beginManualReading];[current savePosition];
        [current presentPassage:text chapter:path anchor:range.location selection:range];
    };
    if([path isEqual:self.chapterPath]){open(self.chapter);return;}
    if(![publication.chapterPaths containsObject:path]){open(nil);return;}
    dispatch_async(self.work,^{@autoreleasepool{
        NSDictionary *previousOptions=publication.renderOptions;
        publication.renderOptions=options;
        NSDictionary *chapter=[publication renderChapter:path error:nil];
        publication.renderOptions=previousOptions;
        dispatch_async(dispatch_get_main_queue(),^{open(chapter);});
    }});
}
- (void)showAnnotations {
    if(self.busy||!self.chapter||self.auditRunning||!self.readingKey)return;
    self.annotationRequestGeneration++;
    RBAnnotationListController *list=[RBAnnotationListController new];
    list.store=self.readingStore;list.book=self.readingKey;list.bookTitle=self.publication.bookTitle;
    RBTextAudit *publication=self.publication;
    NSString *book=[self.readingKey copy];
    __weak RBReader *weakSelf=self;
    list.openPassage=^(NSDictionary *record){
        RBReader *reader=weakSelf;
        if(!reader||reader.publication!=publication||![book isEqual:reader.readingKey])return;
        [reader openAnnotationRecord:record];
    };
    [self presentReaderController:list];
}
- (void)showSelectableText {[self showSelectableTextAtAnchor:[self visibleTextAnchor]];}
- (void)selectPassage:(UILongPressGestureRecognizer *)gesture {
    if(self.busy||self.auditRunning||self.presentedViewController)return;
    CGPoint point=[gesture locationInView:self.reader];
    if(gesture.state==UIGestureRecognizerStateBegan){
        [self clearReaderSelection];[self.reader selectWordAtPoint:point];
    }else if(gesture.state==UIGestureRecognizerStateChanged)[self.reader extendSelectionToPoint:point];
    else if(gesture.state==UIGestureRecognizerStateEnded)[self.reader showSelectionMenu];
    else if(gesture.state==UIGestureRecognizerStateCancelled||gesture.state==UIGestureRecognizerStateFailed)[self clearReaderSelection];
}
- (void)showReaderImage:(NSDictionary *)item {
    if(self.busy)return;
    [self beginManualReading];[self savePosition];
    NSString *path=item[@"previewPath"]?:item[@"path"];UIImage *image=path?[UIImage imageWithContentsOfFile:path]:nil;
    if(image){
        [self presentReaderController:[[RBReaderImageController alloc] initWithImage:image description:item[@"alt"]?:@"Illustration" options:self.typographyOptions]];
    }else{
        NSString *description=[NSString stringWithFormat:@"This image is not available in the native reader.\n\n%@",item[@"alt"]?:@"The publication supplies no image description."];
        [self presentReaderController:[[RBReaderTextController alloc] initWithTitle:@"Image description" text:description anchor:0 options:self.typographyOptions]];
    }
}
- (void)showReaderTable:(NSDictionary *)table {
    if(self.busy)return;
    [self beginManualReading];[self savePosition];
    [self presentReaderController:[[RBReaderTableController alloc] initWithTable:table options:self.typographyOptions]];
}
- (void)openReaderLink:(NSDictionary *)item {
    if(self.busy||!item)return;
    if([item[@"external"] boolValue]){
        NSURL *url=[NSURL URLWithString:item[@"url"]?:item[@"href"]];
        NSString *scheme=url.scheme.lowercaseString;
        UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"External link" message:url.absoluteString?:@"This link is not available." preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        if([scheme isEqual:@"http"]||[scheme isEqual:@"https"])
            [alert addAction:[UIAlertAction actionWithTitle:@"Open in Safari" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){[[UIApplication sharedApplication] openURL:url];}]];
        [self presentViewController:alert animated:YES completion:nil];return;
    }
    NSString *chapter=item[@"chapter"],*fragment=item[@"fragment"];
    if([item[@"footnote"] boolValue]&&fragment.length){
        [self beginManualReading];[self savePosition];self.busy=YES;[self controls];
        RBTextAudit *publication=self.publication;
        dispatch_async(self.work,^{@autoreleasepool{
            NSError *error=nil;NSDictionary *note=[publication footnoteForChapter:chapter fragment:fragment error:&error];
            dispatch_async(dispatch_get_main_queue(),^{
                if(self.publication!=publication)return;
                self.busy=NO;[self controls];
                if(note)[self presentReaderController:[[RBReaderTextController alloc] initWithTitle:note[@"title"]?:@"Footnote" text:note[@"text"] anchor:0 options:self.typographyOptions]];
                else self.status.text=@"This note is not available in the publication.";
            });
        }});return;
    }
    NSUInteger index=[self.publication.chapterPaths indexOfObject:chapter];
    if(index!=NSNotFound)[self navigateToChapter:(NSInteger)index fragment:fragment];
    else self.status.text=@"This link does not lead to a readable section.";
}
- (void)showPageResources {
    if(self.busy||!self.chapter)return;
    NSMutableArray *entries=[NSMutableArray array];
    for(NSDictionary *item in self.chapter[@"links"])
        [entries addObject:@{@"title":item[@"title"]?:@"Link",@"detail":[item[@"footnote"] boolValue]?@"Footnote":[item[@"external"] boolValue]?@"External link":@"Section link",@"kind":@"link",@"item":item}];
    for(NSDictionary *item in self.chapter[@"images"])
        [entries addObject:@{@"title":[item[@"alt"] length]?item[@"alt"]:@"Illustration",@"detail":@"Image • open to enlarge",@"kind":@"image",@"item":item}];
    for(NSDictionary *item in self.chapter[@"tables"])
        [entries addObject:@{@"title":item[@"title"]?:@"Table",@"detail":@"Table • read by row and column",@"kind":@"table",@"item":item}];
    if(!entries.count){self.status.text=@"This section has no links, images or tables.";return;}
    __weak RBReader *weakSelf=self;
    [self presentSelection:@"Section links & media" entries:entries action:^(NSDictionary *row){
        if([row[@"kind"] isEqual:@"link"])[weakSelf openReaderLink:row[@"item"]];
        else if([row[@"kind"] isEqual:@"image"])[weakSelf showReaderImage:row[@"item"]];
        else [weakSelf showReaderTable:row[@"item"]];
    }];
}
- (NSDictionary *)readerLinkForURL:(NSURL *)url {
    for(NSDictionary *item in self.chapter[@"links"]){
        NSURL *candidate=[NSURL URLWithString:item[@"url"]?:item[@"href"]];
        if([candidate.absoluteString isEqual:url.absoluteString]||
           (candidate.isFileURL&&url.isFileURL&&[candidate.path.stringByStandardizingPath isEqual:url.path.stringByStandardizingPath]&&[(candidate.fragment?:@"") isEqual:(url.fragment?:@"")]))return item;
    }
    return nil;
}
- (UIView *)attributedTextContentView:(DTAttributedTextContentView *)contentView viewForLink:(NSURL *)url identifier:(NSString *)identifier frame:(CGRect)frame {
    DTLinkButton *button=[[DTLinkButton alloc] initWithFrame:frame];button.URL=url;button.GUID=identifier;
    button.minimumHitSize=CGSizeMake(44,44);button.backgroundColor=[UIColor clearColor];
    NSDictionary *item=[self readerLinkForURL:url];button.accessibilityLabel=item[@"title"]?:@"Link";button.accessibilityTraits=UIAccessibilityTraitLink;
    [button addTarget:self action:@selector(readerLinkPressed:) forControlEvents:UIControlEventTouchUpInside];return button;
}
- (void)readerLinkPressed:(DTLinkButton *)button {
    NSDictionary *item=[self readerLinkForURL:button.URL];
    if(item)[self openReaderLink:item];
    else self.status.text=@"This link is not available in the publication.";
}
- (void)updatePageAccessibility {
    NSString *text=self.chapter[@"selectableText"]?:[self.chapter[@"text"] string];
    if(!text.length){self.reader.readingAccessibilityElements=@[];return;}
    NSUInteger start=[self visibleTextAnchor],end=text.length;
    NSDictionary *page=[self.pageMap pageAtIndex:self.pageIndex];
    if(!self.reader.scrollEnabled)end=MIN(text.length,[page[@"end"] unsignedIntegerValue]);
    else {
        CGFloat bottom=self.reader.contentOffset.y+self.reader.bounds.size.height-self.reader.contentInset.bottom-self.reader.attributedTextContentView.frame.origin.y;
        for(DTCoreTextLayoutLine *line in self.reader.attributedTextContentView.layoutFrame.lines)
            if(CGRectGetMaxY(line.frame)>=bottom){end=MIN(text.length,NSMaxRange(line.stringRange));break;}
    }
    if(end<start)end=start;
    NSMutableArray *elements=[NSMutableArray array];
    DTAttributedTextContentView *view=self.reader.attributedTextContentView;
    [text enumerateSubstringsInRange:NSMakeRange(start,end-start) options:NSStringEnumerationByParagraphs usingBlock:^(NSString *substring,NSRange range,NSRange enclosingRange,BOOL *stop){
        if(elements.count>=128){*stop=YES;return;}
        NSString *label=[substring stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if(!label.length)return;
        label=[label stringByReplacingOccurrencesOfString:@"\uFFFC" withString:@"Image. Description is available under Links and media."];
        CGRect rect=CGRectNull;
        for(DTCoreTextLayoutLine *line in view.layoutFrame.lines)
            if(NSIntersectionRange(line.stringRange,range).length)rect=CGRectUnion(rect,line.frame);
        if(CGRectIsNull(rect))return;
        CGRect visible=CGRectIntersection([view convertRect:rect toView:self.reader],self.reader.bounds);
        if(CGRectIsNull(visible)||CGRectIsEmpty(visible))return;
        RBReadingParagraphElement *element=[[RBReadingParagraphElement alloc] initWithAccessibilityContainer:self.reader];
        element.accessibilityLabel=label;element.accessibilityTraits=UIAccessibilityTraitStaticText;
        element.accessibilityFrame=UIAccessibilityConvertFrameToScreenCoordinates(visible,self.reader);
#ifndef RB_IOS6
        element.accessibilityCustomActions=self.reader.accessibilityCustomActions;
        for(NSDictionary *cue in self.chapter[@"cues"]){
            NSValue *mapped=self.chapter[@"ranges"][cue[@"fragment"]];
            if(mapped&&NSIntersectionRange(mapped.rangeValue,range).length){
                NSUInteger target=MAX(mapped.rangeValue.location,range.location);NSString *chapterPath=[self.chapterPath copy];
                __weak RBReader *weakSelf=self;
                element.playFromHere=^BOOL{RBReader *r=weakSelf;if(!r||r.busy||![r.chapterPath isEqual:chapterPath])return NO;[r.hardwareObserver recordAccessibilityAction:@"Play narration from here" target:chapterPath];[r playFromTextIndex:target];return YES;};
                element.accessibilityCustomActions=[self.reader.accessibilityCustomActions arrayByAddingObject:[element narrationAction]];break;
            }
        }
#endif
        [elements addObject:element];
    }];
    self.reader.readingAccessibilityElements=elements;self.reader.accessibilityValue=self.pageLabel.text;
}
#ifndef RB_IOS6
- (BOOL)accessibleNextPage:(UIAccessibilityCustomAction *)action {[self.hardwareObserver recordAccessibilityAction:self.reader.scrollEnabled?@"Next screen":@"Next page" target:self.chapterPath];BOOL available=self.nextPageButton.enabled;[self nextPage];return available;}
- (BOOL)accessiblePreviousPage:(UIAccessibilityCustomAction *)action {[self.hardwareObserver recordAccessibilityAction:self.reader.scrollEnabled?@"Previous screen":@"Previous page" target:self.chapterPath];BOOL available=self.previousPageButton.enabled;[self previousPage];return available;}
- (BOOL)accessibleSelectText:(UIAccessibilityCustomAction *)action {[self.hardwareObserver recordAccessibilityAction:@"Select text" target:self.chapterPath];if(self.busy)return NO;[self showSelectableText];return YES;}
- (BOOL)accessibleResources:(UIAccessibilityCustomAction *)action {[self.hardwareObserver recordAccessibilityAction:@"Links and media" target:self.chapterPath];if(self.busy)return NO;[self showPageResources];return YES;}
#endif
- (BOOL)continuousWindowEnabled {
    return self.chapter&&self.reader.scrollEnabled&&[self.typographyOptions[@"continuousReading"] boolValue]&&!self.captionsMode&&!self.busy&&!self.auditRunning&&[UIApplication sharedApplication].applicationState==UIApplicationStateActive;
}
- (NSInteger)continuousAdjacentIndexForward:(BOOL)forward {
    NSInteger index=self.chapterIndex+(forward?1:-1),count=(NSInteger)self.publication.chapterPaths.count;
    while(index>=0&&index<count&&[self.publication.nonlinearChapters containsObject:self.publication.chapterPaths[index]])index+=(forward?1:-1);
    return index>=0&&index<count?index:NSNotFound;
}
- (CGFloat)continuousNaturalEnd {
    return CGRectGetMaxY(self.reader.attributedTextContentView.frame);
}
- (void)clearContinuousStrips {
    if(!self.continuousPrevious&&!self.continuousNext&&!self.continuousLoadingLabel&&!self.continuousLeadingExtent&&!self.reader.continuationTrailingEnd&&!self.reader.minimumContinuousContentHeight)return;
    BOOL wasUpdating=self.continuousUpdating;self.continuousUpdating=YES;
    CGPoint offset=self.reader.contentOffset;
    [self.continuousPrevious removeFromSuperview];[self.continuousNext removeFromSuperview];[self.continuousLoadingLabel removeFromSuperview];
    self.continuousPrevious=nil;self.continuousNext=nil;self.continuousLoadingLabel=nil;
    self.continuousLeadingExtent=0;self.reader.continuationTrailingEnd=0;self.reader.minimumContinuousContentHeight=0;
    UIEdgeInsets margins=[self readingInsetsForWidth:self.view.bounds.size.width];
    if(!UIEdgeInsetsEqualToEdgeInsets(margins,self.reader.contentInset))self.reader.contentInset=margins;
    if(self.chapter){CGSize size=self.reader.contentSize;size.height=MAX(0,[self continuousNaturalEnd]);self.reader.contentSize=size;}
    if(self.reader.scrollEnabled){
        CGFloat min=-margins.top,max=MAX(min,self.reader.contentSize.height-self.reader.bounds.size.height+margins.bottom);
        [self.reader setContentOffset:CGPointMake(-margins.left,MAX(min,MIN(max,offset.y))) animated:NO];
    }
    self.continuousUpdating=wasUpdating;
}
- (void)discardContinuousWindow {
    self.continuousGeneration++;
    [self.continuousPrepared removeAllObjects];[self.continuousRequests removeAllObjects];
    [self clearContinuousStrips];
}
- (RBContinuousStrip *)makeContinuousStrip:(NSDictionary *)chapter index:(NSInteger)index previous:(BOOL)previous {
    NSAttributedString *text=chapter[@"text"];CGFloat width=self.reader.attributedTextContentView.frame.size.width;
    if(!text.length||width<80)return nil;
    RBContinuousStrip *strip=[RBContinuousStrip new];strip.chapter=chapter;strip.chapterIndex=index;
    strip.chapterPath=self.publication.chapterPaths[index];strip.userInteractionEnabled=NO;strip.accessibilityElementsHidden=YES;
    strip.backgroundColor=RBReadingBackground(self.typographyOptions);
    strip.text=[[RBContinuousTextContent alloc] initWithFrame:CGRectMake(0,0,width,1)];
    strip.text.backgroundColor=strip.backgroundColor;strip.text.edgeInsets=UIEdgeInsetsZero;
    strip.text.shouldDrawImages=YES;strip.text.shouldDrawLinks=YES;
    strip.text.attributedString=text;
    CGSize natural=[strip.text intrinsicContentSize];NSArray *lines=strip.text.layoutFrame.lines;
    if(!lines.count||!isfinite(natural.height)||natural.height<=0)return nil;
    CGFloat fullHeight=ceil(natural.height),limit=MAX(240,self.reader.bounds.size.height*2.5);
    CGFloat start=0,end=fullHeight;
    if(fullHeight>limit){
        NSUInteger lineIndex=RBContinuousLineIndex(lines,previous?fullHeight-limit:limit);
        DTCoreTextLayoutLine *line=lines[lineIndex];
        if(previous)start=MAX(0,floor(MIN(CGRectGetMinY(line.frame),CGRectGetMinY(RBPageLineInkBounds(line)))));
        else end=MIN(fullHeight,ceil(MAX(CGRectGetMaxY(line.frame),CGRectGetMaxY(RBPageLineInkBounds(line)))));
    }
    strip.sliceStart=start;strip.sliceEnd=end;
    CGFloat height=end-start,divider=48,sectionStart=CGRectGetMinY(self.reader.attributedTextContentView.frame),sectionEnd=[self continuousNaturalEnd];
    CGFloat y=previous?sectionStart-height-divider:sectionEnd;
    strip.frame=CGRectMake(self.reader.attributedTextContentView.frame.origin.x,y,width,height+divider);
    strip.clip=[[UIView alloc] initWithFrame:CGRectMake(0,previous?0:divider,width,height)];strip.clip.clipsToBounds=YES;
    strip.text.frame=CGRectMake(0,-start,width,fullHeight);
    strip.textOriginY=y+(previous?0:divider)-start;
    [strip.clip addSubview:strip.text];[strip addSubview:strip.clip];
    CGFloat headerY=previous?height:0;
    strip.rule=[[UIView alloc] initWithFrame:CGRectMake(0,headerY+9,width,1/[UIScreen mainScreen].scale)];strip.rule.backgroundColor=RBReaderSeparator(self.typographyOptions);
    [strip addSubview:strip.rule];
    strip.title=[[UILabel alloc] initWithFrame:CGRectMake(0,headerY+16,width,24)];strip.title.backgroundColor=[UIColor clearColor];
    NSString *titlePath=previous?self.chapterPath:strip.chapterPath;
    strip.title.text=self.publication.chapterTitles[titlePath]?:[NSString stringWithFormat:@"Section %ld",(long)(previous?self.chapterIndex+1:index+1)];
    strip.title.textColor=RBReaderSecondary(self.typographyOptions);strip.title.font=[UIFont systemFontOfSize:13];strip.title.textAlignment=NSTextAlignmentCenter;
    strip.title.lineBreakMode=NSLineBreakByTruncatingTail;[strip addSubview:strip.title];
    return strip;
}
- (void)attachContinuousStrip:(NSDictionary *)chapter index:(NSInteger)index previous:(BOOL)previous {
    if(![self continuousWindowEnabled]||self.continuousUpdating)return;
    if(previous?self.continuousPrevious!=nil:self.continuousNext!=nil)return;
    RBContinuousStrip *strip=[self makeContinuousStrip:chapter index:index previous:previous];if(!strip)return;
    self.continuousUpdating=YES;CGPoint offset=self.reader.contentOffset;
    [self.reader insertSubview:strip belowSubview:self.pageTopMask];
    if(previous){
        self.continuousPrevious=strip;self.continuousLeadingExtent=MAX(0,-CGRectGetMinY(strip.frame));
        UIEdgeInsets inset=[self readingInsetsForWidth:self.view.bounds.size.width];inset.top+=self.continuousLeadingExtent;
        self.reader.contentInset=inset;
    }else{
        self.continuousNext=strip;
        [self.continuousLoadingLabel removeFromSuperview];self.continuousLoadingLabel=nil;
        UIEdgeInsets base=[self readingInsetsForWidth:self.view.bounds.size.width];
        // A short final section must still be able to reach the reading
        // origin, otherwise the viewport can never promote that section.
        self.reader.continuationTrailingEnd=MAX(CGRectGetMaxY(strip.frame),strip.textOriginY+self.reader.bounds.size.height-base.top-base.bottom);
        CGSize size=self.reader.contentSize;size.height=self.reader.continuationTrailingEnd;self.reader.contentSize=size;
    }
    // Changing a UIScrollView inset can shift the offset. Restore the exact
    // position rather than moving the reading line when prefetch completes.
    if(fabs(self.reader.contentOffset.y-offset.y)>.01||fabs(self.reader.contentOffset.x-offset.x)>.01)
        [self.reader setContentOffset:offset animated:NO];
    strip.attachmentOffsetDelta=fabs(self.reader.contentOffset.y-offset.y);
    self.continuousUpdating=NO;
}
- (void)requestContinuousNeighbor:(NSInteger)index previous:(BOOL)previous {
    if(![self continuousWindowEnabled]||index<0||index>=(NSInteger)self.publication.chapterPaths.count)return;
    NSString *path=self.publication.chapterPaths[index];
    if(!self.continuousPrepared)self.continuousPrepared=[NSMutableDictionary dictionary];
    if(!self.continuousRequests)self.continuousRequests=[NSMutableSet set];
    NSDictionary *prepared=self.continuousPrepared[path];
    if(!prepared&&[self.preparedChapterPath isEqual:path])prepared=self.preparedChapter;
    if(prepared){self.continuousPrepared[path]=prepared;[self attachContinuousStrip:prepared index:index previous:previous];return;}
    if([self.continuousRequests containsObject:path])return;
    [self.continuousRequests addObject:path];
    if(!previous&&!self.continuousNext){
        UILabel *label=[UILabel new];label.backgroundColor=[UIColor clearColor];label.font=[UIFont systemFontOfSize:13];label.textColor=RBReaderSecondary(self.typographyOptions);
        label.text=@"Preparing next section...";label.textAlignment=NSTextAlignmentCenter;label.accessibilityElementsHidden=YES;
        label.frame=CGRectMake(0,[self continuousNaturalEnd]+8,self.reader.attributedTextContentView.frame.size.width,36);
        self.continuousLoadingLabel=label;[self.reader addSubview:label];
        self.reader.continuationTrailingEnd=CGRectGetMaxY(label.frame)+8;
        CGSize size=self.reader.contentSize;size.height=MAX(size.height,self.reader.continuationTrailingEnd);self.reader.contentSize=size;
    }
    RBTextAudit *publication=self.publication;NSUInteger generation=self.continuousGeneration;
    NSDictionary *options=[self effectiveRenderOptions];__weak RBReader *weakSelf=self;
    dispatch_async(self.work,^{@autoreleasepool{
        publication.renderOptions=options;NSDictionary *rendered=[publication renderChapter:path error:nil];
        dispatch_async(dispatch_get_main_queue(),^{
            RBReader *r=weakSelf;
            if(!r||r.publication!=publication||r.continuousGeneration!=generation)return;
            if(index!=[r continuousAdjacentIndexForward:!previous])return;
            if(rendered){
                [r.continuousRequests removeObject:path];
                r.continuousPrepared[path]=rendered;
                [r attachContinuousStrip:rendered index:index previous:previous];
            }else{
                // Retain a failed request until explicit navigation/reflow
                // invalidates it. Scrolling must not spin on a damaged file.
                if(!previous)r.continuousLoadingLabel.text=@"Next section unavailable. Use the down button to retry.";
            }
        });
    }});
}
- (void)refreshContinuousWindow {
    if(![self continuousWindowEnabled]||self.continuousUpdating)return;
    CGFloat top=self.reader.contentOffset.y+[self readingInsetsForWidth:self.view.bounds.size.width].top;
    CGFloat height=self.reader.bounds.size.height;
    NSInteger previous=[self continuousAdjacentIndexForward:NO],next=[self continuousAdjacentIndexForward:YES];
    if(previous!=NSNotFound&&(top<height*2||self.continuousPrepared[self.publication.chapterPaths[previous]]))
        [self requestContinuousNeighbor:previous previous:YES];
    if(next!=NSNotFound&&([self continuousNaturalEnd]-top<height*3.5||self.continuousPrepared[self.publication.chapterPaths[next]]))
        [self requestContinuousNeighbor:next previous:NO];
}
- (BOOL)commitContinuousBoundaryIfNeeded {
    if(![self continuousWindowEnabled]||self.continuousUpdating||self.continuousPromoting||self.positionCoordinator.followsPlayback)return NO;
    CGFloat topMargin=[self readingInsetsForWidth:self.view.bounds.size.width].top;
    CGFloat oldOffset=self.reader.contentOffset.y,top=oldOffset+topMargin;
    RBContinuousStrip *strip=nil;
    if(self.continuousNext&&top>=self.continuousNext.textOriginY-.5)strip=self.continuousNext;
    else if(self.continuousPrevious&&top<CGRectGetMinY(self.reader.attributedTextContentView.frame)-48.5)strip=self.continuousPrevious;
    if(!strip)return NO;
    self.continuousPromoting=YES;
    NSString *oldPath=self.chapterPath;NSDictionary *oldChapter=self.chapter;
    CGFloat target=oldOffset-strip.textOriginY;
    NSArray *lines=strip.text.layoutFrame.lines;
    NSUInteger lineIndex=RBContinuousLineIndex(lines,target+topMargin);
    NSUInteger anchor=lineIndex==NSNotFound?0:[(DTCoreTextLayoutLine *)lines[lineIndex] stringRange].location;
    NSDictionary *chapter=strip.chapter;NSString *path=strip.chapterPath;NSInteger index=strip.chapterIndex;
    [self clearReaderSelection];[self cancelAutomaticChapterDisplay];self.chapterRequestGeneration++;self.annotationRequestGeneration++;
    [self discardContinuousWindow];
    if(!self.continuousPrepared)self.continuousPrepared=[NSMutableDictionary dictionary];
    self.continuousPrepared[oldPath]=oldChapter;
    self.chapterIndex=index;self.chapterPath=path;self.chapter=chapter;self.currentID=nil;self.geometryCount=0;
    for(CALayer *layer in self.highlightLayers)[layer removeFromSuperlayer];[self.highlightLayers removeAllObjects];
    self.reader.attributedString=chapter[@"text"];[self.reader layoutIfNeeded];[self.reader.attributedTextContentView layoutIfNeeded];
    [self rebuildPagesAtOffset:anchor];
    // Attach the preceding or following original section immediately so the
    // same text remains under the viewport after changing chapter coordinates.
    [self refreshContinuousWindow];
    CGFloat minimum=-self.reader.contentInset.top,maximum=MAX(minimum,self.reader.contentSize.height-self.reader.bounds.size.height+self.reader.contentInset.bottom);
    self.continuousUpdating=YES;
    [self.reader setContentOffset:CGPointMake(-self.reader.contentInset.left,MAX(minimum,MIN(maximum,target))) animated:NO];
    self.continuousUpdating=NO;self.preservesReflowAnchor=NO;
    if([path isEqual:self.listeningChapterPath]&&self.playback.cueIndex<self.listeningCues.count)[self highlight:self.listeningCues[self.playback.cueIndex][@"fragment"] scroll:NO];
    [self updateContinuousNavigation];[self refreshPersonalHighlights];[self updatePageAccessibility];[self controls];
    [self recordReadingPosition];[self savePosition];
    [self.publication warmAroundChapter:index];[self loadVisibleArtwork];
    self.continuousPromoting=NO;
    UIAccessibilityPostNotification(UIAccessibilityPageScrolledNotification,self.pageLabel.accessibilityValue);
    return YES;
}
- (void)finishContinuousMovement {
    self.continuousManualMotion=NO;
    if(self.reader.scrollEnabled){[self commitContinuousBoundaryIfNeeded];[self refreshContinuousWindow];}
    [self recordReadingPosition];[self updatePageAccessibility];[self savePosition];[self controls];
}
- (void)updateContinuousNavigation {
    if(!self.reader.scrollEnabled||!self.chapter)return;
    NSUInteger anchor=[self visibleTextAnchor];
    if(self.pageMap.pages.count)self.pageIndex=[self.pageMap pageForTextOffset:anchor];
    BOOL continuous=[self.typographyOptions[@"continuousReading"] boolValue];
    self.pageLabel.text=continuous?[NSString stringWithFormat:@"Continuous • %ld of %lu",(long)self.chapterIndex+1,(unsigned long)self.publication.chapterPaths.count]:@"Continuous scrolling";
    self.pageLabel.accessibilityLabel=continuous?@"Continuous reading position":@"Continuous scrolling required by this layout";
    self.pageLabel.accessibilityValue=[NSString stringWithFormat:@"Section %ld of %lu",(long)self.chapterIndex+1,(unsigned long)self.publication.chapterPaths.count];
    CGFloat minimum=-self.reader.contentInset.top;
    CGFloat maximum=MAX(minimum,self.reader.contentSize.height-self.reader.bounds.size.height+self.reader.contentInset.bottom);
    CGFloat offset=self.reader.contentOffset.y;BOOL available=!self.busy&&!self.auditRunning;
    BOOL hasPrevious=continuous?[self continuousAdjacentIndexForward:NO]!=NSNotFound:self.chapterIndex>0;
    BOOL hasNext=continuous?[self continuousAdjacentIndexForward:YES]!=NSNotFound:self.chapterIndex+1<(NSInteger)self.publication.chapterPaths.count;
    self.previousPageButton.enabled=available&&(offset>minimum+1||hasPrevious);
    self.nextPageButton.enabled=available&&(offset<maximum-1||hasNext);
    self.previousPageButton.accessibilityLabel=@"Previous screen";self.previousPageButton.accessibilityHint=@"Moves up approximately one screen of continuous text.";self.nextPageButton.accessibilityLabel=@"Next screen";self.nextPageButton.accessibilityHint=@"Moves down approximately one screen of continuous text.";
    self.reader.accessibilityValue=self.pageLabel.text;
}
- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if(scrollView!=self.reader||!self.reader.scrollEnabled||self.continuousUpdating)return;
    [self updateContinuousNavigation];[self refreshContinuousWindow];
    if(self.annotationRefreshQueued)return;
    self.annotationRefreshQueued=YES;
    __weak RBReader *weakSelf=self;
    dispatch_async(dispatch_get_main_queue(),^{weakSelf.annotationRefreshQueued=NO;[weakSelf refreshPersonalHighlights];});
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {if(scrollView==self.reader)[self finishContinuousMovement];}
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {if(scrollView==self.reader){self.preservesReflowAnchor=NO;self.continuousManualMotion=YES;[self beginManualReading];}}
- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {if(scrollView==self.reader&&!decelerate)[self finishContinuousMovement];}
- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scrollView {if(scrollView==self.reader)[self finishContinuousMovement];}
- (void)startReaderUIValidationIfNeeded {
    if(self.listeningTesting&&!self.listeningTestStarted&&!self.busy&&self.chapter&&self.playback.state==RBPlaybackPaused){
        self.listeningTestStarted=YES;dispatch_async(dispatch_get_main_queue(),^{RBRunListeningValidation(self,self.listeningBackgroundTesting);});
    }
    if(self.appearanceTesting&&!self.appearanceTestStarted&&!self.busy&&self.chapter){
        self.appearanceTestStarted=YES;dispatch_async(dispatch_get_main_queue(),^{RBRunAppearanceValidation(self);});
    }
    if(self.p0Testing&&!self.p0TestStarted&&!self.busy&&self.chapter&&self.playback.state==RBPlaybackPaused){
        self.p0TestStarted=YES;dispatch_async(dispatch_get_main_queue(),^{RBRunP0ReaderValidation(self);});
    }
    if(self.speedTesting&&!self.speedTestStarted&&!self.busy&&self.chapter&&self.playback.state==RBPlaybackPaused){
        self.speedTestStarted=YES;dispatch_async(dispatch_get_main_queue(),^{[self.playback stop];[self.media clear];RBRunSpeedValidation(self);});
    }
    if(self.backgroundFallbackTesting&&!self.backgroundFallbackTestStarted&&!self.busy&&self.chapter&&self.playback.state==RBPlaybackPaused){
        self.backgroundFallbackTestStarted=YES;
        dispatch_async(dispatch_get_main_queue(),^{RBRunBackgroundFallbackValidation(self);});
    }
    if(self.realInterruptionTesting&&!self.realInterruptionTestStarted&&!self.busy&&self.chapter&&self.playback.state==RBPlaybackPaused){
        self.realInterruptionTestStarted=YES;dispatch_async(dispatch_get_main_queue(),^{RBRunRealInterruptionValidation(self);});
    }
    if(!self.readerUITesting||self.readerUITestStarted||self.busy||!self.chapter)return;
    self.readerUITestStarted=YES;
    dispatch_async(dispatch_get_main_queue(),^{RBRunReaderUIValidation(self);});
}
- (BOOL)prefersStatusBarHidden {return YES;}
- (BOOL)shouldAutorotate {return !self.lockedOrientationMask||self.lockedOrientationMask==UIInterfaceOrientationMaskAll;}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {return self.lockedOrientationMask?:UIInterfaceOrientationMaskAll;}
#ifdef RB_IOS6
- (void)willRotateToInterfaceOrientation:(UIInterfaceOrientation)orientation duration:(NSTimeInterval)duration {
    [super willRotateToInterfaceOrientation:orientation duration:duration];
    CGSize bounds=[UIScreen mainScreen].bounds.size;
    BOOL landscape=UIInterfaceOrientationIsLandscape(orientation);
    [self.hardwareObserver rotationWillChangeToSize:landscape?CGSizeMake(bounds.height,bounds.width):bounds];
    self.rotating=YES;
    self.rotationAnchor=self.preservesReflowAnchor?self.reflowAnchor:[self visibleTextAnchor];
}
- (void)didRotateFromInterfaceOrientation:(UIInterfaceOrientation)orientation {
    [super didRotateFromInterfaceOrientation:orientation];
    [self finishReaderRotation];
}
#else
- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [self.hardwareObserver rotationWillChangeToSize:size];
    self.rotating=YES;self.rotationAnchor=self.preservesReflowAnchor?self.reflowAnchor:[self visibleTextAnchor];
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context){
        [self finishReaderRotation];
    }];
}
#endif
- (void)finishReaderRotation {
    NSUInteger anchor=self.rotationAnchor;self.rotating=NO;
    if(self.chapter){[self rebuildPagesAtOffset:anchor];self.preservesReflowAnchor=YES;self.reflowAnchor=anchor;if(self.currentID)[self highlight:self.currentID scroll:NO];[self savePosition];}
    [self.hardwareObserver rotationDidChange];
    UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification,nil);
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if(self.continuousUpdating)return;
    NSUInteger anchor=self.rotating?self.rotationAnchor:self.preservesReflowAnchor?self.reflowAnchor:[self visibleTextAnchor];
    CGFloat w=self.view.bounds.size.width,h=self.view.bounds.size.height;
    UIEdgeInsets margins=[self readingInsetsForWidth:w];margins.top+=self.continuousLeadingExtent;
    BOOL marginsChanged=!UIEdgeInsetsEqualToEdgeInsets(self.reader.contentInset,margins);
    if(marginsChanged)self.reader.contentInset=margins;
    CGFloat libraryWidth=w>=600?108:44;
    [self.libraryButton setTitle:w>=600?@"Library":nil forState:UIControlStateNormal];
    self.libraryButton.frame=CGRectMake(8,4,libraryWidth,44);
    CGFloat right=w-8;
    for(UIButton *button in @[self.moreButton,self.typographyButton,self.captionsButton,self.contentsButton,self.fullscreenButton]){
        if(button.hidden)continue;right-=44;button.frame=CGRectMake(right,4,44,44);right-=4;
    }
    CGFloat titleLeft=libraryWidth+20,titleWidth=MAX(0,right-titleLeft-4);
    self.header.frame=CGRectMake(titleLeft,5,titleWidth,23);
    self.topDivider.frame=CGRectMake(0,51,w,1/[UIScreen mainScreen].scale);
    CGFloat pageFooterHeight=w>=600?0:44;
    CGFloat transportHeight=self.playbackControls.hidden?0:[RBPlaybackControls heightForWidth:w];
    CGFloat transportTop=h-transportHeight;
    self.playbackControls.frame=CGRectMake(0,transportTop,w,transportHeight);
    // The four-point visual gutter is outside the scroll view, so moving
    // text never appears under the playback controls.
    CGFloat dockGap=transportHeight>0?4:0;
    CGFloat pageTop=transportTop-pageFooterHeight-dockGap,readerTop=self.fullscreen?0:52;
    self.reader.frame=CGRectMake(0,readerTop,w,MAX(80,pageTop-readerTop));
    self.captionsView.frame=self.reader.frame;
    self.footerDivider.frame=CGRectMake(0,pageTop,w,1/[UIScreen mainScreen].scale);
    if(w>=600){
        CGFloat sideY=readerTop+MAX(0,(pageTop-readerTop-44)/2);
        if([self.typographyOptions[@"continuousReading"] boolValue]&&!self.captionsMode){
            CGFloat x=[self.typographyOptions[@"scrollControlsLeft"] boolValue]?4:w-48;
            CGFloat y=MAX(readerTop+52,pageTop-124);
            self.previousPageButton.frame=CGRectMake(x,y,44,44);
            self.nextPageButton.frame=CGRectMake(x,y+50,44,44);
        }else{
            self.previousPageButton.frame=CGRectMake(4,sideY,44,44);
            self.nextPageButton.frame=CGRectMake(w-48,sideY,44,44);
        }
        CGFloat indicatorWidth=MIN(self.captionsMode?148:([self.typographyOptions[@"continuousReading"] boolValue]?200:104),MAX(0,titleWidth));
        CGFloat chapterWidth=MAX(0,titleWidth-indicatorWidth-8);
        self.chapterLabel.frame=CGRectMake(titleLeft,28,chapterWidth,18);
        self.pageLabel.font=[UIFont systemFontOfSize:13];
        if(self.fullscreen){
            self.fullscreenButton.frame=CGRectMake(w-52,4,44,44);
            self.pageLabel.frame=CGRectMake((w-168)/2,transportTop-28,168,24);
            self.pageLabel.textAlignment=NSTextAlignmentCenter;
        }else{
            self.pageLabel.frame=CGRectMake(titleLeft+chapterWidth+8,28,indicatorWidth,18);
            self.pageLabel.textAlignment=NSTextAlignmentRight;
        }
        self.footerDivider.hidden=YES;
    }else{
        self.chapterLabel.frame=CGRectMake(titleLeft,28,titleWidth,18);
        self.previousPageButton.frame=CGRectMake(8,pageTop,48,44);
        self.nextPageButton.frame=CGRectMake(w-56,pageTop,48,44);
        self.pageLabel.font=[UIFont systemFontOfSize:15];
        self.pageLabel.frame=CGRectMake(64,pageTop,MAX(0,w-128),44);
        self.pageLabel.textAlignment=NSTextAlignmentCenter;
        self.footerDivider.hidden=!self.chapter;
        if(self.fullscreen){
            self.fullscreenButton.frame=CGRectMake(w-108,pageTop,44,44);
            self.pageLabel.frame=CGRectMake(64,pageTop,MAX(0,w-180),44);
        }
    }
    self.pageLabel.adjustsFontSizeToFitWidth=YES;self.pageLabel.minimumScaleFactor=.85;
    CGFloat messageWidth=MIN(w-32,680);
    CGSize message=[self.status sizeThatFits:CGSizeMake(MAX(80,messageWidth-68),160)];
    CGFloat messageHeight=MAX(56,MIN(176,message.height+24));
    self.statusBanner.frame=CGRectMake((w-messageWidth)/2,readerTop+8,messageWidth,messageHeight);
    self.status.frame=CGRectMake(16,12,messageWidth-68,messageHeight-24);
    self.statusDismissButton.frame=CGRectMake(messageWidth-48,(messageHeight-44)/2,44,44);
    CGFloat emptyWidth=MIN(w-48,420),center=readerTop+(pageTop-readerTop)*.44;
    self.emptyTitle.frame=CGRectMake((w-emptyWidth)/2,center-54,emptyWidth,50);
    self.emptyDescription.frame=CGRectMake((w-emptyWidth)/2,center+4,emptyWidth,74);
    self.emptyLibraryButton.frame=CGRectMake((w-180)/2,center+90,180,48);
    self.loadingIndicator.center=CGPointMake(w/2,readerTop+(pageTop-readerTop)/2);
    if(self.chapter&&(marginsChanged||!CGSizeEqualToSize(self.pageViewport,self.reader.bounds.size))){
        [self rebuildPagesAtOffset:anchor];self.preservesReflowAnchor=YES;self.reflowAnchor=anchor;
        if(self.currentID)[self highlight:self.currentID scroll:NO];
    }
}
- (void)rebuildPagesAtOffset:(NSUInteger)anchor {
    NSRange priorSelection=self.reader.selectedRange;NSString *priorQuote=self.reader.selectedText;
    BOOL wasUpdating=self.continuousUpdating;self.continuousUpdating=YES;
    [self clearContinuousStrips];
    [self clearReaderSelection];self.reader.selectionText=RBAnnotationText(self.chapter);
    [self.reader layoutIfNeeded];[self.reader.attributedTextContentView layoutIfNeeded];
    self.pageViewport=self.reader.bounds.size;
    UIEdgeInsets base=[self readingInsetsForWidth:self.view.bounds.size.width];
    CGFloat height=self.pageViewport.height-base.top-base.bottom;
    self.pageMap=[[RBPageMap alloc] initWithLines:self.reader.attributedTextContentView.layoutFrame.lines usableHeight:height text:[self.chapter[@"text"] string]];
    BOOL continuous=[self.typographyOptions[@"continuousReading"] boolValue];
    self.reader.scrollEnabled=continuous||!self.pageMap||self.pageMap.oversizedLine||self.pageMap.unsafeBoundary;
    // A previous-section inset is a physical scrolling extension, not
    // reading padding. A short active section must still align at its own
    // start even when the previous strip is attached.
    self.reader.minimumContinuousContentHeight=self.reader.scrollEnabled?MAX(0,self.reader.bounds.size.height-base.top-base.bottom):0;
    self.reader.showsVerticalScrollIndicator=self.reader.scrollEnabled;
    self.reader.accessibilityHint=continuous?@"Continuous reading. Scroll vertically through sections, or use the up and down buttons near the bottom edge. Your reading position is saved when scrolling settles.":self.reader.scrollEnabled?@"This layout uses continuous scrolling because its content cannot be safely divided into pages. Scroll vertically to read.":@"Long press text to select it in place. Drag selection handles to extend. Swipe with three fingers to turn the page.";
    self.pageMask.hidden=self.pageTopMask.hidden=YES;
    self.preservesReflowAnchor=YES;self.reflowAnchor=MIN(anchor,[self.chapter[@"text"] length]);
    [self showPage:[self.pageMap pageForTextOffset:anchor] persist:NO];
    if(priorQuote.length)[self.reader restoreSelectionAfterReflow:priorSelection quote:priorQuote];
    self.continuousUpdating=wasUpdating;[self refreshContinuousWindow];
}
- (void)showPage:(NSUInteger)index persist:(BOOL)persist {
    [self clearReaderSelection];
    for(CALayer *layer in self.findLayers)[layer removeFromSuperlayer];
    self.findLayers=nil;
    NSDictionary *page=[self.pageMap pageAtIndex:index];
    if(!page){
#ifdef RB_IOS6
        [self.reader clearClassicPage];
#endif
        self.reader.selectionScope=NSMakeRange(0,self.reader.selectionText.length);self.pageLabel.text=@"Continuous";[self updatePageAccessibility];[self refreshPersonalHighlights];return;}
    NSUInteger selectionStart=MIN(self.reader.selectionText.length,[page[@"start"] unsignedIntegerValue]);
    NSUInteger selectionEnd=MIN(self.reader.selectionText.length,[page[@"end"] unsignedIntegerValue]);
    self.reader.selectionScope=self.reader.scrollEnabled?NSMakeRange(0,self.reader.selectionText.length):NSMakeRange(selectionStart,MAX(selectionStart,selectionEnd)-selectionStart);
    NSUInteger targetAnchor=self.preservesReflowAnchor?MIN(self.reflowAnchor,self.reader.selectionText.length):selectionStart;
    self.pageIndex=index;self.preservesReflowAnchor=NO;
    // Keep a full line-aligned viewport even on a short final page.
    DTAttributedTextContentView *view=self.reader.attributedTextContentView;
    CGFloat topMargin=[self readingInsetsForWidth:self.view.bounds.size.width].top;
    CGFloat y=view.frame.origin.y+[page[@"top"] doubleValue]-topMargin;
    if(self.reader.scrollEnabled){
        for(DTCoreTextLayoutLine *line in view.layoutFrame.lines)if(NSMaxRange(line.stringRange)>targetAnchor){
            y=view.frame.origin.y+CGRectGetMinY(line.frame)-topMargin;break;
        }
    }
    CGFloat height=self.reader.bounds.size.height;
    CGSize size=self.reader.contentSize;
    if(!self.reader.scrollEnabled)size.height=MAX(size.height,y+height-self.reader.contentInset.bottom);
    else{
        size.height=MAX([self continuousNaturalEnd],MAX(self.reader.continuationTrailingEnd,self.reader.minimumContinuousContentHeight));
        CGFloat minimum=-[self readingInsetsForWidth:self.view.bounds.size.width].top;
        y=MAX(minimum,MIN(MAX(minimum,size.height-height+self.reader.contentInset.bottom),y));
    }
    self.reader.contentSize=size;
    [self.reader setContentOffset:CGPointMake(-self.reader.contentInset.left,y) animated:NO];
    self.pageLabel.text=[self.typographyOptions[@"continuousReading"] boolValue]?[NSString stringWithFormat:@"Continuous • %ld of %lu",(long)self.chapterIndex+1,(unsigned long)self.publication.chapterPaths.count]:[NSString stringWithFormat:@"Page %lu / %lu",(unsigned long)index+1,(unsigned long)self.pageMap.pages.count];
    // Blank BOTH page margins using the whole-line ink boundaries. The
    // scroll view is the coordinate owner; selection handles remain above
    // these masks and tall/overlapping lines use continuous scrolling.
    CGRect bounds=self.reader.bounds;
    CGFloat top=MAX(CGRectGetMinY(bounds),MIN(CGRectGetMaxY(bounds),view.frame.origin.y+[page[@"clipTop"] doubleValue]));
    CGFloat bottom=MAX(top,MIN(CGRectGetMaxY(bounds),view.frame.origin.y+[page[@"clipBottom"] doubleValue]));
    self.pageTopMask.frame=CGRectMake(CGRectGetMinX(bounds),CGRectGetMinY(bounds),bounds.size.width,top-CGRectGetMinY(bounds));
    self.pageMask.frame=CGRectMake(CGRectGetMinX(bounds),bottom,bounds.size.width,CGRectGetMaxY(bounds)-bottom);
    [self.reader bringSubviewToFront:self.pageTopMask];[self.reader bringSubviewToFront:self.pageMask];
    self.pageMask.hidden=self.pageTopMask.hidden=self.reader.scrollEnabled;
#ifdef RB_IOS6
    [self.reader displayClassicPage];
#endif
    [self refreshPersonalHighlights];
    [self updatePageAccessibility];[self controls];
    if(persist){[self recordReadingPosition];[self savePosition];}
}
- (void)turnPage:(UISwipeGestureRecognizer *)gesture {
    if(gesture.direction==UISwipeGestureRecognizerDirectionLeft)[self nextPage];
    else [self previousPage];
}
- (void)stepContinuousForward:(BOOL)forward {
    self.preservesReflowAnchor=NO;[self beginManualReading];
    if([self commitContinuousBoundaryIfNeeded])return;
    [self refreshContinuousWindow];
    CGFloat minimum=-self.reader.contentInset.top,maximum=MAX(minimum,self.reader.contentSize.height-self.reader.bounds.size.height+self.reader.contentInset.bottom);
    CGFloat offset=self.reader.contentOffset.y,margin=[self readingInsetsForWidth:self.view.bounds.size.width].top;
    if((forward&&offset<maximum-1)||(!forward&&offset>minimum+1)){
        CGFloat distance=MAX(80,self.reader.bounds.size.height-MAX(64,[self.typographyOptions[@"fontSize"] doubleValue]*3));
        CGFloat target=MAX(minimum,MIN(maximum,offset+(forward?distance:-distance)));
        DTAttributedTextContentView *view=self.reader.attributedTextContentView;
        CGFloat local=target+margin-view.frame.origin.y;
        if(local>=0&&local<view.frame.size.height){
            NSArray *lines=view.layoutFrame.lines;NSUInteger index=RBContinuousLineIndex(lines,local);
            if(index!=NSNotFound){
                CGFloat aligned=view.frame.origin.y+CGRectGetMinY([(DTCoreTextLayoutLine *)lines[index] frame])-margin;
                if((forward&&aligned>offset+1)||(!forward&&aligned<offset-1))target=MAX(minimum,MIN(maximum,aligned));
            }
        }
        self.continuousManualMotion=YES;[self.reader setContentOffset:CGPointMake(-self.reader.contentInset.left,target) animated:YES];
    }else{
        NSInteger index=[self.typographyOptions[@"continuousReading"] boolValue]?[self continuousAdjacentIndexForward:forward]:self.chapterIndex+(forward?1:-1);
        if(index==NSNotFound||index<0||index>=(NSInteger)self.publication.chapterPaths.count)return;
        if(forward)[self navigateToChapter:index fragment:@""];
        else [self displayChapter:index anchor:NSUIntegerMax completion:^{[self recordReadingPosition];[self savePosition];}];
    }
}
- (void)previousPage {
    if(self.busy||self.auditRunning||!self.chapter)return;
    if(self.reader.scrollEnabled){[self stepContinuousForward:NO];return;}
    if(self.pageIndex>0){
        [self beginManualReading];[self showPage:self.pageIndex-1 persist:YES];
    }else if(self.chapterIndex>0){
        [self beginManualReading];
        [self displayChapter:self.chapterIndex-1 anchor:NSUIntegerMax completion:^{[self recordReadingPosition];[self savePosition];}];
    }
}
- (void)nextPage {
    if(self.busy||self.auditRunning||!self.chapter)return;
    if(self.reader.scrollEnabled){[self stepContinuousForward:YES];return;}
    if(self.pageIndex+1<self.pageMap.pages.count){
        [self beginManualReading];[self showPage:self.pageIndex+1 persist:YES];
    }else if(self.chapterIndex+1<(NSInteger)self.publication.chapterPaths.count)[self navigateToChapter:self.chapterIndex+1 fragment:@""];
}
- (BOOL)shouldFollowListeningPosition {
    // Legacy rows restore the reading anchor while retaining follow-on-play.
    // Publishing a paused cue must not replace that explicitly selected mode.
    return !self.captionsMode&&self.positionCoordinator.followsPlayback&&
        ([self.positionCoordinator.resumeMode isEqual:@"listening"]||self.playback.state==RBPlaybackPlaying);
}
// Finishing is explicit. Merely opening a one-page book must not mark it read.
- (BOOL)atFinalReadingPage {
    if(!self.chapter||self.busy||self.captionsMode||self.displayLoading||self.pendingStoppedReadingChapterPath||
       [self.publication.nonlinearChapters containsObject:self.chapterPath]||
       [self continuousAdjacentIndexForward:YES]!=NSNotFound)return NO;
    if(!self.reader.scrollEnabled)
        return self.pageMap.pages.count>0 && self.pageIndex==self.pageMap.pages.count-1;
    CGFloat bottom=self.reader.contentOffset.y+self.reader.bounds.size.height-self.reader.contentInset.bottom;
    return bottom+1.0>=[self continuousNaturalEnd];
}
- (void)markReadingFinished {
    if(![self atFinalReadingPage]||[self isTestLaunch])return;
    [self beginManualReading];
    if(![self savePosition]){self.status.text=@"Could not save your reading place.";return;}
    [self cacheManualReading:self.lastSavedPosition finished:YES];
}
- (void)cacheManualReading:(NSDictionary *)position finished:(BOOL)finished {
    RBTextAudit *publication=self.publication;
    if(!position||!publication.bookPath||!publication.publicationIdentity||[self isTestLaunch])return;
    NSString *path=publication.bookPath,*identity=publication.publicationIdentity;
    NSString *onlineKey=publication.online.readingKey;
    NSSet *nonlinear=publication.nonlinearChapters;
    NSDictionary *options=[self effectiveRenderOptions];
    dispatch_async(self.catalogWork,^{@autoreleasepool{
        RBLibraryCatalog *catalog=[[RBLibraryCatalog alloc] initWithPath:[RBLibraryCatalog defaultPath] error:nil];
        BOOL ok=onlineKey?[catalog recordOnlineReadingPosition:position readingKey:onlineKey options:options
                                     nonlinear:nonlinear complete:finished error:nil]:
            [catalog recordReadingPosition:position path:path identity:identity options:options
                                     nonlinear:nonlinear complete:finished error:nil];
        if(finished)dispatch_async(dispatch_get_main_queue(),^{
            if(self.publication==publication&&[self.lastSavedPosition[@"chapter"] isEqual:position[@"chapter"]]&&
               [self.lastSavedPosition[@"textAnchor"] isEqual:position[@"textAnchor"]])
                self.status.text=ok?@"Book marked as finished.":@"Could not update library progress.";
        });
    }});
}
- (void)recordReadingPosition {
    if(!self.storytellerApplying&&!self.captionsMode&&self.chapter&&!self.busy&&!self.positionCoordinator.followsPlayback&&!self.pendingStoppedReadingChapterPath)
        [self.positionCoordinator recordReadingChapter:self.chapterPath textAnchor:self.preservesReflowAnchor?self.reflowAnchor:[self visibleTextAnchor]];
}
- (void)recordListeningPosition {
    if(self.storytellerApplying)return;
    NSUInteger index=self.playback.cueIndex;
    if(self.openingListening||self.playback.state==RBPlaybackLoading||self.playback.state==RBPlaybackIdle||self.playback.state==RBPlaybackFailed||!self.listeningChapterPath||index==NSNotFound||index>=self.listeningCues.count)return;
    NSDictionary *cue=self.listeningCues[index];NSUInteger anchor=0;
    if(!self.displayLoading&&[self.chapterPath isEqual:self.listeningChapterPath]){
        NSValue *range=self.chapter[@"ranges"][cue[@"fragment"]];if(range)anchor=range.rangeValue.location;
    }else if([self.positionCoordinator.listeningPosition[@"chapter"] isEqual:self.listeningChapterPath]&&
             [self.positionCoordinator.listeningPosition[@"cue"] unsignedIntegerValue]==index)
        anchor=[self.positionCoordinator.listeningPosition[@"textAnchor"] unsignedIntegerValue];
    [self.positionCoordinator recordListeningChapter:self.listeningChapterPath cueIndex:index cue:cue offset:MAX(0,self.playback.time-[cue[@"begin"] doubleValue]) textAnchor:anchor];
}
- (void)beginManualReading {
    if(self.captionsMode)[self setCaptionsEnabled:NO];
    // A later manual intent supersedes a queued saved-passage presentation.
    self.annotationRequestGeneration++;
    [self cancelAutomaticChapterDisplay];
    self.positionCoordinator.followsPlayback=NO;[self recordReadingPosition];[self updatePlaybackControls];
}
- (BOOL)savePosition {
    if(!self.positionCoordinator||!self.readingKey)return NO;
    [self recordListeningPosition];
    if(!self.readingStore)return NO;
    return [self persistPositionSnapshot:self.positionCoordinator.snapshot];
}
- (BOOL)persistPositionSnapshot:(NSDictionary *)position {
    if(!position||!self.readingStore||!self.readingKey)return NO;
    if([position isEqual:self.lastSavedPosition])return YES;
    NSError *error=nil;BOOL ok=[self.readingStore savePosition:position forBook:self.readingKey error:&error];
    if(ok){
        NSDictionary *previous=self.lastSavedPosition;
        self.lastSavedPosition=position;
        if(![position[@"chapter"] isEqual:previous[@"chapter"]]||
           ![position[@"textAnchor"] isEqual:previous[@"textAnchor"]])
            [self cacheManualReading:position finished:NO];
        BOOL listeningChanged=!previous;
        for(NSString *field in @[@"listeningChapter",@"fragment",@"resource",@"cue",@"offset"])
            if(![previous[field] isEqual:position[field]])listeningChanged=YES;
        if(listeningChanged&&![self isTestLaunch]&&[position[@"resource"] length]){
            // Progress is derived from the exact committed listening snapshot.
            // Copy immutable model references and do not touch the live decoder.
            NSString *identity=nil,*path=[self libraryPathReturningIdentity:&identity];
            if(!path||!identity)return ok;
            NSArray *chapters=self.publication.chapterPaths;NSDictionary *cues=self.publication.cuesByChapter;
            dispatch_async(self.catalogWork,^{@autoreleasepool{
                NSDictionary *summary=RBCatalogListeningSummary(position,chapters,cues);
                if(summary){
                    RBLibraryCatalog *catalog=[[RBLibraryCatalog alloc] initWithPath:[RBLibraryCatalog defaultPath] error:nil];
                    [catalog recordListeningSummary:summary path:path identity:identity error:nil];
                }
            }});
        }
    }
    else {self.storageFailed=YES;NSLog(@"Reading position could not be saved: %@",error);}
    return ok;
}
- (void)periodicSave:(NSTimer *)timer {
    if(self.playback.state==RBPlaybackPlaying){[self savePosition];[self publishMedia];[self prefetchIfNeeded];}
}
- (void)beginHandoffTask {
    if(self.handoffTask!=UIBackgroundTaskInvalid)return;
    __weak RBReader *weakSelf=self;
    self.handoffTask=[[UIApplication sharedApplication] beginBackgroundTaskWithExpirationHandler:^{
        RBReader *r=weakSelf;if(!r)return;
        [r.playback pause];[r endHandoffTask];
        if(r.lifecycleTesting&&!r.lifecycleDone)[r finishLifecycle:NO reason:@"Background handoff task expired"];
    }];
}
- (void)endHandoffTask {
    if(self.handoffTask==UIBackgroundTaskInvalid)return;
    UIBackgroundTaskIdentifier task=self.handoffTask;self.handoffTask=UIBackgroundTaskInvalid;
    [[UIApplication sharedApplication] endBackgroundTask:task];
}
- (void)standaloneAudioWillPlay:(NSNotification *)notification {
    [self pauseNarration];
}
- (void)standaloneAudioChanged:(NSNotification *)notification {
    [self publishMedia];
    if([UIApplication sharedApplication].applicationState!=UIApplicationStateBackground)[self controls];
}
- (void)publishMedia {
    RBStandaloneAudioSession *audio=[RBStandaloneAudioSession sharedSession];
    if(audio.ownsPlayback){[self.media publishNowPlayingInfo:audio.nowPlayingInfo available:audio.ready];return;}
    if(!self.listeningChapterPath){[self.media clear];return;}
    RBPlaybackState state=self.playback.state;
    if(state==RBPlaybackIdle||state==RBPlaybackFailed){[self.media clear];return;}
    if(state==RBPlaybackLoading&&self.playback.chapterDuration<=0){[self.media clear];return;}
    NSString *title=self.publication.chapterTitles[self.listeningChapterPath]?:self.listeningChapterPath.lastPathComponent.stringByDeletingPathExtension;
    [self.media publishTitle:self.publication.bookTitle chapter:title session:self.playback chapterIndex:(NSUInteger)MAX(0,self.listeningChapterIndex) chapterCount:self.publication.chapterPaths.count];
}
- (void)prefetchIfNeeded {
    if(self.playback.state!=RBPlaybackPlaying||self.auditRunning||!self.playback.resource)return;
    NSString *current=self.playback.resource,*next=nil,*nextChapter=nil;
    NSArray *cues=self.listeningCues;
    for(NSUInteger i=self.playback.cueIndex+1;i<cues.count;i++){
        NSString *asset=cues[i][@"audio"];if(![asset isEqual:current]){next=asset;break;}
    }
    if(!next){
        NSInteger index=[self narratedIndexFrom:self.listeningChapterIndex+1];
        if(index!=NSNotFound){
            nextChapter=self.publication.chapterPaths[index];
            next=[self.publication.cuesByChapter[nextChapter] firstObject][@"audio"];
        }
    }
    if(!next||[next isEqual:current])return;
    NSString *key=[NSString stringWithFormat:@"%@|%@",current,next];
    if([self.prefetchRequestedFor isEqual:key])return;
    self.prefetchRequestedFor=key;self.prefetchReady=nil;
    RBTextAudit *publication=self.publication;
    NSUInteger renderGeneration=self.renderGeneration;
    NSSet *protectedResources=self.playback.protectedResources;
    dispatch_async(publication.online?self.onlineAudioWork:self.work,^{@autoreleasepool{
        NSError *error=nil;
        BOOL ok=[publication prefetchAudio:next protecting:current retaining:protectedResources error:&error];
        NSUInteger count=publication.audioCacheCount;
        NSString *local=ok?[publication.cache stringByAppendingPathComponent:next]:nil;
        dispatch_async(dispatch_get_main_queue(),^{
            if(self.publication!=publication||![self.prefetchRequestedFor isEqual:key])return;
            self.lastAudioCacheCount=count;
            if(ok){
                self.prefetchCompleted++;self.prefetchReady=next;
                if([self.playback.resource isEqual:current]&&[self.playback prepareResource:next path:local])self.preparedDecoderCount++;
            }else self.prefetchRequestedFor=nil;
        });
        if(ok&&nextChapter&&!publication.online){
            // Only one next chapter is kept in memory, and never published
            // if the reader has changed its selection in the meantime.
            NSDictionary *prepared=[publication renderChapter:nextChapter error:nil];
            dispatch_async(dispatch_get_main_queue(),^{
                if(self.publication==publication&&self.renderGeneration==renderGeneration&&[self.prefetchRequestedFor isEqual:key]&&prepared){
                    self.preparedChapterPath=nextChapter;self.preparedChapter=prepared;
                }
            });
        }
    }});
}
- (void)saveBeforeBackground:(NSNotification *)note {
    [self discardPagedWindow];
    [self commitContinuousBoundaryIfNeeded];self.continuousManualMotion=NO;
    [self expireSleepAtSectionEnd:NO];
    [self recordReadingPosition];[self savePosition];
    if(self.busy)[self beginHandoffTask];
    if(self.lifecycleTesting&&!self.lifecycleDone&&self.lifecycleStarted&&!self.backgroundObserved&&[self.lifecycleReport[@"readyForBackground"] boolValue]){
        self.backgroundObserved=YES;
        self.backgroundStart=[NSProcessInfo processInfo].systemUptime;
        self.backgroundChapter=self.listeningChapterIndex;self.backgroundAudioStart=[self testBookTime];
        self.lifecycleReport[@"backgroundObserved"]=@YES;
        self.lifecycleReport[@"backgroundStartChapter"]=self.listeningChapterPath?:@"";
        [self.lifecycleReport writeToFile:RBReportPath(@"native-lifecycle-progress.plist") atomically:YES];
    }
}
- (void)enteredForeground:(NSNotification *)note {
    [self expireSleepAtSectionEnd:NO];[self loadVisibleArtwork];
    if(self.progressIndexer && self.chapter)
        [self.progressIndexer startWithOptions:[self effectiveRenderOptions]];
    // Paused legacy restoration may deliberately show the manual reading page.
    // Only resume active listening-follow intent, or an explicitly deferred target.
    if(self.positionCoordinator.followsPlayback&&self.listeningChapterPath&&
       (self.pendingFollowChapterPath||[self.positionCoordinator.resumeMode isEqual:@"listening"]))
        self.pendingFollowChapterPath=self.listeningChapterPath;
    if(self.pendingFollowChapterPath||self.pendingStoppedReadingChapterPath)[self applyPendingAutomaticChapterDisplay];
    else if(self.currentID&&self.chapter)[self highlight:self.currentID scroll:self.positionCoordinator.followsPlayback&&self.playback.state==RBPlaybackPlaying];
    [self publishMedia];[self applyBookBrightness];[self observeLibraryIfReady];[self refreshContinuousWindow];
    [self startAudiobookValidationIfNeeded];
}

- (void)updatePlaybackControls {
    if(!self.playbackControls)return;
    BOOL listening=self.listeningCues.count>0||self.positionCoordinator.listeningPosition!=nil||[self.chapter[@"cues"] count]>0||[self narrationStartIndex]!=NSNotFound;
    RBPlaybackState state=self.playback.state;
    [self.playbackControls updateState:state time:self.playback.chapterTime duration:self.playback.chapterDuration rate:self.playback.playbackRate following:self.positionCoordinator.followsPlayback listeningAvailable:listening];
    [self.playbackControls updateSleepMode:_listeningPolicy.mode remaining:RBSleepRemaining(&_listeningPolicy,RBListeningWall(),RBListeningUptime()) rewind:_listeningPolicy.rewindSeconds available:listening&&self.readingKey.length>0];
    BOOL testing=(self.transitionTesting&&!self.testDone)||(self.testing&&!self.testDone)||(self.lifecycleTesting&&!self.lifecycleDone);
    self.playbackControls.userInteractionEnabled=!self.auditRunning&&!testing;
    if(self.captionsMode)self.playbackControls.followButton.enabled=NO;
    [self updateReaderChrome];
}
- (void)playbackUITick:(NSTimer *)timer {
    // This existing common-mode timer also runs during active background
    // audio. No background task is held solely to service a sleep timer.
    [self expireSleepAtSectionEnd:NO];
    if([UIApplication sharedApplication].applicationState!=UIApplicationStateBackground){[self updatePlaybackControls];[self updateCaptions];}
}
- (void)controls {
    BOOL available=!self.busy&&!self.auditRunning&&self.chapter!=nil&&!(self.transitionTesting&&!self.testDone)&&!(self.testing&&!self.testDone)&&!(self.lifecycleTesting&&!self.lifecycleDone);
    self.libraryButton.enabled=!self.busy&&!self.auditRunning&&self.playback.state!=RBPlaybackLoading&&![self isTestLaunch];
    self.contentsButton.enabled=available&&![self isTestLaunch];
    self.typographyButton.enabled=available;self.textButton.enabled=available;self.fullscreenButton.enabled=available;
    self.moreButton.enabled=available||(!self.busy&&!self.auditRunning&&[RBStandaloneAudioSession sharedSession].path.length>0);self.captionsButton.enabled=available&&[self hasNarration];
    self.resourcesButton.enabled=available&&([self.chapter[@"links"] count]||[self.chapter[@"images"] count]||[self.chapter[@"tables"] count]);
    self.previousButton.enabled=available&&self.chapterIndex>0;
    if(self.reader.scrollEnabled){
        CGFloat minimum=-self.reader.contentInset.top;
        CGFloat maximum=MAX(minimum,self.reader.contentSize.height-self.reader.bounds.size.height+self.reader.contentInset.bottom);
        CGFloat offset=self.reader.contentOffset.y;
        self.previousPageButton.enabled=available&&(offset>minimum+1||self.chapterIndex>0);
        self.nextPageButton.enabled=available&&(offset<maximum-1||self.chapterIndex+1<(NSInteger)self.publication.chapterPaths.count);
        self.previousPageButton.accessibilityLabel=@"Previous screen";
        self.nextPageButton.accessibilityLabel=@"Next screen";
        self.pageLabel.accessibilityLabel=@"Continuous reading position";
        self.pageLabel.accessibilityValue=[NSString stringWithFormat:@"Section %ld of %lu",(long)self.chapterIndex+1,(unsigned long)self.publication.chapterPaths.count];
    }else{
        self.previousPageButton.enabled=available&&(self.chapterIndex>0||self.pageIndex>0);
        self.previousPageButton.accessibilityLabel=self.pageIndex>0?@"Previous page":@"Previous section";self.previousPageButton.accessibilityHint=nil;
        self.nextPageButton.enabled=available&&(self.chapterIndex+1<(NSInteger)self.publication.chapterPaths.count||self.pageIndex+1<self.pageMap.pages.count);
        self.nextPageButton.accessibilityLabel=self.pageIndex+1<self.pageMap.pages.count?@"Next page":@"Next section";self.nextPageButton.accessibilityHint=nil;
        self.pageLabel.accessibilityLabel=@"Page";self.pageLabel.accessibilityValue=self.pageLabel.text;
    }
    self.nextButton.enabled=available&&self.chapterIndex+1<(NSInteger)self.publication.chapterPaths.count;
    [self updatePlaybackControls];
    if(self.reader.scrollEnabled)[self updateContinuousNavigation];
}
- (void)failure:(NSString *)message {
    [self endHandoffTask];
    if([RBStandaloneAudioSession sharedSession].ownsPlayback)[self publishMedia];else [self.media clear];
    self.busy=NO;self.status.text=message;self.testDone=YES;
    if(!self.chapter){
        [self.brightnessSession restore];self.typographyOptions=self.appearanceStore.defaultOptions;
        self.readingKey=nil;[self applyDisplayOptions];[self applyReadingColors];
    }
    if(self.lifecycleTesting&&!self.lifecycleDone)[self finishLifecycle:NO reason:message];
    if(self.textLibraryTesting){self.plainReport[@"ok"]=@NO;self.plainReport[@"error"]=message?:@"Plain-book test failed";[self.plainReport writeToFile:RBReportPath(@"native-plain-result.plist") atomically:YES];}
    if(self.libraryTesting){self.libraryReport[@"ok"]=@NO;self.libraryReport[@"error"]=message?:@"Library error";[self.libraryReport writeToFile:RBReportPath(@"native-library-result.plist") atomically:YES];}
    self.testReport[@"ok"]=@NO;self.testReport[@"error"]=message?:@"Unknown error";
    [self.testReport writeToFile:RBReportPath(@"native-text-playback.plist") atomically:YES];
    if(self.transitionTesting){
        self.transitionReport[@"ok"]=@NO;self.transitionReport[@"error"]=message?:@"Unknown error";
        self.transitionReport[@"phase"]=@(self.testPhase);
        self.transitionReport[@"resourceBoundaries"]=self.boundaryResults?:@[];
        self.transitionReport[@"chapterAtFailure"]=self.chapterPath?:@"";
        self.transitionReport[@"backend"]=self.playback.backendName?:@"";
        self.transitionReport[@"diagnostics"]=self.playback.diagnostics?:@{};
        [self.transitionReport writeToFile:RBReportPath(@"native-playback-transitions.plist") atomically:YES];
    }
#ifdef RB_VALIDATION_MAILBOX
    if(self.validationReport.length&&![[NSFileManager defaultManager] fileExistsAtPath:RBReportPath(self.validationReport)]){
        [@{@"ok":@NO,@"error":message?:@"Reader startup failed.",@"finishedAt":[NSDate date]}
            writeToFile:RBReportPath(self.validationReport) atomically:YES];
    }
#endif
    [self.timer invalidate];self.timer=nil;[self controls];
}
- (void)cancelAutomaticChapterDisplay {
    self.pendingFollowChapterPath=nil;self.pendingStoppedReadingChapterPath=nil;
}
- (BOOL)automaticDisplayIsCurrent:(RBChapterDisplayIntent)intent path:(NSString *)path {
    if(intent==RBChapterDisplayFollow)
        return self.positionCoordinator.followsPlayback&&[self.pendingFollowChapterPath isEqual:path]&&[self.listeningChapterPath isEqual:path];
    if(intent==RBChapterDisplayStoppedReading)
        return !self.positionCoordinator.followsPlayback&&[self.pendingStoppedReadingChapterPath isEqual:path]&&[self.positionCoordinator.readingPosition[@"chapter"] isEqual:path];
    return YES;
}
- (BOOL)automaticDisplayCanStart:(RBChapterDisplayIntent)intent {
    if(self.captionsMode&&intent==RBChapterDisplayFollow)return NO;
    if([UIApplication sharedApplication].applicationState!=UIApplicationStateActive||self.displayLoading||self.typographyRendering)return NO;
    return intent!=RBChapterDisplayFollow||self.playback.state==RBPlaybackPlaying||self.playback.state==RBPlaybackPaused;
}
- (void)applyPendingAutomaticChapterDisplay {
    RBChapterDisplayIntent intent=self.pendingFollowChapterPath?RBChapterDisplayFollow:RBChapterDisplayStoppedReading;
    NSString *path=self.pendingFollowChapterPath?:self.pendingStoppedReadingChapterPath;
    if(!path)return;
    // openListeningChapter temporarily stops the predecessor before publishing
    // the successor's identity. That Idle/Loading interval is not stale intent.
    if(intent==RBChapterDisplayFollow&&(self.openingListening||self.playback.state==RBPlaybackIdle||self.playback.state==RBPlaybackLoading))return;
    if(![self automaticDisplayIsCurrent:intent path:path]){
        if(intent==RBChapterDisplayFollow)self.pendingFollowChapterPath=nil;else self.pendingStoppedReadingChapterPath=nil;
        return;
    }
    if(![self automaticDisplayCanStart:intent])return;
    RBTextAudit *publication=self.publication;NSUInteger request=self.chapterRequestGeneration;
    // Leave the ready callback first: the node/player is already started, and
    // the backend must install its clock before synchronous Core Text layout.
    dispatch_async(dispatch_get_main_queue(),^{
        if(self.publication!=publication||self.chapterRequestGeneration!=request||
           ![self automaticDisplayIsCurrent:intent path:path]||![self automaticDisplayCanStart:intent])return;
        NSUInteger index=[publication.chapterPaths indexOfObject:path];
        if(index==NSNotFound){[self cancelAutomaticChapterDisplay];return;}
        if(intent==RBChapterDisplayFollow&&self.chapter&&[self.chapterPath isEqual:path]){
            self.pendingFollowChapterPath=nil;
            NSUInteger cue=self.playback.cueIndex;
            if(cue<self.listeningCues.count)[self highlight:self.listeningCues[cue][@"fragment"] scroll:YES];
            [self controls];[self savePosition];[self recordLifecycleForegroundFollowIfNeeded];return;
        }
        NSUInteger anchor=intent==RBChapterDisplayFollow?0:[self.positionCoordinator.readingPosition[@"textAnchor"] unsignedIntegerValue];
        [self displayChapter:(NSInteger)index anchor:anchor intent:intent completion:^{
            if(intent==RBChapterDisplayStoppedReading)[self textOnlyReadyAtAnchor:anchor];
        }];
    });
}
- (void)prepareNextOnlinePage:(NSUInteger)request {
    RBOnlineReadingWindow *window=self.pagedWindow;
    if(!window||self.captionsMode||self.busy)return;
    NSInteger next=[self continuousAdjacentIndexForward:YES];
    if(next==NSNotFound)return;
    NSString *path=self.publication.chapterPaths[next];
    __weak RBReader *weakSelf=self;
    // A rapid series of jumps should only prepare the final destination.
    // Wait for the initial layout, then use the publication's serial worker.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,650*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        RBReader *r=weakSelf;
        if(!r||r.pagedWindow!=window||r.chapterRequestGeneration!=request||r.busy||r.auditRunning||
           r.captionsMode||r.presentedViewController||UIApplication.sharedApplication.applicationState!=UIApplicationStateActive||
           ![window matchesReader:r.publication options:[r effectiveRenderOptions]])return;
        dispatch_async(r.work,^{@autoreleasepool{[window prepareIfCached:path];}});
    });
}
- (void)displayChapter:(NSInteger)index anchor:(NSUInteger)anchor completion:(void(^)(void))completion {
    [self cancelAutomaticChapterDisplay];
    [self displayChapter:index anchor:anchor intent:RBChapterDisplayExplicit completion:completion];
}
- (void)displayChapter:(NSInteger)index anchor:(NSUInteger)anchor intent:(RBChapterDisplayIntent)intent completion:(void(^)(void))completion {
    [self displayChapter:index anchor:anchor intent:intent expectedExcerpt:nil completion:completion];
}
- (void)displayChapter:(NSInteger)index anchor:(NSUInteger)anchor intent:(RBChapterDisplayIntent)intent expectedExcerpt:(NSString *)excerpt completion:(void(^)(void))completion {
    [self displayChapter:index anchor:anchor intent:intent expectedExcerpt:excerpt findHit:nil completion:completion];
}
- (void)displayChapter:(NSInteger)index anchor:(NSUInteger)anchor intent:(RBChapterDisplayIntent)intent expectedExcerpt:(NSString *)excerpt findHit:(NSDictionary *)hit completion:(void(^)(void))completion {
    if(index<0||index>=(NSInteger)self.publication.chapterPaths.count)return;
    if(!hit)[self savePosition];
    NSDictionary *scrollPrepared=self.continuousPrepared[self.publication.chapterPaths[index]];
    [self discardContinuousWindow];
    NSUInteger request=++self.chapterRequestGeneration;self.typographyRendering=NO;
    self.displayLoading=YES;self.busy=YES;[self controls];
    self.status.text=@"Preparing native text…";
    NSString *path=self.publication.chapterPaths[index];
    NSDictionary *renderOptions=[self effectiveRenderOptions];double start=[NSProcessInfo processInfo].systemUptime;
    NSDictionary *prepared=scrollPrepared?:([self.preparedChapterPath isEqual:path]?self.preparedChapter:nil);
    if(prepared&&[self.preparedChapterPath isEqual:path]){self.preparedChapter=nil;self.preparedChapterPath=nil;}
    RBTextAudit *publication=self.publication;
    if(publication.online&&![self.pagedWindow matchesReader:publication options:renderOptions]){
        [self discardPagedWindow];
        self.pagedWindow=[[RBOnlineReadingWindow alloc] initWithReader:publication options:renderOptions];
    }
    RBOnlineReadingWindow *window=self.pagedWindow;
    void (^apply)(NSDictionary *,NSError *)=^(NSDictionary *r,NSError *error){
        if(self.publication!=publication||request!=self.chapterRequestGeneration)return;
        self.displayLoading=NO;
        if(intent!=RBChapterDisplayExplicit&&(![self automaticDisplayIsCurrent:intent path:path]||![self automaticDisplayCanStart:intent])){
            self.busy=self.typographyRendering;
            // A foreground request may finish rendering after backgrounding.
            // Retain at most the ordinary one prepared chapter, without layout.
            if(r&&[self automaticDisplayIsCurrent:intent path:path]){self.preparedChapterPath=path;self.preparedChapter=r;}
            [self controls];[self applyPendingAutomaticChapterDisplay];return;
        }
        if(intent==RBChapterDisplayFollow)self.pendingFollowChapterPath=nil;
        else if(intent==RBChapterDisplayStoppedReading)self.pendingStoppedReadingChapterPath=nil;
        if(hit){
            if(!RBVerifyFindHit([r[@"text"] string],hit)){
                self.busy=NO;self.status.text=@"Search location unavailable. Search again.";[self controls];return;
            }
        }
        if(excerpt&&![RBBookmarkExcerpt([r[@"text"] string],anchor) isEqual:excerpt]){
            self.busy=NO;self.status.text=error.localizedDescription?:@"Bookmark location unavailable";[self controls];return;
        }
        if(!r){self.pendingNavFragment=nil;[self failure:error.localizedDescription?:@"Could not render chapter"];[self publishMedia];return;}
        // Commit verified navigation before narration can scroll the new text.
        // Rejected destinations keep the existing follow mode and anchors.
        if(hit||excerpt)[self beginManualReading];
        if(!self.testStarted)self.testReport[@"chapterRenderSeconds"]=@([NSProcessInfo processInfo].systemUptime-start);
        self.chapterIndex=index;self.chapterPath=path;self.chapter=r;self.currentID=nil;self.reader.attributedString=r[@"text"];
        for(CALayer *layer in self.highlightLayers)[layer removeFromSuperlayer];[self.highlightLayers removeAllObjects];
        [self.reader layoutIfNeeded];[self.reader.attributedTextContentView layoutIfNeeded];
        NSArray *lines=self.reader.attributedTextContentView.layoutFrame.lines;
        if(!self.testStarted){
            self.testReport[@"layoutLines"]=@(lines.count);self.testReport[@"renderedCharacters"]=@([r[@"text"] length]);
            self.testReport[@"chapter"]=path;self.testReport[@"chapterCues"]=r[@"total"];self.testReport[@"chapterMatches"]=r[@"matched"];self.testReport[@"chapterIssues"]=r[@"issues"];
        }
        self.header.text=[NSString stringWithFormat:@"%@  •  %@",self.publication.bookTitle,self.publication.chapterTitles[path]?:path.lastPathComponent.stringByDeletingPathExtension];
        [self rebuildPagesAtOffset:anchor];self.preservesReflowAnchor=YES;self.reflowAnchor=MIN(anchor,[r[@"text"] length]);self.busy=NO;
        self.status.text=[NSString stringWithFormat:@"Ready to read • Section %ld of %lu",(long)index+1,(unsigned long)publication.chapterPaths.count];
        if([path isEqual:self.listeningChapterPath]&&self.playback.cueIndex<self.listeningCues.count)
            [self highlight:self.listeningCues[self.playback.cueIndex][@"fragment"] scroll:[self shouldFollowListeningPosition]];
        [publication warmAroundChapter:index];[self loadVisibleArtwork];
        if(window)[self prepareNextOnlinePage:request];
        if(![self isTestLaunch]&&!publication.online&&publication.bookPath)[[NSUserDefaults standardUserDefaults] setObject:publication.bookPath forKey:@"RBLastPublicationPath"];
        if(completion)completion();
        [self controls];[self savePosition];[self refreshContinuousWindow];
        if(intent==RBChapterDisplayFollow)[self recordLifecycleForegroundFollowIfNeeded];
        [self applyPendingAutomaticChapterDisplay];
    };
    if(prepared){self.preparedChapterHits++;apply(prepared,nil);}
    else dispatch_async(self.work,^{@autoreleasepool{
        NSError *error=nil;publication.renderOptions=renderOptions;
        NSDictionary *rendered=window?[window displayChapter:path error:&error]:[publication renderChapter:path error:&error];
        dispatch_async(dispatch_get_main_queue(),^{apply(rendered,error);});
    }});
}
- (void)openListeningChapter:(NSInteger)index cue:(NSUInteger)cueIndex offset:(double)offset autoplay:(BOOL)autoplay {
    if(index<0||index>=(NSInteger)self.publication.chapterPaths.count)return;
    NSString *path=self.publication.chapterPaths[index];NSArray *cues=self.publication.cuesByChapter[path];
    if(!cues.count)return;
    if(autoplay)[[RBStandaloneAudioSession sharedSession] yieldToOtherPlayback];
    RBListeningSeeked(&_listeningPolicy);
    if(_listeningPolicy.mode==RBSleepSectionEnd&&self.listeningChapterPath&&![self.listeningChapterPath isEqual:path])RBSleepCancel(&_listeningPolicy);
    [self recordListeningPosition];self.openingListening=YES;
    if(!autoplay)[self.playback discardPreparation];
    [self.playback stop];self.listeningChapterPath=path;self.listeningChapterIndex=index;self.listeningCues=cues;
    self.prefetchRequestedFor=nil;self.prefetchReady=nil;
    if(cueIndex>=cues.count){cueIndex=0;offset=0;}
    NSDictionary *saved=self.positionCoordinator.listeningPosition;
    if([saved[@"chapter"] isEqual:path]&&[saved[@"cue"] unsignedIntegerValue]==cueIndex&&
       (![saved[@"fragment"] isEqual:cues[cueIndex][@"fragment"]]||![saved[@"resource"] isEqual:cues[cueIndex][@"audio"]])){cueIndex=0;offset=0;}
    self.openingListening=NO;
    [self.playback openCues:cues start:cueIndex offset:offset autoplay:autoplay];
    [self controls];
}
- (void)loadChapter:(NSInteger)index autoplay:(BOOL)autoplay {
    // Explicit publication/test selection. Ordinary reading navigation uses
    // displayChapter and never replaces the listening timeline.
    if(index<0||index>=(NSInteger)self.publication.chapterPaths.count)return;
    [self savePosition];self.positionCoordinator.followsPlayback=YES;
    NSString *path=self.publication.chapterPaths[index];
    NSDictionary *saved=self.pendingPosition;
    NSUInteger anchor=[saved[@"chapter"] isEqual:path]?[saved[@"textAnchor"] unsignedIntegerValue]:0;
    [self displayChapter:index anchor:anchor completion:^{
        if([self.publication.cuesByChapter[path] count]){
            NSUInteger cue=[saved[@"chapter"] isEqual:path]?[saved[@"cue"] unsignedIntegerValue]:0;
            double offset=[saved[@"chapter"] isEqual:path]?[saved[@"offset"] doubleValue]:0;
            [self openListeningChapter:index cue:cue offset:offset autoplay:autoplay];
        }else{
            [self.playback stop];self.listeningChapterPath=nil;self.listeningCues=nil;self.listeningChapterIndex=NSNotFound;
            [self textOnlyReadyAtAnchor:anchor];
        }
    }];
}
- (void)advanceListeningChapter {
    if([self expireSleepAtSectionEnd:YES])return;
    [self recordListeningPosition];[self savePosition];
    // Continue past silent sections such as part titles. Only when no narration
    // remains does playback stop at the next section and show its text.
    NSInteger next=[self narratedIndexFrom:self.listeningChapterIndex+1];
    if(next==NSNotFound)next=self.listeningChapterIndex+1;
    while(next<(NSInteger)self.publication.chapterPaths.count&&[self.publication.nonlinearChapters containsObject:self.publication.chapterPaths[next]])next++;
    if(next>=(NSInteger)self.publication.chapterPaths.count){RBSleepCancel(&_listeningPolicy);[self updatePlaybackControls];return;}
    NSString *path=self.publication.chapterPaths[next];BOOL timed=[self.publication.cuesByChapter[path] count]>0;
    if(!timed){RBSleepCancel(&_listeningPolicy);[self updatePlaybackControls];}
    if(timed){
        [self beginHandoffTask];
        self.pendingStoppedReadingChapterPath=nil;
        self.pendingFollowChapterPath=self.positionCoordinator.followsPlayback?path:nil;
        [self openListeningChapter:next cue:0 offset:0 autoplay:YES];
    }else if(self.positionCoordinator.followsPlayback&&!self.captionsMode){
        [self cancelAutomaticChapterDisplay];
        [self.playback stop];self.listeningChapterPath=nil;self.listeningCues=nil;self.listeningChapterIndex=NSNotFound;
        self.positionCoordinator.followsPlayback=NO;
        [self.positionCoordinator recordReadingChapter:path textAnchor:0];self.pendingStoppedReadingChapterPath=path;
        [self publishMedia];[self endHandoffTask];[self savePosition];[self controls];
        [self applyPendingAutomaticChapterDisplay];
    }
}
- (void)textOnlyReadyAtAnchor:(NSUInteger)anchor {
    self.busy=self.typographyRendering||self.displayLoading;self.pendingPosition=nil;[self endHandoffTask];[self publishMedia];
    if(!self.listeningChapterPath)[self.playback discardPreparation];self.currentID=nil;self.geometryCount=0;
    self.status.text=[NSString stringWithFormat:self.publication.online?@"Reading online • section %ld/%lu":@"Text only • section %ld/%lu",(long)self.chapterIndex+1,(unsigned long)self.publication.chapterPaths.count];
    if(![self isTestLaunch]&&!self.publication.online&&self.publication.bookPath)[[NSUserDefaults standardUserDefaults] setObject:self.publication.bookPath forKey:@"RBLastPublicationPath"];
    [self applyPendingNavigation];[self controls];[self savePosition];
    self.testReport[@"readySeconds"]=@([NSProcessInfo processInfo].systemUptime-self.beginUptime);
    self.testReport[@"pageCount"]=@(self.pageMap.pages.count);self.testReport[@"textOnly"]=@YES;self.testReport[@"memory"]=RBMemory();
    self.testReport[@"backend"]=self.playback.backendName?:@"";self.testReport[@"diagnostics"]=self.playback.diagnostics?:@{};
    [self.testReport writeToFile:RBReportPath(@"native-startup.plist") atomically:YES];
    if(self.textLibraryTesting&&self.libraryPhase<6)dispatch_async(dispatch_get_main_queue(),^{[self plainBookTestStep];});
    [self startReaderUIValidationIfNeeded];[self observeLibraryIfReady];
}
- (void)playbackState:(RBPlaybackState)state {
    if(state==RBPlaybackPlaying)RBRewindCancel(&_listeningPolicy);
    if(state==RBPlaybackFailed)RBListeningBookChanged(&_listeningPolicy);
    if(state==RBPlaybackLoading)self.status.text=@"Preparing audio resource…";
    if(state==RBPlaybackPaused||state==RBPlaybackPlaying){
        self.busy=self.typographyRendering||self.displayLoading;
        [self endHandoffTask];
        if(![self isTestLaunch]&&!self.publication.online&&self.publication.bookPath)[[NSUserDefaults standardUserDefaults] setObject:self.publication.bookPath forKey:@"RBLastPublicationPath"];
        if(self.pendingPosition){
            NSDictionary *saved=self.pendingPosition;self.pendingPosition=nil;
            if([saved[@"chapter"] isEqual:self.chapterPath]&&[self.positionCoordinator.resumeMode isEqual:@"reading"]){
                NSUInteger anchor=MIN([saved[@"textAnchor"] unsignedIntegerValue],[self.chapter[@"text"] length]);
                [self showPage:[self.pageMap pageForTextOffset:anchor] persist:NO];
                self.preservesReflowAnchor=YES;self.reflowAnchor=anchor;
            }
            if(self.playback.cueIndex<self.listeningCues.count)
                self.restoreEvidence=@{@"expectedCue":saved[@"cue"]?:@0,@"actualCue":@(self.playback.cueIndex),@"expectedAnchor":saved[@"textAnchor"]?:@0,@"actualAnchor":[self.pageMap pageAtIndex:self.pageIndex][@"start"]?:@0,@"expectedOffset":saved[@"offset"]?:@0,@"actualOffset":@(MAX(0,self.playback.time-[self.listeningCues[self.playback.cueIndex][@"begin"] doubleValue]))};
        }
        [self recordListeningPosition];
        if(state==RBPlaybackPlaying&&self.positionCoordinator.followsPlayback)self.positionCoordinator.followsPlayback=YES;
        self.status.text=[NSString stringWithFormat:@"%@ • Section %ld of %lu",state==RBPlaybackPlaying?@"Reading aloud":@"Ready to read",(long)self.chapterIndex+1,(unsigned long)self.publication.chapterPaths.count];
        [self applyPendingNavigation];
        if(!self.testStarted&&(self.testing||self.transitionTesting)){
            self.testStarted=YES;
            self.testReport[@"readySeconds"]=@([NSProcessInfo processInfo].systemUptime-self.beginUptime);
            self.beforeTime=self.playback.time;self.beforeID=self.currentID;self.beforeRects=self.geometryCount;
            self.phaseStart=[NSProcessInfo processInfo].systemUptime;
            self.testPhase=1;
            self.timer=[NSTimer timerWithTimeInterval:0.1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
            [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
            [self.playback play];
        }
        if(self.libraryTesting&&state==RBPlaybackPaused&&self.libraryPhase<5)
            dispatch_async(dispatch_get_main_queue(),^{[self libraryTestStep];});
        if(self.textLibraryTesting&&state==RBPlaybackPaused&&self.libraryPhase<6)
            dispatch_async(dispatch_get_main_queue(),^{[self plainBookTestStep];});
        if(self.lifecycleTesting&&!self.lifecycleStarted&&!self.lifecycleDone){
            self.lifecycleStarted=YES;
            dispatch_async(dispatch_get_main_queue(),^{[self beginLifecycleTest];});
        }
        if(!self.storageTestDone&&(self.storageWriteTest||self.storageRestoreTest||self.cacheRepairTest)){
            self.storageTestDone=YES;
            dispatch_async(dispatch_get_main_queue(),^{[self verifyStorage];});
        }else if(!self.storageWriteTest&&!self.storageRestoreTest&&!self.cacheRepairTest&&state==RBPlaybackPaused)[self savePosition];
        if(!self.testReport[@"readySeconds"]){
            self.testReport[@"readySeconds"]=@([NSProcessInfo processInfo].systemUptime-self.beginUptime);
            self.testReport[@"audioCacheHit"]=@(self.publication.audioCacheHit);
            self.testReport[@"pageCount"]=@(self.pageMap.pages.count);
            self.testReport[@"memory"]=RBMemory();
            if(!self.testing&&!self.transitionTesting){
                self.testReport[@"backend"]=self.playback.backendName?:@"";
                self.testReport[@"diagnostics"]=self.playback.diagnostics?:@{};
                [self.testReport writeToFile:RBReportPath(@"native-startup.plist") atomically:YES];
            }
        }
    }
    if(state==RBPlaybackFinished||state==RBPlaybackFailed)[self endHandoffTask];
    [self publishMedia];[self prefetchIfNeeded];[self controls];
    if(state==RBPlaybackPaused||state==RBPlaybackPlaying){[self applyPendingAutomaticChapterDisplay];[self startReaderUIValidationIfNeeded];[self observeLibraryIfReady];}
}
- (void)annotationsDidChange:(NSNotification *)notification {
    if(notification.object!=self.readingStore||![notification.userInfo[@"book"] isEqual:self.readingKey])return;
    self.annotationChapter=nil;[self refreshPersonalHighlights];
}
- (void)refreshPersonalHighlights {
    [CATransaction begin];[CATransaction setDisableActions:YES];
    for(CALayer *layer in self.annotationLayers)[layer removeFromSuperlayer];
    self.annotationLayers=[NSMutableArray array];
    if(!self.chapter||!self.readingKey){
        self.annotationChapter=nil;self.annotationRanges=nil;self.annotationLayout=nil;[CATransaction commit];return;
    }
    if(self.annotationChapter!=self.chapter){
        NSArray *records=[self.readingStore annotationsForBook:self.readingKey error:nil];
        self.annotationRanges=RBVerifiedAnnotationRanges(self.chapter,self.chapterPath,records);
        self.annotationChapter=self.chapter;
    }
    if(!self.annotationRanges.count){self.annotationLayout=nil;[CATransaction commit];return;}
    DTAttributedTextContentView *view=self.reader.attributedTextContentView;
    NSArray *lines=view.layoutFrame.lines;
    if(self.annotationLayout.lines!=lines)self.annotationLayout=[[RBAnnotationLayout alloc] initWithLines:lines];
    CGRect viewport=[self.reader convertRect:self.reader.bounds toView:view];
    if(!self.reader.scrollEnabled){
        NSDictionary *page=[self.pageMap pageAtIndex:self.pageIndex];
        if(page){CGFloat bottom=[page[@"bottom"] doubleValue];viewport.size.height=MAX(0,MIN(CGRectGetMaxY(viewport),bottom)-viewport.origin.y);}
    }
    NSArray *rectangles=[self.annotationLayout rectanglesForRanges:self.annotationRanges viewport:viewport];
    if(rectangles.count){
        UIBezierPath *path=[UIBezierPath bezierPath];
        for(NSValue *value in rectangles){
            CGRect rect=CGRectOffset(value.CGRectValue,-viewport.origin.x,-viewport.origin.y);
            [path appendPath:[UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:2]];
        }
        CAShapeLayer *layer=[CAShapeLayer layer];layer.frame=viewport;layer.path=path.CGPath;layer.zPosition=1;
        layer.fillColor=[UIColor colorWithRed:1 green:0.91 blue:0.15 alpha:0.28].CGColor;
        [view.layer addSublayer:layer];[self.annotationLayers addObject:layer];
    }
    [CATransaction commit];
}
- (CGRect)drawRange:(NSRange)range layers:(NSMutableArray *)layers color:(UIColor *)color {
    DTAttributedTextContentView *view=self.reader.attributedTextContentView;
    CGRect unionRect=CGRectNull;
    for(DTCoreTextLayoutLine *line in view.layoutFrame.lines){
        NSRange intersection=NSIntersectionRange(range,line.stringRange);
        if(!intersection.length)continue;
        CGFloat first=[line offsetForStringIndex:(NSInteger)intersection.location];
        CGFloat last=[line offsetForStringIndex:(NSInteger)NSMaxRange(intersection)];
        CGRect frame=line.frame;
        CGRect rect=CGRectMake(frame.origin.x+MIN(first,last),frame.origin.y,MAX(1,fabs(last-first)),frame.size.height);
        if(!isfinite(rect.origin.x)||!isfinite(rect.origin.y)||CGRectIsEmpty(rect))continue;
        CALayer *layer=[CALayer layer];layer.frame=rect;layer.cornerRadius=2;
        layer.zPosition=layers==self.findLayers?3:2;
        layer.backgroundColor=color.CGColor;
        [view.layer addSublayer:layer];[layers addObject:layer];unionRect=CGRectUnion(unionRect,rect);
    }
    return unionRect;
}
- (void)highlight:(NSString *)identifier scroll:(BOOL)scroll {
    for(CALayer *layer in self.highlightLayers)[layer removeFromSuperlayer];[self.highlightLayers removeAllObjects];
    self.currentID=identifier;
    if(self.captionsMode){self.geometryCount=0;[self updateCaptions];return;}
    NSValue *rangeValue=self.chapter[@"ranges"][identifier];
    self.geometryCount=0;
    if(!rangeValue)return;
    NSRange range=rangeValue.rangeValue;
    DTAttributedTextContentView *view=self.reader.attributedTextContentView;
    CGRect unionRect=[self drawRange:range layers:self.highlightLayers color:RBReaderNarrationHighlight(self.typographyOptions)];
    self.geometryCount=self.highlightLayers.count;
    if(scroll&&!CGRectIsNull(unionRect)){
        self.preservesReflowAnchor=NO;
        if(self.pageMap&&!self.reader.scrollEnabled){
            [self showPage:[self.pageMap pageForTextOffset:range.location] persist:NO];
        }else{
            CGRect target=[view convertRect:CGRectInset(unionRect,-4,-38) toView:self.reader];
            [self scrollReaderRectToVisible:target];
        }
    }
}
- (void)tick:(NSTimer *)timer {
    if(self.testDone)return;
    double now=[NSProcessInfo processInfo].systemUptime,elapsed=now-self.phaseStart;
    if(elapsed>35){[self.playback pause];[self failure:@"Native playback test phase timed out"];return;}
    if(self.testPhase==1&&elapsed>=4.5){
        double time=self.playback.time;
        BOOL moved=time>self.beforeTime+2.5;
        BOOL changed=self.beforeID.length&&self.currentID.length&&![self.beforeID isEqual:self.currentID];
        // A long opening passage must still be highlighted at this point.
        for(NSDictionary *cue in self.listeningCues)if([cue[@"fragment"] isEqual:self.beforeID]){
            if([cue[@"audio"] isEqual:self.playback.resource]&&[cue[@"end"] doubleValue]>time+.25)changed=[self.beforeID isEqual:self.currentID];
            break;
        }
        BOOL visible=self.beforeRects>0&&self.geometryCount>0;
        BOOL ok=moved&&changed&&visible;
        [self.testReport addEntriesFromDictionary:@{@"ok":@(ok),@"audioAdvanced":@(moved),@"cueChanged":@(changed),@"nativeGlyphHighlight":@(visible),@"beforeSeconds":@(self.beforeTime),@"afterSeconds":@(time),@"beforeFragment":self.beforeID?:@"",@"afterFragment":self.currentID?:@"",@"beforeHighlightRects":@(self.beforeRects),@"afterHighlightRects":@(self.geometryCount),@"muted":@YES,@"memory":RBMemory()}];
        [self.testReport writeToFile:RBReportPath(@"native-text-playback.plist") atomically:YES];
        if(!ok){[self.playback pause];[self failure:@"Initial playback assertion failed"];return;}
        if(!self.transitionTesting){
            [self.playback pause];self.playback.muted=NO;self.testDone=YES;
            [self.timer invalidate];self.timer=nil;
            [self auditAll];return;
        }
        self.transitionReport[@"initialPlayback"]=@YES;
        self.testPhase=2;self.phaseStart=now;
        NSArray *cues=self.chapter[@"cues"];NSDictionary *last=cues.lastObject;
        [self.playback seekToCue:cues.count-1 offset:MAX(0,[last[@"end"] doubleValue]-[last[@"begin"] doubleValue]-0.6) autoplay:YES];
    }else if(self.testPhase==2&&self.chapterIndex==self.initialChapter+1&&self.playback.state==RBPlaybackPlaying&&self.geometryCount>0){
        self.transitionReport[@"chapterHandoff"]=@YES;
        self.transitionReport[@"chapterPrefetchHit"]=@(self.lastAssetPrefetchHit);
        self.transitionReport[@"chapterHandoffSeconds"]=@(self.playback.lastHandoffSeconds);
        self.transitionReport[@"chapterPreparedDecoder"]=@(self.playback.lastHandoffPrepared);
        self.transitionReport[@"chapterPreparedText"]=@(self.preparedChapterHits>0);
        self.transitionReport[@"nextChapter"]=self.chapterPath;
        [self.playback pause];
        NSMutableArray *cases=[NSMutableArray array];
        for(NSUInteger i=0;i<self.publication.chapterPaths.count;i++){
            NSString *chapter=self.publication.chapterPaths[i];
            NSArray *cues=self.publication.cuesByChapter[chapter];
            for(NSUInteger j=1;j<cues.count;j++){
                if(![cues[j-1][@"audio"] isEqual:cues[j][@"audio"]]){
                    [cases addObject:@{@"chapter":chapter,@"chapterIndex":@(i),@"cue":@(j-1)}];
                }
            }
        }
        self.boundaryCases=cases;
        self.boundaryResults=[NSMutableArray array];
        self.boundaryIndex=0;
        self.transitionReport[@"resourceBoundaryCount"]=@(cases.count);
        if(cases.count!=5){[self failure:@"Expected five resource transitions in the Moby-Dick fixture"];return;}
        [self beginBoundaryCase];
    }else if(self.testPhase==3&&!self.busy&&(self.playback.state==RBPlaybackPaused||(self.preparedBoundaryTesting&&self.playback.state==RBPlaybackPlaying))){
        NSArray *cues=self.chapter[@"cues"];
        NSUInteger index=[self.boundaryCases[self.boundaryIndex][@"cue"] unsignedIntegerValue];
        NSDictionary *cue=cues[index];
        self.initialResource=cue[@"audio"];
        self.expectedCue=index+1;
        self.expectedResource=cues[index+1][@"audio"];
        self.expectedBegin=[cues[index+1][@"begin"] doubleValue];
        if(self.preparedBoundaryTesting){
            if(self.playback.state==RBPlaybackPaused){[self.playback play];return;}
            if(![self.playback hasPreparedResource:self.expectedResource])return;
        }
        self.testPhase=4;self.phaseStart=now;self.seekRequested=now;
        [self.playback seekToCue:index offset:MAX(0,[cue[@"end"] doubleValue]-[cue[@"begin"] doubleValue]-0.45) autoplay:YES];
    }else if(self.testPhase==4&&self.playback.state==RBPlaybackPlaying&&self.playback.cueIndex==self.expectedCue&&[self.playback.resource isEqual:self.expectedResource]&&self.geometryCount>0&&self.playback.time>=self.expectedBegin+0.12){
        [self.boundaryResults addObject:@{@"chapter":self.chapterPath,@"from":self.initialResource,@"to":self.playback.resource,@"cue":@(self.playback.cueIndex),@"clockAdvanced":@YES,@"glyphRects":@(self.geometryCount),@"seekToHandoffSeconds":@(now-self.seekRequested),@"prefetched":@(self.lastAssetPrefetchHit),@"audioCacheCount":@(self.lastAudioCacheCount),@"boundaryToPlaySeconds":@(self.playback.lastHandoffSeconds),@"preparedDecoder":@(self.playback.lastHandoffPrepared)}];
        [self.playback pause];
        if(++self.boundaryIndex<self.boundaryCases.count){
            [self beginBoundaryCase];
        }else{
            self.transitionReport[@"resourceHandoff"]=@YES;
            self.transitionReport[@"resourceBoundaries"]=self.boundaryResults;
            self.transitionReport[@"resourceBoundariesPassed"]=@(self.boundaryResults.count);
            self.pauseTime=self.playback.time;
            self.testPhase=5;self.phaseStart=now;
        }
    }else if(self.testPhase==5&&elapsed>=1){
        BOOL stable=fabs(self.pauseTime-self.playback.time)<0.1;
        self.transitionReport[@"pauseStable"]=@(stable);
        self.testPhase=6;self.phaseStart=now;
        [self.playback play];
    }else if(self.testPhase==6&&elapsed>=1.5){
        BOOL resumed=self.playback.time>self.pauseTime+0.8;
        self.transitionReport[@"resumeAdvanced"]=@(resumed);
        BOOL ok=[self.transitionReport[@"initialPlayback"] boolValue]&&[self.transitionReport[@"chapterHandoff"] boolValue]&&[self.transitionReport[@"resourceHandoff"] boolValue]&&[self.transitionReport[@"pauseStable"] boolValue]&&resumed;
        self.transitionReport[@"preparedBoundaryMode"]=@(self.preparedBoundaryTesting);
        if(self.preparedBoundaryTesting){
            for(NSDictionary *result in self.boundaryResults)if(![result[@"preparedDecoder"] boolValue])ok=NO;
            if(![self.transitionReport[@"chapterPreparedText"] boolValue]||![self.transitionReport[@"chapterPreparedDecoder"] boolValue])ok=NO;
        }
        self.transitionReport[@"ok"]=@(ok);self.transitionReport[@"finishedAt"]=[NSDate date];self.transitionReport[@"memory"]=RBMemory();
        self.transitionReport[@"prefetchCompleted"]=@(self.prefetchCompleted);
        self.transitionReport[@"prefetchHits"]=@(self.prefetchHits);
        self.transitionReport[@"preparedDecoderCount"]=@(self.preparedDecoderCount);
        self.transitionReport[@"preparedChapterHits"]=@(self.preparedChapterHits);
        [self.playback pause];self.playback.muted=NO;self.testDone=YES;
        [self.timer invalidate];self.timer=nil;
        self.transitionReport[@"backend"]=self.playback.backendName?:@"";
        self.transitionReport[@"diagnostics"]=self.playback.diagnostics?:@{};
        [self.transitionReport writeToFile:RBReportPath(@"native-playback-transitions.plist") atomically:YES];
        self.status.text=ok?@"Native playback transition tests passed":@"Native playback transition test failed";
        [self controls];
    }
}
- (void)beginBoundaryCase {
    self.testPhase=3;self.phaseStart=[NSProcessInfo processInfo].systemUptime;
    NSInteger index=[self.boundaryCases[self.boundaryIndex][@"chapterIndex"] integerValue];
    [self loadChapter:index autoplay:NO];
}
- (void)auditAll {
    self.auditRunning=YES;[self controls];self.status.text=@"Verifying every SMIL fragment against native rendered text…";
    dispatch_async(self.work,^{@autoreleasepool{
        NSMutableDictionary *result=[[self.publication auditAllChapters] mutableCopy];
        result[@"memory"]=RBMemory();result[@"runID"]=self.testReport[@"runID"]?:@"";
        result[@"startedAt"]=self.testReport[@"startedAt"]?:[NSDate date];result[@"finishedAt"]=[NSDate date];
        [result writeToFile:RBReportPath(@"native-text-coverage.plist") atomically:YES];
        dispatch_async(dispatch_get_main_queue(),^{
            self.auditRunning=NO;[self controls];self.status.text=[NSString stringWithFormat:@"Native text audit: %@ / %@ matched • %@",result[@"verifiedLogicalMatches"],result[@"cues"],[result[@"ok"] boolValue]?@"PASS":@"review needed"];
        });
    }});
}
- (double)testBookTime {
    double time=self.playback.chapterTime;
    for(NSInteger i=0;i<self.listeningChapterIndex&&i<(NSInteger)self.publication.chapterPaths.count;i++){
        NSArray *cues=self.publication.cuesByChapter[self.publication.chapterPaths[i]];
        for(NSDictionary *cue in cues)time+=MAX(0,[cue[@"end"] doubleValue]-[cue[@"begin"] doubleValue]);
    }
    return time;
}
- (BOOL)lifecycleBackendMatches {
    NSString *name=self.playback.backendName?:@"";
    BOOL engine=[name rangeOfString:@"AVAudioEngine"].location!=NSNotFound;
    if(self.forceAudioPlayerFallback)return !engine&&[name rangeOfString:@"AVAudioPlayer"].location!=NSNotFound;
    return engine;
}
- (void)recordLifecycleForegroundFollowIfNeeded {
    if(!self.lifecycleTesting||!self.lifecycleDone||self.lifecycleReport[@"foregroundFollow"]||
       !self.positionCoordinator.followsPlayback||[UIApplication sharedApplication].applicationState!=UIApplicationStateActive)return;
    NSUInteger cue=self.playback.cueIndex;NSString *fragment=cue<self.listeningCues.count?self.listeningCues[cue][@"fragment"]:@"";
    NSValue *range=self.chapter[@"ranges"][fragment];
    BOOL sameChapter=[self.chapterPath isEqual:self.listeningChapterPath];
    BOOL contains=range&&self.pageMap.pages.count&&[self.pageMap pageForTextOffset:range.rangeValue.location]==self.pageIndex;
    // This is a separate post-measurement observation. Keep the original audio
    // result, its clocks, and its pass/fail decision unchanged.
    self.lifecycleReport[@"foregroundFollow"]=@{@"ok":@(sameChapter&&contains),@"runID":self.lifecycleReport[@"runID"]?:@"",@"observedAt":[NSDate date],@"displayedChapter":self.chapterPath?:@"",@"listeningChapter":self.listeningChapterPath?:@"",@"cue":@(cue),@"fragment":fragment,@"page":@(self.pageIndex),@"pageContainsCue":@(contains),@"applicationState":@([UIApplication sharedApplication].applicationState),@"playbackState":@(self.playback.state),@"originalAudioOK":self.lifecycleReport[@"ok"]?:@NO};
    [self.lifecycleReport writeToFile:RBReportPath(@"native-lifecycle-result.plist") atomically:YES];
}
- (void)updateLifecycleDisplayDiagnostics {
    [self.lifecycleReport addEntriesFromDictionary:@{@"displayedChapter":self.chapterPath?:@"",@"listeningChapter":self.listeningChapterPath?:@"",@"pendingFollowChapter":self.pendingFollowChapterPath?:@"",@"pendingStoppedReadingChapter":self.pendingStoppedReadingChapterPath?:@"",@"followPlayback":@(self.positionCoordinator.followsPlayback),@"displayLoading":@(self.displayLoading),@"lastHandoffSeconds":@(self.playback.lastHandoffSeconds),@"lastHandoffPrepared":@(self.playback.lastHandoffPrepared)}];
}
- (void)advanceLifecycleTo:(NSUInteger)phase name:(NSString *)name {
    self.lifecyclePhase=phase;self.lifecyclePhaseName=name;self.lifecyclePhaseStart=[NSProcessInfo processInfo].systemUptime;
    self.lifecycleReport[@"phase"]=name;self.lifecycleReport[@"phaseIndex"]=@(phase);
    self.lifecycleReport[@"backend"]=self.playback.backendName?:@"";
    self.lifecycleReport[@"diagnostics"]=self.playback.diagnostics?:@{};
    [self updateLifecycleDisplayDiagnostics];
    [self.lifecycleReport writeToFile:RBReportPath(@"native-lifecycle-progress.plist") atomically:YES];
}
- (void)beginLifecycleTest {
    if(self.lifecycleDone)return;
    self.playback.muted=YES;self.playback.playbackRate=self.enduranceRate;
    self.backgroundObserved=NO;self.backgroundStart=0;self.backgroundAudioStart=0;
    self.lifecycleReport=[NSMutableDictionary dictionary];
    self.lifecycleReport[@"runID"]=[NSUUID UUID].UUIDString;
    self.lifecycleReport[@"startedAt"]=[NSDate date];
    self.lifecycleReport[@"playbackRate"]=@(self.playback.playbackRate);
    self.lifecycleReport[@"expectedBackend"]=self.forceAudioPlayerFallback?@"AVAudioPlayer":@"AVAudioEngine";
    self.lifecycleReport[@"remoteCommandEvidence"]=@"Direct RBMediaControls handler invocation; physical remote controls are not exercised";
    self.lifecycleReport[@"interruptionEvidence"]=@"Synthetic AVAudioSession notifications; a real competing audio session is not exercised";
    self.lifecycleReport[@"requiredBackgroundSeconds"]=@(self.enduranceTesting?self.enduranceSeconds:60.0);
    self.lifecycleReport[@"readyForBackground"]=@NO;
    self.lifecycleDeadline=[NSProcessInfo processInfo].systemUptime+(self.enduranceTesting?self.enduranceSeconds+240:240);
    [self advanceLifecycleTo:0 name:@"initial-ready"];
    [self.lifecycleTimer invalidate];
    self.lifecycleTimer=[NSTimer timerWithTimeInterval:0.1 target:self selector:@selector(lifecycleTick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.lifecycleTimer forMode:NSRunLoopCommonModes];
}
- (void)lifecycleTick:(NSTimer *)timer {
    if(self.lifecycleDone)return;
    double now=[NSProcessInfo processInfo].systemUptime,phaseElapsed=now-self.lifecyclePhaseStart;
    RBPlaybackState state=self.playback.state;
    if(state==RBPlaybackFailed){[self finishLifecycle:NO reason:[NSString stringWithFormat:@"Playback failed during %@",self.lifecyclePhaseName]];return;}
    if(now>self.lifecycleDeadline){[self finishLifecycle:NO reason:[NSString stringWithFormat:@"Lifecycle deadline expired during %@",self.lifecyclePhaseName]];return;}
    if(self.lifecyclePhase<14&&phaseElapsed>12){
        [self finishLifecycle:NO reason:[NSString stringWithFormat:@"Lifecycle phase '%@' timed out after %.1f seconds (state %ld, backend %@)",self.lifecyclePhaseName,phaseElapsed,(long)state,self.playback.backendName?:@"unavailable"]];return;
    }
    if((state==RBPlaybackPlaying||state==RBPlaybackPaused)&&![self lifecycleBackendMatches]){
        [self finishLifecycle:NO reason:[NSString stringWithFormat:@"Expected %@ but observed %@ during %@",self.lifecycleReport[@"expectedBackend"],self.playback.backendName?:@"no backend",self.lifecyclePhaseName]];return;
    }
    switch(self.lifecyclePhase){
    case 0:{
        if(self.busy||state==RBPlaybackLoading)return;
        if(state!=RBPlaybackPaused){[self finishLifecycle:NO reason:@"Initial lifecycle position was not paused"];return;}
        NSDictionary *metadata=[MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
        BOOL metadataOK=[metadata[MPMediaItemPropertyAlbumTitle] isEqual:self.publication.bookTitle]&&[metadata[MPMediaItemPropertyPlaybackDuration] doubleValue]>0;
        self.lifecycleReport[@"nowPlayingMetadata"]=@(metadataOK);self.lifecycleReport[@"remoteHandlersRegistered"]=@(self.media.registered);
        if(!metadataOK||!self.media.registered){[self finishLifecycle:NO reason:@"Media metadata or remote handler registration was unavailable"];return;}
        self.lifecycleStableTime=self.playback.chapterTime;
        if([self.media play:nil]!=RBRemoteSuccess){[self finishLifecycle:NO reason:@"Direct play handler rejected the command"];return;}
        [self advanceLifecycleTo:1 name:@"remote-play-ready"];break;
    }
    case 1:
        if(state!=RBPlaybackPlaying||self.playback.chapterTime<self.lifecycleStableTime+0.2)return;
        self.lifecycleReport[@"directPlay"]=@YES;self.lifecycleStableTime=self.playback.chapterTime;
        if([self.media pause:nil]!=RBRemoteSuccess){[self finishLifecycle:NO reason:@"Direct pause handler rejected the command"];return;}
        [self advanceLifecycleTo:2 name:@"remote-pause-stable"];break;
    case 2:
        if(state!=RBPlaybackPaused||phaseElapsed<0.5)return;
        if(fabs(self.playback.chapterTime-self.lifecycleStableTime)>0.2){[self finishLifecycle:NO reason:@"Playback clock moved while paused"];return;}
        self.lifecycleReport[@"directPause"]=@YES;self.lifecycleReport[@"pauseClockStable"]=@YES;
        self.lifecycleStableTime=self.playback.chapterTime;
        if([self.media play:nil]!=RBRemoteSuccess){[self finishLifecycle:NO reason:@"Resume play handler rejected the command"];return;}
        [self advanceLifecycleTo:3 name:@"remote-resume-ready"];break;
    case 3:
        if(state!=RBPlaybackPlaying||self.playback.chapterTime<self.lifecycleStableTime+0.2)return;
        self.lifecycleReport[@"directResume"]=@YES;
        self.lifecycleExpectedTime=MIN(MAX(0,self.playback.chapterDuration-0.01),self.playback.chapterTime+30);
        self.lifecycleReport[@"skipForwardExpected"]=@(self.lifecycleExpectedTime);
        if([self.media forward:nil]!=RBRemoteSuccess){[self finishLifecycle:NO reason:@"Forward handler rejected the command"];return;}
        [self advanceLifecycleTo:4 name:@"skip-forward-ready"];break;
    case 4:
        if(state!=RBPlaybackPlaying)return;
        if(fabs(self.playback.chapterTime-self.lifecycleExpectedTime)>1.0){[self finishLifecycle:NO reason:@"Forward seek did not reach the requested logical time"];return;}
        self.lifecycleReport[@"skipForward"]=@YES;self.lifecycleReport[@"skipForwardActual"]=@(self.playback.chapterTime);
        self.lifecycleExpectedTime=MAX(0,self.playback.chapterTime-15);
        self.lifecycleReport[@"skipBackwardExpected"]=@(self.lifecycleExpectedTime);
        if([self.media backward:nil]!=RBRemoteSuccess){[self finishLifecycle:NO reason:@"Backward handler rejected the command"];return;}
        [self advanceLifecycleTo:5 name:@"skip-backward-ready"];break;
    case 5:
        if(state!=RBPlaybackPlaying)return;
        if(fabs(self.playback.chapterTime-self.lifecycleExpectedTime)>1.0){[self finishLifecycle:NO reason:@"Backward seek did not reach the requested logical time"];return;}
        self.lifecycleReport[@"skipBackward"]=@YES;self.lifecycleReport[@"skipBackwardActual"]=@(self.playback.chapterTime);
        self.lifecycleStableTime=self.playback.chapterTime;
        [[NSNotificationCenter defaultCenter] postNotificationName:AVAudioSessionInterruptionNotification object:[AVAudioSession sharedInstance] userInfo:@{AVAudioSessionInterruptionTypeKey:@(AVAudioSessionInterruptionTypeBegan)}];
        [self advanceLifecycleTo:6 name:@"synthetic-interruption-paused"];break;
    case 6:
        if(state!=RBPlaybackPaused||phaseElapsed<0.5)return;
        if(fabs(self.playback.chapterTime-self.lifecycleStableTime)>0.25){[self finishLifecycle:NO reason:@"Playback clock moved during synthetic interruption"];return;}
        self.lifecycleReport[@"syntheticInterruptionPauses"]=@YES;self.lifecycleStableTime=self.playback.chapterTime;
        [[NSNotificationCenter defaultCenter] postNotificationName:AVAudioSessionInterruptionNotification object:[AVAudioSession sharedInstance] userInfo:@{AVAudioSessionInterruptionTypeKey:@(AVAudioSessionInterruptionTypeEnded),AVAudioSessionInterruptionOptionKey:@(AVAudioSessionInterruptionOptionShouldResume)}];
        [self advanceLifecycleTo:7 name:@"synthetic-interruption-resumed"];break;
    case 7:
        if(state!=RBPlaybackPlaying||self.playback.chapterTime<self.lifecycleStableTime+0.2)return;
        self.lifecycleReport[@"syntheticInterruptionResumes"]=@YES;
        [[NSNotificationCenter defaultCenter] postNotificationName:AVAudioSessionInterruptionNotification object:[AVAudioSession sharedInstance] userInfo:@{AVAudioSessionInterruptionTypeKey:@(AVAudioSessionInterruptionTypeBegan)}];
        [self advanceLifecycleTo:8 name:@"interruption-manual-pause"];break;
    case 8:
        if(state!=RBPlaybackPaused)return;
        if([self.media pause:nil]!=RBRemoteSuccess){[self finishLifecycle:NO reason:@"Manual pause during interruption was rejected"];return;}
        self.lifecycleStableTime=self.playback.chapterTime;
        [[NSNotificationCenter defaultCenter] postNotificationName:AVAudioSessionInterruptionNotification object:[AVAudioSession sharedInstance] userInfo:@{AVAudioSessionInterruptionTypeKey:@(AVAudioSessionInterruptionTypeEnded),AVAudioSessionInterruptionOptionKey:@(AVAudioSessionInterruptionOptionShouldResume)}];
        [self advanceLifecycleTo:9 name:@"manual-pause-suppresses-resume"];break;
    case 9:
        if(state==RBPlaybackLoading||phaseElapsed<0.5)return;
        if(state!=RBPlaybackPaused||fabs(self.playback.chapterTime-self.lifecycleStableTime)>0.25){[self finishLifecycle:NO reason:@"Explicit pause did not suppress interruption recovery"];return;}
        self.lifecycleReport[@"manualPauseSuppressesInterruptionResume"]=@YES;
        self.lifecycleStableTime=self.playback.chapterTime;
        if([self.media play:nil]!=RBRemoteSuccess){[self finishLifecycle:NO reason:@"Play after interruption test was rejected"];return;}
        [self advanceLifecycleTo:10 name:@"route-test-playing"];break;
    case 10:
        if(state!=RBPlaybackPlaying||self.playback.chapterTime<self.lifecycleStableTime+0.2)return;
        self.lifecycleStableTime=self.playback.chapterTime;
        [[NSNotificationCenter defaultCenter] postNotificationName:AVAudioSessionRouteChangeNotification object:[AVAudioSession sharedInstance] userInfo:@{AVAudioSessionRouteChangeReasonKey:@(AVAudioSessionRouteChangeReasonOldDeviceUnavailable)}];
        [self advanceLifecycleTo:11 name:@"synthetic-route-pause"];break;
    case 11:
        if(state!=RBPlaybackPaused||phaseElapsed<0.3)return;
        if(fabs(self.playback.chapterTime-self.lifecycleStableTime)>0.25){[self finishLifecycle:NO reason:@"Audio continued after the simulated old-device-unavailable route event"];return;}
        self.lifecycleReport[@"syntheticRouteChangePauses"]=@YES;
        if(self.playback.chapterDuration<39){[self finishLifecycle:NO reason:@"Lifecycle chapter is too short for the boundary test"];return;}
        self.lifecycleExpectedTime=MAX(0,self.playback.chapterDuration-38);
        self.lifecycleReport[@"backgroundSeekExpected"]=@(self.lifecycleExpectedTime);
        [self.playback skipBySeconds:self.lifecycleExpectedTime-self.playback.chapterTime];
        [self advanceLifecycleTo:12 name:@"background-boundary-seek-ready"];break;
    case 12:
        if(state!=RBPlaybackPaused)return;
        if(fabs(self.playback.chapterTime-self.lifecycleExpectedTime)>0.25){[self finishLifecycle:NO reason:@"Background preparation seek did not reach the requested logical time"];return;}
        self.lifecycleReport[@"backgroundSeekActual"]=@(self.playback.chapterTime);
        if([self.media play:nil]!=RBRemoteSuccess){[self finishLifecycle:NO reason:@"Background playback start was rejected"];return;}
        [self advanceLifecycleTo:13 name:@"background-play-ready"];break;
    case 13:
        if(state!=RBPlaybackPlaying)return;
        self.lifecycleReport[@"readyForBackground"]=@YES;self.lifecycleReport[@"preparedChapterAtReady"]=self.preparedChapterPath?:@"";
        self.status.text=@"Background test ready. Keep the reader running and open Settings.";
        [self advanceLifecycleTo:14 name:@"waiting-for-background"];break;
    case 14:
        if(!self.backgroundObserved){
            if(phaseElapsed>60)[self finishLifecycle:NO reason:@"No background transition occurred within 60 seconds of readyForBackground"];
            return;
        }
        [self advanceLifecycleTo:15 name:@"measuring-background-playback"];break;
    case 15:{
        double required=self.enduranceTesting?self.enduranceSeconds:60.0,elapsed=now-self.backgroundStart;
        double advance=[self testBookTime]-self.backgroundAudioStart;
        if([UIApplication sharedApplication].applicationState!=UIApplicationStateBackground){[self finishLifecycle:NO reason:@"Reader returned to the foreground before the background measurement finished"];return;}
        if(elapsed>required+12){[self finishLifecycle:NO reason:@"Background playback did not reach a stable playing state by its deadline"];return;}
        if(now-self.lifecycleLastProgress>=10){
            self.lifecycleLastProgress=now;self.lifecycleReport[@"backgroundSeconds"]=@(elapsed);self.lifecycleReport[@"audioAdvanceSeconds"]=@(advance);
            self.lifecycleReport[@"expectedAudioAdvanceSeconds"]=@(elapsed*self.playback.playbackRate);self.lifecycleReport[@"clockErrorSeconds"]=@(advance-elapsed*self.playback.playbackRate);
            self.lifecycleReport[@"backend"]=self.playback.backendName?:@"";self.lifecycleReport[@"diagnostics"]=self.playback.diagnostics?:@{};
            [self updateLifecycleDisplayDiagnostics];
            [self.lifecycleReport writeToFile:RBReportPath(@"native-lifecycle-progress.plist") atomically:YES];
        }
        if(elapsed<required||state==RBPlaybackLoading)return;
        BOOL handoff=self.listeningChapterIndex>self.backgroundChapter;
        double expectedAdvance=elapsed*self.playback.playbackRate;
        BOOL clockTracksWall=fabs(advance-expectedAdvance)<=2.0;
        [self.lifecycleReport addEntriesFromDictionary:@{@"backgroundSeconds":@(elapsed),@"audioAdvanceSeconds":@(advance),@"expectedAudioAdvanceSeconds":@(expectedAdvance),@"clockErrorSeconds":@(advance-expectedAdvance),@"chapterHandoff":@(handoff),@"endChapter":self.listeningChapterPath?:@"",@"handoffSeconds":@(self.playback.lastHandoffSeconds),@"preparedDecoder":@(self.playback.lastHandoffPrepared),@"preparedChapterHits":@(self.preparedChapterHits),@"prefetchHits":@(self.prefetchHits),@"prefetchCompleted":@(self.prefetchCompleted),@"audioCacheCount":@(self.lastAudioCacheCount),@"backgroundState":@([UIApplication sharedApplication].applicationState),@"playbackStateAtMeasurement":@(state)}];
        if(state!=RBPlaybackPlaying){[self finishLifecycle:NO reason:@"Playback was not playing at the end of the background measurement"];return;}
        if(!handoff){[self finishLifecycle:NO reason:@"Background narration did not cross the prepared chapter boundary"];return;}
        if(!clockTracksWall){[self finishLifecycle:NO reason:[NSString stringWithFormat:@"Background source clock differed from rate-adjusted elapsed time by %.3f seconds",advance-expectedAdvance]];return;}
        [self finishLifecycle:YES reason:nil];break;
    }
    default:[self finishLifecycle:NO reason:@"Unknown lifecycle phase"];break;
    }
}
- (void)finishLifecycle:(BOOL)ok reason:(NSString *)reason {
    if(self.lifecycleDone)return;
    self.lifecycleDone=YES;[self.lifecycleTimer invalidate];self.lifecycleTimer=nil;
    self.lifecycleReport[@"ok"]=@(ok);self.lifecycleReport[@"finishedAt"]=[NSDate date];
    self.lifecycleReport[@"phase"]=self.lifecyclePhaseName?:@"";
    self.lifecycleReport[@"phaseIndex"]=@(self.lifecyclePhase);
    self.lifecycleReport[@"backend"]=self.playback.backendName?:@"";
    self.lifecycleReport[@"diagnostics"]=self.playback.diagnostics?:@{};
    self.lifecycleReport[@"memory"]=RBMemory();
    [self updateLifecycleDisplayDiagnostics];
    if(reason.length)self.lifecycleReport[@"error"]=reason;
    [self.lifecycleReport writeToFile:RBReportPath(@"native-lifecycle-result.plist") atomically:YES];
    [self.playback pause];self.playback.muted=NO;
    self.status.text=ok?@"Background playback and recovery checks passed":reason?:@"Lifecycle validation failed";
    [self controls];
}
- (void)libraryTestStep {
    if(self.busy||self.playback.state!=RBPlaybackPaused)return;
    NSString *legacy=[RBLocalLibrary legacyBookPath];
    if(self.libraryPhase==0){
        NSArray *books=[RBLocalLibrary books];
        for(NSDictionary *row in books)if([[row[@"path"] lastPathComponent] isEqual:@"Minstrel-library-fixture.epub"])self.fixturePath=row[@"path"];
        self.libraryReport[@"discoveredBooks"]=@(books.count);
        self.libraryReport[@"legacyChapterCount"]=@(self.publication.chapterPaths.count);
        if(!self.fixturePath||![self.publication.bookPath isEqual:legacy]){[self failure:@"Library fixture or original book unavailable"];return;}
        self.libraryPhase=1;[self openPublication:self.fixturePath];
    }else if(self.libraryPhase==1){
        BOOL metadata=[self.publication.bookTitle isEqual:@"Native Library Fixture"]&&[self.publication.author isEqual:@"Minstrel Tests"];
        BOOL nav=self.publication.chapterPaths.count==2&&[self.publication.chapterTitles[self.publication.chapterPaths[0]] isEqual:@"First section"]&&[self.publication.chapterTitles[self.publication.chapterPaths[1]] isEqual:@"Second section"];
        self.libraryReport[@"metadata"]=@(metadata);self.libraryReport[@"navigation"]=@(nav);
        if(!metadata||!nav){[self failure:@"Fixture metadata or navigation mismatch"];return;}
        self.libraryPhase=2;[self loadChapter:1 autoplay:NO];
    }else if(self.libraryPhase==2){
        [self.playback seekToCue:1 offset:0.25 autoplay:NO];
        BOOL saved=[self savePosition];
        NSError *error=nil;self.librarySaved=[self.readingStore positionForBook:self.readingKey error:&error];
        self.libraryReport[@"selectedChapter"]=self.chapterPath?:@"";
        self.libraryReport[@"savedFixturePosition"]=self.librarySaved?:@{};
        if(!saved||!self.librarySaved||error){[self failure:@"Fixture position could not be saved"];return;}
        self.libraryPhase=3;[self openPublication:legacy];
    }else if(self.libraryPhase==3){
        if(![self.publication.bookPath isEqual:legacy]){[self failure:@"Original book could not be reopened"];return;}
        self.libraryReport[@"originalReopened"]=@YES;
        self.libraryPhase=4;[self openPublication:self.fixturePath];
    }else if(self.libraryPhase==4){
        self.libraryPhase=5;
        // A paused book following narration displays the listening chapter.
        // Its independently saved manual position must also survive reopening.
        NSDictionary *reading=self.positionCoordinator.readingPosition;
        NSString *selected=self.libraryReport[@"selectedChapter"];
        BOOL manual=[reading[@"chapter"] isEqual:self.librarySaved[@"chapter"]]&&
                    [reading[@"textAnchor"] isEqual:self.librarySaved[@"textAnchor"]];
        BOOL narration=[selected isEqual:self.librarySaved[@"listeningChapter"]]&&
                       [self.listeningChapterPath isEqual:selected]&&[self.chapterPath isEqual:selected]&&
                       [self.librarySaved[@"resumeMode"] isEqual:@"listening"]&&self.positionCoordinator.followsPlayback&&
                       self.playback.cueIndex==1&&[self.librarySaved[@"cue"] unsignedIntegerValue]==1&&
                       self.listeningCues.count>1&&fabs(self.playback.time-([self.listeningCues[1][@"begin"] doubleValue]+0.25))<0.15;
        self.libraryReport[@"manualPositionRestored"]=@(manual);
        self.libraryReport[@"listeningPositionRestored"]=@(narration);
        self.libraryReport[@"restoredDisplayChapter"]=self.chapterPath?:@"";
        self.libraryReport[@"restoredSnapshot"]=self.positionCoordinator.snapshot?:@{};
        BOOL restored=manual&&narration;
        self.libraryReport[@"restoredFixturePosition"]=@(restored);
        self.libraryReport[@"ok"]=@(restored&&[self.libraryReport[@"metadata"] boolValue]&&[self.libraryReport[@"navigation"] boolValue]&&[self.libraryReport[@"originalReopened"] boolValue]);
        [self.libraryReport writeToFile:RBReportPath(@"native-library-result.plist") atomically:YES];
        self.status.text=restored?@"Native library test passed":@"Native library restore failed";
    }
}
- (void)plainBookTestStep {
    if(self.busy)return;
    NSString *legacy=[RBLocalLibrary legacyBookPath];
    if(self.libraryPhase==0){
        NSArray *books=[RBLocalLibrary books];
        for(NSDictionary *row in books){
            NSString *name=[row[@"path"] lastPathComponent];
            if([name isEqual:@"Minstrel-plain2-fixture.epub"])self.plainFixturePath=row[@"path"];
            if([name isEqual:@"Minstrel-plain3-fixture.epub"])self.fixturePath=row[@"path"];
        }
        if(!self.plainFixturePath||!self.fixturePath||self.publication.chapterPaths.count!=145||self.publication.timedChapterCount!=137){[self failure:@"Expected both text fixtures and original complete spine"];return;}
        self.plainReport[@"originalSpineCount"]=@(self.publication.chapterPaths.count);
        self.plainReport[@"originalTimedCount"]=@(self.publication.timedChapterCount);
        RBTextAudit *publication=self.publication;
        self.busy=YES;[self controls];
        dispatch_async(self.work,^{@autoreleasepool{
            NSMutableArray *rows=[NSMutableArray array];BOOL ok=YES;
            for(NSString *chapter in publication.chapterPaths){
                if([publication.cuesByChapter[chapter] count])continue;
                @autoreleasepool{
                    NSError *error=nil;NSDictionary *rendered=[publication renderChapter:chapter error:&error];
                    NSUInteger count=[rendered[@"text"] length];if(!count)ok=NO;
                    [rows addObject:@{@"chapter":chapter,@"characters":@(count),@"ok":@(count>0),@"error":error.localizedDescription?:@""}];
                }
            }
            dispatch_async(dispatch_get_main_queue(),^{
                self.busy=NO;self.plainReport[@"originalUntimedSections"]=rows;
                if(!ok||rows.count!=8){[self failure:@"Original untimed section rendering failed"];return;}
                self.libraryPhase=1;[self openPublication:self.plainFixturePath];
            });
        }});
    }else if(self.libraryPhase==1){
        BOOL valid=[self.publication.bookTitle isEqual:@"Native Plain EPUB 2"]&&self.publication.timedChapterCount==0&&self.publication.chapterPaths.count==2&&self.publication.navigationEntries.count==3&&self.playback.state==RBPlaybackIdle&&!self.playButton.enabled;
        self.plainReport[@"epub2NCX"]=@(valid);
        if(!valid){[self failure:@"EPUB2 metadata, NCX or text-only state failed"];return;}
        self.libraryPhase=2;
        [self navigateToChapter:1 fragment:@"middle"];
    }else if(self.libraryPhase==2){
        NSValue *target=self.chapter[@"ranges"][@"middle"];
        NSUInteger expected=target?[self.pageMap pageForTextOffset:target.rangeValue.location]:0;
        BOOL nav=target&&expected>0&&expected==self.pageIndex;
        self.plainReport[@"fragmentNavigation"]=@(nav);
        if(!nav||![self savePosition]){[self failure:@"Text-only fragment navigation or save failed"];return;}
        self.plainSaved=[self.readingStore positionForBook:self.readingKey error:nil];
        self.plainReport[@"savedPlainPosition"]=self.plainSaved?:@{};
        self.libraryPhase=3;[self openPublication:self.fixturePath];
    }else if(self.libraryPhase==3){
        BOOL valid=[self.publication.bookTitle isEqual:@"Native Plain EPUB 3"]&&self.publication.timedChapterCount==0&&self.publication.chapterPaths.count==2&&self.publication.navigationEntries.count==3&&self.playback.state==RBPlaybackIdle;
        self.plainReport[@"epub3TextOnly"]=@(valid);
        if(!valid){[self failure:@"Plain EPUB3 navigation failed"];return;}
        self.libraryPhase=4;[self openPublication:legacy];
    }else if(self.libraryPhase==4){
        self.plainReport[@"originalReopened"]=@([self.publication.bookPath isEqual:legacy]);
        self.libraryPhase=5;[self openPublication:self.plainFixturePath];
    }else if(self.libraryPhase==5){
        self.libraryPhase=6;
        NSDictionary *restored=[self.readingStore positionForBook:self.readingKey error:nil];
        BOOL ok=[self.chapterPath isEqual:self.plainSaved[@"chapter"]]&&[restored[@"textAnchor"] isEqual:self.plainSaved[@"textAnchor"]]&&[[self.pageMap pageAtIndex:self.pageIndex][@"start"] isEqual:self.plainSaved[@"textAnchor"]]&&self.playback.state==RBPlaybackIdle;
        self.plainReport[@"positionRestored"]=@(ok);
        self.plainReport[@"ok"]=@(ok&&[self.plainReport[@"epub2NCX"] boolValue]&&[self.plainReport[@"epub3TextOnly"] boolValue]&&[self.plainReport[@"fragmentNavigation"] boolValue]&&[self.plainReport[@"originalReopened"] boolValue]);
        [self.plainReport writeToFile:RBReportPath(@"native-plain-result.plist") atomically:YES];
        self.status.text=ok?@"Plain EPUB tests passed":@"Plain EPUB position restore failed";
    }
}
- (void)verifyStorage {
    NSMutableDictionary *report=[NSMutableDictionary dictionary];
    report[@"structureCacheHit"]=@(self.publication.structureCacheHit);
    report[@"indexCacheHit"]=@(self.publication.indexCacheHit);
    report[@"audioCacheHit"]=@(self.publication.audioCacheHit);
    report[@"readySeconds"]=@([NSProcessInfo processInfo].systemUptime-self.beginUptime);
    report[@"chapter"]=self.chapterPath?:@"";
    report[@"pageCount"]=@(self.pageMap.pages.count);
    report[@"memory"]=RBMemory();
    if(self.cacheRepairTest){
        report[@"ok"]=@(!self.publication.structureCacheHit&&self.chapter!=nil&&self.geometryCount>0);
        [report writeToFile:RBReportPath(@"native-cache-repair.plist") atomically:YES];return;
    }
    if(self.storageWriteTest){
        NSArray *pages=self.pageMap.pages;
        if(pages.count<3||![self.chapter[@"cues"] count]){
            report[@"ok"]=@NO;report[@"error"]=@"Storage validation needs three pages and a narrated opening section.";
            [report writeToFile:RBReportPath(@"native-storage-write.plist") atomically:YES];
            return;
        }
        NSUInteger lines=0,last=0;
        BOOL complete=pages.count>1&&!self.pageMap.oversizedLine;
        for(NSDictionary *page in pages){
            NSUInteger start=[page[@"start"] unsignedIntegerValue],end=[page[@"end"] unsignedIntegerValue];
            if(start!=last||end<=start||[page[@"firstLine"] unsignedIntegerValue]!=lines)complete=NO;
            lines+=[page[@"lineCount"] unsignedIntegerValue];last=end;
        }
        complete=complete&&last==[self.chapter[@"text"] length]&&lines==self.reader.attributedTextContentView.layoutFrame.lines.count;
        report[@"pageCoverage"]=@(complete);
        [self showPage:0 persist:NO];[self nextPage];
        BOOL next=self.pageIndex==1&&fabs(self.reader.contentOffset.y-([pages[1][@"top"] doubleValue]+self.reader.attributedTextContentView.frame.origin.y-self.reader.contentInset.top))<1;
        [self previousPage];
        BOOL previous=self.pageIndex==0&&fabs(self.reader.contentOffset.y-([pages[0][@"top"] doubleValue]+self.reader.attributedTextContentView.frame.origin.y-self.reader.contentInset.top))<1;
        [self showPage:pages.count-1 persist:NO];
        BOOL lastVisible=fabs(self.reader.contentOffset.y-([pages.lastObject[@"top"] doubleValue]+self.reader.attributedTextContentView.frame.origin.y-self.reader.contentInset.top))<1;
        NSUInteger anchor=[pages[2][@"start"] unsignedIntegerValue];
        RBPageMap *shorter=[[RBPageMap alloc] initWithLines:self.reader.attributedTextContentView.layoutFrame.lines usableHeight:self.reader.bounds.size.height/2 text:[self.chapter[@"text"] string]];
        NSDictionary *shortPage=[shorter pageAtIndex:[shorter pageForTextOffset:anchor]];
        BOOL repagination=[shortPage[@"start"] unsignedIntegerValue]<=anchor&&[shortPage[@"end"] unsignedIntegerValue]>anchor&&shorter.pages.count>pages.count;
        report[@"lastPageVisible"]=@(lastVisible);report[@"repaginationAnchor"]=@(repagination);
        report[@"pageTurnForward"]=@(next);report[@"pageTurnBackward"]=@(previous);
        NSUInteger seek=MIN((NSUInteger)12,[self.chapter[@"cues"] count]-1);
        [self.playback seekToCue:seek offset:0.25 autoplay:NO];
        [self beginManualReading];
        [self showPage:2 persist:NO];[self recordReadingPosition];
        BOOL saved=[self savePosition];
        NSError *error=nil;NSDictionary *row=[self.readingStore positionForBook:self.readingKey error:&error];
        report[@"savedPosition"]=row?:@{};
        BOOL independent=[row[@"textAnchor"] unsignedIntegerValue]==anchor&&[row[@"cue"] unsignedIntegerValue]==seek&&
                         fabs([row[@"offset"] doubleValue]-0.25)<0.15&&[row[@"resumeMode"] isEqual:@"reading"];
        report[@"independentPositions"]=@(independent);
        report[@"ok"]=@(complete&&next&&previous&&lastVisible&&repagination&&saved&&independent&&!error&&!self.storageFailed);
        [report writeToFile:RBReportPath(@"native-storage-write.plist") atomically:YES];
    }else{
        NSDictionary *e=self.restoreEvidence;
        BOOL restored=e&&[e[@"expectedCue"] isEqual:e[@"actualCue"]]&&[e[@"expectedAnchor"] isEqual:e[@"actualAnchor"]]&&fabs([e[@"expectedOffset"] doubleValue]-[e[@"actualOffset"] doubleValue])<0.15;
        report[@"restore"]=e?:@{};
        report[@"ok"]=@(restored&&self.publication.structureCacheHit&&self.publication.indexCacheHit&&self.publication.audioCacheHit&&self.playback.state==RBPlaybackPaused&&!self.storageFailed);
        [report writeToFile:RBReportPath(@"native-storage-restore.plist") atomically:YES];
    }
}
- (RBSleepMode)sleepMode {return _listeningPolicy.mode;}
- (BOOL)stoppedAtSleepBoundary {return _listeningPolicy.stoppedAtBoundary;}
- (BOOL)configureSleepMode:(RBSleepMode)mode duration:(double)seconds {
    if(mode!=RBSleepOff&&(!self.readingKey.length||(!self.listeningCues.count&&!self.positionCoordinator.listeningPosition)))return NO;
    BOOL ok=RBSleepArm(&_listeningPolicy,mode,seconds,RBListeningWall(),RBListeningUptime());
    if(ok)[self updatePlaybackControls];
    return ok;
}
- (void)setAutomaticRewindSeconds:(unsigned)seconds {
    RBRewindSet(&_listeningPolicy,seconds);
    if(![self isTestLaunch])[[NSUserDefaults standardUserDefaults] setInteger:_listeningPolicy.rewindSeconds forKey:@"RBAutomaticRewindSeconds"];
    [self updatePlaybackControls];
}
- (void)showListeningOptions {
    if(self.presentedViewController||self.auditRunning||!self.readingKey.length)return;
    [self expireSleepAtSectionEnd:NO];
    double remaining=RBSleepRemaining(&_listeningPolicy,RBListeningWall(),RBListeningUptime());
    NSString *timerDetail=_listeningPolicy.mode==RBSleepCountdown?[NSString stringWithFormat:@"Currently %u min remaining",(unsigned)ceil(remaining/60)]:_listeningPolicy.mode==RBSleepSectionEnd?@"Currently stops at section end":@"Currently off";
    NSMutableArray *entries=[NSMutableArray arrayWithObject:@{@"title":@"Sleep timer: Off",@"detail":timerDetail,@"kind":@"sleep",@"mode":@(RBSleepOff),@"seconds":@0,@"selected":@(_listeningPolicy.mode==RBSleepOff)}];
    for(NSNumber *minutes in @[@5,@10,@15,@30,@45,@60,@90]){
        double seconds=60*minutes.doubleValue;
        [entries addObject:@{@"title":[NSString stringWithFormat:@"Sleep after %@ min",minutes],@"detail":@"Elapsed time, including pauses; starts now",@"kind":@"sleep",@"mode":@(RBSleepCountdown),@"seconds":@(seconds),@"selected":@(_listeningPolicy.mode==RBSleepCountdown&&_listeningPolicy.duration==seconds)}];
    }
    [entries addObject:@{@"title":@"Sleep at end of listening section",@"detail":@"Stop before the next narrated section starts",@"kind":@"sleep",@"mode":@(RBSleepSectionEnd),@"seconds":@0,@"selected":@(_listeningPolicy.mode==RBSleepSectionEnd)}];
    for(NSNumber *seconds in @[@0,@5,@10,@15,@30]){
        NSString *title=seconds.unsignedIntValue?[NSString stringWithFormat:@"Automatic rewind: %@ s",seconds]:@"Automatic rewind: Off";
        [entries addObject:@{@"title":title,@"detail":@"When explicitly resuming after a pause of at least five seconds",@"kind":@"rewind",@"seconds":seconds,@"selected":@(_listeningPolicy.rewindSeconds==seconds.unsignedIntValue)}];
    }
    NSString *key=self.readingKey;
    __weak RBReader *weakSelf=self;
    [self presentSelection:@"Sleep timer & rewind" entries:entries action:^(NSDictionary *row){
        RBReader *r=weakSelf;if(!r||![r.readingKey isEqual:key])return;
        if([row[@"kind"] isEqual:@"sleep"])[r configureSleepMode:(RBSleepMode)[row[@"mode"] intValue] duration:[row[@"seconds"] doubleValue]];
        else if([row[@"kind"] isEqual:@"rewind"])[r setAutomaticRewindSeconds:[row[@"seconds"] unsignedIntValue]];
    }];
}
- (void)pauseNarration {
    BOOL wasPlaying=self.playback.state==RBPlaybackPlaying;
    // Calling pause even during Loading or an interruption cancels the
    // backend's pending autoplay/resume intent.
    [self.playback pause];
    if(wasPlaying&&self.playback.state==RBPlaybackPaused)
        RBRewindNotePause(&_listeningPolicy,RBListeningWall(),RBListeningUptime(),self.playback.chapterTime);
    [self savePosition];[self publishMedia];[self controls];
}
- (BOOL)expireSleepAtSectionEnd:(BOOL)sectionEnded {
    if(!RBSleepConsume(&_listeningPolicy,RBListeningWall(),RBListeningUptime(),sectionEnded))return NO;
    if(sectionEnded){
        RBRewindNotePause(&_listeningPolicy,RBListeningWall(),RBListeningUptime(),self.playback.chapterTime);
        [self endHandoffTask];[self savePosition];[self publishMedia];[self controls];
    }else [self pauseNarration];
    self.status.text=@"Sleep timer ended • Narration paused";
    return YES;
}
- (void)showPlaybackRate {
    if(self.presentedViewController)return;
    __weak RBReader *weakSelf=self;
    [self presentReaderController:[[RBPlaybackRateController alloc] initWithRate:self.playback.playbackRate changed:^(double rate){[weakSelf setPlaybackRate:rate];}]];
}
- (void)setPlaybackRate:(double)rate {
    self.playback.playbackRate=rate;
    if(![self isTestLaunch])[[NSUserDefaults standardUserDefaults] setDouble:self.playback.playbackRate forKey:@"RBPlaybackRate"];
    [self publishMedia];[self updatePlaybackControls];[self savePosition];
}
- (void)seekToChapterTime:(double)seconds {
    if(!isfinite(seconds)||self.playback.state==RBPlaybackLoading||!self.listeningCues.count)return;
    [self expireSleepAtSectionEnd:NO];RBListeningSeeked(&_listeningPolicy);
    if(self.positionCoordinator.followsPlayback){self.positionCoordinator.followsPlayback=YES;[self revealListeningPosition];}
    double target=MAX(0,MIN(self.playback.chapterDuration,seconds));
    [self.playback skipBySeconds:target-self.playback.chapterTime];
    [self recordListeningPosition];[self publishMedia];[self updatePlaybackControls];[self savePosition];
}
- (void)skipNarrationBySeconds:(double)seconds {
    if(isfinite(seconds))[self seekToChapterTime:self.playback.chapterTime+seconds];
}
- (void)playNarration {
    if(self.auditRunning||self.playback.state==RBPlaybackLoading||![self hasNarration])return;
    [[RBStandaloneAudioSession sharedSession] yieldToOtherPlayback];
    [self expireSleepAtSectionEnd:NO];
    RBPlaybackState state=self.playback.state;
    if(self.listeningCues.count&&(state==RBPlaybackPaused||state==RBPlaybackPlaying||state==RBPlaybackFinished)){
        double rewind=(state==RBPlaybackPaused||state==RBPlaybackFinished)?RBRewindConsume(&_listeningPolicy,RBListeningWall(),RBListeningUptime(),self.playback.chapterTime):0;
        BOOL boundary=_listeningPolicy.stoppedAtBoundary&&state==RBPlaybackFinished;
        if(self.positionCoordinator.followsPlayback){self.positionCoordinator.followsPlayback=YES;[self revealListeningPosition];}
        if(rewind>0&&[self.playback resumeRewindingBySeconds:rewind]){
            _listeningPolicy.stoppedAtBoundary=false;[self updatePlaybackControls];[self savePosition];return;
        }
        if(boundary){
            // Do not invoke the backends' ordinary Finished -> restart
            // behavior after a sleep-at-section-end stop.
            _listeningPolicy.stoppedAtBoundary=false;
            [self advanceListeningChapter];
            if(self.playback.state==RBPlaybackFinished){_listeningPolicy.stoppedAtBoundary=true;self.status.text=@"No following narrated section";}
            return;
        }
        _listeningPolicy.stoppedAtBoundary=false;
        [self.playback play];return;
    }
    NSInteger start=NSNotFound;
    NSDictionary *position=self.positionCoordinator.listeningPosition;
    NSUInteger index=[self.publication.chapterPaths indexOfObject:position[@"chapter"]?:@""];
    if(index!=NSNotFound)[self openListeningChapter:(NSInteger)index cue:[position[@"cue"] unsignedIntegerValue] offset:[position[@"offset"] doubleValue] autoplay:YES];
    else if([self.chapter[@"cues"] count])[self openListeningChapter:self.chapterIndex cue:0 offset:0 autoplay:YES];
    else if((start=[self narrationStartIndex])!=NSNotFound){
        self.pendingStoppedReadingChapterPath=nil;
        self.pendingFollowChapterPath=self.positionCoordinator.followsPlayback?self.publication.chapterPaths[start]:nil;
        [self openListeningChapter:start cue:0 offset:0 autoplay:YES];
    }
}
- (void)toggle {
    if(self.auditRunning)return;
    if(self.playback.state==RBPlaybackPlaying||self.playback.state==RBPlaybackLoading)[self pauseNarration];else [self playNarration];
    [self savePosition];[self controls];
}
- (void)resumeReading {
    if(self.busy)return;
    if(self.captionsMode)[self setCaptionsEnabled:NO];
    self.annotationRequestGeneration++;
    [self cancelAutomaticChapterDisplay];
    [self recordListeningPosition];NSDictionary *position=[self.positionCoordinator resumeReading];
    NSUInteger index=[self.publication.chapterPaths indexOfObject:position[@"chapter"]?:@""];
    if(index==NSNotFound)return;
    NSUInteger anchor=[position[@"textAnchor"] unsignedIntegerValue];
    if(index==(NSUInteger)self.chapterIndex){[self rebuildPagesAtOffset:anchor];self.preservesReflowAnchor=YES;self.reflowAnchor=MIN(anchor,[self.chapter[@"text"] length]);[self savePosition];[self controls];}
    else [self displayChapter:(NSInteger)index anchor:anchor completion:^{[self savePosition];[self controls];}];
}
- (void)revealListeningPosition {
    if(self.captionsMode){[self updateCaptions];return;}
    if([UIApplication sharedApplication].applicationState!=UIApplicationStateActive||self.playback.state==RBPlaybackLoading){
        if(self.positionCoordinator.followsPlayback&&self.listeningChapterPath)self.pendingFollowChapterPath=self.listeningChapterPath;
        return;
    }
    NSDictionary *position=self.positionCoordinator.listeningPosition;
    NSUInteger index=[self.publication.chapterPaths indexOfObject:position[@"chapter"]?:@""];
    if(index==NSNotFound)return;
    void (^reveal)(void)=^{
        if(!self.positionCoordinator.followsPlayback)return;
        NSUInteger cue=self.playback.cueIndex;
        NSString *fragment=([self.chapterPath isEqual:self.listeningChapterPath]&&cue<self.listeningCues.count)?self.listeningCues[cue][@"fragment"]:position[@"fragment"];
        if(fragment)[self highlight:fragment scroll:YES];[self controls];[self savePosition];
    };
    if(index==(NSUInteger)self.chapterIndex&&self.chapter)reveal();
    else [self displayChapter:(NSInteger)index anchor:[position[@"textAnchor"] unsignedIntegerValue] completion:reveal];
}
- (void)setFollowPlayback:(BOOL)following {
    if(self.busy)return;
    if(!following){
        if(self.positionCoordinator.followsPlayback){[self resumeReading];return;}
        // An explicit Follow Off is still a manual-reading intent. It must
        // supersede queued annotation/automatic-display callbacks even when
        // the toggle was already off.
        self.annotationRequestGeneration++;
        [self cancelAutomaticChapterDisplay];
        [self recordReadingPosition];[self savePosition];[self controls];
        return;
    }
    self.annotationRequestGeneration++;
    [self cancelAutomaticChapterDisplay];
    [self recordReadingPosition];[self recordListeningPosition];self.positionCoordinator.followsPlayback=YES;
    [self revealListeningPosition];[self savePosition];[self controls];
}
- (void)playFromTextIndex:(NSUInteger)index {
    if(self.busy||self.auditRunning)return;
    NSUInteger cue=RBNarrationCueAtTextIndex(index,self.chapter[@"cues"],self.chapter[@"ranges"]);
    if(cue==NSNotFound)return;
    [[RBStandaloneAudioSession sharedSession] yieldToOtherPlayback];
    self.annotationRequestGeneration++;
    [self expireSleepAtSectionEnd:NO];RBListeningSeeked(&_listeningPolicy);
    [self cancelAutomaticChapterDisplay];
    [self recordReadingPosition];[self recordListeningPosition];self.positionCoordinator.followsPlayback=YES;
    if([self.chapterPath isEqual:self.listeningChapterPath]&&self.playback.state!=RBPlaybackIdle)
        [self.playback seekToCue:cue offset:0 autoplay:YES];
    else [self openListeningChapter:self.chapterIndex cue:cue offset:0 autoplay:YES];
    [self savePosition];[self controls];
}
- (void)tapPassage:(UITapGestureRecognizer *)gesture {
    if(gesture.state!=UIGestureRecognizerStateEnded||self.busy||self.auditRunning||self.presentedViewController)return;
    // A routine touch must not unexpectedly seek or start narration.
    // Explicit Listen from here remains in the text selection menu and VoiceOver actions.
    if(self.reader.selectedRange.length)[self clearReaderSelection];
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    for(UIView *view=touch.view;view&&view!=self.reader;view=view.superview)if([view isKindOfClass:[UIControl class]])return NO;
    if([gesture isKindOfClass:[UISwipeGestureRecognizer class]]&&self.reader.selectedRange.length)return NO;
    return !self.busy&&!self.auditRunning&&!self.presentedViewController;
}
- (void)previous {if(!self.busy&&!self.auditRunning)[self navigateToChapter:self.chapterIndex-1 fragment:@""];}
- (void)next {if(!self.busy&&!self.auditRunning)[self navigateToChapter:self.chapterIndex+1 fragment:@""];}


#ifdef RB_VALIDATION_MAILBOX
// Keep each test's reader, background queues and timers separate. Dropping
// the root alone leaves repeating timers and audio callbacks alive.
- (void)retireValidationReader:(void (^)(void))finished {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [self resignFirstResponder];
    [self.positionTimer invalidate];self.positionTimer=nil;
    [self.playbackUITimer invalidate];self.playbackUITimer=nil;
    [self.timer invalidate];self.timer=nil;
    [self.lifecycleTimer invalidate];self.lifecycleTimer=nil;
    [self.brightnessSession restore];
    [self.progressIndexer cancel];[self.findController invalidate];
    self.renderGeneration++;self.chapterRequestGeneration++;
    self.captionsGeneration++;self.annotationRequestGeneration++;
    [self discardPagedWindow];
    [self discardContinuousWindow];
    self.playback.assetLoader=nil;self.playback.cueChanged=nil;self.playback.stateChanged=nil;
    self.playback.failed=nil;self.playback.chapterFinished=nil;
    [self.playback stop];[self.playback discardPreparation];[self endHandoffTask];
    [self.media clear];self.media=nil;
    self.reader.delegate=nil;
    dispatch_group_t group=dispatch_group_create();
    dispatch_group_async(group,self.work,^{});
    dispatch_group_async(group,self.catalogWork,^{});
    dispatch_group_enter(group);
    [[RBStandaloneAudioSession sharedSession] closeWithCompletion:^{dispatch_group_leave(group);}];
    dispatch_group_notify(group,dispatch_get_main_queue(),^{
        self.publication=nil;self.readingStore=nil;
        finished();
    });
}
#endif
@end

UIViewController *RBSTMakeLiveReader(void){
    if(![[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"]||![[NSProcessInfo processInfo].arguments containsObject:@"--verify-storyteller-reader-live"])return nil;
    return [RBReader new];
}

@interface RBApp : UIResponder<UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
#ifdef RB_VALIDATION_MAILBOX
@property(nonatomic,strong) RBValidationMailbox *mailbox;
@property(nonatomic,strong) UIViewController *standby;
@property(nonatomic,strong) UILabel *summary;
#endif
@end
@implementation RBApp
#ifdef RB_VALIDATION_MAILBOX
- (void)allowScreenSleep {
    [UIApplication sharedApplication].idleTimerDisabled=NO;
}
- (void)awaitNextRequest {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(allowScreenSleep) object:nil];
    [UIApplication sharedApplication].idleTimerDisabled=YES;
    [self performSelector:@selector(allowScreenSleep) withObject:nil afterDelay:120];
}
- (BOOL)startSuite:(NSDictionary *)suite {
    if(self.window.rootViewController!=self.standby)return NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(allowScreenSleep) object:nil];
    [UIApplication sharedApplication].idleTimerDisabled=YES;
    NSString *name=suite[@"name"];
    BOOL synthetic=![suite[@"reference"] boolValue];
    [RBLocalLibrary setUsesValidationReference:synthetic];
    BOOL needsNarration=[@[@"catalog-synthetic",@"p0",@"speed",@"listening",@"library",@"appearance",@"plain",
                            @"text",@"playback",@"prepared",@"storage-write",@"storage-restore",@"library-observation",
                            @"cache-repair",@"speed-fallback-only",@"lifecycle",@"listening-background",@"endurance"] containsObject:name];
    if((!synthetic||needsNarration)&&!([name isEqual:@"catalog"]&&RBPrivateCatalogReferencePath())&&![RBLocalLibrary containsPath:[RBLocalLibrary legacyBookPath]]){
        NSString *why=synthetic?@"Missing Minstrel-reference-fixture.epub.":@"The original reference edition is unavailable.";
        return [@{@"ok":@NO,@"unavailable":@YES,@"error":why,@"finishedAt":[NSDate date]}
            writeToFile:RBReportPath(suite[@"report"]) atomically:YES];
    }
    NSArray *args=[@[@"NativeText"] arrayByAddingObjectsFromArray:suite[@"args"]];
    RBSetValidationArguments(args);
    if([args containsObject:@"--verify-native-keychain-seed"]||[args containsObject:@"--verify-native-keychain-restore"]){
        BOOL restore=[args containsObject:@"--verify-native-keychain-restore"];
        NSDictionary *result=RBStorytellerKeychainRestartValidation(restore);
        return [result writeToFile:RBReportPath(restore?@"native-keychain-restore.plist":@"native-keychain-seed.plist") atomically:YES];
    }
    if([args containsObject:@"--verify-native-journal-seed"]||[args containsObject:@"--verify-native-journal-restore"]){
        BOOL restore=[args containsObject:@"--verify-native-journal-restore"];
        NSDictionary *result=RBStorytellerJournalRestartValidation(restore);
        return [result writeToFile:RBReportPath(restore?@"native-journal-restore.plist":@"native-journal-seed.plist") atomically:YES];
    }
    if([name isEqual:@"storyteller-network"]){
        // The interface-only probe is synchronous. Keep server arguments out
        // of the mailbox, even when running the signed test bundle.
        return RBRunStorytellerConnectivityIfRequested([UIViewController new],@[@"--verify-storyteller-network"]);
    }
    if([suite[@"group"] isEqual:@"background"])[RBValidationBackground observeSuite:suite];
    RBReader *reader=[RBReader new];
    reader.validationReport=suite[@"report"];
    self.window.rootViewController=reader;
    return YES;
}
- (void)finishSuite:(NSDictionary *)suite timedOut:(BOOL)timeout done:(void (^)(BOOL))done {
    [RBValidationBackground stop];
    UIViewController *root=self.window.rootViewController;
    void (^reset)(void)=^{
        self.window.rootViewController=self.standby;
        [RBLocalLibrary setUsesValidationReference:NO];
        RBSetValidationArguments(nil);
        [self awaitNextRequest];
        self.summary.text=timeout?@"Test timed out. Restart Minstrel Checks.":
            [NSString stringWithFormat:@"Finished %@. Waiting for the next USB request.",suite[@"name"]];
        dispatch_async(dispatch_get_main_queue(),^{done(!timeout);});
    };
    if(root==self.standby){reset();return;}
    if(![root isKindOfClass:[RBReader class]]){done(NO);return;}
    void (^retire)(void)=^{[(RBReader *)root retireValidationReader:reset];};
    if(root.presentedViewController)[root dismissViewControllerAnimated:NO completion:retire];
    else retire();
}
// The companion can only return Checks to the foreground. Suite requests
// remain restricted to the isolated Documents mailbox.
- (BOOL)application:(UIApplication *)application openURL:(NSURL *)url
  sourceApplication:(NSString *)source annotation:(id)annotation {
    return self.mailbox && [source isEqual:@"local.dev.minstreltext.validation.returner"] &&
        [url.absoluteString isEqual:@"minstrel371-checks://resume"];
}
- (void)startUSBValidation {
    self.standby=[UIViewController new];
    UIView *view=self.standby.view;
    view.backgroundColor=[UIColor colorWithRed:.96 green:.97 blue:.98 alpha:1];
    CGFloat width=view.bounds.size.width,midY=CGRectGetMidY(view.bounds);
    UILabel *title=[[UILabel alloc] initWithFrame:CGRectMake(0,midY-74,width,50)];
    title.text=@"Minstrel Checks";title.font=[UIFont boldSystemFontOfSize:32];
    title.textColor=[UIColor colorWithRed:.11 green:.24 blue:.37 alpha:1];
    title.accessibilityTraits=UIAccessibilityTraitHeader;
    self.summary=[[UILabel alloc] initWithFrame:CGRectMake(52,midY-18,width-104,84)];
    self.summary.font=[UIFont systemFontOfSize:19];self.summary.numberOfLines=0;
    self.summary.textColor=[UIColor darkGrayColor];
    for(UILabel *label in @[title,self.summary]){
        label.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleTopMargin|UIViewAutoresizingFlexibleBottomMargin;
        label.backgroundColor=[UIColor clearColor];label.textAlignment=NSTextAlignmentCenter;
        [view addSubview:label];
    }
    self.window.rootViewController=self.standby;
    __weak RBApp *weakSelf=self;
    self.mailbox=[RBValidationMailbox startWithIdle:^BOOL{
        RBApp *app=weakSelf;
        return app&&app.window.rootViewController==app.standby;
    } run:^BOOL(NSDictionary *suite){
        return [weakSelf startSuite:suite];
    } teardown:^(NSDictionary *suite,BOOL timedOut,void (^done)(BOOL)){
        [weakSelf finishSuite:suite timedOut:timedOut done:done];
    }];
    self.summary.text=self.mailbox?@"Ready for USB tests. Leave Minstrel Checks open.":@"Could not load the validation suite list.";
    if(self.mailbox)[self awaitNextRequest];
}
#endif
- (UIInterfaceOrientationMask)application:(UIApplication *)application supportedInterfaceOrientationsForWindow:(UIWindow *)window {
    UIViewController *reader=self.window.rootViewController;
    return reader?[reader supportedInterfaceOrientations]:UIInterfaceOrientationMaskAll;
}
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
#ifdef RB_IOS6
    [application setStatusBarHidden:YES withAnimation:UIStatusBarAnimationNone];
#endif
    self.window=[[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    NSArray *arguments=[NSProcessInfo processInfo].arguments;
#ifdef RB_VALIDATION_MAILBOX
    if([arguments containsObject:@"--verify-online-live"]){
        UIViewController *online=RBOnlineLiveRoot(arguments);
        if(!online)return NO;
        self.window.rootViewController=online;
        [self.window makeKeyAndVisible];
        return YES;
    }
    extern BOOL RBRunWiFiFixture(NSArray *,UIViewController *);
    if([arguments containsObject:@"--verify-online-fixture"]){
        UIViewController *fixture=[UIViewController new];self.window.rootViewController=fixture;
        [self.window makeKeyAndVisible];
        return RBRunWiFiFixture(arguments,fixture);
    }
    BOOL explicitUSB=[arguments containsObject:@"--minstrel-remote"];
    BOOL homeScreen=arguments.count<=1&&![[NSFileManager defaultManager] fileExistsAtPath:RBReportPath(@"validation-mode.txt")];
    if((explicitUSB||homeScreen)&&[[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"]){
        [self startUSBValidation];
        [self.window makeKeyAndVisible];
        return YES;
    }
#endif
#ifndef RB_VALIDATION_MAILBOX
    if(arguments.count<=1)[[RBTransferManager sharedManager] restore];
#endif
    UIViewController *live=RBStorytellerLiveValidationRoot(arguments);
    UIViewController *probe=[UIViewController new];
    if(live)self.window.rootViewController=live;
    else if(RBRunStorytellerConnectivityIfRequested(probe,arguments))self.window.rootViewController=probe;
    else self.window.rootViewController=[RBReader new];
    [self.window makeKeyAndVisible];
    return YES;
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass([RBApp class]));}}
