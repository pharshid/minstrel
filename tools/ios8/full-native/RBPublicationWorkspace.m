#import "RBPublicationWorkspace.h"
#import "RBPublicationPage.h"
#import "RBReaderStyle.h"
#import "RBLocalLibrary.h"
#import "RBLocalization.h"
#import "RBSpread.h"
#import <math.h>

static NSString *const Places=@"Minstrel.Workspace.Places.v1";
static NSString *const Pairs=@"Minstrel.Workspace.Pairs.v1";
static NSString *const Notes=@"Minstrel.Workspace.Notes.v1";
static CGFloat Fraction(CGFloat x){return isfinite(x)?MAX(0,MIN(x,1)):0;}
static UIButton *Control(NSString *label,id target,SEL action){
    UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:label forState:UIControlStateNormal];
    [button setTitleColor:RBReaderAccent(nil) forState:UIControlStateNormal];
    [button setTitleColor:[UIColor lightGrayColor] forState:UIControlStateDisabled];
    button.titleLabel.lineBreakMode=NSLineBreakByTruncatingTail;
    button.titleLabel.font=[UIFont boldSystemFontOfSize:16];
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];return button;
}
static NSDictionary *Row(NSString *title,NSString *detail,NSString *op) {
    return @{@"title":title,@"detail":detail?:@"",@"op":op};
}
static RBSpread Spread(RBPublicationModel *book,NSUInteger index,BOOL facing,CGSize size){
    NSUInteger count=book.spine.count;
    NSMutableData *data=[NSMutableData dataWithLength:sizeof(RBPageSpec)*count];RBPageSpec *pages=data.mutableBytes;
    BOOL landscape=size.width>size.height;
    for(NSUInteger i=0;i<count;++i){
        NSDictionary *entry=book.spine[i];NSString *hint=entry[@"side"],*policy=entry[@"spread"];
        BOOL pairable=[policy isEqual:@"both"]||[policy isEqual:@"auto"]||
            [policy isEqual:landscape?@"landscape":@"portrait"];
        RBPageSide side=[hint isEqual:@"left"]?RBPageLeft:[hint isEqual:@"right"]?RBPageRight:
            [hint isEqual:@"center"]?RBPageCenter:RBPageAutomatic;
        pages[i]=(RBPageSpec){[entry[@"layout"] isEqual:@"pre-paginated"],[entry[@"linear"] boolValue],pairable,side};
    }
    return RBSpreadContaining(pages,count,index,book.rightToLeft,facing);
}
static UIColor *Ink(NSString *value){
    if([value.lowercaseString isEqual:@"white"])return [UIColor whiteColor];
    if([value hasPrefix:@"#"]&&value.length==7){
        unsigned rgb=0;
        if([[NSScanner scannerWithString:[value substringFromIndex:1]] scanHexInt:&rgb])
            return [UIColor colorWithRed:(rgb>>16)/255.f green:((rgb>>8)&255)/255.f blue:(rgb&255)/255.f alpha:1];
    }
    return [UIColor blackColor];
}

