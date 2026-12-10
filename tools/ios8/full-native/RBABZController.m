#import "RBABZController.h"
#import "RBABZArchive.h"
#import "RBAudiobooks.h"
#import "RBStandaloneAudioSession.h"
#import "RBReaderStyle.h"
#import <math.h>

@implementation RBABZController {
    NSString *_path;
    RBABZArchive *_archive;
    NSArray *_tracks;
    NSOperation *_load;
    NSUInteger _generation;
    BOOL _opening,_listing;
    UILabel *_summaryLabel;
    UIView *_summaryFooter;
}
- (instancetype)initWithArchivePath:(NSString *)path {if((self=[super initWithStyle:UITableViewStylePlain]))_path=[path copy];return self;}
- (void)viewDidLoad {
    [super viewDidLoad];self.title=_path.lastPathComponent.stringByDeletingPathExtension;
    RBStyleTableView(self.tableView);RBStyleNavigationController(self.navigationController);
    self.tableView.rowHeight=MAX((CGFloat)72,[UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight*2+[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote].lineHeight+20);
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(loadArchive)];
    self.navigationItem.rightBarButtonItem.accessibilityLabel=@"Reload audiobook archive";
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(cancelLoading:) name:UIApplicationWillResignActiveNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(typeSizeChanged:) name:UIContentSizeCategoryDidChangeNotification object:nil];
    [self loadArchive];
}
- (void)loadArchive {
    if(_opening||_listing)return;_listing=YES;_tracks=nil;[self.tableView reloadData];self.navigationItem.rightBarButtonItem.enabled=NO;
    self.navigationItem.prompt=@"Loading tracks…";[self showSummary:nil];
    NSString *base=NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES).firstObject;
    _archive=[[RBABZArchive alloc] initWithPath:_path cacheRoot:[base stringByAppendingPathComponent:@"MinstrelABZ"]];
    RBABZArchive *archive=_archive;NSUInteger generation=++_generation;
    __weak RBABZController *weakSelf=self;
    dispatch_async(RBABZWorker(),^{@autoreleasepool{
        NSError *error=nil;BOOL ok=[archive open:&error];NSArray *tracks=archive.tracks;NSString *summary=archive.summary;
        dispatch_async(dispatch_get_main_queue(),^{
            RBABZController *owner=weakSelf;if(!owner||owner->_generation!=generation)return;
            owner->_listing=NO;owner.navigationItem.rightBarButtonItem.enabled=YES;
            owner->_tracks=ok?tracks:nil;owner.navigationItem.prompt=ok?nil:@"Could not open this archive";
            [owner showSummary:ok?summary:error.localizedDescription];[owner.tableView reloadData];
        });
    }});
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];if(!_tracks&&!_listing)[self loadArchive];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];[_load cancel];_load=nil;_generation++;_opening=NO;_listing=NO;
    self.navigationItem.rightBarButtonItem.enabled=YES;
}
- (void)dealloc {[_load cancel];[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (void)cancelLoading:(NSNotification *)event {
    if(!_opening)return;[_load cancel];_load=nil;_generation++;_opening=NO;
    self.navigationItem.prompt=@"Track loading canceled. Choose a track to retry.";self.navigationItem.rightBarButtonItem.enabled=YES;[self.tableView reloadData];
}
- (void)showSummary:(NSString *)summary {
    if(!_summaryLabel){
        _summaryLabel=[UILabel new];_summaryLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        _summaryLabel.textColor=RBReaderSecondary(nil);_summaryLabel.numberOfLines=0;_summaryLabel.textAlignment=NSTextAlignmentCenter;
        _summaryFooter=[UIView new];[_summaryFooter addSubview:_summaryLabel];self.tableView.tableFooterView=_summaryFooter;
    }
    _summaryLabel.text=summary;[self.view setNeedsLayout];
}
- (void)typeSizeChanged:(NSNotification *)note {
    self.tableView.rowHeight=MAX((CGFloat)72,[UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight*2+[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote].lineHeight+20);_summaryLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    [self.tableView reloadData];[self.view setNeedsLayout];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];CGFloat width=self.tableView.bounds.size.width;
    CGFloat height=ceil([_summaryLabel sizeThatFits:CGSizeMake(MAX(1,width-32),CGFLOAT_MAX)].height);
    _summaryLabel.frame=CGRectMake(16,12,MAX(0,width-32),height);
    if(fabs(_summaryFooter.bounds.size.width-width)>.5||fabs(_summaryFooter.bounds.size.height-height-24)>.5){
        _summaryFooter.frame=CGRectMake(0,0,width,height+24);self.tableView.tableFooterView=_summaryFooter;
    }
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return _tracks.count;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"abz"]?:[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"abz"];
    NSDictionary *track=_tracks[index.row];RBStyleCell(cell);cell.textLabel.text=track[@"title"];cell.textLabel.numberOfLines=2;
    cell.detailTextLabel.text=[track[@"reason"] length]?track[@"reason"]:[NSString stringWithFormat:@"Track %lu · %@",(unsigned long)index.row+1,[track[@"member"] pathExtension].uppercaseString];
    cell.imageView.image=RBReaderIcon(@"headphones",24);
    cell.accessoryType=[track[@"reason"] length]?UITableViewCellAccessoryNone:UITableViewCellAccessoryDisclosureIndicator;
    cell.textLabel.enabled=!_opening&&![track[@"reason"] length];cell.detailTextLabel.enabled=cell.textLabel.enabled;
    cell.accessibilityHint=[track[@"reason"] length]?nil:@"Opens this track without starting playback";return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    if(_opening||_listing||index.row<0||index.row>=(NSInteger)_tracks.count)return;
    NSDictionary *row=_tracks[index.row];
    if([row[@"reason"] length]){self.navigationItem.prompt=row[@"reason"];return;}
    RBStandaloneAudioSession *session=[RBStandaloneAudioSession sharedSession];
    NSString *resumeKey=[NSString stringWithFormat:@"RBABZ/v1/%@/%@",_archive.stableIdentity,row[@"member"]];
    if([session.resumeKey isEqual:resumeKey]&&(session.ready||session.loading)&&[session.diagnostics[@"sourceValid"] boolValue]){
        UIViewController *player=[RBAudiobooks currentPlayerController];
        if(player)[self.navigationController pushViewController:player animated:YES];return;
    }
    _opening=YES;self.navigationItem.rightBarButtonItem.enabled=NO;[_load cancel];_load=[NSOperation new];NSOperation *token=_load;
    NSUInteger generation=++_generation;RBABZArchive *archive=_archive;
    self.navigationItem.prompt=@"Preparing selected track…";[table reloadData];
    __weak RBABZController *weakSelf=self;
    // The archive permits one active extracted track. Retire the selected
    // player and await its metadata readers before queueing another extraction.
    // The old release callback queues on RBABZWorker before this completion.
    [session closeWithCompletion:^{
        RBABZController *current=weakSelf;
        if(!current||current->_generation!=generation||token.cancelled)return;
        dispatch_async(RBABZWorker(),^{@autoreleasepool{
            NSError *error=nil;NSDictionary *track=[archive prepareMember:row[@"member"] cancellation:token error:&error];
            if(token.cancelled){if(track)[archive releaseTrack:track];return;}
            dispatch_async(dispatch_get_main_queue(),^{
                RBABZController *owner=weakSelf;
                if(!owner||owner->_generation!=generation||token.cancelled||!owner.view.window||[UIApplication sharedApplication].applicationState!=UIApplicationStateActive){
                    if(track)dispatch_async(RBABZWorker(),^{[archive releaseTrack:track];});return;
                }
                owner->_opening=NO;owner->_load=nil;owner.navigationItem.rightBarButtonItem.enabled=YES;[owner.tableView reloadData];
                owner.navigationItem.prompt=track?nil:error.localizedDescription;
                if(!track)return;
                RBAudiobooks *player=[[RBAudiobooks alloc] initWithFilePath:track[@"path"] resumeKey:track[@"resumeKey"]
                    validateSource:^BOOL{return RBABZPreparedTrackIsCurrent(track);}
                    released:^{dispatch_async(RBABZWorker(),^{[archive releaseTrack:track];});}];
                player.title=row[@"title"];
                [owner.navigationController pushViewController:player animated:YES];
            });
        }});
    }];
}
@end
