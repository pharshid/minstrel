#import "RBAudiobooks.h"
#import "RBID3Metadata.h"
#import "RBClassicText.h"
#import "RBAudiobookTime.h"
#import "RBStandaloneAudioSession.h"
#import "RBPlaybackControls.h"
#import "RBABZController.h"
#import "RBReaderStyle.h"
#import <sys/stat.h>
#import <math.h>

static BOOL RBAudioReadableFile(NSString *path) {
    struct stat s;return !lstat(path.fileSystemRepresentation,&s)&&S_ISREG(s.st_mode)&&s.st_size>0;
}
@interface RBAudioPositionSlider : UISlider
@property(nonatomic) NSTimeInterval duration;
@end
@implementation RBAudioPositionSlider
- (void)moveBy:(double)seconds {
    if(!self.enabled||!isfinite(self.duration)||self.duration<=0)return;
    self.value=MAX(self.minimumValue,MIN(self.maximumValue,self.value+seconds/self.duration));
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}
- (void)accessibilityIncrement {[self moveBy:15];}
- (void)accessibilityDecrement {[self moveBy:-15];}
@end

@interface RBAudiobooks ()
@property(nonatomic,copy) NSString *pendingPath,*pendingResumeKey,*shownPath,*browserSelection;
@property(nonatomic,copy) BOOL (^pendingValidation)(void);
@property(nonatomic,copy) void (^pendingRelease)(void);
@property(nonatomic,strong) NSArray *rows,*shownChapters;
@property(nonatomic,strong) NSOperationQueue *audioIndexQueue;
@property(nonatomic,strong) NSCache *audioIndex;
@property(nonatomic,strong) NSMutableDictionary *indexRequests;
@property(nonatomic,strong) RBAudioPositionSlider *position;
@property(nonatomic,strong) UILabel *timeLabel,*playbackHint;
@property(nonatomic,strong) RBOrderedAccessibilityView *playerHeader;
@property(nonatomic,strong) UIButton *playButton,*backButton,*forwardButton,*rateButton,*sleepButton;
@property(nonatomic,strong) UIBarButtonItem *closeItem,*retryItem;
@property(nonatomic) NSUInteger activeChapter,loadGeneration;
@property(nonatomic) BOOL playerScreen,hadParent,departed,scrubbing;
@end
@implementation RBAudiobooks
- (instancetype)init {return [self initWithStyle:UITableViewStylePlain];}
- (instancetype)initWithFilePath:(NSString *)path resumeKey:(NSString *)resumeKey validateSource:(BOOL(^)(void))validateSource released:(void(^)(void))released {
    if((self=[super initWithStyle:UITableViewStylePlain])){
        _playerScreen=YES;_pendingPath=[path copy];_pendingResumeKey=[resumeKey copy];_pendingValidation=[validateSource copy];_pendingRelease=[released copy];
    }return self;
}
+ (instancetype)currentPlayerController {
    if(![RBStandaloneAudioSession sharedSession].path.length)return nil;
    RBAudiobooks *screen=[[RBAudiobooks alloc] initWithStyle:UITableViewStylePlain];screen.playerScreen=YES;return screen;
}
- (RBStandaloneAudioSession *)session {return [RBStandaloneAudioSession sharedSession];}
- (void)viewDidLoad {
    [super viewDidLoad];RBStyleTableView(self.tableView);RBStyleNavigationController(self.navigationController);
    self.tableView.rowHeight=MAX((CGFloat)72,[UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight*2+[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote].lineHeight+20);
    self.rows=@[];self.activeChapter=NSNotFound;self.title=self.playerScreen?@"Now playing":@"Audiobooks";
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(typeSizeChanged:) name:UIContentSizeCategoryDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(sessionChanged:) name:RBStandaloneAudioSessionDidChangeNotification object:self.session];
    if(self.playerScreen){
        self.closeItem=[[UIBarButtonItem alloc] initWithTitle:@"Close audio" style:UIBarButtonItemStylePlain target:self action:@selector(closeAudio)];
        self.closeItem.accessibilityLabel=@"Stop and close this audiobook";
        self.retryItem=[[UIBarButtonItem alloc] initWithTitle:@"Retry" style:UIBarButtonItemStylePlain target:self action:@selector(retryAudio)];
        self.playerHeader=[[RBOrderedAccessibilityView alloc] initWithFrame:CGRectMake(0,0,self.tableView.bounds.size.width,240)];self.playerHeader.backgroundColor=[UIColor whiteColor];
        self.position=[RBAudioPositionSlider new];self.position.minimumValue=0;self.position.maximumValue=1;self.position.continuous=YES;
        self.position.tintColor=RBReaderAccent(nil);self.position.accessibilityLabel=@"Audiobook position";
        self.position.accessibilityHint=@"Swipe up or down to move fifteen seconds";
        [self.position addTarget:self action:@selector(beginScrub:) forControlEvents:UIControlEventTouchDown];
        [self.position addTarget:self action:@selector(positionChanged:) forControlEvents:UIControlEventValueChanged];
        [self.position addTarget:self action:@selector(endScrub:) forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside];
        [self.position addTarget:self action:@selector(cancelScrub:) forControlEvents:UIControlEventTouchCancel];
        self.timeLabel=[UILabel new];self.timeLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];self.timeLabel.numberOfLines=2;
        self.timeLabel.textAlignment=NSTextAlignmentCenter;self.timeLabel.textColor=RBReaderSecondary(nil);self.timeLabel.isAccessibilityElement=NO;
        self.playbackHint=[UILabel new];self.playbackHint.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        self.playbackHint.textColor=RBReaderSecondary(nil);self.playbackHint.textAlignment=NSTextAlignmentCenter;self.playbackHint.numberOfLines=0;
        self.backButton=[UIButton buttonWithType:UIButtonTypeSystem];RBStyleActionButton(self.backButton,@"skip-back",nil,@"Back fifteen seconds");
        self.playButton=[UIButton buttonWithType:UIButtonTypeSystem];RBStyleActionButton(self.playButton,@"play",nil,@"Play audiobook");
        self.forwardButton=[UIButton buttonWithType:UIButtonTypeSystem];RBStyleActionButton(self.forwardButton,@"skip-forward",nil,@"Forward thirty seconds");
        self.rateButton=[UIButton buttonWithType:UIButtonTypeSystem];RBStyleActionButton(self.rateButton,nil,@"1×",@"Playback speed");
        self.sleepButton=[UIButton buttonWithType:UIButtonTypeSystem];RBStyleActionButton(self.sleepButton,@"sleep",@"Sleep timer: Off",@"Sleep timer");
        self.playButton.backgroundColor=RBReaderAccent(nil);self.playButton.tintColor=[UIColor whiteColor];self.playButton.layer.cornerRadius=28;
        [self.backButton addTarget:self action:@selector(skipBack) forControlEvents:UIControlEventTouchUpInside];
        [self.playButton addTarget:self action:@selector(togglePlayback) forControlEvents:UIControlEventTouchUpInside];
        [self.forwardButton addTarget:self action:@selector(skipForward) forControlEvents:UIControlEventTouchUpInside];
        [self.rateButton addTarget:self action:@selector(chooseRate) forControlEvents:UIControlEventTouchUpInside];
        [self.sleepButton addTarget:self action:@selector(chooseSleep) forControlEvents:UIControlEventTouchUpInside];
        for(UIView *view in @[self.position,self.timeLabel,self.backButton,self.playButton,self.forwardButton,self.rateButton,self.sleepButton,self.playbackHint])[self.playerHeader addSubview:view];
        self.playerHeader.accessibilityElements=@[self.position,self.backButton,self.playButton,self.forwardButton,self.rateButton,self.sleepButton,self.playbackHint];
        self.tableView.tableHeaderView=self.playerHeader;
        if(self.pendingPath){
            [self.session loadFilePath:self.pendingPath resumeKey:self.pendingResumeKey validateSource:self.pendingValidation released:self.pendingRelease];
            self.pendingPath=nil;self.pendingResumeKey=nil;self.pendingValidation=nil;self.pendingRelease=nil;
        }
        [self updatePosition];
    }else{
        self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(loadAudio)];
        self.navigationItem.rightBarButtonItem.accessibilityLabel=@"Refresh audiobooks";
        self.refreshControl=[UIRefreshControl new];[self.refreshControl addTarget:self action:@selector(loadAudio) forControlEvents:UIControlEventValueChanged];
        [self loadAudio];
    }
}
- (void)viewWillAppear:(BOOL)animated {[super viewWillAppear:animated];self.departed=NO;if(self.playerScreen)[self updatePosition];else [self.tableView reloadData];}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];if(!self.playerHeader)return;
    CGFloat width=self.tableView.bounds.size.width,content=MAX(0,width-32);
    CGFloat timeHeight=MAX(ceil(self.timeLabel.font.lineHeight),ceil([self.timeLabel sizeThatFits:CGSizeMake(content,CGFLOAT_MAX)].height));
    CGFloat hintHeight=ceil([self.playbackHint sizeThatFits:CGSizeMake(content,CGFLOAT_MAX)].height);
    self.position.frame=CGRectMake(16,6,content,44);self.timeLabel.frame=CGRectMake(16,50,content,timeHeight);
    CGFloat rowWidth=MIN((CGFloat)360,content),gap=MAX(0,(rowWidth-240)/3),left=(width-rowWidth)/2,y=58+timeHeight;
    self.backButton.frame=CGRectMake(left,y,56,56);left+=56+gap;
    self.playButton.frame=CGRectMake(left,y,56,56);left+=56+gap;
    self.forwardButton.frame=CGRectMake(left,y,56,56);left+=56+gap;
    self.rateButton.frame=CGRectMake(left,y,72,56);
    self.sleepButton.frame=CGRectMake(16,y+64,content,44);
    self.playbackHint.frame=CGRectMake(16,CGRectGetMaxY(self.sleepButton.frame)+8,content,hintHeight);
    CGFloat height=CGRectGetMaxY(self.playbackHint.frame)+16;
    if(fabs(self.playerHeader.bounds.size.width-width)>.5||fabs(self.playerHeader.bounds.size.height-height)>.5){
        self.playerHeader.frame=CGRectMake(0,0,width,height);self.tableView.tableHeaderView=self.playerHeader;
    }
}
- (void)typeSizeChanged:(NSNotification *)note {
    self.tableView.rowHeight=MAX((CGFloat)72,[UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight*2+[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote].lineHeight+20);
    self.timeLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];self.playbackHint.font=self.timeLabel.font;
    self.rateButton.titleLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];self.rateButton.titleLabel.adjustsFontSizeToFitWidth=YES;
    self.sleepButton.titleLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];self.sleepButton.titleLabel.adjustsFontSizeToFitWidth=YES;
    if([self.tableView.backgroundView isKindOfClass:[UILabel class]])((UILabel *)self.tableView.backgroundView).font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    [self.tableView reloadData];[self.view setNeedsLayout];
}
- (void)sessionChanged:(NSNotification *)note {
    if(!self.isViewLoaded)return;
    if(self.playerScreen)[self updatePosition];
    else{
        NSString *selection=[NSString stringWithFormat:@"%@/%@/%d/%d/%d",self.session.path?:@"",self.session.title?:@"",self.session.playing,self.session.ready,self.session.loading];
        if(![selection isEqual:self.browserSelection]){self.browserSelection=selection;[self.tableView reloadData];}
    }
}
- (void)showEmpty:(NSString *)message {
    if(!message){if(self.tableView.backgroundView)self.tableView.backgroundView=nil;return;}
    UILabel *label=[self.tableView.backgroundView isKindOfClass:[UILabel class]]?(UILabel *)self.tableView.backgroundView:nil;
    if([label.text isEqual:message])return;
    if(!label){label=[UILabel new];label.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];label.textColor=RBReaderSecondary(nil);label.numberOfLines=0;label.textAlignment=NSTextAlignmentCenter;self.tableView.backgroundView=label;}
    label.text=message;
}
// Publish paths immediately. Index serially on a worker and promote a row's
// request when it scrolls into view. Never update a reused or stale cell.
- (void)indexAudio:(NSString *)path visible:(BOOL)visible {
    if (!self.audioIndex || [path.pathExtension.lowercaseString isEqual:@"abz"] ||
        [self.audioIndex objectForKey:path]) return;
    NSOperation *pending = self.indexRequests[path];
    if (pending) {
        if (visible) pending.queuePriority = NSOperationQueuePriorityHigh;
        return;
    }
    NSUInteger generation = self.loadGeneration;
    __weak RBAudiobooks *weakSelf = self;
    NSBlockOperation *request = [NSBlockOperation blockOperationWithBlock:^{
        @autoreleasepool {
            NSDictionary *metadata = RBID3Metadata(path);
            dispatch_async(dispatch_get_main_queue(),^{
                RBAudiobooks *s = weakSelf;
                if (!s || s.departed || s.loadGeneration != generation) return;
                [s.indexRequests removeObjectForKey:path];
                [s.audioIndex setObject:metadata forKey:path cost:1024+[metadata[@"artwork"] length]];
                if (!metadata.count || !s.tableView.window) return;
                for (NSIndexPath *index in s.tableView.indexPathsForVisibleRows) {
                    if ([s isCurrentSection:index.section] || (NSUInteger)index.row >= s.rows.count ||
                        ![s.rows[index.row] isEqual:path]) continue;
                    UITableViewCell *cell = [s.tableView cellForRowAtIndexPath:index];
                    [s showAudio:path metadata:metadata cell:cell];
                    [cell setNeedsLayout];
                    break;
                }
            });
        }
    }];
    request.queuePriority = visible ? NSOperationQueuePriorityHigh : NSOperationQueuePriorityLow;
    self.indexRequests[path] = request;
    [self.audioIndexQueue addOperation:request];
}