// Each surface has a bounded, independent operation queue. Cancelling leaves
// another pane, the reader's cache leases and its audio transport untouched.
@interface RBBookPane : UIView <UIScrollViewDelegate>
@property(nonatomic,strong) RBPublicationModel *book;
@property(nonatomic,strong) NSArray *editions;
@property(nonatomic,strong) NSOperationQueue *queue;
@property(nonatomic,strong) UIScrollView *scroll;
@property(nonatomic,strong) UITextView *text;
@property(nonatomic,strong) UILabel *notice;
@property(nonatomic,strong) UIView *paper;
@property(nonatomic,strong) UIButton *menu,*prev,*next;
@property(nonatomic,strong) RBPublicationPage *page;
@property(nonatomic,strong) NSDictionary *pending;
@property(nonatomic,copy) NSString *exactFragment;
@property(nonatomic) NSUInteger index,generation;
@property(nonatomic) RBSpread spread;
@property(nonatomic) CGRect focusRect;
@property(nonatomic) CGSize available;
@property(nonatomic) BOOL facing,secondary;
@property(nonatomic,copy) void (^openMenu)(RBBookPane *);
@property(nonatomic,copy) void (^turned)(RBBookPane *);
@end
@implementation RBBookPane
- (instancetype)init {
    if((self=[super initWithFrame:CGRectZero])){
        self.backgroundColor=[UIColor whiteColor];
        self.queue=[NSOperationQueue new];self.queue.maxConcurrentOperationCount=1;
        self.menu=Control(RBL(@"Opening…"),self,@selector(choose));
        self.menu.accessibilityHint=RBL(@"Open contents and reading options");
        self.prev=Control(@"‹",self,@selector(previous));self.prev.accessibilityLabel=RBL(@"Previous section");
        self.next=Control(@"›",self,@selector(forward));self.next.accessibilityLabel=RBL(@"Next section");
        self.prev.titleLabel.font=self.next.titleLabel.font=[UIFont systemFontOfSize:32];
        self.notice=[UILabel new];self.notice.font=[UIFont systemFontOfSize:13];self.notice.numberOfLines=2;
        self.notice.textColor=RBReaderSecondary(nil);self.notice.textAlignment=NSTextAlignmentCenter;
        for(UIView *v in @[self.menu,self.prev,self.next,self.notice])[self addSubview:v];
    }return self;
}
- (void)choose {if(self.book&&self.openMenu)self.openMenu(self);}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width=self.bounds.size.width,height=self.bounds.size.height;
    BOOL rtl=self.book.rightToLeft;
    self.prev.frame=CGRectMake(rtl?width-48:0,0,48,48);self.next.frame=CGRectMake(rtl?0:width-48,0,48,48);
    self.menu.frame=CGRectMake(48,0,MAX(1,width-96),48);
    self.notice.frame=CGRectMake(8,height-42,MAX(1,width-16),42);
    CGSize area=CGSizeMake(width,height-90);
    if(area.width<100||area.height<100||CGSizeEqualToSize(area,self.available))return;
    NSDictionary *point=[self location];
    self.available=area;
    if(self.book&&!self.hidden)[self show:self.pending?:point];
}
- (void)clear {
    [self.queue cancelAllOperations];self.generation++;
    self.scroll.delegate=nil;[self.scroll removeFromSuperview];self.scroll=nil;self.text=nil;self.paper=nil;self.page=nil;
}
- (void)scrollViewWillBeginDragging:(UIScrollView *)scroll {self.exactFragment=nil;}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scroll {return self.paper;}
- (void)scrollViewDidEndZooming:(UIScrollView *)scroll withView:(UIView *)view atScale:(CGFloat)scale {[self save];}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scroll {[self save];}
- (void)scrollViewDidEndDragging:(UIScrollView *)scroll willDecelerate:(BOOL)decelerate {if(!decelerate)[self save];}
- (NSString *)key {return [self.book.edition stringByAppendingString:self.secondary?@".second":@".first"];}
- (NSDictionary *)location {
    if(!self.book)return nil;
    if(!self.page&&self.pending)return self.pending;
    NSMutableDictionary *location=[@{@"version":@1,@"edition":self.book.edition,@"package":self.book.rootfile,
        @"index":@(self.index),@"path":self.book.spine[self.index][@"path"],@"facing":@(self.facing)} mutableCopy];
    if(self.exactFragment.length)location[@"fragment"]=self.exactFragment;
    if(self.text){
        UITextPosition *anchor=[self.text closestPositionToPoint:CGPointMake(10,self.text.contentOffset.y+10)];
        NSInteger offset=anchor?[self.text offsetFromPosition:self.text.beginningOfDocument toPosition:anchor]:0;
        NSRange selected=self.text.selectedRange;
        if(selected.length&&selected.location!=NSNotFound)offset=(NSInteger)selected.location;
        location[@"offset"]=@(MAX(offset,0));
    }else if(self.page){
        CGFloat zoom=MAX(1,self.scroll.zoomScale);CGRect focus=self.focusRect;
        location[@"zoom"]=@(zoom);
        location[@"x"]=@(zoom==1?.5:Fraction((CGRectGetMidX(self.scroll.bounds)/zoom-focus.origin.x)/MAX(1,focus.size.width)));
        location[@"y"]=@(zoom==1?.5:Fraction((CGRectGetMidY(self.scroll.bounds)/zoom-focus.origin.y)/MAX(1,focus.size.height)));
    }
    return location;
}
- (void)save {
    if(!self.book||!self.page)return; // Pending transitions never replace a verified place.
    NSUserDefaults *defaults=[NSUserDefaults standardUserDefaults];
    NSMutableDictionary *places=[[defaults dictionaryForKey:Places] mutableCopy]?:[NSMutableDictionary dictionary];
    if(places.count>=256&&!places[self.key])[places removeObjectForKey:places.allKeys.firstObject];
    places[self.key]=[self location];[defaults setObject:places forKey:Places];
}
- (void)open:(RBPublicationModel *)model choices:(NSArray *)editions chapter:(NSUInteger)index {
    [self save];[self clear];self.pending=nil;self.editions=editions;self.book=model;
    NSDictionary *saved=[[NSUserDefaults standardUserDefaults] dictionaryForKey:Places][self.key];
    NSUInteger restored=[saved[@"index"] unsignedIntegerValue];
    if(restored>=model.spine.count||![model.spine[restored][@"path"] isEqual:saved[@"path"]])saved=nil;
    self.facing=saved?[saved[@"facing"] boolValue]:YES;
    self.index=index<model.spine.count?index:(saved?restored:0);
    [self.prev setTitle:model.rightToLeft?@"›":@"‹" forState:UIControlStateNormal];
    [self.next setTitle:model.rightToLeft?@"‹":@"›" forState:UIControlStateNormal];
    [self setNeedsLayout];
    [self show:self.index==restored?saved:nil];
}
- (void)previous {
    if(!self.book||!self.spread.begin)return;
    NSUInteger index=self.spread.begin-1;
    while(index&&![self.book.spine[index][@"linear"] boolValue])index--;
    [self go:@{@"index":@(index)} notify:YES];
}
- (void)forward {
    if(!self.book)return;
    NSUInteger index=self.spread.end;
    while(index<self.book.spine.count&&![self.book.spine[index][@"linear"] boolValue])index++;
    if(index<self.book.spine.count)[self go:@{@"index":@(index)} notify:YES];
}
- (void)go:(NSDictionary *)point notify:(BOOL)notify {
    NSUInteger index=[point[@"index"] unsignedIntegerValue];if(index>=self.book.spine.count)return;
    [self save];self.index=index;[self show:point];
    if(notify&&self.turned)self.turned(self);
}
- (void)show:(NSDictionary *)point {
    [self clear];self.pending=point;
    if(self.hidden||self.available.width<100)return;
    RBPublicationModel *model=self.book;NSUInteger index=self.index,token=self.generation;
    RBSpread spread=Spread(model,index,self.facing,self.available);self.spread=spread;
    NSString *number=spread.end-spread.begin==2?[NSString stringWithFormat:@"%lu–%lu",(unsigned long)spread.begin+1,(unsigned long)spread.end]:
        [NSString stringWithFormat:@"%lu",(unsigned long)index+1];
    NSString *label=[NSString stringWithFormat:@"%@ / %lu · %@ ▾",number,(unsigned long)model.spine.count,model.title];
    [self.menu setTitle:label forState:UIControlStateNormal];
    self.prev.enabled=spread.begin>0;self.next.enabled=spread.end<model.spine.count;
    self.notice.text=RBL(@"Loading page…");
    __weak RBBookPane *weak=self;
    [self.queue addOperationWithBlock:^{@autoreleasepool{
        NSMutableArray *pages=[NSMutableArray array];
        for(NSUInteger i=spread.begin;i<spread.end;i++)@autoreleasepool{
            NSError *error=nil;
            RBPublicationPage *page=[RBPublicationPage readModel:model occurrence:i error:&error];
            [pages addObject:page?:error.localizedDescription?:RBL(@"Page unavailable")];
        }
        [[NSOperationQueue mainQueue] addOperationWithBlock:^{
            RBBookPane *pane=weak;if(!pane||token!=pane.generation||pane.hidden)return;
            [pane display:pages point:point];pane.pending=nil;[pane save];
        }];
    }}];
}

