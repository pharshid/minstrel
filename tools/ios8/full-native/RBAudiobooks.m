#import "RBAudiobooks.h"
#import "RBAudiobookTime.h"
#import "RBAudioSessionCoordinator.h"
#import "RBPlaybackControls.h"
#import "RBABZController.h"
#import <sys/stat.h>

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
@interface RBAudiobooks () <AVAudioPlayerDelegate>
@property(nonatomic,copy) NSString *path,*key,*author,*resumeKey,*loadedIdentity;
@property(nonatomic,copy) BOOL (^validateSource)(void);
@property(nonatomic,copy) void (^fileReleased)(void);
@property(nonatomic) NSUInteger pendingLoads;
@property(nonatomic,strong) NSArray *rows;
@property(nonatomic,strong) AVAudioPlayer *player;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) UISlider *position;
@property(nonatomic,strong) UILabel *timeLabel;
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
    [super viewDidLoad];
    if(!self.title)self.title=self.path.lastPathComponent?:@"Audiobooks";
    self.rows=@[];
    if(self.path){
        UIView *header=[[UIView alloc] initWithFrame:CGRectMake(0,0,self.tableView.bounds.size.width,72)];
        header.autoresizingMask=UIViewAutoresizingFlexibleWidth;
        self.position=[[UISlider alloc] initWithFrame:CGRectMake(16,6,MAX(0,header.bounds.size.width-32),34)];
        self.position.autoresizingMask=UIViewAutoresizingFlexibleWidth;
        self.position.minimumValue=0;self.position.maximumValue=1;self.position.continuous=NO;
        self.position.accessibilityLabel=@"Audiobook position";
        [self.position addTarget:self action:@selector(positionChanged:) forControlEvents:UIControlEventValueChanged];
        self.timeLabel=[[UILabel alloc] initWithFrame:CGRectMake(16,42,MAX(0,header.bounds.size.width-32),20)];
        self.timeLabel.autoresizingMask=UIViewAutoresizingFlexibleWidth;self.timeLabel.font=[UIFont systemFontOfSize:13];
        self.timeLabel.textAlignment=NSTextAlignmentCenter;
        [header addSubview:self.position];[header addSubview:self.timeLabel];self.tableView.tableHeaderView=header;
        NSNotificationCenter *center=[NSNotificationCenter defaultCenter];
        for(NSString *event in @[UIApplicationWillResignActiveNotification,AVAudioSessionInterruptionNotification,AVAudioSessionRouteChangeNotification,AVAudioSessionMediaServicesWereResetNotification])
            [center addObserver:self selector:@selector(audioEvent:) name:event object:nil];
    }
    [self loadAudio];
}
- (void)loadAudio {
    NSUInteger generation=++self.loadGeneration;self.pendingLoads++;
    BOOL (^validate)(void)=[self.validateSource copy];
    self.navigationItem.prompt=@"Loading…";self.position.enabled=NO;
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
            s.navigationItem.prompt=path?(player?author:@"Unable to read audio"):(rows.count?@"Local M4B, MP3 and ABZ • Up to 500 files":@"Add M4B, MP3 or ABZ files to Downloads or Documents");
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
    self.position.enabled=self.player!=nil;
    if(!self.position.tracking)self.position.value=RBAudiobookFraction(self.player.currentTime,self.player.duration);
    NSString *value=self.player?[NSString stringWithFormat:@"%@ / %@",RBPlaybackTimeLabel(self.player.currentTime),RBPlaybackTimeLabel(self.player.duration)]:@"";
    self.timeLabel.text=value;self.position.accessibilityValue=value;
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
- (void)viewWillDisappear:(BOOL)animated {[super viewWillDisappear:animated];[self pause];}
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
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return self.path?(self.player?4+self.rows.count:0):self.rows.count;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"audio"]?:[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"audio"];
    NSInteger i=index.row;
    cell.detailTextLabel.text=nil;cell.accessoryType=UITableViewCellAccessoryNone;
    if(!self.path){
        NSString *file=self.rows[i];cell.textLabel.text=file.lastPathComponent;cell.detailTextLabel.text=file.stringByDeletingLastPathComponent.lastPathComponent;cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    }else if(i==0){
        cell.textLabel.text=self.player.playing?@"Pause":@"Play";
        cell.detailTextLabel.text=[NSString stringWithFormat:@"%@ / %@",RBPlaybackTimeLabel(self.player.currentTime),RBPlaybackTimeLabel(self.player.duration)];
    }else if(i<4)cell.textLabel.text=@[@"Back 15 seconds",@"Forward 15 seconds",RBPlaybackRateLabel(self.player.rate)][i-1];
    else {cell.textLabel.text=self.rows[i-4][@"name"];cell.detailTextLabel.text=RBPlaybackTimeLabel([self.rows[i-4][@"time"] doubleValue]);}
    return cell;
}
- (void)tick:(NSTimer *)timer {
    if(++self.saveTicks%5==0)[self save];
    [self updatePosition];
    if(self.player)[self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:0]] withRowAnimation:UITableViewRowAnimationNone];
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
            s.player.rate=RBClampedPlaybackRate(rate);[s save];[s.tableView reloadData];
        }];
        UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:rates];nav.modalPresentationStyle=UIModalPresentationFormSheet;
        [self presentViewController:nav animated:YES completion:nil];
    }else{
        double t=i<3?self.player.currentTime+(i==1?-15:15):[self.rows[i-4][@"time"] doubleValue];
        self.player.currentTime=RBAudiobookPosition(t,self.player.duration,0);[self save];
    }
    [self updatePosition];[table reloadData];
}
@end