- (void)showAudio:(NSString *)file metadata:(NSDictionary *)metadata cell:(UITableViewCell *)cell {
    NSString *title = metadata[@"title"] ?: file.lastPathComponent.stringByDeletingPathExtension;
    cell.textLabel.text = title;
    NSMutableArray *details = [NSMutableArray array];
    for (NSString *key in @[@"artist",@"album",@"albumArtist",@"genre"]) {
        NSString *text = metadata[key];
        if (text.length && ![details containsObject:text] && ![title isEqual:text]) [details addObject:text];
    }
    if (metadata[@"disc"]) [details addObject:[NSString stringWithFormat:@"Disc %@",metadata[@"disc"]]];
    if (metadata[@"track"]) [details addObject:[NSString stringWithFormat:@"Track %@",metadata[@"track"]]];
    [details addObject:file.pathExtension.uppercaseString];
    [details addObject:file.stringByDeletingLastPathComponent.lastPathComponent];
    cell.detailTextLabel.text = [details componentsJoinedByString:@" · "];
    cell.accessibilityLabel = [NSString stringWithFormat:@"%@, %@",title,cell.detailTextLabel.text];
    UIImage *cover = metadata[@"artwork"] ? [UIImage imageWithData:metadata[@"artwork"]] : nil;
    if (cover) {
        CGFloat pixels = MAX(CGImageGetWidth(cover.CGImage),CGImageGetHeight(cover.CGImage));
        cover = [UIImage imageWithCGImage:cover.CGImage scale:MAX(1,pixels/48) orientation:UIImageOrientationUp];
    }
    cell.imageView.image = cover ?: RBReaderIcon(@"headphones",24);
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    cell.accessibilityHint = @"Opens the audiobook without starting playback";
}

