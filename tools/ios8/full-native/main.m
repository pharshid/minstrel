#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
#import <DTCoreText/DTAttributedTextView.h>
#import <DTCoreText/DTCoreTextLayoutFrame.h>
#import <DTCoreText/DTCoreTextLayoutLine.h>
#import "RBTextAudit.h"
#import "RBPlaybackSession.h"
#import "RBPageMap.h"
#import "RBReadingStore.h"
#import "RBMediaControls.h"
#import "RBLocalLibrary.h"

static NSString *RBReportPath(NSString *file) {
    return [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:file];
}
static NSDictionary *RBMemory(void) {
    mach_task_basic_info_data_t info;mach_msg_type_number_t count=MACH_TASK_BASIC_INFO_COUNT;
    if(task_info(mach_task_self(),MACH_TASK_BASIC_INFO,(task_info_t)&info,&count)!=KERN_SUCCESS)return @{};
    return @{@"residentBytes":@(info.resident_size),@"peakResidentBytes":@(info.resident_size_max)};
}
@interface RBReader : UIViewController
@property(nonatomic,strong) DTAttributedTextView *reader;
@property(nonatomic,strong) UILabel *header;
@property(nonatomic,strong) UIButton *libraryButton;
@property(nonatomic,strong) UIButton *contentsButton;
@property(nonatomic) BOOL libraryTesting;
@property(nonatomic) BOOL textLibraryTesting;
@property(nonatomic,copy) NSString *pendingNavFragment;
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
@property(nonatomic,strong) UIView *pageMask;
@property(nonatomic,strong) RBPageMap *pageMap;
@property(nonatomic) NSUInteger pageIndex;
@property(nonatomic) CGSize pageViewport;
@property(nonatomic,strong) RBReadingStore *readingStore;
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
@property(nonatomic,copy) NSString *prefetchRequestedFor;
@property(nonatomic,copy) NSString *prefetchReady;
@property(nonatomic,copy) NSString *preparedChapterPath;
@property(nonatomic,strong) NSDictionary *preparedChapter;
@property(nonatomic) NSUInteger preparedChapterHits;
@property(nonatomic) NSUInteger preparedDecoderCount;
@property(nonatomic) NSUInteger prefetchCompleted;
@property(nonatomic) NSUInteger prefetchHits;
@property(nonatomic) BOOL lastAssetPrefetchHit;
@property(nonatomic) NSUInteger lastAudioCacheCount;
@property(nonatomic) UIBackgroundTaskIdentifier handoffTask;
@property(nonatomic) BOOL lifecycleTesting;
@property(nonatomic) BOOL enduranceTesting;
@property(nonatomic) BOOL lifecycleStarted;
@property(nonatomic) BOOL lifecycleDone;
@property(nonatomic) BOOL backgroundObserved;
@property(nonatomic) double backgroundStart;
@property(nonatomic) double backgroundAudioStart;
@property(nonatomic) NSInteger backgroundChapter;
@property(nonatomic) double lifecycleDeadline;
@property(nonatomic,strong) NSMutableDictionary *lifecycleReport;
@property(nonatomic,strong) NSTimer *lifecycleTimer;
@property(nonatomic,strong) NSMutableArray *highlightLayers;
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
@property(nonatomic) double beginUptime;
@property(nonatomic,strong) NSMutableDictionary *testReport;
@property(nonatomic,strong) dispatch_queue_t work;
@end

