#import "RBOnlineOpen.h"
#import "RBOPDSController.h"
#import "RBRemotePublication.h"
#import "RBLocalization.h"
#import "RBTextAudit.h"
#import "RBTransferManager.h"
#import "RBStorytellerLogin.h"

typedef enum {RBOpenRetry,RBOpenSaved,RBOpenSignIn} RBOpenAction;
@interface RBOnlineOpen ()
@property(nonatomic,strong) NSURL *url;
@property(nonatomic,strong) RBStorytellerSession *account;
@property(nonatomic,copy) void(^opened)(RBTextAudit *publication);
@property(nonatomic,strong) RBRemotePublication *pending;
@property(nonatomic,strong) RBTextAudit *readyBook;
@property(nonatomic,strong) UIActivityIndicatorView *spinner;
@property(nonatomic,strong) UILabel *status;
@property(nonatomic,strong) UIButton *retry,*download;
@property(nonatomic,copy) NSString *failure,*missingPath;
@property(nonatomic) RBOpenAction primary;
@property(nonatomic) BOOL queued,finished,resumeOnActive,appeared;
@end
@implementation RBOnlineOpen
- (instancetype)initWithURL:(NSURL *)url title:(NSString *)title session:(RBStorytellerSession *)session
                     opened:(void(^)(RBTextAudit *))opened {
    if((self=[super init])){self.title=title;_url=url;_account=session;_opened=opened;}
    return self;
}
- (UIButton *)action:(SEL)action title:(NSString *)title {
    UIButton *button=[UIButton buttonWithType:UIButtonTypeRoundedRect];
    [button setTitle:title forState:UIControlStateNormal];button.exclusiveTouch=YES;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:button];return button;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor=[UIColor whiteColor];
    self.spinner=[[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    self.spinner.hidesWhenStopped=YES;[self.view addSubview:self.spinner];
    self.status=[UILabel new];self.status.textAlignment=NSTextAlignmentCenter;self.status.numberOfLines=0;
    self.status.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.status.textColor=[UIColor darkGrayColor];self.status.backgroundColor=UIColor.clearColor;
    [self.view addSubview:self.status];
    self.retry=[self action:@selector(primaryAction) title:RBL(@"Try again")];
    self.download=[self action:@selector(downloadBook) title:RBL(@"Download for offline reading")];
    self.retry.hidden=self.download.hidden=YES;
    NSNotificationCenter *center=[NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(queueChanged:) name:RBTransferQueueChangedNotification object:[RBTransferManager sharedManager]];
    [center addObserver:self selector:@selector(backgrounded:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(activated:) name:UIApplicationDidBecomeActiveNotification object:nil];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat width=self.view.bounds.size.width,mid=self.view.bounds.size.height/2;
    self.spinner.center=CGPointMake(width/2,MAX(20,mid-96));
    self.status.frame=CGRectMake(22,mid-82,width-44,104);
    self.retry.frame=CGRectMake(32,mid+28,width-64,48);
    self.download.frame=CGRectMake(32,mid+84,width-64,48);
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if(self.failure)[self refreshActions];else [self begin];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    self.appeared=YES;
    UIApplicationState state=UIApplication.sharedApplication.applicationState;
    if(self.resumeOnActive&&state==UIApplicationStateActive)[self begin];
    else [self deliverReadyBook:state];
}
- (void)cancelPending {
    [self.pending cancel];self.pending=nil;self.readyBook=nil;
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    self.appeared=NO;self.resumeOnActive=NO;[self cancelPending];
}
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_preview cancel];[_pending cancel];
}
- (void)backgrounded:(NSNotification *)note {
    if(!self.pending)return;
    self.resumeOnActive=YES;
    [self cancelPending];
}
- (void)activated:(NSNotification *)note {
    if(self.navigationController.topViewController!=self||!self.view.window)return;
    if(self.resumeOnActive)[self begin];
    else if(self.readyBook)[self deliverReadyBook:UIApplicationStateActive];
    else [self refreshActions];
}
- (NSString *)savedPath {
    if(!self.offlinePath||!self.openSaved||(self.account&&!self.account.isValid))return nil;
    NSString *path=self.offlinePath(self.url,self.account);
    return path.length&&![path isEqual:self.missingPath]?path:nil;
}
- (void)showActionsWithSave:(BOOL)saved queued:(BOOL)queued {
    BOOL expired=self.account&&!self.account.isValid;
    self.primary=expired?RBOpenSignIn:saved?RBOpenSaved:RBOpenRetry;
    self.queued=queued;
    self.status.text=expired?RBL(@"Sign in to Storyteller again to read this book."):saved?RBL(@"This book is ready to read offline."):self.failure;
    [self.retry setTitle:expired?RBL(@"Sign in again"):saved?RBL(@"Open saved copy"):RBL(@"Try again") forState:UIControlStateNormal];
    BOOL checking=!expired&&!saved&&!queued&&[[RBTransferManager sharedManager] checkingCopyForURL:self.url session:self.account];
    [self.download setTitle:checking?RBL(@"Checking the saved copy…"):queued?RBL(@"View downloads"):RBL(@"Download for offline reading") forState:UIControlStateNormal];
    self.download.enabled=!checking;
    self.retry.hidden=NO;self.download.hidden=expired||saved;
}
- (void)refreshActions {
    if(!self.failure||self.pending||self.finished)return;
    NSString *state=[[RBTransferManager sharedManager] statusForURL:self.url session:self.account];
    [self showActionsWithSave:[self savedPath]!=nil queued:state&&![state isEqual:@"Saved"]];
}
- (void)queueChanged:(NSNotification *)note {
    if(self.navigationController.topViewController!=self)return;
    RBOpenAction before=self.primary;
    [self refreshActions];
    if(self.failure&&self.view.window&&self.primary!=before)
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,self.status.text);
}
- (void)primaryAction {
    if(!self.failure||self.pending||self.finished||self.navigationController.topViewController!=self)return;
    RBOpenAction before=self.primary;
    [self refreshActions];
    if(self.primary!=before)return;
    if(self.primary==RBOpenSignIn){
        NSArray *stack=self.navigationController.viewControllers;
        id previous=stack.count>=2?stack[stack.count-2]:nil;
        if([previous isKindOfClass:RBOPDSController.class])[previous reconnectOnReturnForSession:self.account];
        [self back];return;
    }
    if(self.primary==RBOpenSaved){
        NSString *path=[self savedPath];
        if(path&&self.openSaved(path)){self.finished=YES;return;}
        self.missingPath=path;self.failure=RBL(@"The saved copy is no longer available. Try opening the book online.");
        [self refreshActions];return;
    }
    [self begin];
}
- (void)downloadBook {
    if(!self.failure||self.pending||self.finished||self.navigationController.topViewController!=self)return;
    BOOL wasQueued=self.queued;
    [self refreshActions];
    // An intervening completion or cancellation must not start a new job.
    if(self.download.hidden||!self.download.enabled||wasQueued!=self.queued)return;
    RBTransferController *queue=[[RBTransferController alloc] initWithImportCompletion:nil];
    if(!self.queued)[queue enqueueURL:self.url kind:RBOPDSEPUB title:self.title session:self.account];
    [self.navigationController pushViewController:queue animated:YES];
}
- (void)showFailure:(NSString *)message {
    self.failure=message?:RBL(@"Cannot open this edition online. You can still download it.");
    [self.spinner stopAnimating];self.navigationItem.leftBarButtonItem=nil;
    [self refreshActions];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,self.status.text);
}
// A warm preview can finish during the navigation push. Keep ownership of
// the cancellable request until the reader can safely dismiss this sheet.
- (void)deliverReadyBook:(UIApplicationState)state {
    if(!self.readyBook||!self.pending||!self.appeared||self.finished||state!=UIApplicationStateActive||
       self.navigationController.topViewController!=self||self.isMovingFromParentViewController||
       self.isBeingDismissed||self.navigationController.isBeingDismissed)return;
    if(self.pending.cancelled||(self.account&&!self.account.valid)||!self.opened){
        [self cancelPending];[self showFailure:nil];return;
    }
    RBTextAudit *book=self.readyBook;
    self.readyBook=nil;self.pending=nil;self.finished=YES;
    [self.spinner stopAnimating];self.navigationItem.leftBarButtonItem=nil;
    self.opened(book);
}
- (void)begin {
    if(self.pending||self.finished)return;
    self.resumeOnActive=UIApplication.sharedApplication.applicationState==UIApplicationStateBackground;
    if(self.resumeOnActive)return;
    if(self.account&&!self.account.isValid){[self showFailure:nil];return;}
    self.failure=nil;self.retry.hidden=self.download.hidden=YES;[self.spinner startAnimating];
    self.status.text=RBL(@"Opening book…");
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(back)];
    RBRemotePublication *pending=self.preview?:[[RBRemotePublication alloc] initWithURL:self.url session:self.account];
    self.preview=nil;
    self.pending=pending;
    __weak RBOnlineOpen *weakSelf=self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH,0),^{@autoreleasepool{
        NSError *problem=nil;
        RBTextAudit *book=[pending openForReading:&problem];
        BOOL ok=book.chapterPaths.count>0;
        dispatch_async(dispatch_get_main_queue(),^{
            RBOnlineOpen *page=weakSelf;
            if(!page||page.pending!=pending)return;
            if(ok){
                page.readyBook=book;
                [page deliverReadyBook:UIApplication.sharedApplication.applicationState];return;
            }
            [page cancelPending];[page showFailure:problem.localizedDescription];
        });
    }});
}
- (void)back {
    self.finished=YES;self.resumeOnActive=NO;
    [self cancelPending];
    [self.navigationController popViewControllerAnimated:YES];
}
@end