- (void)loadAudio {
    [self.audioIndexQueue cancelAllOperations];
    if (!self.audioIndexQueue) {
        self.audioIndexQueue = [NSOperationQueue new];
        self.audioIndexQueue.maxConcurrentOperationCount = 1;
    }
    self.indexRequests = [NSMutableDictionary dictionary];
    self.audioIndex = nil;
    NSUInteger generation=++self.loadGeneration;self.navigationItem.rightBarButtonItem.enabled=NO;self.navigationItem.prompt=@"Updating audiobooks…";
    NSMutableArray *roots=[NSMutableArray arrayWithObject:@"/var/mobile/Media/Downloads"];
    NSString *documents=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;if(documents)[roots addObject:documents];
    __weak RBAudiobooks *weakSelf=self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
        NSMutableArray *rows=[NSMutableArray array];
        for(NSString *root in roots){
            for(NSString *name in [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:root error:nil] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]){
                if(rows.count>=500)break;
                if([name hasPrefix:@"."]||![@[@"mp3",@"m4b",@"abz"] containsObject:name.pathExtension.lowercaseString])continue;
                NSString *path=[root stringByAppendingPathComponent:name];if(RBAudioReadableFile(path))[rows addObject:path];
            }if(rows.count>=500)break;
        }
        dispatch_async(dispatch_get_main_queue(),^{
            RBAudiobooks *s=weakSelf;if(!s||s.departed||s.loadGeneration!=generation)return;
            s.audioIndex = [NSCache new];
            s.audioIndex.countLimit = 96;
            s.audioIndex.totalCostLimit = 3*1024*1024;
            s.rows=rows;s.navigationItem.rightBarButtonItem.enabled=YES;[s.refreshControl endRefreshing];
            s.navigationItem.prompt=rows.count?[NSString stringWithFormat:@"%lu %@",(unsigned long)rows.count,rows.count==1?@"audiobook":@"audiobooks"]:nil;
            [s showEmpty:rows.count?nil:@"No audiobooks yet\nAdd MP3, M4B or ABZ files to Documents or Downloads, then refresh."];[s.tableView reloadData];
            for (NSString *path in rows) [s indexAudio:path visible:NO];
        });
    }});
}
- (NSString *)timeDescription:(double)time {
    return [NSString stringWithFormat:@"%@ elapsed · %@ remaining",RBPlaybackTimeLabel(time),RBPlaybackTimeLabel(MAX(0,self.session.duration-time))];
}
- (void)updatePosition {
    RBStandaloneAudioSession *session=self.session;
    if(![self.shownPath isEqual:session.path]){self.shownPath=session.path;self.scrubbing=NO;}
    self.title=session.title?:@"Now playing";self.navigationItem.prompt=session.loading?@"Loading audiobook…":session.author;
    self.position.enabled=session.seekable;self.position.duration=session.duration;
    if(!self.scrubbing)self.position.value=RBAudiobookFraction(session.currentTime,session.duration);
    double displayed=self.scrubbing?RBAudiobookTimeForFraction(self.position.value,session.duration):session.currentTime;
    NSString *time=session.ready?[self timeDescription:displayed]:@"";self.timeLabel.text=time;self.position.accessibilityValue=time;
    for(UIButton *button in @[self.playButton,self.backButton,self.forwardButton,self.rateButton,self.sleepButton])button.enabled=session.ready;
    self.backButton.enabled=self.forwardButton.enabled=session.seekable;
    [self.playButton setImage:RBReaderIcon(session.playing?@"pause":@"play",24) forState:UIControlStateNormal];
    self.playButton.accessibilityLabel=session.playing?@"Pause audiobook":@"Play audiobook";
    [self.rateButton setTitle:RBPlaybackRateLabel(session.playbackRate) forState:UIControlStateNormal];self.rateButton.accessibilityValue=RBPlaybackRateLabel(session.playbackRate);
    NSString *sleep=session.sleepMode==RBSleepCountdown?[NSString stringWithFormat:@"Sleep: %@ remaining",RBPlaybackTimeLabel(session.sleepRemaining)]:session.sleepMode==RBSleepSectionEnd?@"Sleep: End of this track":@"Sleep timer: Off";
    [self.sleepButton setImage:RBReaderIcon(session.sleepMode==RBSleepOff?@"sleep":@"sleep-on",24) forState:UIControlStateNormal];
    [self.sleepButton setTitle:sleep forState:UIControlStateNormal];self.sleepButton.accessibilityValue=sleep;
    NSString *hint=session.errorMessage?:session.streamStatus?:session.loading?@"Preparing audio and chapter markers…":session.finished?@"Finished. Play starts this track again.":session.path?@"Keep listening with the screen locked or while you read.":@"Choose an audiobook to listen.";
    BOOL hintChanged=![self.playbackHint.text isEqual:hint];self.playbackHint.text=hint;
    NSArray *items=!session.ready&&!session.loading&&session.path?@[self.closeItem,self.retryItem]:@[self.closeItem];
    if(![self.navigationItem.rightBarButtonItems isEqual:items])self.navigationItem.rightBarButtonItems=items;
    if(self.shownChapters!=session.chapters||self.activeChapter!=session.activeChapter){
        self.shownChapters=session.chapters;self.rows=session.chapters;self.activeChapter=session.activeChapter;[self.tableView reloadData];
    }
    [self showEmpty:session.loading?nil:session.ready?(session.chapters.count||session.streaming?nil:@"No chapter markers\nUse the timeline to choose a position."):(session.path?@"Unable to open this audiobook\nRetry or choose another file.":@"No audiobook selected")];
    if(hintChanged||session.ready)[self.view setNeedsLayout];
}
- (void)beginScrub:(UISlider *)slider {if(self.session.ready)self.scrubbing=YES;}
- (void)positionChanged:(UISlider *)slider {
    if(!self.session.ready)return;
    double time=RBAudiobookTimeForFraction(slider.value,self.session.duration);
    if(self.scrubbing){self.timeLabel.text=[self timeDescription:time];self.position.accessibilityValue=self.timeLabel.text;}
    else [self.session seekTo:time];
}
- (void)endScrub:(UISlider *)slider {if(!self.scrubbing)return;self.scrubbing=NO;[self.session seekTo:RBAudiobookTimeForFraction(slider.value,self.session.duration)];[self updatePosition];}
- (void)cancelScrub:(UISlider *)slider {self.scrubbing=NO;[self updatePosition];}
- (void)togglePlayback {[self.session toggle];}
- (void)skipBack {[self.session skipBy:-15];}
- (void)skipForward {[self.session skipBy:30];}
- (void)retryAudio {[self.session reload];}
- (void)closeAudio {
    [self.session close];
    if(self.navigationController.viewControllers.count>1)[self.navigationController popViewControllerAnimated:YES];
    else [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)chooseRate {
    if(!self.session.ready||self.presentedViewController)return;
    NSString *key=self.session.resumeKey;__weak RBAudiobooks *weakSelf=self;
    RBPlaybackRateController *rates=[[RBPlaybackRateController alloc] initWithRate:self.session.playbackRate changed:^(double rate){
        RBAudiobooks *screen=weakSelf;if(screen&&[screen.session.resumeKey isEqual:key])screen.session.playbackRate=rate;
    }];
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:rates];nav.modalPresentationStyle=UIModalPresentationFormSheet;RBStyleNavigationController(nav);[self presentViewController:nav animated:YES completion:nil];
}
- (void)chooseSleep {
    if(!self.session.ready||self.presentedViewController)return;
    NSString *key=self.session.resumeKey;__weak RBAudiobooks *weakSelf=self;
    UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"Sleep timer" message:@"Timed options include pauses. End of this track stops at the track’s end." preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Off" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){RBAudiobooks *s=weakSelf;if([s.session.resumeKey isEqual:key])[s.session configureSleepMode:RBSleepOff duration:0];}]];
    for(NSNumber *minutes in @[@5,@10,@15,@30,@45,@60,@90]){
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@ minutes",minutes] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){RBAudiobooks *s=weakSelf;if([s.session.resumeKey isEqual:key])[s.session configureSleepMode:RBSleepCountdown duration:minutes.doubleValue*60];}]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"End of this track" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){RBAudiobooks *s=weakSelf;if([s.session.resumeKey isEqual:key])[s.session configureSleepMode:RBSleepSectionEnd duration:0];}]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
#ifndef RB_IOS6
    sheet.popoverPresentationController.sourceView=self.sleepButton;
    sheet.popoverPresentationController.sourceRect=self.sleepButton.bounds;
#endif
    [self presentViewController:sheet animated:YES completion:nil];
}
- (void)finishBrowsing {
    if(self.departed)return;self.departed=YES;self.loadGeneration++;[self.session savePosition];
    void (^closed)(void)=self.closed;self.closed=nil;if(closed)closed();
}
- (void)didMoveToParentViewController:(UIViewController *)parent {[super didMoveToParentViewController:parent];if(parent)self.hadParent=YES;else if(self.hadParent)[self finishBrowsing];}
- (void)viewWillDisappear:(BOOL)animated {[super viewWillDisappear:animated];self.scrubbing=NO;[self.session savePosition];}
- (void)viewDidDisappear:(BOOL)animated {[super viewDidDisappear:animated];if(self.isBeingDismissed||self.navigationController.isBeingDismissed)[self finishBrowsing];}
- (void)dealloc {
    [_audioIndexQueue cancelAllOperations];
    [[NSNotificationCenter defaultCenter] removeObserver:self];void (^release)(void)=_pendingRelease;if(release)release();
    void (^closed)(void)=_closed;if(closed){if([NSThread isMainThread])closed();else dispatch_async(dispatch_get_main_queue(),closed);}
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {return !self.playerScreen&&self.session.path.length?2:1;}
- (BOOL)isCurrentSection:(NSInteger)section {return !self.playerScreen&&self.session.path.length&&section==0;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return [self isCurrentSection:section]?1:(self.playerScreen&&!self.session.ready?0:self.rows.count);}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {return [self isCurrentSection:section]?@"Now playing":self.playerScreen?(self.rows.count?@"Chapters":nil):self.session.path.length?@"Audiobooks":nil;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"audio"]?:[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"audio"];RBStyleCell(cell);cell.textLabel.numberOfLines=2;
    cell.accessibilityLabel=nil;cell.detailTextLabel.text=nil;cell.accessoryType=UITableViewCellAccessoryNone;cell.imageView.image=nil;cell.accessibilityHint=nil;
    if([self isCurrentSection:index.section]){
        cell.textLabel.text=self.session.title?:@"Selected audiobook";
        cell.detailTextLabel.text=self.session.loading?@"Loading…":!self.session.ready?@"Needs attention · Open controls":self.session.playing?@"Playing · Return to controls":@"Paused · Return to controls";
        cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;cell.imageView.image=RBReaderIcon(@"headphones",24);cell.accessibilityHint=@"Opens the current audiobook without changing playback";
    }else if(!self.playerScreen){
        NSString *file = self.rows[index.row];
        NSDictionary *metadata = [self.audioIndex objectForKey:file];
        [self showAudio:file metadata:metadata cell:cell];
        if (!metadata) [self indexAudio:file visible:YES];
    }else{
        cell.textLabel.text=self.rows[index.row][@"name"];cell.detailTextLabel.text=RBPlaybackTimeLabel([self.rows[index.row][@"time"] doubleValue]);
        cell.accessoryType=(NSUInteger)index.row==self.activeChapter?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;
        cell.accessibilityHint=@"Moves to this chapter without changing whether audio is playing";
    }return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    if([self isCurrentSection:index.section]){UIViewController *player=[[self class] currentPlayerController];if(player)[self.navigationController pushViewController:player animated:YES];return;}
    if(index.row<0||index.row>=(NSInteger)self.rows.count)return;
    if(self.playerScreen){[self.session seekTo:[self.rows[index.row][@"time"] doubleValue]];return;}
    NSString *path=self.rows[index.row];UIViewController *book=[path.pathExtension.lowercaseString isEqual:@"abz"]?[[RBABZController alloc] initWithArchivePath:path]:[[RBAudiobooks alloc] initWithFilePath:path resumeKey:nil validateSource:nil released:nil];
    [self.navigationController pushViewController:book animated:YES];
}
@end
