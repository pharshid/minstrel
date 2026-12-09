#import "RBComics.h"
#import "RBComicArchive.h"
#import "RBComicPolicy.h"
#import "RBArchiveService.h"
#import "RBLocalLibrary.h"
#import <sys/stat.h>

@interface RBComicReader ()<UIScrollViewDelegate>
@property(nonatomic,copy) NSString *path,*identity;
@property(nonatomic,strong) RBComicArchive *book;
@property(nonatomic,strong) NSUserDefaults *defaults;
@property(nonatomic,strong) NSOperationQueue *work;
@property(nonatomic,strong) NSOperation *pending;
@property(nonatomic,strong) UIScrollView *scroll;
@property(nonatomic,strong) UIImageView *imageView;
@property(nonatomic,strong) UILabel *message;
@property(nonatomic,strong) UIToolbar *toolbar;
@property(nonatomic,strong) UIBarButtonItem *previous,*next,*pagePicker;
@property(nonatomic) NSUInteger generation,requestedPage,displayedPage;
@property(nonatomic) CGSize viewport;
@property(nonatomic) BOOL departed;
@end
@implementation RBComicReader
- (instancetype)initWithPath:(NSString *)path identity:(NSString *)identity {
    return [self initWithPath:path identity:identity defaults:[NSUserDefaults standardUserDefaults]];
}
- (instancetype)initWithPath:(NSString *)path identity:(NSString *)identity defaults:(NSUserDefaults *)defaults {
    if((self=[super init])){self.path=path;self.identity=identity;self.defaults=defaults;self.displayedPage=NSNotFound;self.title=path.lastPathComponent.stringByDeletingPathExtension;}
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];self.edgesForExtendedLayout=UIRectEdgeNone;self.view.backgroundColor=[UIColor blackColor];
    self.work=[NSOperationQueue new];self.work.maxConcurrentOperationCount=1;
    self.scroll=[UIScrollView new];self.scroll.delegate=self;self.scroll.backgroundColor=[UIColor blackColor];
    self.scroll.showsHorizontalScrollIndicator=NO;self.scroll.showsVerticalScrollIndicator=NO;
    self.imageView=[UIImageView new];self.imageView.isAccessibilityElement=YES;
    [self.scroll addSubview:self.imageView];[self.view addSubview:self.scroll];
    UITapGestureRecognizer *doubleTap=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(doubleTap:)];doubleTap.numberOfTapsRequired=2;[self.scroll addGestureRecognizer:doubleTap];
    self.message=[UILabel new];self.message.textColor=[UIColor whiteColor];self.message.font=[UIFont systemFontOfSize:13];self.message.numberOfLines=2;self.message.textAlignment=NSTextAlignmentCenter;[self.view addSubview:self.message];
    self.toolbar=[UIToolbar new];[self.view addSubview:self.toolbar];
    self.previous=[[UIBarButtonItem alloc] initWithTitle:@"Previous" style:UIBarButtonItemStylePlain target:self action:@selector(previousPage)];
    self.next=[[UIBarButtonItem alloc] initWithTitle:@"Next" style:UIBarButtonItemStylePlain target:self action:@selector(nextPage)];
    self.pagePicker=[[UIBarButtonItem alloc] initWithTitle:@"Pages" style:UIBarButtonItemStylePlain target:self action:@selector(choosePage)];
    self.previous.accessibilityLabel=@"Previous comic page";self.next.accessibilityLabel=@"Next comic page";self.pagePicker.accessibilityLabel=@"Choose comic page";
    UIBarButtonItem *space=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    UIBarButtonItem *space2=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    self.toolbar.items=@[self.previous,space,self.pagePicker,space2,self.next];
    [self updateControls];[self loadBook];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];self.departed=NO;
    if(self.pending&&!self.pending.cancelled)return;
    if(!self.book)[self loadBook];
    else if(!self.imageView.image||self.requestedPage!=self.displayedPage)[self requestPage:self.requestedPage];
}
- (void)cancelPending {
    self.generation++;[self.pending cancel];self.pending=nil;[self.work cancelAllOperations];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if(self.isMovingFromParentViewController||self.isBeingDismissed||self.navigationController.isBeingDismissed){self.departed=YES;[self cancelPending];}
}
- (void)willMoveToParentViewController:(UIViewController *)parent {
    if(!parent){self.departed=YES;[self cancelPending];}
    [super willMoveToParentViewController:parent];
}
- (void)dealloc {[_pending cancel];[_work cancelAllOperations];}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];CGRect bounds=self.view.bounds;
    self.scroll.frame=CGRectMake(0,0,bounds.size.width,MAX(0,bounds.size.height-88));
    self.message.frame=CGRectMake(8,MAX(0,bounds.size.height-86),MAX(0,bounds.size.width-16),40);
    self.toolbar.frame=CGRectMake(0,MAX(0,bounds.size.height-44),bounds.size.width,44);
    if(!CGSizeEqualToSize(self.viewport,self.scroll.bounds.size)){self.viewport=self.scroll.bounds.size;[self fitPage];}
}
- (void)loadBook {
    [self cancelPending];NSUInteger generation=self.generation;
    self.message.text=@"Loading comic…";
    NSString *path=self.path,*identity=self.identity;
    __weak RBComicReader *weakSelf=self;
    NSBlockOperation *operation=[NSBlockOperation new];__weak NSBlockOperation *weakOperation=operation;
    [operation addExecutionBlock:^{@autoreleasepool{
        NSOperation *token=weakOperation;if(token.cancelled)return;
        NSError *error=nil;RBComicArchive *book=[[RBComicArchive alloc] initWithPath:path identity:identity error:&error];
        if(token.cancelled)return;
        dispatch_async(dispatch_get_main_queue(),^{
            RBComicReader *reader=weakSelf;
            if(!reader||reader.departed||token.cancelled||generation!=reader.generation)return;
            reader.pending=nil;
            if(!book){reader.message.text=error.localizedDescription?:@"Unable to open comic.";[reader updateControls];return;}
            reader.book=book;[reader updateControls];
            [reader requestPage:[book restoredPageWithDefaults:reader.defaults]];
        });
    }}];
    self.pending=operation;[self.work addOperation:operation];
}
- (void)requestPage:(NSUInteger)page {
    if(self.departed||!self.book||page>=self.book.pages.count)return;
    [self cancelPending];NSUInteger generation=self.generation;
    self.requestedPage=page;[self updateControls];
    self.message.text=[NSString stringWithFormat:@"Loading page %lu…",(unsigned long)page+1];
    RBComicArchive *book=self.book;
    __weak RBComicReader *weakSelf=self;
    NSBlockOperation *operation=[NSBlockOperation new];__weak NSBlockOperation *weakOperation=operation;
    [operation addExecutionBlock:^{@autoreleasepool{
        NSOperation *token=weakOperation;if(token.cancelled)return;
        NSError *error=nil;UIImage *image=[book imageForPage:page error:&error];
        if(token.cancelled)return;
        dispatch_async(dispatch_get_main_queue(),^{
            RBComicReader *reader=weakSelf;
            if(!reader||reader.departed||token.cancelled||generation!=reader.generation||reader.book!=book)return;
            reader.pending=nil;
            BOOL changed=![book.identity isEqual:RBPublicationFileIdentity(book.path)];
            if(!image||changed){
                NSString *retained=reader.displayedPage==NSNotFound?@"":[NSString stringWithFormat:@" Showing page %lu.",(unsigned long)reader.displayedPage+1];
                reader.message.text=[NSString stringWithFormat:@"Page %lu: %@%@",(unsigned long)page+1,changed?@"Comic file changed. Reopen it from Comics.":(error.localizedDescription?:@"Image unavailable."),retained];
                [reader updateControls];return;
            }
            reader.displayedPage=page;reader.imageView.image=image;[reader fitPage];
            reader.imageView.accessibilityLabel=[NSString stringWithFormat:@"Comic page %lu of %lu, %@",(unsigned long)page+1,(unsigned long)book.pages.count,[book.pages[page] lastPathComponent]];
            BOOL saved=[book savePage:page defaults:reader.defaults];
            reader.message.text=[NSString stringWithFormat:@"%@%@",[book.pages[page] lastPathComponent],saved?@"":@" • Position could not be saved"];
            [reader updateControls];
            UIAccessibilityPostNotification(UIAccessibilityPageScrolledNotification,[NSString stringWithFormat:@"Page %lu of %lu",(unsigned long)page+1,(unsigned long)book.pages.count]);
        });
    }}];
    self.pending=operation;[self.work addOperation:operation];
}
- (void)updateControls {
    NSUInteger count=self.book.pages.count;
    self.previous.enabled=count&&self.requestedPage>0;self.next.enabled=count&&self.requestedPage+1<count;
    self.pagePicker.enabled=count>0;
    NSUInteger shown=self.displayedPage==NSNotFound?self.requestedPage:self.displayedPage;
    self.pagePicker.title=count?[NSString stringWithFormat:@"%lu / %lu",(unsigned long)shown+1,(unsigned long)count]:@"Pages";
}
- (void)previousPage {if(self.requestedPage)[self requestPage:self.requestedPage-1];}
- (void)nextPage {if(self.requestedPage+1<self.book.pages.count)[self requestPage:self.requestedPage+1];}
- (void)choosePage {
    if(!self.book||self.presentedViewController)return;
    NSMutableArray *rows=[NSMutableArray array];NSUInteger index=0;
    for(NSString *name in self.book.pages){[rows addObject:@{@"title":[NSString stringWithFormat:@"Page %lu",(unsigned long)index+1],@"detail":name,@"page":@(index),@"selected":@(index==self.displayedPage)}];index++;}
    __weak RBComicReader *weakSelf=self;RBComicArchive *book=self.book;
    RBSelectionController *pages=[[RBSelectionController alloc] initWithTitle:@"Comic pages" entries:rows selection:^(NSDictionary *row){
        RBComicReader *reader=weakSelf;if(reader.book==book&&!reader.departed)[reader requestPage:[row[@"page"] unsignedIntegerValue]];
    }];
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:pages];nav.modalPresentationStyle=UIModalPresentationFormSheet;
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)fitPage {
    UIImage *image=self.imageView.image;CGSize size=self.scroll.bounds.size;
    if(!image||size.width<=0||size.height<=0)return;
    CGFloat fit=MIN(size.width/image.size.width,size.height/image.size.height);
    self.scroll.minimumZoomScale=.01;self.scroll.maximumZoomScale=MAX(8,fit*4);self.scroll.zoomScale=1;
    self.imageView.frame=CGRectMake(0,0,image.size.width,image.size.height);self.scroll.contentSize=image.size;
    self.scroll.minimumZoomScale=fit;self.scroll.maximumZoomScale=MAX(fit,fit*4);self.scroll.zoomScale=fit;
    [self centerPage];self.scroll.contentOffset=CGPointMake(-self.scroll.contentInset.left,-self.scroll.contentInset.top);
}
- (void)centerPage {
    CGSize size=self.scroll.bounds.size,content=self.imageView.frame.size;
    self.scroll.contentInset=UIEdgeInsetsMake(MAX(0,(size.height-content.height)/2),MAX(0,(size.width-content.width)/2),MAX(0,(size.height-content.height)/2),MAX(0,(size.width-content.width)/2));
}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView {return self.imageView.image?self.imageView:nil;}
- (void)scrollViewDidZoom:(UIScrollView *)scrollView {[self centerPage];}
- (void)doubleTap:(UITapGestureRecognizer *)tap {
    if(!self.imageView.image)return;
    CGFloat scale=self.scroll.minimumZoomScale;
    if(self.scroll.zoomScale>scale*1.1){[self.scroll setZoomScale:scale animated:YES];return;}
    scale=MIN(self.scroll.maximumZoomScale,scale*2);
    CGPoint point=[tap locationInView:self.imageView];CGSize bounds=self.scroll.bounds.size;
    CGRect rect=CGRectMake(point.x-bounds.width/scale/2,point.y-bounds.height/scale/2,bounds.width/scale,bounds.height/scale);
    [self.scroll zoomToRect:rect animated:YES];
}
- (void)didReceiveMemoryWarning {
    [super didReceiveMemoryWarning];
    if(self.pending){[self cancelPending];self.message.text=self.book?@"Loading paused to free memory. Choose a page to continue.":@"Loading paused to free memory. Reopen this comic to continue.";[self updateControls];}
}
@end