// Exercise the real recovery controls without starting a request or a job.
NSDictionary *RBOnlineOpenValidation(void) {
    NSURL *url=[NSURL URLWithString:@"https://books.example/title.epub"];
    RBOnlineOpen *page=[[RBOnlineOpen alloc] initWithURL:url title:@"Fixture" session:nil opened:nil];
    (void)page.view;
    page.failure=@"Connection lost";
    [page showActionsWithSave:NO queued:YES];
    BOOL queue=!page.download.hidden&&[page.download.currentTitle isEqual:RBL(@"View downloads")]&&[page.retry.currentTitle isEqual:RBL(@"Try again")];
    page.offlinePath=^NSString *(NSURL *target,RBStorytellerSession *account){return !account&&[target isEqual:url]?@"saved.epub":nil;};
    page.openSaved=^BOOL(NSString *path){return NO;};
    [page refreshActions];
    BOOL saved=page.download.hidden&&[page.retry.currentTitle isEqual:RBL(@"Open saved copy")];
    page.missingPath=@"saved.epub";[page refreshActions];
    BOOL missing=!page.download.hidden&&[page.retry.currentTitle isEqual:RBL(@"Try again")]&&[page.download.currentTitle isEqual:RBL(@"Download for offline reading")];
    page.account=[RBStorytellerSession new];[page refreshActions];
    BOOL expired=page.download.hidden&&[page.retry.currentTitle isEqual:RBL(@"Sign in again")];

    // Exercise a fully cached result without dispatching a real open.
    __block NSUInteger opens=0;
    RBTextAudit *book=[RBTextAudit new];
    RBOnlineOpen *fast=[[RBOnlineOpen alloc] initWithURL:url title:@"Fixture" session:nil
        opened:^(RBTextAudit *result){if(result==book)opens++;}];
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:fast];
    RBRemotePublication *first=[[RBRemotePublication alloc] initWithURL:url session:nil];
    fast.pending=first;fast.readyBook=book;
    [fast deliverReadyBook:UIApplicationStateActive];
    BOOL held=!opens&&fast.pending==first&&fast.readyBook==book&&!fast.finished;
    [fast backgrounded:nil];
    BOOL interrupted=first.cancelled&&!fast.readyBook&&!fast.pending&&fast.resumeOnActive;
    fast.resumeOnActive=NO;fast.appeared=YES;
    RBRemotePublication *second=[[RBRemotePublication alloc] initWithURL:url session:nil];
    fast.pending=second;fast.readyBook=book;
    [fast deliverReadyBook:UIApplicationStateInactive];
    held=held&&!opens&&fast.pending==second&&fast.readyBook==book;
    [fast deliverReadyBook:UIApplicationStateActive];
    [fast deliverReadyBook:UIApplicationStateActive];
    BOOL once=nav.topViewController==fast&&opens==1&&fast.finished&&!fast.pending&&!fast.readyBook&&!second.cancelled;
    RBRemotePublication *last=[[RBRemotePublication alloc] initWithURL:url session:nil];
    page.pending=last;page.readyBook=book;page.opened=fast.opened;
    [page back];
    BOOL cancelled=last.cancelled&&!page.pending&&!page.readyBook&&page.finished&&opens==1;
    return @{@"opdsOpenRecoveryUsesQueue":@(queue),@"opdsOpenRecoveryUsesSavedCopy":@(saved&&missing),
             @"opdsOpenRecoveryExpiredSession":@(expired),@"opdsWarmOpenWaitsForAppearance":@(held&&once),
             @"opdsWarmOpenCancellation":@(interrupted&&cancelled)};
}
