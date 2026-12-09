#import "RBAudiobooks.h"
#import "RBAudiobookTime.h"
#import "RBPlaybackControls.h"
#import <sys/stat.h>

static NSString *FileKey(NSString *path) {
    struct stat s;
    if(lstat(path.fileSystemRepresentation,&s)||!S_ISREG(s.st_mode)||s.st_size<=0)return nil;
    return [NSString stringWithFormat:@"RBAudiobook/%@/%@/%llu/%lld/%lld/%ld",path.stringByDeletingLastPathComponent.lastPathComponent,path.lastPathComponent,(unsigned long long)s.st_ino,(long long)s.st_size,(long long)s.st_mtimespec.tv_sec,s.st_mtimespec.tv_nsec];
}
static NSString *Title(NSArray *items,NSString *key) {
    for(AVMetadataItem *item in items)if([item.commonKey isEqual:key] && item.stringValue.length)return item.stringValue;
    return nil;
}
@interface RBAudiobooks () <AVAudioPlayerDelegate>
@property(nonatomic,copy) NSString *path,*key,*author;
@property(nonatomic,strong) NSArray *rows;
@property(nonatomic,strong) AVAudioPlayer *player;
@property(nonatomic,strong) NSTimer *timer;
@end
@implementation RBAudiobooks
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=self.path.lastPathComponent?:@"Audiobooks";
    self.navigationItem.prompt=@"Loading…";
    NSString *path=self.path;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{
        NSMutableArray *rows=[NSMutableArray array];
        NSString *title=nil,*author=nil,*key=nil;
        AVAudioPlayer *player=nil;
        if(path && (key=FileKey(path))){
            NSURL *url=[NSURL fileURLWithPath:path];
            player=[[AVAudioPlayer alloc] initWithContentsOfURL:url error:nil];
            AVURLAsset *asset=[AVURLAsset URLAssetWithURL:url options:nil];
            title=Title(asset.commonMetadata,@"title");
            author=Title(asset.commonMetadata,@"artist");
            for(AVTimedMetadataGroup *group in [asset chapterMetadataGroupsBestMatchingPreferredLanguages:NSLocale.preferredLanguages]){
                double t=CMTimeGetSeconds(group.timeRange.start);
                if(!isfinite(t)||t<0||t>=player.duration)continue;
                [rows addObject:@{@"name":Title(group.items,@"title")?:[NSString stringWithFormat:@"Chapter %lu",(unsigned long)rows.count+1],@"time":@(t)}];
                if(rows.count==2000)break;
            }
        }else if(!path){
            for(NSString *root in @[@"/var/mobile/Media/Downloads",NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject]){
                for(NSString *name in [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:root error:nil] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]){
                    if(rows.count>=500)break;
                    if([name hasPrefix:@"."]||![@[@"mp3",@"m4b"] containsObject:name.pathExtension.lowercaseString])continue;
                    NSString *file=[root stringByAppendingPathComponent:name];
                    if(FileKey(file))[rows addObject:file];
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(),^{
            self.rows=rows;self.key=key;self.player=player;player.delegate=self;
            player.enableRate=YES;player.rate=1;
            double saved=[[NSUserDefaults standardUserDefaults] doubleForKey:key?:@""];
            player.currentTime=RBAudiobookPosition(saved,player.duration,1);
            self.title=title?:self.title;
            self.navigationItem.prompt=path?(player?author:@"Unable to read audio"):(rows.count?nil:@"Add M4B or MP3 files to Downloads or Documents");
            [self.tableView reloadData];
        });
    });
    if(path){
        NSNotificationCenter *center=[NSNotificationCenter defaultCenter];
        for(NSString *event in @[UIApplicationWillResignActiveNotification,AVAudioSessionInterruptionNotification,AVAudioSessionRouteChangeNotification])
            [center addObserver:self selector:@selector(audioEvent:) name:event object:nil];
    }
}
- (void)audioEvent:(NSNotification *)event {
    if([event.name isEqual:AVAudioSessionRouteChangeNotification]&&[event.userInfo[AVAudioSessionRouteChangeReasonKey] integerValue]!=AVAudioSessionRouteChangeReasonOldDeviceUnavailable)return;
    dispatch_async(dispatch_get_main_queue(),^{[self pause];});
}
- (void)save {
    if(self.player && self.key)[[NSUserDefaults standardUserDefaults] setDouble:self.player.currentTime forKey:self.key];
}
- (void)pause {
    [self.player pause];[self save];[self.timer invalidate];self.timer=nil;[self.tableView reloadData];
}
- (void)viewWillDisappear:(BOOL)animated {[super viewWillDisappear:animated];[self pause];}
- (void)dealloc {[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)ok {
    if(ok)player.currentTime=0;
    [self pause];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return self.path?(self.player?4+self.rows.count:0):self.rows.count;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"audio"]?:[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"audio"];
    NSInteger i=index.row;
    cell.detailTextLabel.text=nil;
    if(!self.path){
        NSString *file=self.rows[i];cell.textLabel.text=file.lastPathComponent;cell.detailTextLabel.text=file.stringByDeletingLastPathComponent.lastPathComponent;
    }else if(i==0){
        cell.textLabel.text=self.player.playing?@"Pause":@"Play";
        cell.detailTextLabel.text=[NSString stringWithFormat:@"%@ / %@",RBPlaybackTimeLabel(self.player.currentTime),RBPlaybackTimeLabel(self.player.duration)];
    }else if(i<4)cell.textLabel.text=@[@"Back 15 seconds",@"Forward 15 seconds",RBPlaybackRateLabel(self.player.rate)][i-1];
    else {cell.textLabel.text=self.rows[i-4][@"name"];cell.detailTextLabel.text=RBPlaybackTimeLabel([self.rows[i-4][@"time"] doubleValue]);}
    return cell;
}
- (void)tick:(NSTimer *)timer {[self save];[self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:0]] withRowAnimation:UITableViewRowAnimationNone];}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    NSInteger i=index.row;
    if(!self.path){
        RBAudiobooks *book=[RBAudiobooks new];book.path=self.rows[i];[self.navigationController pushViewController:book animated:YES];return;
    }
    if(i==0){
        if(self.player.playing){[self pause];return;}
        if([self.player play]){
            [self.timer invalidate];
            self.timer=[NSTimer scheduledTimerWithTimeInterval:5 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
        }else self.navigationItem.prompt=@"Playback unavailable";
    }else if(i==3){
        RBPlaybackRateController *rates=[[RBPlaybackRateController alloc] initWithRate:self.player.rate changed:^(double rate){
            self.player.rate=RBClampedPlaybackRate(rate);[table reloadData];
        }];
        [self presentViewController:[[UINavigationController alloc] initWithRootViewController:rates] animated:YES completion:nil];
    }else{
        double t=i<3?self.player.currentTime+(i==1?-15:15):[self.rows[i-4][@"time"] doubleValue];
        self.player.currentTime=RBAudiobookPosition(t,self.player.duration,0);[self save];
    }
    [table reloadData];
}
@end
