#import "RBTransferManager.h"
#import "RBTransferTask.h"
#import "RBTransferRecord.h"
#import "RBStorytellerLogin.h"
#import "RBStandaloneAudioSession.h"
#import "RBAudiobooks.h"
#import "RBReaderStyle.h"

static NSString *const Changed=@"RBTransferQueueChanged";
typedef enum {Queued,Downloading,Pausing,Paused,Failed,Finished,Cancelling} RBTransferState;
@interface RBTransferJob : NSObject
@property(nonatomic,strong) RBTransferRecord *record;
@property(nonatomic,strong) RBStorytellerSession *session;
@property(nonatomic,strong) RBOPDSTransfer *task;
@property(nonatomic) RBTransferState state;
@property(nonatomic,copy) NSString *message;
@property(nonatomic,copy) void (^imported)(NSString *);
@end
@implementation RBTransferJob
@end

@interface RBTransferManager ()
@property(nonatomic,strong) NSMutableArray *jobs;
@property(nonatomic) BOOL restoring,restored,background;
@end
@implementation RBTransferManager
+ (instancetype)sharedManager {
    static RBTransferManager *manager;static dispatch_once_t once;
    dispatch_once(&once,^{manager=[self new];manager.jobs=[NSMutableArray array];});return manager;
}
- (void)changed {[[NSNotificationCenter defaultCenter] postNotificationName:Changed object:self];}
- (void)restore {
    if(self.restored||self.restoring)return;self.restoring=YES;
    NSNotificationCenter *center=[NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(suspend:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(suspend:) name:UIApplicationWillTerminateNotification object:nil];
    [center addObserver:self selector:@selector(foreground:) name:UIApplicationWillEnterForegroundNotification object:nil];
    [RBTransferQueue() addOperationWithBlock:^{
        NSArray *records=[RBTransferRecord restoreRecords];
        dispatch_async(dispatch_get_main_queue(),^{
            for(RBTransferRecord *record in records){
                RBTransferJob *job=[RBTransferJob new];job.record=record;
                job.state=Paused;job.message=@"Paused after restart · Tap to resume in foreground";
                [self.jobs addObject:job];
            }
            self.restoring=NO;self.restored=YES;[self changed];[self advance];
        });
    }];
}
- (void)suspend:(NSNotification *)note {
    self.background=YES;
    for(RBTransferJob *job in self.jobs)if(job.state==Downloading||job.state==Queued)[self pause:job];
}
- (void)foreground:(NSNotification *)note {self.background=NO;[self changed];}
- (void)pause:(RBTransferJob *)job {
    if(job.state==Queued){job.state=Paused;job.message=@"Paused · Resume in foreground";}
    else if(job.state==Downloading){job.state=Pausing;job.message=@"Pausing…";[job.task pause];}
    [self changed];
}
- (void)remove:(RBTransferJob *)job {
    if(job.task){
        job.state=Cancelling;job.message=@"Cancelling…";[job.task cancel];
    }else{
        [self.jobs removeObjectIdenticalTo:job];
        [RBTransferQueue() addOperationWithBlock:^{[job.record discard];}];
    }[self changed];
}
- (void)forgetSession:(RBStorytellerSession *)session {
    if(session)for(RBTransferJob *job in [self.jobs copy])if(job.session==session)[self remove:job];
}
- (void)resume:(RBTransferJob *)job {
    if(![self.jobs containsObject:job]||job.task||job.state==Finished||self.background)return;
    job.state=Queued;job.message=@"Queued";[self changed];[self advance];
}
- (BOOL)add:(RBTransferJob *)job {
    [self restore];
    if(self.jobs.count>=64)return NO;
    for(RBTransferJob *old in self.jobs)if(old.session==job.session&&old.state!=Finished&&
        [old.record.source.absoluteString isEqual:job.record.source.absoluteString])return NO;
    [self.jobs addObject:job];job.message=@"Queued";
    [RBTransferQueue() addOperationWithBlock:^{[job.record prepareWithCancellation:nil];}];
    [self changed];[self advance];return YES;
}
- (void)advance {
    if(!self.restored||self.background)return;
    RBTransferJob *next=nil;
    for(RBTransferJob *job in self.jobs){
        if(job.task)return;
        if(!next&&job.state==Queued)next=job;
    }
    if(!next)return;
    RBTransferJob *job=next;
    RBOPDSTransfer *task=[RBOPDSTransfer new];
    task.record=job.record;task.URL=job.record.source;task.title=job.record.title;task.kind=job.record.kind;
    task.storytellerSession=job.session;
    task.directory=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    job.task=task;job.state=Downloading;job.message=@"Connecting…";
    task.progress=^(uint64_t bytes,int64_t total){
        if(job.state!=Downloading)return;
        NSString *size=[NSByteCountFormatter stringFromByteCount:(long long)bytes countStyle:NSByteCountFormatterCountStyleFile];
        job.message=total==-2?@"Verifying download…":total>0?[NSString stringWithFormat:@"%.0f%% · %@ of %@",100.0*bytes/total,size,
            [NSByteCountFormatter stringFromByteCount:total countStyle:NSByteCountFormatterCountStyleFile]]:[NSString stringWithFormat:@"Downloaded %@",size];
        [self changed];
    };
    task.completion=^(NSDictionary *result,NSError *error){
        job.task=nil;
        if(result[@"path"]){
            job.state=Finished;
            NSString *location=job.record.kind==RBOPDSEPUB?@"Library":@"Audiobooks";
            NSString *binding=[result[@"editionVerified"] boolValue]?([result[@"bindingSaved"] boolValue]?@" · Sync available":@" · Sync unavailable"):@"";
            job.message=[NSString stringWithFormat:@"Saved in %@ · %@%@",location,[result[@"path"] lastPathComponent],binding];
            if(job.imported)job.imported(result[@"path"]);job.imported=nil;
        }else if(job.state==Cancelling)[self remove:job];
        else if(job.state==Pausing){
            job.state=Paused;job.message=job.record.etag.length&&job.record.bytes<job.record.total?
                @"Paused · Tap to resume in foreground":@"Paused · The server requires restarting";
        }else{
            job.state=Failed;job.message=error.localizedDescription?:@"Transfer failed. Tap to retry.";
        }
        [self changed];[self advance];
    };
    [self changed];[task start];
}
@end

@interface RBTransferController ()
@property(nonatomic,copy) void (^imported)(NSString *);
@end
@implementation RBTransferController
- (instancetype)init {return [self initWithImportCompletion:nil];}
- (instancetype)initWithImportCompletion:(void (^)(NSString *))completion {
    if((self=[super initWithStyle:UITableViewStyleGrouped]))_imported=[completion copy];return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];self.title=@"Downloads & streams";RBStyleTableView(self.tableView);
    self.tableView.rowHeight=MAX(84,[UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight*3+20);
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh:) name:Changed object:nil];
    [[RBTransferManager sharedManager] restore];
}
- (void)dealloc {[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (void)refresh:(NSNotification *)note {[self.tableView reloadData];}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {return 2;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return section?[RBTransferManager sharedManager].jobs.count:2;
}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    return section?@"Download queue":@"Direct file address";
}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    return section?@"Tap a download to pause, resume, retry or cancel. Downloads pause in the background. A changed file restarts from the beginning.":@"EPUB, MP3 and M4B files up to 2 GiB. Public download addresses are kept privately until completion. Signed-in downloads and addresses containing a query are available only during this session.";
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"job"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"job"];
    RBStyleCell(cell);cell.detailTextLabel.numberOfLines=2;cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    if(index.section){
        RBTransferJob *job=[RBTransferManager sharedManager].jobs[index.row];
        cell.textLabel.text=job.record.title;cell.detailTextLabel.text=job.message;
    }else{
        cell.textLabel.text=index.row?@"Stream audio":@"Download a file";
        cell.detailTextLabel.text=index.row?@"Listen over the network without importing a file":@"Add a book or audiobook to the library";
    }
    return cell;
}
- (void)enqueueURL:(NSURL *)url kind:(RBOPDSKind)kind title:(NSString *)title session:(RBStorytellerSession *)session {
    url=RBOPDSURL(url.absoluteString,nil);
    if(!url||!RBOPDSFileExtension(kind)||(session&&![session authorizationForURL:url])){
        self.navigationItem.prompt=@"Unsupported file or address";return;
    }
    RBTransferJob *job=[RBTransferJob new];job.session=session;job.imported=self.imported;
    job.record=[[RBTransferRecord alloc] initWithURL:url kind:kind title:title.length?title:@"Publication" sessionOnly:session!=nil];
    self.navigationItem.prompt=[[RBTransferManager sharedManager] add:job]?nil:@"Already queued or queue full";
}
+ (void)streamURL:(NSURL *)url title:(NSString *)title from:(UIViewController *)controller {
    [[RBStandaloneAudioSession sharedSession] loadRemoteURL:url title:title];
    RBAudiobooks *player=[RBAudiobooks currentPlayerController];
    if(player)[controller.navigationController pushViewController:player animated:YES];
}
- (void)enterAddress:(BOOL)stream {
    NSString *help=stream?@"Enter a direct MP3 or M4B address. Streaming uses network data. Tap Play when ready.":@"Enter a direct file address and choose the file type. Archives, protected files and purchase links are unsupported.";
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:stream?@"Stream audio":@"Download" message:help preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field){
        field.placeholder=@"https://example.org/file";field.keyboardType=UIKeyboardTypeURL;
        field.autocapitalizationType=UITextAutocapitalizationTypeNone;field.autocorrectionType=UITextAutocorrectionTypeNo;
    }];
    UITextField *field=alert.textFields.firstObject;
    for(NSNumber *option in stream?@[@(RBOPDSMP3)]:@[@(RBOPDSEPUB),@(RBOPDSMP3),@(RBOPDSM4B)]){
        RBOPDSKind kind=option.unsignedIntValue;
        [alert addAction:[UIAlertAction actionWithTitle:stream?@"Stream":RBOPDSFormatName(kind) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            NSURL *url=RBOPDSURL([field.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]],nil);
            if(!url){self.navigationItem.prompt=@"Enter an HTTP(S) URL without credentials";return;}
            NSString *title=url.lastPathComponent.stringByDeletingPathExtension;
            if(stream)[RBTransferController streamURL:url title:title from:self];
            else [self enqueueURL:url kind:kind title:title session:nil];
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    if(!index.section){[self enterAddress:index.row!=0];return;}
    RBTransferManager *manager=[RBTransferManager sharedManager];
    RBTransferJob *job=manager.jobs[index.row];BOOL done=job.state==Finished;
    NSString *message=[NSString stringWithFormat:@"%@\n%@ · %@%@",job.message,job.record.source.host,
        RBOPDSFormatName(job.record.kind),job.record.persistent?@"":@" · Session only"];
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:job.record.title message:message preferredStyle:UIAlertControllerStyleAlert];
    if(job.state==Queued||job.state==Downloading)
        [alert addAction:[UIAlertAction actionWithTitle:@"Pause" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[manager pause:job];}]];
    if(job.state==Failed||job.state==Paused)
        [alert addAction:[UIAlertAction actionWithTitle:job.state==Failed?@"Retry":@"Resume" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[manager resume:job];}]];
    [alert addAction:[UIAlertAction actionWithTitle:done?@"Clear from list":@"Cancel download" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a){[manager remove:job];}]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end
