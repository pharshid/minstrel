#import "RBABZController.h"
#import "RBABZArchive.h"
#import "RBAudiobooks.h"

@implementation RBABZController {
    NSString *_path;
    RBABZArchive *_archive;
    NSArray *_tracks;
    NSOperation *_load;
    NSUInteger _generation;
    BOOL _opening;
}
- (instancetype)initWithArchivePath:(NSString *)path {if((self=[super initWithStyle:UITableViewStylePlain]))_path=[path copy];return self;}
- (void)viewDidLoad {
    [super viewDidLoad];self.title=_path.lastPathComponent;self.navigationItem.prompt=@"Reading archive track list…";
    self.tableView.rowHeight=66;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(cancelLoading:) name:UIApplicationWillResignActiveNotification object:nil];
    NSString *base=NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES).firstObject;
    _archive=[[RBABZArchive alloc] initWithPath:_path cacheRoot:[base stringByAppendingPathComponent:@"MinstrelABZ"]];
    RBABZArchive *archive=_archive;NSUInteger generation=++_generation;
    __weak RBABZController *weakSelf=self;
    dispatch_async(RBABZWorker(),^{@autoreleasepool{
        NSError *error=nil;BOOL ok=[archive open:&error];NSArray *tracks=archive.tracks;NSString *summary=archive.summary;
        dispatch_async(dispatch_get_main_queue(),^{
            RBABZController *owner=weakSelf;if(!owner||owner->_generation!=generation)return;
            owner->_tracks=ok?tracks:@[];owner.navigationItem.prompt=ok?@"Select a track, then tap Play":error.localizedDescription;
            [owner showSummary:ok?summary:error.localizedDescription];[owner.tableView reloadData];
        });
    }});
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];[_load cancel];_load=nil;_generation++;_opening=NO;
}
- (void)dealloc {[_load cancel];[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (void)cancelLoading:(NSNotification *)event {
    if(!_opening)return;[_load cancel];_load=nil;_generation++;_opening=NO;
    self.navigationItem.prompt=@"Track loading canceled";[self.tableView reloadData];
}
- (void)showSummary:(NSString *)summary {
    UILabel *label=[[UILabel alloc] initWithFrame:CGRectMake(16,12,MAX(1,self.tableView.bounds.size.width-32),0)];
    label.font=[UIFont systemFontOfSize:13];label.numberOfLines=0;label.text=summary;
    CGSize size=[label sizeThatFits:CGSizeMake(label.bounds.size.width,CGFLOAT_MAX)];
    label.frame=CGRectMake(16,12,label.bounds.size.width,MIN((CGFloat)240,size.height));
    UIView *footer=[[UIView alloc] initWithFrame:CGRectMake(0,0,self.tableView.bounds.size.width,label.frame.size.height+24)];
    footer.autoresizingMask=UIViewAutoresizingFlexibleWidth;label.autoresizingMask=UIViewAutoresizingFlexibleWidth;
    [footer addSubview:label];self.tableView.tableFooterView=footer;
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return _tracks.count;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"abz"]?:[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"abz"];
    NSDictionary *track=_tracks[index.row];cell.textLabel.text=track[@"title"];cell.textLabel.numberOfLines=1;
    cell.detailTextLabel.text=[track[@"reason"] length]?track[@"reason"]:track[@"member"];
    cell.accessoryType=[track[@"reason"] length]?UITableViewCellAccessoryNone:UITableViewCellAccessoryDisclosureIndicator;
    cell.textLabel.enabled=!_opening&&![track[@"reason"] length];cell.detailTextLabel.enabled=cell.textLabel.enabled;return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    if(_opening||index.row<0||index.row>=(NSInteger)_tracks.count)return;
    NSDictionary *row=_tracks[index.row];
    if([row[@"reason"] length]){self.navigationItem.prompt=row[@"reason"];return;}
    _opening=YES;[_load cancel];_load=[NSOperation new];NSOperation *token=_load;
    NSUInteger generation=++_generation;RBABZArchive *archive=_archive;
    self.navigationItem.prompt=@"Preparing selected track…";[table reloadData];
    __weak RBABZController *weakSelf=self;
    dispatch_async(RBABZWorker(),^{@autoreleasepool{
        NSError *error=nil;NSDictionary *track=[archive prepareMember:row[@"member"] cancellation:token error:&error];
        if(token.cancelled){if(track)[archive releaseTrack:track];return;}
        dispatch_async(dispatch_get_main_queue(),^{
            RBABZController *owner=weakSelf;
            if(!owner||owner->_generation!=generation||token.cancelled||!owner.view.window||[UIApplication sharedApplication].applicationState!=UIApplicationStateActive){
                if(track)dispatch_async(RBABZWorker(),^{[archive releaseTrack:track];});return;
            }
            owner->_opening=NO;owner->_load=nil;[owner.tableView reloadData];
            owner.navigationItem.prompt=track?@"Select a track, then tap Play":error.localizedDescription;
            if(!track)return;
            RBAudiobooks *player=[[RBAudiobooks alloc] initWithFilePath:track[@"path"] resumeKey:track[@"resumeKey"]
                validateSource:^BOOL{return RBABZPreparedTrackIsCurrent(track);}
                released:^{dispatch_async(RBABZWorker(),^{[archive releaseTrack:track];});}];
            player.title=row[@"title"];
            [owner.navigationController pushViewController:player animated:YES];
        });
    }});
}
@end