- (void)display:(NSArray *)pages point:(NSDictionary *)point {
    CGRect bounds=(CGRect){CGPointMake(0,48),self.available};
    id selected=pages[self.index-self.spread.begin];
    if([selected isKindOfClass:[RBPublicationPage class]])self.page=selected;
    self.notice.text=self.page?self.page.notice:selected;
    NSString *fragment=point[@"fragment"];
    NSNumber *anchor=fragment.length?self.page.anchors[fragment]:point[@"offset"];
    self.exactFragment=anchor&&fragment.length?fragment:nil;
    if(fragment.length&&!anchor)self.notice.text=RBL(@"The exact passage was not found. Showing the section start.");
    if(self.page&&self.page.viewport.width&&!fragment.length){
        NSString *orientation=self.book.spine[self.index][@"orientation"];
        BOOL portrait=self.available.height>self.available.width;
        if(([orientation isEqual:@"portrait"]&&!portrait)||([orientation isEqual:@"landscape"]&&portrait))
            self.notice.text=RBL(@"Rotate the iPad for the book’s preferred page orientation.");
    }
    if(self.page&&!self.page.viewport.width){
        UITextView *text=[[UITextView alloc] initWithFrame:bounds];
        text.editable=NO;text.font=[UIFont fontWithName:@"Georgia" size:21]?:[UIFont systemFontOfSize:21];
        text.text=self.page.text;text.textColor=[UIColor blackColor];
        self.text=text;self.scroll=text;text.delegate=(id)self;
        [self addSubview:text];[text layoutIfNeeded];
        NSUInteger offset=anchor.unsignedIntegerValue;
        NSUInteger count=[point[@"length"] unsignedIntegerValue];
        if(count&&offset<text.text.length&&count<=text.text.length-offset)
            text.selectedRange=NSMakeRange(offset,count);
        if(offset<text.text.length&&offset){
            UITextPosition *at=[text positionFromPosition:text.beginningOfDocument offset:(NSInteger)offset];
            if(at){
                CGRect cursor=[text caretRectForPosition:at];
                text.contentOffset=CGPointMake(0,MAX(0,MIN(cursor.origin.y-8,text.contentSize.height-bounds.size.height)));
            }
        }
        return;
    }
    self.scroll=[[UIScrollView alloc] initWithFrame:bounds];self.scroll.delegate=self;
    self.scroll.backgroundColor=[UIColor colorWithWhite:.88 alpha:1];
    self.scroll.maximumZoomScale=5;self.scroll.minimumZoomScale=1;self.scroll.contentSize=self.available;
    self.paper=[[UIView alloc] initWithFrame:(CGRect){CGPointZero,self.available}];[self.scroll addSubview:self.paper];[self addSubview:self.scroll];
    CGFloat slot=self.available.width/(self.spread.first==RBPageCenter?1:2);
    CGFloat zoom=MAX(1,MIN(5,[point[@"zoom"] floatValue]));CGPoint center=CGPointZero;
    for(NSUInteger i=0;i<pages.count;i++){
        BOOL right=(self.spread.first==RBPageRight&&!i)||(self.spread.first==RBPageLeft&&i);
        CGRect region=CGRectMake(right?slot:0,0,slot,self.available.height);
        if([pages[i] isKindOfClass:[NSString class]]){
            UILabel *error=[[UILabel alloc] initWithFrame:CGRectInset(region,10,10)];
            error.numberOfLines=0;error.text=pages[i];error.textAlignment=NSTextAlignmentCenter;[self.paper addSubview:error];continue;
        }
        RBPublicationPage *page=pages[i];CGSize size=page.viewport;
        // Never allocate a full-resolution backing store for an authored
        // 8K canvas. The aspect ratio and original coordinate space survive.
        CGFloat unit=MIN(1,1280/MAX(size.width,size.height));
        size=CGSizeMake(size.width*unit,size.height*unit);
        CGFloat textArea=0;
        CGFloat scale=MIN((slot-4)/size.width,(self.available.height-4)/size.height);
        UIView *sheet=[[UIView alloc] initWithFrame:(CGRect){CGPointZero,size}];
        sheet.backgroundColor=[UIColor whiteColor];sheet.clipsToBounds=YES;
        sheet.center=CGPointMake(CGRectGetMidX(region),CGRectGetMidY(region));sheet.transform=CGAffineTransformMakeScale(scale,scale);
        [self.paper addSubview:sheet];
        for(NSDictionary *layer in page.layers){
            CGRect frame=CGRectApplyAffineTransform([layer[@"frame"] CGRectValue],CGAffineTransformMakeScale(unit,unit));
            if(!CGRectIntersectsRect(sheet.bounds,frame))continue;
            if(layer[@"image"]){
                UIImageView *image=[[UIImageView alloc] initWithFrame:frame];image.image=layer[@"image"];
                image.isAccessibilityElement=YES;image.accessibilityLabel=layer[@"text"];
                [sheet addSubview:image];
            }else{
                frame=CGRectIntersection(sheet.bounds,frame);
                textArea+=frame.size.width*frame.size.height;
                if(textArea>2200000){self.notice.text=RBL(@"Some overlapping text exceeds this page’s display budget.");break;}
                UITextView *text=[[UITextView alloc] initWithFrame:frame];text.editable=NO;text.scrollEnabled=NO;
                text.backgroundColor=[UIColor clearColor];text.textColor=Ink(layer[@"style"][@"color"]);
                text.font=[UIFont systemFontOfSize:MAX(4,unit*[layer[@"size"] floatValue])];text.text=layer[@"text"];
                if([layer[@"style"][@"text-align"] isEqual:@"center"])text.textAlignment=NSTextAlignmentCenter;
                [sheet addSubview:text];
            }
            if(page==self.page&&anchor&&[layer[@"offset"] unsignedIntegerValue]<=anchor.unsignedIntegerValue&&
               [layer[@"end"] unsignedIntegerValue]>anchor.unsignedIntegerValue){
                UIView *highlight=[[UIView alloc] initWithFrame:frame];highlight.backgroundColor=[UIColor colorWithRed:1 green:.8 blue:0 alpha:.25];
                highlight.userInteractionEnabled=NO;[sheet addSubview:highlight];
                center=[sheet convertPoint:CGPointMake(CGRectGetMidX(frame),CGRectGetMidY(frame)) toView:self.paper];
            }
        }
        if(page==self.page){
            self.focusRect=sheet.frame;
            if(CGPointEqualToPoint(center,CGPointZero)){
                CGFloat x=point[@"x"]?Fraction([point[@"x"] floatValue]):.5,y=point[@"y"]?Fraction([point[@"y"] floatValue]):.5;
                center=CGPointMake(sheet.frame.origin.x+x*sheet.frame.size.width,sheet.frame.origin.y+y*sheet.frame.size.height);
            }
        }
    }
    self.scroll.zoomScale=zoom;
    self.scroll.contentOffset=CGPointMake(MAX(0,MIN((zoom-1)*self.available.width,center.x*zoom-self.available.width/2)),
        MAX(0,MIN((zoom-1)*self.available.height,center.y*zoom-self.available.height/2)));
}
@end