@implementation RBReader
- (UIButton *)button:(NSString *)title action:(SEL)action {
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];[b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font=[UIFont systemFontOfSize:20];[b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];return b;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor=[UIColor colorWithRed:0.98 green:0.96 blue:0.92 alpha:1];
    NSArray *args=[[NSProcessInfo processInfo] arguments];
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
    NSError *storeError=nil;
    NSString *database=self.textLibraryTesting?@"native-plain-test.sqlite":self.libraryTesting?@"native-library-test.sqlite":((self.storageWriteTest||self.storageRestoreTest)?@"native-reading-test.sqlite":@"native-reading.sqlite");
    if(!self.testing&&!self.transitionTesting&&!self.cacheRepairTest&&!self.lifecycleTesting)
        self.readingStore=[[RBReadingStore alloc] initWithPath:RBReportPath(database) error:&storeError];
    self.storageFailed=storeError!=nil;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(saveBeforeBackground:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    self.work=dispatch_queue_create("minstrel.text.prototype",DISPATCH_QUEUE_SERIAL);
    self.publication=[RBTextAudit new];self.highlightLayers=[NSMutableArray array];
    self.playback=[RBPlaybackSession new];
    self.playback.muted=self.testing||self.transitionTesting||self.lifecycleTesting;
    self.media=[RBMediaControls new];
    self.lifecycleReport=[NSMutableDictionary dictionary];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(enteredForeground:) name:UIApplicationDidBecomeActiveNotification object:nil];
    self.transitionReport=[NSMutableDictionary dictionary];
    __weak RBReader *weakSelf=self;
    self.media.playRequested=^{RBReader *r=weakSelf;if(!r.busy)[r.playback play];};
    self.media.pauseRequested=^{RBReader *r=weakSelf;[r.playback pause];[r savePosition];};
    self.media.toggleRequested=^{[weakSelf toggle];};
    self.media.skipRequested=^(double seconds){RBReader *r=weakSelf;if(!r.busy){[r.playback skipBySeconds:seconds];[r publishMedia];[r savePosition];}};
    [self.media install];
    self.playback.assetLoader=^(NSString *member,RBAssetCompletion completion){
        RBReader *reader=weakSelf;
        if(!reader)return;
        [reader beginHandoffTask];
        RBTextAudit *publication=reader.publication;
        dispatch_async(reader.work,^{@autoreleasepool{
            NSError *error=nil;
            NSString *path=[publication extractAudio:member error:&error];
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
        RBReader *r=weakSelf;
        if(!r)return;
        if([UIApplication sharedApplication].applicationState==UIApplicationStateBackground){
            r.currentID=cue[@"fragment"];
            NSValue *range=r.chapter[@"ranges"][r.currentID];
            if(range)r.pageIndex=[r.pageMap pageForTextOffset:range.rangeValue.location];
        }else [r highlight:cue[@"fragment"] scroll:YES];
        [r publishMedia];[r prefetchIfNeeded];
    };
    self.playback.stateChanged=^(RBPlaybackState state){[weakSelf playbackState:state];};
    self.playback.failed=^(NSError *error){[weakSelf failure:error.localizedDescription];};
    self.playback.chapterFinished=^{
        RBReader *reader=weakSelf;
        if(!reader)return;
        NSInteger next=reader.chapterIndex+1;
        while(next<(NSInteger)reader.publication.chapterPaths.count&&[reader.publication.nonlinearChapters containsObject:reader.publication.chapterPaths[next]])next++;
        if(next<(NSInteger)reader.publication.chapterPaths.count){
            [reader beginHandoffTask];[reader loadChapter:next autoplay:YES];
        }
    };
    self.libraryButton=[self button:@"Library" action:@selector(showLibrary)];
    self.contentsButton=[self button:@"Contents" action:@selector(showContents)];
    self.header=[UILabel new];self.header.font=[UIFont boldSystemFontOfSize:20];self.header.text=@"Minstrel Text  •  Native experiment";self.header.textAlignment=NSTextAlignmentCenter;
    self.status=[UILabel new];self.status.font=[UIFont systemFontOfSize:13];self.status.textAlignment=NSTextAlignmentCenter;self.status.numberOfLines=2;self.status.text=@"Indexing shared EPUB…";
    self.reader=[[DTAttributedTextView alloc] initWithFrame:CGRectZero];self.reader.backgroundColor=self.view.backgroundColor;
    self.reader.contentInset=UIEdgeInsetsMake(16,36,16,36);self.reader.scrollEnabled=NO;self.reader.showsVerticalScrollIndicator=NO;self.reader.shouldDrawLinks=YES;self.reader.shouldDrawImages=YES;
    self.playButton=[self button:@"Play" action:@selector(toggle)];self.previousButton=[self button:@"Previous chapter" action:@selector(previous)];self.nextButton=[self button:@"Next chapter" action:@selector(next)];
    self.previousPageButton=[self button:@"Previous page" action:@selector(previousPage)];
    self.nextPageButton=[self button:@"Next page" action:@selector(nextPage)];
    self.pageLabel=[UILabel new];self.pageLabel.font=[UIFont systemFontOfSize:15];self.pageLabel.textAlignment=NSTextAlignmentCenter;
    self.pageMask=[UIView new];self.pageMask.backgroundColor=self.view.backgroundColor;self.pageMask.userInteractionEnabled=NO;self.pageMask.accessibilityElementsHidden=YES;
    for(UIView *v in @[self.libraryButton,self.contentsButton,self.header,self.status,self.reader,self.pageMask,self.playButton,self.previousButton,self.nextButton,self.previousPageButton,self.nextPageButton,self.pageLabel])[self.view addSubview:v];
    self.positionTimer=[NSTimer scheduledTimerWithTimeInterval:10 target:self selector:@selector(periodicSave:) userInfo:nil repeats:YES];
    for(NSNumber *direction in @[@(UISwipeGestureRecognizerDirectionLeft),@(UISwipeGestureRecognizerDirectionRight)]){
        UISwipeGestureRecognizer *swipe=[[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(turnPage:)];
        swipe.direction=[direction unsignedIntegerValue];[self.reader addGestureRecognizer:swipe];
    }
    NSString *path=nil;
    if(![self isTestLaunch])path=[[NSUserDefaults standardUserDefaults] stringForKey:@"RBLastPublicationPath"];
    if(![RBLocalLibrary containsPath:path])path=[RBLocalLibrary legacyBookPath];
    if(![RBLocalLibrary containsPath:path])path=[[RBLocalLibrary books] firstObject][@"path"];
    if(path)[self openPublication:path];
    else {self.status.text=@"Copy a reflowable EPUB into Downloads or app Documents.";[self controls];}
}
- (BOOL)isTestLaunch {
    return self.testing||self.transitionTesting||self.lifecycleTesting||self.libraryTesting||self.textLibraryTesting||self.storageWriteTest||self.storageRestoreTest||self.cacheRepairTest;
}
- (void)openPublication:(NSString *)path {
    if(![RBLocalLibrary containsPath:path]){self.status.text=@"Local EPUB is no longer available.";return;}
    [self savePosition];self.busy=YES;[self.playback stop];[self.playback discardPreparation];[self.media clear];
    self.chapter=nil;self.pageMap=nil;self.currentID=nil;self.pendingPosition=nil;self.pendingNavFragment=nil;self.lastSavedPosition=nil;
    self.preparedChapter=nil;self.preparedChapterPath=nil;self.prefetchReady=nil;self.prefetchRequestedFor=nil;
    self.reader.attributedString=nil;self.pageMask.hidden=YES;
    for(CALayer *layer in self.highlightLayers)[layer removeFromSuperlayer];[self.highlightLayers removeAllObjects];
    self.readingKey=nil;self.pageLabel.text=@"";
    self.publication=[RBTextAudit new];RBTextAudit *publication=self.publication;
    self.beginUptime=[NSProcessInfo processInfo].systemUptime;self.testReport=[NSMutableDictionary dictionary];
    self.status.text=@"Opening local EPUB…";[self controls];
    dispatch_async(self.work,^{@autoreleasepool{
        NSError *error=nil;
        if(self.cacheRepairTest){
            NSString *cache=[[NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:@"NativeTextPrototype"];
            [[NSFileManager defaultManager] removeItemAtPath:[cache stringByAppendingPathComponent:@"epub/Styles/storyteller-readaloud.css"] error:nil];
        }
        BOOL ok=[publication prepareBookAtPath:path error:&error];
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
            self.readingKey=[(legacy?@"Moby-Dick|renderer-v1|":@"publication|renderer-v1|") stringByAppendingString:publication.publicationIdentity];
            if(self.readingStore&&!self.storageWriteTest){
                NSError *readError=nil;NSDictionary *saved=[self.readingStore positionForBook:self.readingKey error:&readError];
                if(readError)self.storageFailed=YES;
                NSUInteger found=saved?[chapters indexOfObject:saved[@"chapter"]]:NSNotFound;
                if(found!=NSNotFound){index=(NSInteger)found;self.pendingPosition=saved;}
            }
            self.initialChapter=index;
            [self loadChapter:index autoplay:NO];
        });
    }});
}
- (void)presentSelection:(NSString *)title entries:(NSArray *)entries action:(void(^)(NSDictionary *))action {
    RBSelectionController *list=[[RBSelectionController alloc] initWithTitle:title entries:entries selection:action];
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:list];
    nav.modalPresentationStyle=UIModalPresentationFormSheet;
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)showLibrary {
    if(self.busy||self.playback.state==RBPlaybackLoading)return;
    NSMutableArray *entries=[NSMutableArray array];
    for(NSDictionary *entry in [RBLocalLibrary books]){
        NSMutableDictionary *row=[entry mutableCopy];row[@"selected"]=@([row[@"path"] isEqual:self.publication.bookPath]);[entries addObject:row];
    }
    __weak RBReader *weakSelf=self;
    [self presentSelection:@"Local EPUB library" entries:entries action:^(NSDictionary *row){[weakSelf openPublication:row[@"path"]];}];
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
    [self presentSelection:@"Contents" entries:entries action:^(NSDictionary *row){[weakSelf navigateToChapter:[row[@"index"] integerValue] fragment:row[@"fragment"]];}];
}
- (void)navigateToChapter:(NSInteger)index fragment:(NSString *)fragment {
    if(self.busy||self.playback.state==RBPlaybackLoading||index<0||index>=(NSInteger)self.publication.chapterPaths.count)return;
    [self.playback pause];
    self.pendingNavFragment=fragment?:@"";
    if(index==self.chapterIndex&&self.chapter){[self applyPendingNavigation];[self savePosition];}
    else [self loadChapter:index autoplay:NO];
}
- (BOOL)applyPendingNavigation {
    if(!self.pendingNavFragment)return NO;
    NSString *fragment=self.pendingNavFragment;self.pendingNavFragment=nil;
    NSValue *range=fragment.length?self.chapter[@"ranges"][fragment]:nil;
    if(fragment.length&&!range){
        self.status.text=@"Section anchor is not available in the native rendering";
        return NO;
    }
    if(self.pageMap&&!self.reader.scrollEnabled)
        [self showPage:[self.pageMap pageForTextOffset:range?range.rangeValue.location:0] persist:NO];
    else if(!fragment.length)[self.reader setContentOffset:CGPointMake(-self.reader.contentInset.left,-self.reader.contentInset.top) animated:NO];
    else{
        for(DTCoreTextLayoutLine *line in self.reader.attributedTextContentView.layoutFrame.lines){
            if(NSIntersectionRange(line.stringRange,range.rangeValue).length){
                CGRect rect=[self.reader.attributedTextContentView convertRect:line.frame toView:self.reader];
                [self.reader scrollRectToVisible:rect animated:NO];break;
            }
        }
    }
    return YES;
}
- (BOOL)prefersStatusBarHidden {return YES;}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w=self.view.bounds.size.width,h=self.view.bounds.size.height;
    self.libraryButton.frame=CGRectMake(8,4,94,42);
    self.contentsButton.frame=CGRectMake(w-112,4,104,42);
    self.header.frame=CGRectMake(106,4,MAX(20,w-224),42);
    self.header.adjustsFontSizeToFitWidth=YES;self.header.minimumScaleFactor=0.6;
    self.reader.frame=CGRectMake(0,49,w,h-154);
    self.previousPageButton.frame=CGRectMake(10,h-105,w/3-14,35);
    self.pageLabel.frame=CGRectMake(w/3,h-105,w/3,35);
    self.nextPageButton.frame=CGRectMake(2*w/3,h-105,w/3-10,35);
    self.status.frame=CGRectMake(6,h-71,w-12,31);
    self.previousButton.frame=CGRectMake(10,h-40,w/3-14,38);
    self.playButton.frame=CGRectMake(w/3,h-40,w/3,38);
    self.nextButton.frame=CGRectMake(2*w/3,h-40,w/3-10,38);
    if(self.chapter&&!CGSizeEqualToSize(self.pageViewport,self.reader.bounds.size)){
        NSUInteger anchor=[[self.pageMap pageAtIndex:self.pageIndex][@"start"] unsignedIntegerValue];
        [self rebuildPagesAtOffset:anchor];
        if(self.currentID)[self highlight:self.currentID scroll:self.playback.state==RBPlaybackPlaying];
    }
}
- (void)rebuildPagesAtOffset:(NSUInteger)anchor {
    [self.reader layoutIfNeeded];[self.reader.attributedTextContentView layoutIfNeeded];
    self.pageViewport=self.reader.bounds.size;
    CGFloat height=self.pageViewport.height-self.reader.contentInset.top-self.reader.contentInset.bottom;
    self.pageMap=[[RBPageMap alloc] initWithLines:self.reader.attributedTextContentView.layoutFrame.lines usableHeight:height textLength:[self.chapter[@"text"] length]];
    self.reader.scrollEnabled=!self.pageMap||self.pageMap.oversizedLine;
    self.pageMask.hidden=YES;
    [self showPage:[self.pageMap pageForTextOffset:anchor] persist:NO];
}
- (void)showPage:(NSUInteger)index persist:(BOOL)persist {
    NSDictionary *page=[self.pageMap pageAtIndex:index];
    if(!page){self.pageLabel.text=@"Continuous";return;}
    self.pageIndex=index;
    // Keep a full line-aligned viewport even on a short final page.
    DTAttributedTextContentView *view=self.reader.attributedTextContentView;
    CGFloat y=view.frame.origin.y+[page[@"top"] doubleValue]-self.reader.contentInset.top;
    CGFloat height=self.reader.bounds.size.height;
    CGSize size=self.reader.contentSize;
    size.height=MAX(size.height,y+height-self.reader.contentInset.bottom);
    self.reader.contentSize=size;
    [self.reader setContentOffset:CGPointMake(-self.reader.contentInset.left,y) animated:NO];
    self.pageLabel.text=[NSString stringWithFormat:@"Page %lu / %lu",(unsigned long)index+1,(unsigned long)self.pageMap.pages.count];
    // Clip the start of the next page without re-laying out text or splitting
    // a line. Tall attachments instead fall back to continuous scrolling.
    CGFloat bottom=view.frame.origin.y+[page[@"bottom"] doubleValue]-self.reader.contentOffset.y;
    CGFloat top=MAX(0,MIN(height,ceil(bottom)+1));
    self.pageMask.frame=CGRectMake(self.reader.frame.origin.x,self.reader.frame.origin.y+top,self.reader.frame.size.width,height-top);
    self.pageMask.hidden=self.reader.scrollEnabled;
    [self controls];
    if(persist)[self savePosition];
}
- (void)turnPage:(UISwipeGestureRecognizer *)gesture {
    if(gesture.direction==UISwipeGestureRecognizerDirectionLeft)[self nextPage];
    else [self previousPage];
}
- (void)previousPage {
    if(!self.busy&&!self.auditRunning&&self.pageIndex>0){
        [self.playback pause];
        [self showPage:self.pageIndex-1 persist:YES];
    }
}
- (void)nextPage {
    if(!self.busy&&!self.auditRunning&&self.pageIndex+1<self.pageMap.pages.count){
        [self.playback pause];
        [self showPage:self.pageIndex+1 persist:YES];
    }
}
- (BOOL)savePosition {
    if(!self.readingStore||!self.readingKey||self.busy||!self.chapter)return NO;
    NSArray *cues=self.chapter[@"cues"];NSUInteger index=self.playback.cueIndex;
    BOOL timed=cues.count>0;
    if(timed&&(index==NSNotFound||index>=cues.count))return NO;
    NSDictionary *cue=timed?cues[index]:nil;
    NSUInteger anchor=[[self.pageMap pageAtIndex:self.pageIndex][@"start"] unsignedIntegerValue];
    if(self.reader.scrollEnabled){
        CGFloat top=self.reader.contentOffset.y+self.reader.contentInset.top-self.reader.attributedTextContentView.frame.origin.y;
        for(DTCoreTextLayoutLine *line in self.reader.attributedTextContentView.layoutFrame.lines)
            if(CGRectGetMaxY(line.frame)>=top){anchor=line.stringRange.location;break;}
    }
    NSDictionary *position=@{@"chapter":self.chapterPath,@"fragment":timed?cue[@"fragment"]:@"",@"resource":timed?cue[@"audio"]:@"",@"cue":@(timed?index:0),@"offset":@(timed?MAX(0,MIN(self.playback.time-[cue[@"begin"] doubleValue],[cue[@"end"] doubleValue]-[cue[@"begin"] doubleValue])):0),@"textAnchor":@(anchor)};
    if([position isEqual:self.lastSavedPosition])return YES;
    NSError *error=nil;
    BOOL ok=[self.readingStore savePosition:position forBook:self.readingKey error:&error];
    if(ok)self.lastSavedPosition=position;
    else {self.storageFailed=YES;NSLog(@"Reading position could not be saved: %@",error);}
    return ok;
}
- (void)periodicSave:(NSTimer *)timer {
    if(self.playback.state==RBPlaybackPlaying){[self savePosition];[self publishMedia];[self prefetchIfNeeded];}
}
- (void)beginHandoffTask {
    if(self.handoffTask!=UIBackgroundTaskInvalid)return;
    __weak RBReader *weakSelf=self;
    self.handoffTask=[[UIApplication sharedApplication] beginBackgroundTaskWithName:@"Minstrel audio handoff" expirationHandler:^{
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
- (void)publishMedia {
    if(!self.chapter)return;
    RBPlaybackState state=self.playback.state;
    if(state==RBPlaybackIdle||state==RBPlaybackFailed){[self.media clear];return;}
    if(state==RBPlaybackLoading)return;
    NSString *title=self.publication.chapterTitles[self.chapterPath]?:self.chapterPath.lastPathComponent.stringByDeletingPathExtension;
    [self.media publishTitle:self.publication.bookTitle chapter:title session:self.playback chapterIndex:(NSUInteger)MAX(0,self.chapterIndex) chapterCount:self.publication.chapterPaths.count];
}
- (void)prefetchIfNeeded {
    if(self.playback.state!=RBPlaybackPlaying||self.busy||self.auditRunning||!self.playback.resource)return;
    NSString *current=self.playback.resource,*next=nil,*nextChapter=nil;
    NSArray *cues=self.chapter[@"cues"];
    for(NSUInteger i=self.playback.cueIndex+1;i<cues.count;i++){
        NSString *asset=cues[i][@"audio"];if(![asset isEqual:current]){next=asset;break;}
    }
    if(!next){
        NSInteger index=self.chapterIndex+1;
        while(index<(NSInteger)self.publication.chapterPaths.count&&[self.publication.nonlinearChapters containsObject:self.publication.chapterPaths[index]])index++;
        if(index<(NSInteger)self.publication.chapterPaths.count){
            nextChapter=self.publication.chapterPaths[index];
            next=[self.publication.cuesByChapter[nextChapter] firstObject][@"audio"];
        }
    }
    if(!next||[next isEqual:current])return;
    NSString *key=[NSString stringWithFormat:@"%@|%@",current,next];
    if([self.prefetchRequestedFor isEqual:key])return;
    self.prefetchRequestedFor=key;self.prefetchReady=nil;
    RBTextAudit *publication=self.publication;
    dispatch_async(self.work,^{@autoreleasepool{
        NSError *error=nil;
        BOOL ok=[publication prefetchAudio:next protecting:current error:&error];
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
        if(ok&&nextChapter){
            // Only one next chapter is kept in memory, and never published
            // if the reader has changed its selection in the meantime.
            NSDictionary *prepared=[publication renderChapter:nextChapter error:nil];
            dispatch_async(dispatch_get_main_queue(),^{
                if(self.publication==publication&&[self.prefetchRequestedFor isEqual:key]&&prepared){
                    self.preparedChapterPath=nextChapter;self.preparedChapter=prepared;
                }
            });
        }
    }});
}
- (void)saveBeforeBackground:(NSNotification *)note {
    [self savePosition];
    if(self.busy)[self beginHandoffTask];
    if(self.lifecycleTesting&&!self.lifecycleDone&&self.lifecycleStarted&&!self.backgroundObserved){
        self.backgroundObserved=YES;
        self.backgroundStart=[NSProcessInfo processInfo].systemUptime;
        self.backgroundChapter=self.chapterIndex;self.backgroundAudioStart=[self testBookTime];
        self.lifecycleReport[@"backgroundObserved"]=@YES;
        self.lifecycleReport[@"backgroundStartChapter"]=self.chapterPath?:@"";
        [self.lifecycleReport writeToFile:RBReportPath(@"native-lifecycle-progress.plist") atomically:YES];
    }
}
- (void)enteredForeground:(NSNotification *)note {
    if(self.currentID&&self.chapter)[self highlight:self.currentID scroll:self.playback.state==RBPlaybackPlaying];
    [self publishMedia];
}

- (void)controls {
    BOOL available=!self.busy&&!self.auditRunning&&self.chapter!=nil&&!(self.transitionTesting&&!self.testDone)&&!(self.testing&&!self.testDone)&&!(self.lifecycleTesting&&!self.lifecycleDone);
    RBPlaybackState state=self.playback.state;
    available=available&&state!=RBPlaybackLoading;
    self.libraryButton.enabled=!self.busy&&!self.auditRunning&&state!=RBPlaybackLoading&&![self isTestLaunch];
    self.contentsButton.enabled=available&&state!=RBPlaybackLoading&&![self isTestLaunch];
    self.playButton.enabled=available&&[self.chapter[@"cues"] count]>0&&(state==RBPlaybackPaused||state==RBPlaybackPlaying||state==RBPlaybackFinished);
    self.previousButton.enabled=available&&self.chapterIndex>0;
    self.previousPageButton.enabled=available&&self.pageIndex>0&&!self.reader.scrollEnabled;
    self.nextPageButton.enabled=available&&self.pageIndex+1<self.pageMap.pages.count&&!self.reader.scrollEnabled;
    self.nextButton.enabled=available&&self.chapterIndex+1<(NSInteger)self.publication.chapterPaths.count;
    [self.playButton setTitle:![self.chapter[@"cues"] count]?@"Text only":state==RBPlaybackPlaying?@"Pause":@"Play" forState:UIControlStateNormal];
}
- (void)failure:(NSString *)message {
    [self endHandoffTask];[self.media clear];
    self.busy=NO;self.status.text=message;self.testDone=YES;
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
        [self.transitionReport writeToFile:RBReportPath(@"native-playback-transitions.plist") atomically:YES];
    }
    [self.timer invalidate];self.timer=nil;[self controls];
}
- (void)loadChapter:(NSInteger)index autoplay:(BOOL)autoplay {
    if(index<0||index>=(NSInteger)self.publication.chapterPaths.count)return;
    if(!autoplay)[self.playback discardPreparation];
    [self savePosition];self.busy=YES;self.prefetchRequestedFor=nil;self.prefetchReady=nil;[self.playback stop];self.pageMap=nil;self.pageMask.hidden=YES;[self controls];
    self.status.text=@"Preparing native text…";
    self.chapterIndex=index;self.chapterPath=self.publication.chapterPaths[index];
    NSString *path=self.chapterPath;
    double start=[NSProcessInfo processInfo].systemUptime;
    NSDictionary *prepared=([self.preparedChapterPath isEqual:path]?self.preparedChapter:nil);
    self.preparedChapter=nil;self.preparedChapterPath=nil;
    void (^apply)(NSDictionary *,NSError *)=^(NSDictionary *r,NSError *error){
            if(!r){[self failure:error.localizedDescription?:@"Could not render chapter"];return;}
            if(!self.testStarted)self.testReport[@"chapterRenderSeconds"]=@([NSProcessInfo processInfo].systemUptime-start);
            self.chapter=r;
            self.currentID=nil;self.reader.attributedString=r[@"text"];
            for(CALayer *layer in self.highlightLayers)[layer removeFromSuperlayer];[self.highlightLayers removeAllObjects];
            [self.reader layoutIfNeeded];[self.reader.attributedTextContentView layoutIfNeeded];
            NSArray *lines=self.reader.attributedTextContentView.layoutFrame.lines;
            if(!self.testStarted){
                self.testReport[@"layoutLines"]=@(lines.count);
                self.testReport[@"renderedCharacters"]=@([r[@"text"] length]);
                self.testReport[@"chapter"]=path;
                self.testReport[@"chapterCues"]=r[@"total"];
                self.testReport[@"chapterMatches"]=r[@"matched"];
                self.testReport[@"chapterIssues"]=r[@"issues"];
            }
            self.header.text=[NSString stringWithFormat:@"%@  •  %@",self.publication.bookTitle,self.publication.chapterTitles[path]?:path.lastPathComponent.stringByDeletingPathExtension];
            NSDictionary *saved=self.pendingPosition;
            NSUInteger cueIndex=0,anchor=0;double offset=0;
            NSArray *cues=r[@"cues"];
            if([saved[@"chapter"] isEqual:path]){
                if(!cues.count&&![saved[@"resource"] length])anchor=[saved[@"textAnchor"] unsignedIntegerValue];
                NSUInteger index=[saved[@"cue"] unsignedIntegerValue];
                if(index<cues.count&&[cues[index][@"fragment"] isEqual:saved[@"fragment"]]&&[cues[index][@"audio"] isEqual:saved[@"resource"]]){
                    cueIndex=index;offset=[saved[@"offset"] doubleValue];anchor=[saved[@"textAnchor"] unsignedIntegerValue];
                }else if(cues.count||[saved[@"resource"] length]){self.pendingPosition=nil;}
            }
            [self rebuildPagesAtOffset:anchor];
            if(cues.count)[self.playback openCues:cues start:cueIndex offset:offset autoplay:autoplay];
            else [self textOnlyReadyAtAnchor:anchor];
    };
    if(prepared){self.preparedChapterHits++;apply(prepared,nil);}
    else {
        RBTextAudit *publication=self.publication;
        dispatch_async(self.work,^{@autoreleasepool{
            NSError *error=nil;
            NSDictionary *r=[publication renderChapter:path error:&error];
            dispatch_async(dispatch_get_main_queue(),^{if(self.publication==publication)apply(r,error);});
        }});
    }
}
- (void)textOnlyReadyAtAnchor:(NSUInteger)anchor {
    self.busy=NO;self.pendingPosition=nil;[self endHandoffTask];[self.media clear];
    [self.playback discardPreparation];self.currentID=nil;self.geometryCount=0;
    self.status.text=[NSString stringWithFormat:@"Text only • section %ld/%lu",(long)self.chapterIndex+1,(unsigned long)self.publication.chapterPaths.count];
    if(![self isTestLaunch]&&self.publication.bookPath)[[NSUserDefaults standardUserDefaults] setObject:self.publication.bookPath forKey:@"RBLastPublicationPath"];
    [self applyPendingNavigation];[self controls];[self savePosition];
    self.testReport[@"readySeconds"]=@([NSProcessInfo processInfo].systemUptime-self.beginUptime);
    self.testReport[@"pageCount"]=@(self.pageMap.pages.count);self.testReport[@"textOnly"]=@YES;self.testReport[@"memory"]=RBMemory();
    [self.testReport writeToFile:RBReportPath(@"native-startup.plist") atomically:YES];
    if(self.textLibraryTesting&&self.libraryPhase<6)dispatch_async(dispatch_get_main_queue(),^{[self plainBookTestStep];});
}
- (void)playbackState:(RBPlaybackState)state {
    if(state==RBPlaybackLoading)self.status.text=@"Preparing audio resource…";
    if(state==RBPlaybackPaused||state==RBPlaybackPlaying){
        self.busy=NO;
        [self endHandoffTask];
        if(![self isTestLaunch]&&self.publication.bookPath)[[NSUserDefaults standardUserDefaults] setObject:self.publication.bookPath forKey:@"RBLastPublicationPath"];
        if(self.pendingPosition){
            NSDictionary *saved=self.pendingPosition;
            NSUInteger restored=[self.pageMap pageForTextOffset:[saved[@"textAnchor"] unsignedIntegerValue]];
            [self showPage:restored persist:NO];
            self.restoreEvidence=@{@"expectedCue":saved[@"cue"],@"actualCue":@(self.playback.cueIndex),@"expectedAnchor":saved[@"textAnchor"],@"actualAnchor":[self.pageMap pageAtIndex:self.pageIndex][@"start"]?:@0,@"expectedOffset":saved[@"offset"],@"actualOffset":@(MAX(0,self.playback.time-[self.chapter[@"cues"][self.playback.cueIndex][@"begin"] doubleValue]))};
            self.pendingPosition=nil;
        }
        self.status.text=[NSString stringWithFormat:@"%@/%@ text matches • section %ld/%lu",self.chapter[@"matched"],self.chapter[@"total"],(long)self.chapterIndex+1,(unsigned long)self.publication.chapterPaths.count];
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
            if(!self.testing&&!self.transitionTesting)
                [self.testReport writeToFile:RBReportPath(@"native-startup.plist") atomically:YES];
        }
    }
    if(state==RBPlaybackFinished||state==RBPlaybackFailed)[self endHandoffTask];
    [self publishMedia];[self prefetchIfNeeded];[self controls];
}
- (void)highlight:(NSString *)identifier scroll:(BOOL)scroll {
    for(CALayer *layer in self.highlightLayers)[layer removeFromSuperlayer];[self.highlightLayers removeAllObjects];
    self.currentID=identifier;
    NSValue *rangeValue=self.chapter[@"ranges"][identifier];
    self.geometryCount=0;
    if(!rangeValue)return;
    NSRange range=rangeValue.rangeValue;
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
        layer.backgroundColor=[UIColor colorWithRed:1 green:0.83 blue:0.1 alpha:0.32].CGColor;
        [view.layer addSublayer:layer];[self.highlightLayers addObject:layer];unionRect=CGRectUnion(unionRect,rect);
    }
    self.geometryCount=self.highlightLayers.count;
    if(scroll&&!CGRectIsNull(unionRect)){
        if(self.pageMap&&!self.reader.scrollEnabled){
            [self showPage:[self.pageMap pageForTextOffset:range.location] persist:NO];
        }else{
            CGRect target=[view convertRect:CGRectInset(unionRect,-4,-38) toView:self.reader];
            [self.reader scrollRectToVisible:target animated:NO];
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
        self.transitionReport[@"ok"]=@(ok);self.transitionReport[@"memory"]=RBMemory();
        self.transitionReport[@"prefetchCompleted"]=@(self.prefetchCompleted);
        self.transitionReport[@"prefetchHits"]=@(self.prefetchHits);
        self.transitionReport[@"preparedDecoderCount"]=@(self.preparedDecoderCount);
        self.transitionReport[@"preparedChapterHits"]=@(self.preparedChapterHits);
        [self.playback pause];self.playback.muted=NO;self.testDone=YES;
        [self.timer invalidate];self.timer=nil;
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
        result[@"memory"]=RBMemory();
        [result writeToFile:RBReportPath(@"native-text-coverage.plist") atomically:YES];
        dispatch_async(dispatch_get_main_queue(),^{
            self.auditRunning=NO;[self controls];self.status.text=[NSString stringWithFormat:@"Native text audit: %@ / %@ matched • %@",result[@"verifiedLogicalMatches"],result[@"cues"],[result[@"ok"] boolValue]?@"PASS":@"review needed"];
        });
    }});
}
- (double)testBookTime {
    double sum=0;
    for(NSUInteger i=0;i<(NSUInteger)MAX(0,self.chapterIndex);i++){
        for(NSDictionary *cue in self.publication.cuesByChapter[self.publication.chapterPaths[i]])
            sum+=[cue[@"end"] doubleValue]-[cue[@"begin"] doubleValue];
    }
    return sum+self.playback.chapterTime;
}
- (void)beginLifecycleTest {
    if(!self.chapter||self.playback.state!=RBPlaybackPaused){[self finishLifecycle:NO reason:@"Lifecycle test has no ready audio"];return;}
    [self publishMedia];
    NSDictionary *info=[MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
    self.lifecycleReport[@"remoteRegistered"]=@(self.media.registered);
    self.lifecycleReport[@"metadataPublished"]=@([info[MPMediaItemPropertyAlbumTitle] isEqual:self.publication.bookTitle]&&[info[MPMediaItemPropertyPlaybackDuration] doubleValue]>0);
    self.lifecycleReport[@"remoteHandlerPlay"]=@([self.media play:nil]==MPRemoteCommandHandlerStatusSuccess&&self.playback.state==RBPlaybackPlaying);
    self.lifecycleReport[@"remoteHandlerPause"]=@([self.media pause:nil]==MPRemoteCommandHandlerStatusSuccess&&self.playback.state==RBPlaybackPaused);
    double before=self.playback.chapterTime;
    [self.media forward:nil];
    BOOL forward=fabs(self.playback.chapterTime-before-30)<0.2;
    [self.media backward:nil];
    BOOL backward=fabs(self.playback.chapterTime-before-15)<0.2;
    self.lifecycleReport[@"remoteSkipForward"]=@(forward);self.lifecycleReport[@"remoteSkipBackward"]=@(backward);
    [self.media play:nil];
    NSNotificationCenter *nc=[NSNotificationCenter defaultCenter];
    [nc postNotificationName:AVAudioSessionInterruptionNotification object:[AVAudioSession sharedInstance] userInfo:@{AVAudioSessionInterruptionTypeKey:@(AVAudioSessionInterruptionTypeBegan)}];
    BOOL interrupted=self.playback.state==RBPlaybackPaused;
    [nc postNotificationName:AVAudioSessionInterruptionNotification object:[AVAudioSession sharedInstance] userInfo:@{AVAudioSessionInterruptionTypeKey:@(AVAudioSessionInterruptionTypeEnded),AVAudioSessionInterruptionOptionKey:@(AVAudioSessionInterruptionOptionShouldResume)}];
    self.lifecycleReport[@"syntheticInterruptionResume"]=@(interrupted&&self.playback.state==RBPlaybackPlaying);
    [nc postNotificationName:AVAudioSessionRouteChangeNotification object:[AVAudioSession sharedInstance] userInfo:@{AVAudioSessionRouteChangeReasonKey:@(AVAudioSessionRouteChangeReasonOldDeviceUnavailable)}];
    self.lifecycleReport[@"syntheticRoutePause"]=@(self.playback.state==RBPlaybackPaused);
    BOOL controls=YES;
    for(NSString *key in @[@"remoteRegistered",@"metadataPublished",@"remoteHandlerPlay",@"remoteHandlerPause",@"remoteSkipForward",@"remoteSkipBackward",@"syntheticInterruptionResume",@"syntheticRoutePause"])
        if(![self.lifecycleReport[key] boolValue])controls=NO;
    if(!controls){[self finishLifecycle:NO reason:@"Media control or synthetic interruption assertion failed"];return;}
    // Start close enough to the chapter end to cross it during background test.
    [self.playback skipBySeconds:self.playback.chapterDuration-self.playback.chapterTime-38.0];
    [self.media play:nil];
    self.lifecycleReport[@"readyForBackground"]=@YES;
    self.lifecycleReport[@"startChapter"]=self.chapterPath?:@"";
    self.lifecycleReport[@"startChapterTime"]=@(self.playback.chapterTime);
    self.lifecycleReport[@"startDuration"]=@(self.playback.chapterDuration);
    self.lifecycleReport[@"syntheticNotifications"]=@YES;
    self.lifecycleDeadline=[NSProcessInfo processInfo].systemUptime+(self.enduranceTesting?240:120);
    self.lifecycleTimer=[NSTimer timerWithTimeInterval:0.5 target:self selector:@selector(lifecycleTick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.lifecycleTimer forMode:NSRunLoopCommonModes];
    [self.lifecycleReport writeToFile:RBReportPath(@"native-lifecycle-progress.plist") atomically:YES];
}
- (void)lifecycleTick:(NSTimer *)timer {
    if(self.lifecycleDone)return;
    double now=[NSProcessInfo processInfo].systemUptime;
    if(now>self.lifecycleDeadline){[self finishLifecycle:NO reason:@"Timed out waiting for background playback"];return;}
    if(!self.backgroundObserved)return;
    double wall=now-self.backgroundStart,advance=[self testBookTime]-self.backgroundAudioStart;
    self.lifecycleReport[@"backgroundSeconds"]=@(wall);
    self.lifecycleReport[@"backgroundAudioAdvance"]=@(advance);
    self.lifecycleReport[@"currentChapter"]=self.chapterPath?:@"";
    self.lifecycleReport[@"actualBackground"]=@([UIApplication sharedApplication].applicationState==UIApplicationStateBackground);
    self.lifecycleReport[@"prefetchHits"]=@(self.prefetchHits);
    self.lifecycleReport[@"prefetchCompleted"]=@(self.prefetchCompleted);
    double required=self.enduranceTesting?150:60;
    if(wall>=required){
        BOOL ok=[UIApplication sharedApplication].applicationState==UIApplicationStateBackground&&advance>=required-5&&self.chapterIndex>self.backgroundChapter&&self.playback.state==RBPlaybackPlaying;
        self.lifecycleReport[@"backgroundChapterHandoff"]=@(self.chapterIndex>self.backgroundChapter);
        self.lifecycleReport[@"handoffSeconds"]=@(self.playback.lastHandoffSeconds);
        self.lifecycleReport[@"preparedDecoder"]=@(self.playback.lastHandoffPrepared);
        self.lifecycleReport[@"preparedChapterHits"]=@(self.preparedChapterHits);
        [self finishLifecycle:ok reason:ok?@"":@"Background clock or chapter handoff assertion failed"];return;
    }
    [self.lifecycleReport writeToFile:RBReportPath(@"native-lifecycle-progress.plist") atomically:YES];
}
- (void)finishLifecycle:(BOOL)ok reason:(NSString *)reason {
    if(self.lifecycleDone)return;
    self.lifecycleDone=YES;self.lifecycleReport[@"ok"]=@(ok);
    if(reason.length)self.lifecycleReport[@"error"]=reason;
    self.lifecycleReport[@"memory"]=RBMemory();
    [self.lifecycleReport writeToFile:RBReportPath(@"native-lifecycle-result.plist") atomically:YES];
    [self.lifecycleTimer invalidate];self.lifecycleTimer=nil;
    [self.playback pause];self.playback.muted=NO;
    self.status.text=ok?@"Lifecycle tests passed":reason;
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
        BOOL restored=[self.chapterPath isEqual:self.librarySaved[@"chapter"]]&&self.playback.cueIndex==[self.librarySaved[@"cue"] unsignedIntegerValue]&&fabs(self.playback.chapterTime-([self.chapter[@"cues"][0][@"end"] doubleValue]-[self.chapter[@"cues"][0][@"begin"] doubleValue]+0.25))<0.15;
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
        RBPageMap *shorter=[[RBPageMap alloc] initWithLines:self.reader.attributedTextContentView.layoutFrame.lines usableHeight:self.reader.bounds.size.height/2 textLength:[self.chapter[@"text"] length]];
        NSDictionary *shortPage=[shorter pageAtIndex:[shorter pageForTextOffset:anchor]];
        BOOL repagination=[shortPage[@"start"] unsignedIntegerValue]<=anchor&&[shortPage[@"end"] unsignedIntegerValue]>anchor&&shorter.pages.count>pages.count;
        report[@"lastPageVisible"]=@(lastVisible);report[@"repaginationAnchor"]=@(repagination);
        report[@"pageTurnForward"]=@(next);report[@"pageTurnBackward"]=@(previous);
        NSUInteger seek=MIN((NSUInteger)12,[self.chapter[@"cues"] count]-1);
        [self.playback seekToCue:seek offset:0.25 autoplay:NO];
        [self showPage:MIN((NSUInteger)2,pages.count-1) persist:NO];
        BOOL saved=[self savePosition];
        NSError *error=nil;NSDictionary *row=[self.readingStore positionForBook:self.readingKey error:&error];
        report[@"savedPosition"]=row?:@{};
        report[@"ok"]=@(complete&&next&&previous&&lastVisible&&repagination&&saved&&row!=nil&&!error&&!self.storageFailed);
        [report writeToFile:RBReportPath(@"native-storage-write.plist") atomically:YES];
    }else{
        NSDictionary *e=self.restoreEvidence;
        BOOL restored=e&&[e[@"expectedCue"] isEqual:e[@"actualCue"]]&&[e[@"expectedAnchor"] isEqual:e[@"actualAnchor"]]&&fabs([e[@"expectedOffset"] doubleValue]-[e[@"actualOffset"] doubleValue])<0.15;
        report[@"restore"]=e?:@{};
        report[@"ok"]=@(restored&&self.publication.structureCacheHit&&self.publication.indexCacheHit&&self.publication.audioCacheHit&&self.playback.state==RBPlaybackPaused&&!self.storageFailed);
        [report writeToFile:RBReportPath(@"native-storage-restore.plist") atomically:YES];
    }
}
- (void)toggle {
    if(self.busy||self.auditRunning||![self.chapter[@"cues"] count])return;
    if(self.playback.state==RBPlaybackPlaying)[self.playback pause];
    else {
        if(self.currentID)[self highlight:self.currentID scroll:YES];
        [self.playback play];
    }
    [self controls];
}
- (void)previous {if(!self.busy&&!self.auditRunning)[self loadChapter:self.chapterIndex-1 autoplay:NO];}
- (void)next {if(!self.busy&&!self.auditRunning)[self loadChapter:self.chapterIndex+1 autoplay:NO];}

@end

@interface RBApp : UIResponder<UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation RBApp
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window=[[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.rootViewController=[RBReader new];[self.window makeKeyAndVisible];
    return YES;
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass([RBApp class]));}}
