#import "RBAudiobooks.h"
#import "RBAudiobookTime.h"
#import "RBAudioSessionCoordinator.h"
#import "RBPlaybackControls.h"
#import "RBABZController.h"
#import "RBReaderStyle.h"
#import <sys/stat.h>
#import <math.h>

static NSString *FileKey(NSString *path) {
    struct stat s;
    if(lstat(path.fileSystemRepresentation,&s)||!S_ISREG(s.st_mode)||s.st_size<=0)return nil;
    return [NSString stringWithFormat:@"RBAudiobook/%@/%@/%llu/%lld/%lld/%ld",path.stringByDeletingLastPathComponent.lastPathComponent,path.lastPathComponent,(unsigned long long)s.st_ino,(long long)s.st_size,(long long)s.st_mtimespec.tv_sec,s.st_mtimespec.tv_nsec];
}
static NSString *Title(NSArray *items,NSString *key) {
    for(AVMetadataItem *item in items)if([item.commonKey isEqual:key] && item.stringValue.length){
        NSString *value=item.stringValue;
        return value.length>1024?[value substringToIndex:1024]:value;
    }
    return nil;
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

@interface RBAudiobooks () <AVAudioPlayerDelegate>
@property(nonatomic,copy) NSString *path,*key,*author,*resumeKey,*loadedIdentity;
@property(nonatomic,copy) BOOL (^validateSource)(void);
@property(nonatomic,copy) void (^fileReleased)(void);
@property(nonatomic) NSUInteger pendingLoads;
@property(nonatomic,strong) NSArray *rows;
@property(nonatomic,strong) AVAudioPlayer *player;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) RBAudioPositionSlider *position;
@property(nonatomic,strong) UILabel *timeLabel,*playbackHint;
@property(nonatomic,strong) UIView *playerHeader;
@property(nonatomic,strong) UIButton *playButton,*backButton,*forwardButton,*rateButton;
@property(nonatomic) NSUInteger activeChapter;
@property(nonatomic) NSUInteger loadGeneration,saveTicks;
@property(nonatomic) BOOL hadParent,departed;
@end
@implementation RBAudiobooks
- (instancetype)initWithFilePath:(NSString *)path resumeKey:(NSString *)resumeKey validateSource:(BOOL(^)(void))validateSource released:(void(^)(void))released {
    if((self=[super initWithStyle:UITableViewStylePlain])){_path=[path copy];_resumeKey=[resumeKey copy];_validateSource=[validateSource copy];_fileReleased=[released copy];}return self;
}
- (void)releaseFileIfUnused {
    if(!self.departed||self.pendingLoads)return;
    void (^release)(void)=self.fileReleased;self.fileReleased=nil;self.validateSource=nil;if(release)release();
}
- (void)viewDidLoad {
    [super viewDidLoad];RBStyleTableView(self.tableView);RBStyleNavigationController(self.navigationController);
    self.tableView.rowHeight=MAX((CGFloat)72,[UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight*2+[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote].lineHeight+20);
    if(!self.title)self.title=self.path.lastPathComponent.stringByDeletingPathExtension?:@"Audiobooks";
    self.rows=@[];self.activeChapter=NSNotFound;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(typeSizeChanged:) name:UIContentSizeCategoryDidChangeNotification object:nil];
    if(self.path){
        self.playerHeader=[[UIView alloc] initWithFrame:CGRectMake(0,0,self.tableView.bounds.size.width,180)];
        self.playerHeader.backgroundColor=[UIColor whiteColor];
        self.position=[RBAudioPositionSlider new];self.position.minimumValue=0;self.position.maximumValue=1;self.position.continuous=NO;
        self.position.tintColor=RBReaderAccent(nil);self.position.accessibilityLabel=@"Audiobook position";
        self.position.accessibilityHint=@"Swipe up or down to move fifteen seconds";
        [self.position addTarget:self action:@selector(positionChanged:) forControlEvents:UIControlEventValueChanged];
        self.timeLabel=[UILabel new];self.timeLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        self.timeLabel.textAlignment=NSTextAlignmentCenter;self.timeLabel.textColor=RBReaderSecondary(nil);self.timeLabel.isAccessibilityElement=NO;
        self.playbackHint=[UILabel new];self.playbackHint.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        self.playbackHint.textColor=RBReaderSecondary(nil);self.playbackHint.textAlignment=NSTextAlignmentCenter;self.playbackHint.numberOfLines=0;
        self.playbackHint.text=@"Keep this screen open to listen.";
        self.backButton=[UIButton buttonWithType:UIButtonTypeSystem];RBStyleActionButton(self.backButton,@"skip-back",nil,@"Back fifteen seconds");
        self.playButton=[UIButton buttonWithType:UIButtonTypeSystem];RBStyleActionButton(self.playButton,@"play",nil,@"Play audiobook");
        self.forwardButton=[UIButton buttonWithType:UIButtonTypeSystem];RBStyleActionButton(self.forwardButton,@"skip-forward",nil,@"Forward thirty seconds");
        self.rateButton=[UIButton buttonWithType:UIButtonTypeSystem];RBStyleActionButton(self.rateButton,nil,@"1×",@"Playback speed");
        self.playButton.backgroundColor=RBReaderAccent(nil);self.playButton.tintColor=[UIColor whiteColor];self.playButton.layer.cornerRadius=28;
        [self.backButton addTarget:self action:@selector(skipBack) forControlEvents:UIControlEventTouchUpInside];
        [self.playButton addTarget:self action:@selector(togglePlayback) forControlEvents:UIControlEventTouchUpInside];
        [self.forwardButton addTarget:self action:@selector(skipForward) forControlEvents:UIControlEventTouchUpInside];
        [self.rateButton addTarget:self action:@selector(chooseRate) forControlEvents:UIControlEventTouchUpInside];
        for(UIView *view in @[self.position,self.timeLabel,self.backButton,self.playButton,self.forwardButton,self.rateButton,self.playbackHint])[self.playerHeader addSubview:view];
        self.tableView.tableHeaderView=self.playerHeader;
        NSNotificationCenter *center=[NSNotificationCenter defaultCenter];
        for(NSString *event in @[UIApplicationWillResignActiveNotification,AVAudioSessionInterruptionNotification,AVAudioSessionRouteChangeNotification,AVAudioSessionMediaServicesWereResetNotification])
            [center addObserver:self selector:@selector(audioEvent:) name:event object:nil];
    }else{
        self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(loadAudio)];
        self.navigationItem.rightBarButtonItem.accessibilityLabel=@"Refresh audiobooks";
        self.refreshControl=[UIRefreshControl new];[self.refreshControl addTarget:self action:@selector(loadAudio) forControlEvents:UIControlEventValueChanged];
    }
    [self loadAudio];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];if(!self.playerHeader)return;
    CGFloat width=self.tableView.bounds.size.width,content=MAX(0,width-32);
    CGFloat timeHeight=ceil(self.timeLabel.font.lineHeight),hintHeight=ceil([self.playbackHint sizeThatFits:CGSizeMake(content,CGFLOAT_MAX)].height);
    self.position.frame=CGRectMake(16,6,content,44);self.timeLabel.frame=CGRectMake(16,50,content,timeHeight);
    CGFloat rowWidth=MIN((CGFloat)360,content),gap=MAX(0,(rowWidth-240)/3),left=(width-rowWidth)/2,y=58+timeHeight;
    self.backButton.frame=CGRectMake(left,y,56,56);left+=56+gap;
    self.playButton.frame=CGRectMake(left,y,56,56);left+=56+gap;
    self.forwardButton.frame=CGRectMake(left,y,56,56);left+=56+gap;
    self.rateButton.frame=CGRectMake(left,y,72,56);
    self.playbackHint.frame=CGRectMake(16,y+64,content,hintHeight);
    CGFloat height=CGRectGetMaxY(self.playbackHint.frame)+16;
    if(fabs(self.playerHeader.bounds.size.width-width)>.5||fabs(self.playerHeader.bounds.size.height-height)>.5){
        self.playerHeader.frame=CGRectMake(0,0,width,height);self.tableView.tableHeaderView=self.playerHeader;
    }
}
- (void)typeSizeChanged:(NSNotification *)note {
    self.tableView.rowHeight=MAX((CGFloat)72,[UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight*2+[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote].lineHeight+20);
    self.timeLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];self.playbackHint.font=self.timeLabel.font;
    self.rateButton.titleLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];self.rateButton.titleLabel.adjustsFontSizeToFitWidth=YES;
    if([self.tableView.backgroundView isKindOfClass:[UILabel class]])((UILabel *)self.tableView.backgroundView).font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    [self.tableView reloadData];[self.view setNeedsLayout];
}
- (void)togglePlayback {[self performPlaybackAction:0];}
- (void)skipBack {[self performPlaybackAction:1];}
- (void)skipForward {[self performPlaybackAction:2];}
- (void)chooseRate {[self performPlaybackAction:3];}
- (void)loadAudio {
    NSUInteger generation=++self.loadGeneration;self.pendingLoads++;
    self.navigationItem.rightBarButtonItem.enabled=NO;
    BOOL (^validate)(void)=[self.validateSource copy];
    self.navigationItem.prompt=self.path?@"Loading audiobook…":@"Updating audiobooks…";self.position.enabled=NO;
    if(self.path)for(UIButton *button in @[self.playButton,self.backButton,self.forwardButton,self.rateButton])button.enabled=NO;
    NSString *path=self.path;
    NSMutableArray *roots=[NSMutableArray arrayWithObject:@"/var/mobile/Media/Downloads"];
    NSString *documents=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    if(documents)[roots addObject:documents];
    // Keep ownership of any selected archive file through metadata completion.
    RBAudiobooks *owner=self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{
        NSMutableArray *rows=nil;
        NSString *title=nil,*author=nil,*key=nil;
        __block AVAudioPlayer *player=nil;
        @autoreleasepool {
        rows=[NSMutableArray array];
        if(path && (key=FileKey(path))&&(!validate||validate())){
            NSURL *url=[NSURL fileURLWithPath:path];
            player=[[AVAudioPlayer alloc] initWithContentsOfURL:url error:nil];
            if(!isfinite(player.duration)||player.duration<=0)player=nil;
            if(player){
                AVURLAsset *asset=[AVURLAsset URLAssetWithURL:url options:nil];
                title=Title(asset.commonMetadata,@"title");author=Title(asset.commonMetadata,@"artist");
                for(AVTimedMetadataGroup *group in [asset chapterMetadataGroupsBestMatchingPreferredLanguages:NSLocale.preferredLanguages]){
                    double t=CMTimeGetSeconds(group.timeRange.start);
                    if(!isfinite(t)||t<0||t>=player.duration)continue;
                    [rows addObject:@{@"name":Title(group.items,@"title")?:[NSString stringWithFormat:@"Chapter %lu",(unsigned long)rows.count+1],@"time":@(t)}];
                    if(rows.count==2000)break;
                }
                [rows sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){return [a[@"time"] compare:b[@"time"]];}];
                if(![key isEqual:FileKey(path)]||(validate&&!validate())){player=nil;key=nil;[rows removeAllObjects];}
            }
        }else if(!path){
            for(NSString *root in roots){
                for(NSString *name in [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:root error:nil] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]){
                    if(rows.count>=500)break;
                    if([name hasPrefix:@"."]||![@[@"mp3",@"m4b",@"abz"] containsObject:name.pathExtension.lowercaseString])continue;
                    NSString *file=[root stringByAppendingPathComponent:name];
                    if(FileKey(file))[rows addObject:file];
                }
                if(rows.count>=500)break;
            }
        }
        } // Drain metadata assets before a main-thread cancellation can release the file.
        dispatch_async(dispatch_get_main_queue(),^{
            RBAudiobooks *s=owner;s.pendingLoads--;
            if(s.departed||generation!=s.loadGeneration){[player stop];player=nil;[s releaseFileIfUnused];return;}
            if(player&&(![key isEqual:FileKey(path)]||(validate&&!validate()))){[player stop];player=nil;[rows removeAllObjects];}
            s.rows=rows;s.loadedIdentity=player?key:nil;s.key=player?(s.resumeKey?:key):nil;s.player=player;s.author=author;player.delegate=s;
            player.enableRate=YES;
            NSUserDefaults *settings=[NSUserDefaults standardUserDefaults];
            NSString *storageKey=s.key,*rateKey=[storageKey stringByAppendingString:@"/rate"];
            player.rate=RBClampedPlaybackRate(rateKey&&[settings objectForKey:rateKey]?[settings doubleForKey:rateKey]:1);
            player.currentTime=RBAudiobookPosition(storageKey?[settings doubleForKey:storageKey]:0,player.duration,1);
            s.title=title?:s.title;
            s.navigationItem.prompt=path?(player?author:@"Unable to open this audiobook"):(rows.count?[NSString stringWithFormat:@"%lu audiobooks",(unsigned long)rows.count]:nil);
            [s.refreshControl endRefreshing];s.navigationItem.rightBarButtonItem.enabled=YES;
            NSString *emptyMessage=path?(player?(rows.count?nil:@"No chapter markers\nUse the timeline to choose a position."):@"This audio file could not be opened.\nReturn to Audiobooks and choose another file."):(rows.count?nil:@"No audiobooks yet\nAdd MP3, M4B or ABZ files to Documents or Downloads, then refresh.");
            UILabel *empty=[UILabel new];empty.text=emptyMessage;empty.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
            empty.textColor=RBReaderSecondary(nil);empty.numberOfLines=0;empty.textAlignment=NSTextAlignmentCenter;
            s.tableView.backgroundView=emptyMessage?empty:nil;
            [s updatePosition];[s.tableView reloadData];
        });
    });
}
- (void)audioEvent:(NSNotification *)event {
    if(![NSThread isMainThread]){__weak RBAudiobooks *weakSelf=self;dispatch_async(dispatch_get_main_queue(),^{[weakSelf audioEvent:event];});return;}
    if([event.name isEqual:AVAudioSessionRouteChangeNotification]&&[event.userInfo[AVAudioSessionRouteChangeReasonKey] integerValue]!=AVAudioSessionRouteChangeReasonOldDeviceUnavailable)return;
    if([event.name isEqual:AVAudioSessionInterruptionNotification]&&[event.userInfo[AVAudioSessionInterruptionTypeKey] integerValue]!=AVAudioSessionInterruptionTypeBegan)return;
    [self pause];
    if([event.name isEqual:AVAudioSessionMediaServicesWereResetNotification]){
        [RBAudioSessionCoordinator invalidateForNotification:event];
        self.player.delegate=nil;self.player=nil;
        if(!self.departed)[self loadAudio];
    }
}
- (void)save {
    if(self.player && self.key){
        NSUserDefaults *settings=[NSUserDefaults standardUserDefaults];
        [settings setDouble:RBAudiobookPosition(self.player.currentTime,self.player.duration,0) forKey:self.key];
        [settings setDouble:RBClampedPlaybackRate(self.player.rate) forKey:[self.key stringByAppendingString:@"/rate"]];
    }
}
- (void)updatePosition {
    self.position.enabled=self.player!=nil;self.position.duration=self.player.duration;
    if(!self.position.tracking)self.position.value=RBAudiobookFraction(self.player.currentTime,self.player.duration);
    NSString *value=self.player?[NSString stringWithFormat:@"%@ / %@",RBPlaybackTimeLabel(self.player.currentTime),RBPlaybackTimeLabel(self.player.duration)]:@"";
    self.timeLabel.text=value;self.position.accessibilityValue=value;
    if(self.path&&self.playButton){
        for(UIButton *button in @[self.playButton,self.backButton,self.forwardButton,self.rateButton])button.enabled=self.player!=nil;
        [self.playButton setImage:RBReaderIcon(self.player.playing?@"pause":@"play",24) forState:UIControlStateNormal];
        self.playButton.accessibilityLabel=self.player.playing?@"Pause audiobook":@"Play audiobook";
        [self.rateButton setTitle:RBPlaybackRateLabel(self.player?self.player.rate:1) forState:UIControlStateNormal];
        self.rateButton.accessibilityValue=RBPlaybackRateLabel(self.player?self.player.rate:1);
    }
    NSUInteger active=NSNotFound;
    if(self.player)for(NSUInteger i=0;i<self.rows.count;i++){if([self.rows[i][@"time"] doubleValue]<=self.player.currentTime)active=i;else break;}
    if(active!=self.activeChapter){self.activeChapter=active;[self.tableView reloadData];}
}
- (void)positionChanged:(UISlider *)slider {
    if(!self.player)return;
    self.player.currentTime=RBAudiobookTimeForFraction(slider.value,self.player.duration);
    [self save];[self updatePosition];[self.tableView reloadData];
}
- (void)pause {
    [self.player pause];[self save];[self.timer invalidate];self.timer=nil;
    [self updatePosition];[self.tableView reloadData];
}
- (void)finishBrowsing {
    self.departed=YES;self.loadGeneration++;[self pause];
    self.player.delegate=nil;[self.player stop];self.player=nil;[self releaseFileIfUnused];
    void (^closed)(void)=self.closed;self.closed=nil;if(closed)closed();
}
- (void)didMoveToParentViewController:(UIViewController *)parent {
    [super didMoveToParentViewController:parent];
    if(parent)self.hadParent=YES;else if(self.hadParent)[self finishBrowsing];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if(self.isMovingFromParentViewController||self.isBeingDismissed||self.navigationController.isBeingDismissed)[self pause];
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if(self.isBeingDismissed||self.navigationController.isBeingDismissed)[self finishBrowsing];
}
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];[_timer invalidate];_player.delegate=nil;[_player stop];_player=nil;
    void (^release)(void)=_fileReleased;if(release)release();
    void (^closed)(void)=_closed;
    if(closed){if([NSThread isMainThread])closed();else dispatch_async(dispatch_get_main_queue(),closed);}
}
- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)ok {
    if(player!=self.player)return;
    if(ok)player.currentTime=0;
    [self pause];if(!ok)self.navigationItem.prompt=@"Audio ended unexpectedly";
}
- (void)audioPlayerDecodeErrorDidOccur:(AVAudioPlayer *)player error:(NSError *)error {
    if(player!=self.player)return;
    [self pause];self.navigationItem.prompt=@"Unable to decode audio";
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return self.path?(self.player?self.rows.count:0):self.rows.count;}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {return self.path&&self.player&&self.rows.count?@"Chapters":nil;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"audio"]?:[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"audio"];
    NSInteger i=index.row;RBStyleCell(cell);cell.textLabel.numberOfLines=2;
    cell.detailTextLabel.text=nil;cell.accessoryType=UITableViewCellAccessoryNone;cell.imageView.image=nil;
    if(!self.path){
        NSString *file=self.rows[i];cell.textLabel.text=file.lastPathComponent.stringByDeletingPathExtension;
        cell.detailTextLabel.text=[NSString stringWithFormat:@"%@ · %@",file.pathExtension.uppercaseString,file.stringByDeletingLastPathComponent.lastPathComponent];
        cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;cell.imageView.image=RBReaderIcon(@"headphones",24);
        cell.accessibilityHint=@"Opens the audiobook";
    }else{
        cell.textLabel.text=self.rows[i][@"name"];cell.detailTextLabel.text=RBPlaybackTimeLabel([self.rows[i][@"time"] doubleValue]);
        cell.accessoryType=(NSUInteger)i==self.activeChapter?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;
        cell.accessibilityHint=@"Moves to this chapter without changing whether audio is playing";
    }
    return cell;
}
- (void)tick:(NSTimer *)timer {
    if(++self.saveTicks%5==0)[self save];
    [self updatePosition];

}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    NSInteger i=index.row;
    if(!self.path){
        if(i<0||i>=(NSInteger)self.rows.count)return;
        NSString *file=self.rows[i];
        UIViewController *book=[file.pathExtension.lowercaseString isEqual:@"abz"]?[[RBABZController alloc] initWithArchivePath:file]:
            [[RBAudiobooks alloc] initWithFilePath:file resumeKey:nil validateSource:nil released:nil];
        [self.navigationController pushViewController:book animated:YES];return;
    }
    if(i>=0&&i<(NSInteger)self.rows.count)[self performPlaybackAction:i+4];
}
- (void)performPlaybackAction:(NSInteger)i {
    if(!self.player||self.departed||i<0||i>=4+(NSInteger)self.rows.count)return;
    if(i==0){
        if(self.player.playing){[self pause];return;}
        if([UIApplication sharedApplication].applicationState!=UIApplicationStateActive)return;
        if(![self.loadedIdentity isEqual:FileKey(self.path)]||(self.validateSource&&!self.validateSource())){[self pause];self.navigationItem.prompt=@"Audio source changed • Reopen it from the list";return;}
        NSError *error=nil;
        if(self.player.currentTime>=self.player.duration)self.player.currentTime=0;
        if([RBAudioSessionCoordinator activatePlayback:&error]&&[self.player play]){
            self.navigationItem.prompt=self.author;
            [self.timer invalidate];self.saveTicks=0;
            self.timer=[NSTimer timerWithTimeInterval:1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
            [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
        }else self.navigationItem.prompt=@"Playback unavailable • Tap Play to retry";
    }else if(i==3){
        __weak RBAudiobooks *weakSelf=self;
        RBPlaybackRateController *rates=[[RBPlaybackRateController alloc] initWithRate:self.player.rate changed:^(double rate){
            RBAudiobooks *s=weakSelf;if(!s||s.departed)return;
            s.player.rate=RBClampedPlaybackRate(rate);[s save];[s updatePosition];[s.tableView reloadData];
        }];
        UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:rates];nav.modalPresentationStyle=UIModalPresentationFormSheet;RBStyleNavigationController(nav);
        [self presentViewController:nav animated:YES completion:nil];
    }else{
        double t=i<3?self.player.currentTime+(i==1?-15:30):[self.rows[i-4][@"time"] doubleValue];
        self.player.currentTime=RBAudiobookPosition(t,self.player.duration,0);[self save];
    }
    [self updatePosition];[self.tableView reloadData];
}
@end