@interface RBPublicationWorkspace ()
@property(nonatomic,copy) NSString *path,*requestedFragment;
@property(nonatomic) NSUInteger requested,loadID;
@property(nonatomic,strong) RBBookPane *a,*b;
@property(nonatomic,strong) UISlider *split;
@property(nonatomic) BOOL linked,collapsed,showSecond;
@property(nonatomic,strong) NSOperationQueue *loader;
@end
@implementation RBPublicationWorkspace
+ (BOOL)requiresWorkspace:(NSString *)path {
    RBPublicationModel *book=[RBPublicationModel modelsAtPath:path error:nil].firstObject;
    return book.requiresWorkspace;
}
+ (UIViewController *)controllerForPath:(NSString *)path chapter:(NSUInteger)index {
    return [self controllerForPath:path chapter:index fragment:nil];
}
+ (UIViewController *)controllerForPath:(NSString *)path chapter:(NSUInteger)index fragment:(NSString *)fragment {
    RBPublicationWorkspace *workspace=[RBPublicationWorkspace new];workspace.requestedFragment=fragment;
    workspace.path=path;workspace.requested=index;
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:workspace];
    RBStyleNavigationController(nav);nav.navigationBar.translucent=NO;return nav;
}
- (RBBookPane *)makePane:(BOOL)secondary {
    RBBookPane *pane=[RBBookPane new];pane.secondary=secondary;
    __weak RBPublicationWorkspace *weak=self;
    pane.openMenu=^(RBBookPane *p){[weak menu:p];};
    pane.turned=^(RBBookPane *p){if(weak.linked)[weak jump:p];};
    [self.view addSubview:pane];return pane;
}
- (void)viewDidLoad {
    [super viewDidLoad];self.view.backgroundColor=RBReaderSeparator(nil);
    self.title=RBL(@"Reading workspace");
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:RBL(@"Parallel") style:UIBarButtonItemStylePlain target:self action:@selector(options)];
    self.a=[self makePane:NO];
    self.split=[UISlider new];self.split.minimumValue=.34;self.split.maximumValue=.66;self.split.value=.5;
    self.split.continuous=NO;self.split.accessibilityLabel=RBL(@"Width of first reading pane");
    [self.split addTarget:self action:@selector(resize) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:self.split];
    self.loader=[NSOperationQueue new];self.loader.maxConcurrentOperationCount=1;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(save) name:UIApplicationWillResignActiveNotification object:nil];
    [self load:self.path secondary:NO];
}
- (void)dealloc {[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (void)save {[self.a save];[self.b save];}
- (void)done {
    [self save];self.loadID++;[self.loader cancelAllOperations];[self.a clear];[self.b clear];
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)resize {[self.view setNeedsLayout];}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w=self.view.bounds.size.width,h=self.view.bounds.size.height;
    BOOL two=self.b&&w>=680&&!self.collapsed;
    self.split.hidden=!two;self.split.frame=CGRectMake(32,h-44,MAX(1,w-64),44);
    CGFloat half=two?round(w*self.split.value):w;
    BOOL firstHidden=self.b&&!two&&self.showSecond;
    self.title=two?RBL(@"Parallel reading"):firstHidden?RBL(@"Second pane"):RBL(@"Reading workspace");
    for(RBBookPane *pane in self.b?@[self.a,self.b]:@[self.a]){
        BOOL hide=pane==self.a?firstHidden:(!two&&!firstHidden);
        if(hide&&!pane.hidden){
            [pane save];pane.pending=[pane location];[pane clear];pane.hidden=YES;
        }
        if(hide)continue;
        BOOL resume=pane.hidden;pane.hidden=NO;
        pane.frame=two?(pane==self.a?CGRectMake(0,0,half-1,h-44):CGRectMake(half+1,0,w-half-1,h-44)):self.view.bounds;
        if(resume&&pane.book)[pane show:pane.pending];
    }
}
- (void)didReceiveMemoryWarning {
    [super didReceiveMemoryWarning];
    if(self.b){self.collapsed=YES;[self resize];}
    for(RBBookPane *pane in self.b?@[self.a,self.b]:@[self.a]){
        if(!pane.hidden&&pane.book&&pane.facing){
            NSDictionary *point=[pane location];pane.facing=NO;[pane show:point];
        }
    }
}
- (void)pick:(NSString *)title rows:(NSArray *)rows selected:(void(^)(NSDictionary *entry))block {
    RBSelectionController *list=[[RBSelectionController alloc] initWithTitle:title entries:rows selection:block];
    [self presentViewController:[[UINavigationController alloc] initWithRootViewController:list] animated:YES completion:nil];
}
- (void)load:(NSString *)path secondary:(BOOL)second {
    NSUInteger request=++self.loadID;[self.loader cancelAllOperations];
    self.navigationItem.rightBarButtonItem.enabled=NO;
    __weak RBPublicationWorkspace *weak=self;
    [self.loader addOperationWithBlock:^{@autoreleasepool{
        NSError *error=nil;NSArray *models=[RBPublicationModel modelsAtPath:path error:&error];
        [[NSOperationQueue mainQueue] addOperationWithBlock:^{
            RBPublicationWorkspace *workspace=weak;if(!workspace||workspace.loadID!=request)return;
            workspace.navigationItem.rightBarButtonItem.enabled=YES;
            if(!models.count){workspace.a.notice.text=error.localizedDescription?:RBL(@"Could not open this book.");return;}
            if(second&&models.count>1)[workspace chooseEdition:models secondary:YES];
            else [workspace use:models.firstObject choices:models secondary:second];
        }];
    }}];
}
- (void)use:(RBPublicationModel *)model choices:(NSArray *)choices secondary:(BOOL)second {
    if(second&&!self.b)self.b=[self makePane:YES];
    RBBookPane *pane=second?self.b:self.a;
    self.showSecond=second;self.linked=NO;
    [pane open:model choices:choices chapter:second?NSNotFound:self.requested];
    if(!second&&self.requestedFragment.length&&self.requested<model.spine.count)
        [pane go:@{@"index":@(self.requested),@"fragment":self.requestedFragment} notify:NO];
    self.requested=NSNotFound;self.requestedFragment=nil;
    [self resize];
}
- (void)chooseEdition:(NSArray *)editions secondary:(BOOL)second {
    NSMutableArray *rows=[NSMutableArray array];
    for(RBPublicationModel *model in editions)[rows addObject:@{@"title":model.title,
        @"detail":[NSString stringWithFormat:@"%@ · %@",model.language,model.rootfile],@"model":model}];
    [self pick:RBL(@"Choose rendition") rows:rows selected:^(NSDictionary *row){
        [self use:row[@"model"] choices:editions secondary:second];
    }];
}

- (void)options {
    if(!self.a.book)return;
    NSMutableArray *rows=[NSMutableArray array];
    if(self.a.editions.count>1)[rows addObject:Row(RBL(@"Parallel rendition"),self.a.book.title,@"alternate")];
    [rows addObject:Row(RBL(@"Choose a second book"),self.b.book.title,@"library")];
    if(self.b){
        BOOL narrow=self.view.bounds.size.width<680;
        if(narrow||self.collapsed)[rows addObject:Row(RBL(@"Switch pane"),self.showSecond?self.a.book.title:self.b.book.title,@"switch")];
        if(!narrow)[rows addObject:Row(self.collapsed?RBL(@"Show both panes"):RBL(@"One pane at a time"),nil,@"collapse")];
        [rows addObject:Row(RBL(@"Pair these passages"),RBL(@"Select text or scroll to the passage first. This saves both locations."),@"pair")];
        [rows addObject:Row(self.linked?RBL(@"Turn off linked navigation"):RBL(@"Link navigation"),
            RBL(@"Only declared or saved passage pairs move together."),@"link")];
        [rows addObject:Row(RBL(@"Close second pane"),nil,@"close")];
    }
    [self pick:RBL(@"Parallel") rows:rows selected:^(NSDictionary *row){
        NSString *op=row[@"op"];
        if([op isEqual:@"alternate"])[self chooseEdition:self.a.editions secondary:YES];
        if([op isEqual:@"library"])[self pick:RBL(@"Choose a second book") rows:[RBLocalLibrary books]
            selected:^(NSDictionary *book){[self load:book[@"path"] secondary:YES];}];
        if([op isEqual:@"link"])self.linked=!self.linked;
        if([op isEqual:@"collapse"])self.collapsed=!self.collapsed;
        if([op isEqual:@"switch"])self.showSecond=!self.showSecond;
        if([op isEqual:@"pair"])[self pair];
        if([op isEqual:@"close"]){
            [self.b save];[self.b clear];[self.b removeFromSuperview];self.b=nil;
            self.linked=NO;self.showSecond=NO;self.collapsed=NO;
        }
        [self resize];
    }];
}
- (void)menu:(RBBookPane *)pane {
    NSMutableArray *rows=[NSMutableArray arrayWithObject:Row(RBL(@"Contents"),pane.book.title,@"contents")];
    if(pane.editions.count>1)[rows addObject:Row(RBL(@"Choose rendition"),pane.book.rootfile,@"edition")];
    if(pane.page.links.count)[rows addObject:Row(RBL(@"Links on this page"),nil,@"links")];
    if(pane.page.timings.count)[rows addObject:Row(RBL(@"Timed passages"),RBL(@"Locate a passage by its audio time."),@"timed")];
    if(pane.page.text.length)[rows addObject:Row(RBL(@"Find in this section"),nil,@"find")];
    if(pane.page)[rows addObject:Row(RBL(@"Workspace notes"),pane.book.language,@"notes")];
    [rows addObject:Row(pane.facing?RBL(@"Single page"):RBL(@"Facing pages"),
        RBL(@"Fixed pages follow the book’s spread rules."),@"facing")];
    if(pane.spread.end-pane.spread.begin==2)[rows addObject:Row(RBL(@"Focus other page"),pane.page.path.lastPathComponent,@"focus")];
    if(self.b)[rows addObject:Row(RBL(@"Jump to counterpart"),nil,@"jump")];
    [self pick:pane.book.title rows:rows selected:^(NSDictionary *row){
        NSString *op=row[@"op"];
        if([op isEqual:@"edition"])[self chooseEdition:pane.editions secondary:pane.secondary];
        if([op isEqual:@"jump"])[self jump:pane];
        if([op isEqual:@"facing"]){NSDictionary *place = [pane location];pane.facing=!pane.facing;[pane show:place];}
        if([op isEqual:@"focus"])[pane go:@{@"index":@(pane.index==pane.spread.begin?pane.spread.begin+1:pane.spread.begin)} notify:NO];
        if([op isEqual:@"notes"])[self notes:pane];
        if([op isEqual:@"timed"])[self pick:RBL(@"Timed passages") rows:pane.page.timings selected:^(NSDictionary *mark){
            [pane go:@{@"index":@(pane.index),@"fragment":mark[@"fragment"]} notify:YES];
        }];
        if([op isEqual:@"find"])[self find:pane];
        if([op isEqual:@"contents"]||[op isEqual:@"links"])[self targets:pane mode:op];
    }];
}
- (void)targets:(RBBookPane *)pane mode:(NSString *)mode {
    NSMutableArray *rows=[NSMutableArray array];
    BOOL contents=[mode isEqual:@"contents"];
    {
        NSMutableSet *represented=[NSMutableSet set];
        for(NSDictionary *entry in contents?pane.book.navigation:pane.page.links){
            NSUInteger index=[pane.book occurrenceOfPath:entry[@"path"]];
            if(!contents&&[entry[@"path"] isEqual:pane.page.path])index=pane.index;
            if(index==NSNotFound&&contents)continue;
            [rows addObject:@{@"title":entry[@"title"],@"index":@(index),@"fragment":entry[@"fragment"],
                @"enabled":@(index!=NSNotFound),@"detail":index==NSNotFound?RBL(@"Missing or ambiguous target"):entry[@"path"]}];
            [represented addObject:@(index)];
        }
        if(contents)for(NSDictionary *item in pane.book.spine){
            if([represented containsObject:item[@"occurrence"]])continue;
            NSString *title=[NSString stringWithFormat:@"%lu · %@",(unsigned long)[item[@"occurrence"] unsignedIntegerValue]+1,[item[@"path"] lastPathComponent]];
            [rows addObject:@{@"title":title,@"index":item[@"occurrence"],@"detail":item[@"diagnostic"]?:item[@"layout"]}];
        }
    }
    [self pick:contents?RBL(@"Contents"):RBL(@"Links on this page") rows:rows selected:^(NSDictionary *row){[pane go:row notify:YES];}];
}
- (void)annotate:(RBBookPane *)pane entry:(NSDictionary *)entry {
    NSDictionary *point=entry[@"point"]?:[pane location];
    NSString *edition=pane.book.edition;
    NSString *key=entry[@"id"]?:[NSUUID UUID].UUIDString;
    UIAlertController *editor=[UIAlertController alertControllerWithTitle:RBL(@"Workspace note")
        message:RBL(@"Saved on this device for this rendition only.") preferredStyle:UIAlertControllerStyleAlert];
    [editor addTextFieldWithConfigurationHandler:^(UITextField *field){
        field.placeholder=RBL(@"Write a note or leave blank for a bookmark");
        field.text=entry[@"text"];
    }];
    UITextField *input=editor.textFields.firstObject;
    [editor addAction:[UIAlertAction actionWithTitle:RBL(@"Save") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSUserDefaults *defaults=[NSUserDefaults standardUserDefaults];
        NSMutableDictionary *notes=[[defaults dictionaryForKey:Notes] mutableCopy]?:[NSMutableDictionary dictionary];
        NSString *text=input.text?:@"";
        if(text.length>2000||(!notes[key]&&notes.count>=512)){
            pane.notice.text=RBL(@"Note not saved. Limit of 2,000 characters or 512 workspace notes.");return;
        }
        // Persist only the verified coordinates, never a text snippet that
        // happened to be visible in a search result or the contents picker.
        notes[key]=@{@"id":key,@"edition":edition,@"point":point,@"text":text,@"date":[NSDate date]};
        [defaults setObject:notes forKey:Notes];pane.notice.text=RBL(@"Workspace note saved.");
    }]];
    if(entry)[editor addAction:[UIAlertAction actionWithTitle:RBL(@"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
        NSUserDefaults *defaults=[NSUserDefaults standardUserDefaults];
        NSMutableDictionary *notes=[[defaults dictionaryForKey:Notes] mutableCopy];
        [notes removeObjectForKey:key];[defaults setObject:notes forKey:Notes];
        pane.notice.text=RBL(@"Workspace note deleted.");
    }]];
    [editor addAction:[UIAlertAction actionWithTitle:RBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:editor animated:YES completion:nil];
}
- (void)notes:(RBBookPane *)pane {
    NSMutableArray *rows=[NSMutableArray arrayWithObject:Row(RBL(@"Add note or bookmark"),pane.book.title,@"add")];
    NSArray *entries=[[[[NSUserDefaults standardUserDefaults] dictionaryForKey:Notes] allValues]
        sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"date" ascending:NO]]];
    for(NSDictionary *entry in entries){
        if(![entry[@"edition"] isEqual:pane.book.edition])continue;
        NSDictionary *point=entry[@"point"];
        NSUInteger index=[point[@"index"] unsignedIntegerValue];
        if(index>=pane.book.spine.count||![point[@"path"] isEqual:pane.book.spine[index][@"path"]])continue;
        NSString *section=[NSString stringWithFormat:@"%lu · %@",(unsigned long)index+1,[point[@"path"] lastPathComponent]];
        [rows addObject:@{@"title":[entry[@"text"] length]?entry[@"text"]:RBL(@"Bookmark"),@"detail":section,@"entry":entry}];
    }
    [self pick:RBL(@"Workspace notes") rows:rows selected:^(NSDictionary *row){
        NSDictionary *entry=row[@"entry"];
        if(!entry){[self annotate:pane entry:nil];return;}
        [self pick:row[@"title"] rows:@[Row(RBL(@"Go to passage"),row[@"detail"],@"open"),Row(RBL(@"Edit note"),nil,@"edit")]
            selected:^(NSDictionary *choice){
                if([choice[@"op"] isEqual:@"open"])[pane go:entry[@"point"] notify:YES];
                else [self annotate:pane entry:entry];
            }];
    }];
}
- (void)find:(RBBookPane *)pane {
    NSString *text=pane.page.text;
    UIAlertController *search=[UIAlertController alertControllerWithTitle:RBL(@"Find in this section")
        message:pane.page.path.lastPathComponent preferredStyle:UIAlertControllerStyleAlert];
    [search addTextFieldWithConfigurationHandler:^(UITextField *field){field.placeholder=RBL(@"Search text");}];
    UITextField *input=search.textFields.firstObject;
    [search addAction:[UIAlertAction actionWithTitle:RBL(@"Search") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSString *query=[input.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if(!query.length||query.length>256){pane.notice.text=RBL(@"Enter 1 to 256 characters.");return;}
        NSMutableArray *hits=[NSMutableArray array];
        for(NSUInteger from=0;from<text.length&&hits.count<500;){
            NSRange hit=[text rangeOfString:query options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch
                range:NSMakeRange(from,text.length-from)];
            if(hit.location==NSNotFound||!hit.length)break;
            NSUInteger start=hit.location>48?hit.location-48:0,end=MIN(text.length,NSMaxRange(hit)+48);
            NSRange range=[text rangeOfComposedCharacterSequencesForRange:NSMakeRange(start,end-start)];
            [hits addObject:@{@"title":[text substringWithRange:range],@"index":@(pane.index),
                @"offset":@(hit.location),@"length":@(hit.length)}];
            from=NSMaxRange(hit);
        }
        if(!hits.count){pane.notice.text=RBL(@"No matches in this section.");return;}
        [self pick:hits.count==500?RBL(@"First 500 matches"):RBL(@"Matches") rows:hits
            selected:^(NSDictionary *match){[pane go:match notify:NO];}];
    }]];
    [search addAction:[UIAlertAction actionWithTitle:RBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:search animated:YES completion:nil];
}
- (void)pair {
    NSDictionary *a=[self.a location],*b=[self.b location];if(!a||!b)return;
    NSUserDefaults *defaults=[NSUserDefaults standardUserDefaults];
    NSMutableArray *saved=[[defaults arrayForKey:Pairs] mutableCopy]?:[NSMutableArray array];
    if(saved.count>=256)[saved removeObjectAtIndex:0];
    [saved addObject:@[a,b]];[defaults setObject:saved forKey:Pairs];
    self.a.notice.text=self.b.notice.text=RBL(@"Passages paired.");
}
- (void)jump:(RBBookPane *)source {
    RBBookPane *other=source==self.a?self.b:self.a;if(!other)return;
    NSDictionary *position=source.pending?:[source location];
    NSDictionary *target=nil;
    for(NSArray *pair in [[[NSUserDefaults standardUserDefaults] arrayForKey:Pairs] reverseObjectEnumerator]){
        if(pair.count!=2)continue;
        for(NSUInteger i=0;i<2;i++){
            NSDictionary *from=pair[i],*to=pair[1-i];
            if(![from[@"edition"] isEqual:source.book.edition]||![to[@"edition"] isEqual:other.book.edition]||
               [from[@"index"] unsignedIntegerValue]!=source.index)continue;
            if([from[@"offset"] unsignedIntegerValue]!=[position[@"offset"] unsignedIntegerValue])continue;
            target=to;break;
        }
        if(target)break;
    }
    if(!target&&[source.book.path isEqual:other.book.path]&&![source.book.rootfile isEqual:other.book.rootfile]){
        NSString *path=source.book.spine[source.index][@"path"];
        NSUInteger matches=0;
        for(NSArray *group in source.book.mappings){
            BOOL found=NO;NSDictionary *candidate=nil;NSUInteger count=0;
            for(NSDictionary *point in group){
                NSString *resource=point[@"path"],*fragment=point[@"fragment"];
                if([resource isEqual:path]&&[source.book occurrenceOfPath:path]==source.index){
                    NSNumber *offset=source.page.anchors[fragment];
                    if(!fragment.length||[position[@"fragment"] isEqual:fragment]||
                        (offset&&[offset isEqual:position[@"offset"]]))found=YES;
                }else{
                    NSUInteger index=[other.book occurrenceOfPath:resource];
                    if(index!=NSNotFound){candidate=@{@"index":@(index),@"fragment":fragment};count++;}
                }
            }
            if(found&&count==1){target=candidate;matches++;}
        }
        if(matches!=1)target=nil;
    }
    if(!target){source.notice.text=RBL(@"No unique mapping for this passage. Pair the passages in Parallel.");return;}
    [other go:target notify:NO];self.showSecond=other.secondary;[self resize];
}
@end

#ifdef RB_VALIDATION_MAILBOX
#import "RBWorkspaceChecks.h"
#endif
