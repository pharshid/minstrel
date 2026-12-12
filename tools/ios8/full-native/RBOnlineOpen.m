#import "RBOnlineOpen.h"
#import "RBRemotePublication.h"
#import "RBReaderStyle.h"
#import "RBTextAudit.h"
#import "RBTransferManager.h"
#import "RBStorytellerLogin.h"
@interface RBOnlineOpen ()
@property(nonatomic,strong) NSURL *url;
@property(nonatomic,strong) RBStorytellerSession *account;
@property(nonatomic,copy) void(^opened)(RBTextAudit *publication);
@property(nonatomic,strong) RBRemotePublication *pending;
@property(nonatomic,strong) UIActivityIndicatorView *spinner;
@property(nonatomic,strong) UILabel *status;
@property(nonatomic,strong) UIButton *retry,*download;
@property(nonatomic) BOOL started;
@end
@implementation RBOnlineOpen
- (instancetype)initWithURL:(NSURL *)url title:(NSString *)title session:(RBStorytellerSession *)session
                     opened:(void(^)(RBTextAudit *))opened {
    if((self=[super init])){self.title=title;_url=url;_account=session;_opened=opened;}
    return self;
}
- (UIButton *)action:(SEL)action title:(NSString *)title {
    UIButton *button=[UIButton buttonWithType:UIButtonTypeRoundedRect];
    [button setTitle:title forState:UIControlStateNormal];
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
    self.retry=[self action:@selector(begin) title:@"Try again"];
    self.download=[self action:@selector(downloadBook) title:@"Download for offline reading"];
    self.retry.hidden=self.download.hidden=YES;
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
    [super viewWillAppear:animated];if(!self.started)[self begin];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if(self.pending){[self.pending cancel];self.pending=nil;self.started=NO;}
}
- (void)downloadBook {
    if(self.pending||!self.navigationController)return;
    RBTransferController *queue=[[RBTransferController alloc] initWithImportCompletion:nil];
    [queue enqueueURL:self.url kind:RBOPDSEPUB title:self.title session:self.account];
    [self.navigationController pushViewController:queue animated:YES];
}
- (void)begin {
    if(self.pending)return;
    self.started=YES;self.retry.hidden=self.download.hidden=YES;[self.spinner startAnimating];
    self.status.text=@"Opening book…";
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
            if(!page||page.pending!=pending||page.navigationController.topViewController!=page)return;
            page.pending=nil;
            [page.spinner stopAnimating];page.navigationItem.leftBarButtonItem=nil;
            if(ok&&!pending.cancelled&&(!page.account||page.account.valid)){
                if(page.opened)page.opened(book);
                return;
            }
            [pending cancel];
            page.status.text=problem.localizedDescription?:@"Cannot open this edition online. You can still download it.";
            page.retry.hidden=page.download.hidden=NO;
            UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,page.status.text);
        });
    }});
}
- (void)back {
    [self.pending cancel];self.pending=nil;
    [self.navigationController popViewControllerAnimated:YES];
}
@end