@interface RBComics ()
@property(nonatomic,strong) NSArray *rows;
@property(nonatomic,strong) NSOperationQueue *work;
@property(nonatomic,strong) NSOperation *pending;
@property(nonatomic,strong) UILabel *status;
@property(nonatomic) NSUInteger generation;
@end
@implementation RBComics
- (void)viewDidLoad {
    [super viewDidLoad];self.title=@"Comics";self.rows=@[];
    self.work=[NSOperationQueue new];self.work.maxConcurrentOperationCount=1;
    self.status=[[UILabel alloc] initWithFrame:CGRectMake(12,0,self.tableView.bounds.size.width-24,64)];
    self.status.textAlignment=NSTextAlignmentCenter;self.status.numberOfLines=2;self.status.font=[UIFont systemFontOfSize:14];self.tableView.tableHeaderView=self.status;
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refresh)];
    self.refreshControl=[UIRefreshControl new];[self.refreshControl addTarget:self action:@selector(refresh) forControlEvents:UIControlEventValueChanged];
}
- (void)viewWillAppear:(BOOL)animated {[super viewWillAppear:animated];[self refresh];}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];self.generation++;[self.pending cancel];self.pending=nil;[self.work cancelAllOperations];
}
- (void)dealloc {[_pending cancel];[_work cancelAllOperations];}
- (void)refresh {
    [self.pending cancel];[self.work cancelAllOperations];NSUInteger generation=++self.generation;
    self.status.text=@"Looking for local comics…";
    NSMutableArray *roots=[NSMutableArray arrayWithObject:@"/var/mobile/Media/Downloads"];
    NSString *documents=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;if(documents)[roots addObject:documents];
    __weak RBComics *weakSelf=self;
    NSBlockOperation *operation=[NSBlockOperation new];__weak NSBlockOperation *weakOperation=operation;
    [operation addExecutionBlock:^{@autoreleasepool{
        NSOperation *token=weakOperation;NSMutableArray *rows=[NSMutableArray array];
        for(NSString *root in roots){
            NSArray *names=[[[NSFileManager defaultManager] contentsOfDirectoryAtPath:root error:nil] sortedArrayUsingComparator:^NSComparisonResult(NSString *a,NSString *b){
                int comparison=RBComicNameCompare(a.UTF8String,b.UTF8String);return comparison<0?NSOrderedAscending:comparison>0?NSOrderedDescending:NSOrderedSame;
            }];
            for(NSString *name in names){
                if(token.cancelled)return;
                if(rows.count>=500)break;
                if([name hasPrefix:@"."]||![name.pathExtension.lowercaseString isEqual:@"cbz"])continue;
                NSString *path=[root stringByAppendingPathComponent:name];struct stat st;
                if(lstat(path.fileSystemRepresentation,&st)||!S_ISREG(st.st_mode)||st.st_size<=0)continue;
                NSString *identity=RBPublicationFileIdentity(path);if(!identity)continue;
                [rows addObject:@{@"title":name.stringByDeletingPathExtension,@"path":path,@"identity":identity,@"detail":[NSString stringWithFormat:@"%@ • %@",root.lastPathComponent,[NSByteCountFormatter stringFromByteCount:st.st_size countStyle:NSByteCountFormatterCountStyleFile]]}];
            }
            if(rows.count>=500)break;
        }
        if(token.cancelled)return;
        dispatch_async(dispatch_get_main_queue(),^{
            RBComics *list=weakSelf;if(!list||token.cancelled||generation!=list.generation)return;
            list.pending=nil;list.rows=rows;[list.refreshControl endRefreshing];
            list.status.text=rows.count?[NSString stringWithFormat:@"%lu local comics • Tap a book to read",(unsigned long)rows.count]:@"Add CBZ files to Downloads or Documents.";
            [list.tableView reloadData];
        });
    }}];
    self.pending=operation;[self.work addOperation:operation];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return self.rows.count;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"comic"]?:[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"comic"];
    NSDictionary *row=self.rows[index.row];cell.textLabel.text=row[@"title"];cell.detailTextLabel.text=row[@"detail"];cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];if(index.row<0||index.row>=(NSInteger)self.rows.count)return;
    NSDictionary *row=self.rows[index.row];
    [self.navigationController pushViewController:[[RBComicReader alloc] initWithPath:row[@"path"] identity:row[@"identity"]] animated:YES];
}
@end
