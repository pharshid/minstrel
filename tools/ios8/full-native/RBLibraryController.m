#import "RBLibraryController.h"
#import "RBBookDetails.h"
#import "RBArchiveService.h"
#import "RBLibraryCatalog.h"
#import "RBTransferManager.h"
#import "RBPackageInspection.h"
#import "RBReaderStyle.h"
#import <math.h>

static CGFloat RBLibraryCoverWidth(CGFloat rowWidth) {return rowWidth>=500?64:52;}
static NSString *RBLibraryMetadata(NSDictionary *book) {
    NSMutableArray *details=[NSMutableArray array];
    for(NSString *field in @[@"series",@"languages",@"tags"])
        if([book[field] count])[details addObject:[book[field] componentsJoinedByString:@", "]];
    return [details componentsJoinedByString:@" · "];
}
static BOOL RBLibraryRejected(NSDictionary *book) {
    NSInteger status=[book[@"packageStatus"] integerValue];
    return status==RBPackageUnsupported||status==RBPackageCorrupt;
}
static NSString *RBLibraryCompatibility(NSDictionary *book) {
    NSInteger status=[book[@"packageStatus"] integerValue];
    if(status==RBPackageSupported)return @"";
    NSString *label=status==RBPackageUnsupported?@"Unsupported EPUB":status==RBPackageCorrupt?@"Invalid EPUB":@"Compatibility unverified";
    NSString *reason=book[@"packageReason"];
    return reason.length?[NSString stringWithFormat:@"%@ • %@",label,reason]:label;
}
static BOOL RBLibraryHasListening(NSDictionary *book) {
    return [book[@"timedSections"] count]>0||[book[@"listeningProgress"] floatValue]>0;
}
static CGFloat RBLibraryTitleHeight(NSString *text,UIFont *font,CGFloat width) {
    CGRect bounds=[text boundingRectWithSize:CGSizeMake(MAX(1,width),CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingUsesFontLeading attributes:@{NSFontAttributeName:font} context:nil];
    return MIN(ceil(font.lineHeight*2),MAX(ceil(font.lineHeight),ceil(bounds.size.height)));
}
static CGFloat RBLibraryRowHeight(void) {
    // Conservative fallback for estimates; actual rows are measured below.
    return MAX((CGFloat)140,ceil([UIFont preferredFontForTextStyle:UIFontTextStyleHeadline].lineHeight*2)+
        ceil([UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline].lineHeight)+
        ceil([UIFont preferredFontForTextStyle:UIFontTextStyleFootnote].lineHeight)*3+32);
}
static CGFloat RBLibraryHeightForBook(NSDictionary *book,CGFloat rowWidth) {
    CGFloat cover=RBLibraryCoverWidth(rowWidth);
    // Reserve room for either native accessory style. The visible cell then
    // uses its actual content width; a checkmark must not resize the cover.
    CGFloat textWidth=MAX(1,rowWidth-64-(cover+32)-16);
    UIFont *title=[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    CGFloat foot=ceil([UIFont preferredFontForTextStyle:UIFontTextStyleFootnote].lineHeight);
    CGFloat y=10+RBLibraryTitleHeight(book[@"title"]?:@"Untitled book",title,textWidth)+2;
    if([book[@"author"] length])y+=ceil([UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline].lineHeight)+1;
    if(RBLibraryMetadata(book).length)y+=foot+3;
    if(RBLibraryCompatibility(book).length)y+=2*foot+4;
    if([book[@"readingText"] length])y+=foot+6;
    if(RBLibraryHasListening(book))y+=foot+6;
    return ceil(MAX(cover*1.5+24,y+12));
}
@interface RBLibraryCell : UITableViewCell
@property(nonatomic,strong) UIImageView *coverView;
@property(nonatomic,strong) UILabel *coverPlaceholder,*bookTitle,*author,*metadataLabel,*compatibilityLabel,*readingLabel,*listeningLabel;
@property(nonatomic,strong) UIProgressView *readingBar,*listeningBar;
- (void)showBook:(NSDictionary *)book;
@end
@implementation RBLibraryCell
- (UILabel *)label:(NSString *)style {
    UILabel *label=[UILabel new];label.font=[UIFont preferredFontForTextStyle:style];
    label.textColor=[UIColor darkTextColor];label.backgroundColor=[UIColor clearColor];
    label.isAccessibilityElement=NO;[self.contentView addSubview:label];return label;
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if((self=[super initWithStyle:style reuseIdentifier:identifier])){
        self.coverView=[UIImageView new];self.coverView.contentMode=UIViewContentModeScaleAspectFit;
        self.coverView.backgroundColor=[UIColor colorWithWhite:.94 alpha:1];
        self.coverView.layer.cornerRadius=3;self.coverView.clipsToBounds=YES;
        self.coverView.isAccessibilityElement=NO;[self.contentView addSubview:self.coverView];
        self.coverPlaceholder=[self label:UIFontTextStyleHeadline];self.coverPlaceholder.textAlignment=NSTextAlignmentCenter;
        self.coverPlaceholder.font=[UIFont fontWithName:@"Georgia" size:30]?:[UIFont systemFontOfSize:30];
        self.coverPlaceholder.textColor=RBReaderSecondary(nil);
        self.bookTitle=[self label:UIFontTextStyleHeadline];self.bookTitle.numberOfLines=2;
        self.author=[self label:UIFontTextStyleSubheadline];self.author.textColor=RBReaderSecondary(nil);
        self.metadataLabel=[self label:UIFontTextStyleFootnote];self.metadataLabel.textColor=RBReaderSecondary(nil);
        self.compatibilityLabel=[self label:UIFontTextStyleFootnote];self.compatibilityLabel.numberOfLines=2;
        self.readingLabel=[self label:UIFontTextStyleFootnote];self.listeningLabel=[self label:UIFontTextStyleFootnote];
        self.readingLabel.textColor=RBReaderSecondary(nil);self.listeningLabel.textColor=RBReaderSecondary(nil);
        self.readingBar=[[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        self.listeningBar=[[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        self.readingBar.progressTintColor=RBReaderAccent(nil);
        self.listeningBar.progressTintColor=[UIColor colorWithRed:.16 green:.43 blue:.36 alpha:1];
        for(UIProgressView *bar in @[self.readingBar,self.listeningBar]){
            bar.isAccessibilityElement=NO;bar.trackTintColor=[UIColor colorWithWhite:.91 alpha:1];[self.contentView addSubview:bar];
        }
        self.isAccessibilityElement=YES;
    }return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width=self.contentView.bounds.size.width,coverWidth=RBLibraryCoverWidth(self.bounds.size.width),left=coverWidth+32,right=MAX(0,width-left-16);
    self.coverView.frame=CGRectMake(16,12,coverWidth,coverWidth*1.5);
    self.coverPlaceholder.frame=self.coverView.frame;
    CGFloat y=10,titleHeight=RBLibraryTitleHeight(self.bookTitle.text,self.bookTitle.font,right),foot=ceil(self.readingLabel.font.lineHeight);
    self.bookTitle.frame=CGRectMake(left,y,right,titleHeight);y+=titleHeight+2;
    self.author.frame=self.author.hidden?CGRectZero:CGRectMake(left,y,right,ceil(self.author.font.lineHeight));
    if(!self.author.hidden)y=CGRectGetMaxY(self.author.frame)+1;
    self.metadataLabel.frame=self.metadataLabel.hidden?CGRectZero:CGRectMake(left,y,right,ceil(self.metadataLabel.font.lineHeight));
    if(!self.metadataLabel.hidden)y=CGRectGetMaxY(self.metadataLabel.frame)+3;
    self.compatibilityLabel.frame=self.compatibilityLabel.hidden?CGRectZero:CGRectMake(left,y,right,2*foot);
    if(!self.compatibilityLabel.hidden)y+=2*foot+4;
    self.readingLabel.frame=self.readingLabel.hidden?CGRectZero:CGRectMake(left,y,right,foot);
    self.readingBar.frame=self.readingBar.hidden?CGRectZero:CGRectMake(left,y+foot+1,right,2);
    if(!self.readingLabel.hidden)y+=foot+6;
    self.listeningLabel.frame=self.listeningLabel.hidden?CGRectZero:CGRectMake(left,y,right,foot);
    self.listeningBar.frame=self.listeningBar.hidden?CGRectZero:CGRectMake(left,y+foot+1,right,2);
}
- (void)showBook:(NSDictionary *)book {
    NSData *thumbnail=book[@"cover"];
    self.coverView.image=thumbnail.length?[UIImage imageWithData:thumbnail]:nil;
    self.coverPlaceholder.hidden=self.coverView.image!=nil;
    NSString *title=book[@"title"]?:@"Untitled book";
    self.coverPlaceholder.text=title.length?[[title substringWithRange:[title rangeOfComposedCharacterSequenceAtIndex:0]] uppercaseString]:@"";
    self.bookTitle.text=title;self.author.text=book[@"author"];
    self.author.hidden=!self.author.text.length;
    self.metadataLabel.text=RBLibraryMetadata(book);self.metadataLabel.hidden=!self.metadataLabel.text.length;
    self.readingLabel.text=book[@"readingText"];
    self.compatibilityLabel.text=RBLibraryCompatibility(book);
    self.compatibilityLabel.hidden=!self.compatibilityLabel.text.length;
    self.readingLabel.hidden=!self.readingLabel.text.length;
    self.readingBar.hidden=self.readingLabel.hidden||(book[@"readingKnown"]&&![book[@"readingKnown"] boolValue]);
    self.listeningLabel.text=[book[@"listeningText"] stringByReplacingOccurrencesOfString:@"Timed section" withString:@"Section"];
    self.listeningLabel.hidden=self.listeningBar.hidden=!RBLibraryHasListening(book);
    self.readingBar.progress=[book[@"readingProgress"] floatValue];self.listeningBar.progress=[book[@"listeningProgress"] floatValue];
    self.accessoryType=UITableViewCellAccessoryDetailDisclosureButton;
    self.accessibilityTraits=UIAccessibilityTraitButton|([book[@"selected"] boolValue]?UIAccessibilityTraitSelected:0);
    NSMutableArray *spoken=[NSMutableArray array];
    for(UILabel *label in @[self.bookTitle,self.author,self.metadataLabel,self.compatibilityLabel,self.readingLabel,self.listeningLabel])
        if(!label.hidden&&label.text.length)[spoken addObject:label.text];
    self.accessibilityLabel=[spoken componentsJoinedByString:@". "];
    self.accessibilityHint=RBLibraryRejected(book)?@"Shows why this book cannot be opened":
        [book[@"packageStatus"] integerValue]==RBPackageNeedsInspection?@"Attempts to open this book":@"Opens the book at its saved reading position";
    [self setNeedsLayout];
}
@end

@interface RBLibraryController ()<UISearchBarDelegate>
@property(nonatomic,copy) RBLibraryLoader loader;
@property(nonatomic,copy) void(^selection)(NSDictionary *);
@property(nonatomic,strong) NSArray *records;
@property(nonatomic,readwrite) NSArray *visibleRows;
@property(nonatomic,strong) UISearchBar *search;
@property(nonatomic,strong) UISegmentedControl *sortControl,*scopeControl;
@property(nonatomic) BOOL searchEditing;
@property(nonatomic,strong) UILabel *status;
@property(nonatomic,strong) UIView *headerView,*footerView;
@property(nonatomic,strong) UIBarButtonItem *refreshItem,*sourcesItem,*storytellerItem;
@property(nonatomic) BOOL loading,refreshAgain,appeared;
@property(nonatomic) CGFloat measuredWidth;
@property(nonatomic,strong) NSDictionary *statistics;
@property(nonatomic,strong) NSError *loadError;
@end
@implementation RBLibraryController
@synthesize storytellerRequested=_storytellerRequested;
- (instancetype)initWithLoader:(RBLibraryLoader)loader selection:(void(^)(NSDictionary *))selection {
    if((self=[super initWithStyle:UITableViewStylePlain])){
        self.title=@"Library";self.loader=loader;self.selection=selection;
        self.records=@[];self.visibleRows=@[];self.sortMode=@"recent";
    }return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];RBStyleTableView(self.tableView);RBStyleNavigationController(self.navigationController);
#ifndef RB_IOS6
    self.tableView.keyboardDismissMode=UIScrollViewKeyboardDismissModeOnDrag;
#endif
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
    self.refreshItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refreshCatalog)];
    self.refreshItem.accessibilityLabel=@"Refresh library";
    self.sourcesItem=[[UIBarButtonItem alloc] initWithTitle:@"Sources" style:UIBarButtonItemStylePlain target:self action:@selector(openSources:)];
    self.sourcesItem.accessibilityHint=@"Audiobooks, comics and online catalogs";
    self.storytellerItem=[[UIBarButtonItem alloc] initWithTitle:@"Storyteller" style:UIBarButtonItemStylePlain target:self action:@selector(openStoryteller)];
    self.storytellerItem.accessibilityLabel=@"Storyteller library";
    self.storytellerItem.accessibilityHint=@"Read online or download for offline use";
    self.storytellerItem.accessibilityIdentifier=@"library-storyteller";
    [self updateLibraryButtons];
    self.tableView.rowHeight=RBLibraryRowHeight();
    self.headerView=[[UIView alloc] initWithFrame:CGRectMake(0,0,self.tableView.bounds.size.width,104)];
    self.headerView.backgroundColor=self.tableView.backgroundColor;
    self.search=[UISearchBar new];self.search.placeholder=@"Title, author, series or tag";self.search.delegate=self;
#ifndef RB_IOS6
    self.search.searchBarStyle=UISearchBarStyleMinimal;
#endif
    // iOS 8 can draw its internal scope row over the search field even when hidden.
    // Keep the search bar plain and give scopes their own full-size row.
    self.search.accessibilityLabel=@"Search library";self.search.accessibilityIdentifier=@"library-search";
    self.scopeControl=[[UISegmentedControl alloc] initWithItems:@[@"All",@"Tag",@"Language",@"Series"]];
    self.scopeControl.selectedSegmentIndex=0;self.scopeControl.hidden=YES;
    self.scopeControl.accessibilityLabel=@"Search in";self.scopeControl.accessibilityIdentifier=@"library-search-scopes";
    self.scopeControl.tintColor=RBReaderAccent(nil);
    [self.scopeControl addTarget:self action:@selector(scopeChanged:) forControlEvents:UIControlEventValueChanged];
    self.sortControl=[[UISegmentedControl alloc] initWithItems:@[@"Recent",@"Title",@"Author",@"Series"]];
    self.sortControl.accessibilityLabel=@"Sort library";self.sortControl.accessibilityIdentifier=@"library-sort";self.sortControl.tintColor=RBReaderAccent(nil);
    [self.sortControl addTarget:self action:@selector(sortChanged:) forControlEvents:UIControlEventValueChanged];
    self.status=[UILabel new];self.status.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    self.status.textColor=RBReaderSecondary(nil);self.status.numberOfLines=0;self.status.textAlignment=NSTextAlignmentCenter;
    self.footerView=[UIView new];[self.footerView addSubview:self.status];self.tableView.tableFooterView=self.footerView;
    for(UIView *v in @[self.search,self.scopeControl,self.sortControl])[self.headerView addSubview:v];
    self.tableView.tableHeaderView=self.headerView;
    self.refreshControl=[UIRefreshControl new];[self.refreshControl addTarget:self action:@selector(refreshCatalog) forControlEvents:UIControlEventValueChanged];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(typeSizeChanged:) name:UIContentSizeCategoryDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(typeSizeChanged:) name:UIAccessibilityBoldTextStatusDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(editionSaved:) name:RBTransferSavedNotification object:[RBTransferManager sharedManager]];
    [self updateSortControl];[self refreshCatalog];
}
- (void)dealloc {[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (void)editionSaved:(NSNotification *)note {
    // When another panel is on top, viewWillAppear will scan on return.
    // Avoid reloading the library for progress, pauses or queue changes.
    if(self.appeared&&self.navigationController.topViewController==self&&
       !self.isBeingDismissed&&!self.navigationController.isBeingDismissed)[self refreshCatalog];
}
- (void)updateLibraryButtons {
    if(!self.sourcesItem||!self.refreshItem||!self.storytellerItem)return;
    self.navigationItem.rightBarButtonItems=self.storytellerRequested?
        @[self.sourcesItem,self.storytellerItem,self.refreshItem]:@[self.sourcesItem,self.refreshItem];
}
- (void)setStorytellerRequested:(void (^)(void))action {
    _storytellerRequested=[action copy];
    if(self.isViewLoaded)[self updateLibraryButtons];
}
- (void)openStoryteller {if(self.storytellerRequested)self.storytellerRequested();}
- (void)typeSizeChanged:(NSNotification *)note {
    self.tableView.rowHeight=RBLibraryRowHeight();self.status.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    [self.tableView reloadData];[self.view setNeedsLayout];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];if(self.appeared)[self refreshCatalog];self.appeared=YES;
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];CGFloat w=self.tableView.bounds.size.width;
    if(fabs(w-self.measuredWidth)>.5){self.measuredWidth=w;[self.tableView reloadData];}
    CGFloat scopeHeight=self.scopeControl.hidden?0:52,headerHeight=104+scopeHeight;
    self.search.frame=CGRectMake(0,0,w,48);
    self.scopeControl.frame=CGRectMake(16,52,MAX(0,w-32),44);
    self.sortControl.frame=CGRectMake(16,52+scopeHeight,MAX(0,w-32),44);
    if(fabs(self.headerView.frame.size.height-headerHeight)>.5||fabs(self.headerView.frame.size.width-w)>.5){
        self.headerView.frame=CGRectMake(0,0,w,headerHeight);self.tableView.tableHeaderView=self.headerView;
    }
    CGFloat textWidth=MAX(1,w-40),height=ceil([self.status sizeThatFits:CGSizeMake(textWidth,CGFLOAT_MAX)].height);
    self.status.frame=CGRectMake(20,14,textWidth,height);CGFloat footerHeight=height+28;
    if(fabs(self.footerView.frame.size.height-footerHeight)>.5||fabs(self.footerView.frame.size.width-w)>.5){
        self.footerView.frame=CGRectMake(0,0,w,footerHeight);self.tableView.tableFooterView=self.footerView;
    }
}
- (void)close {[self dismissViewControllerAnimated:YES completion:nil];}
- (void)openSources:(UIBarButtonItem *)sender {if(self.sourcesRequested)self.sourcesRequested(sender);}
- (void)updateSortControl {self.sortControl.selectedSegmentIndex=[self.sortMode isEqual:@"title"]?1:[self.sortMode isEqual:@"author"]?2:[self.sortMode isEqual:@"series"]?3:0;}
- (void)setSortMode:(NSString *)mode {
    _sortMode=[@[@"recent",@"title",@"author",@"series"] containsObject:mode?:@""]?[mode copy]:@"recent";
    // Sorting is configured before the library actions. Asking for self.view
    // here used to load the table early and miss the Storyteller button.
    if(!self.isViewLoaded)return;
    [self updateSortControl];[self updateRows];
}
- (void)sortChanged:(UISegmentedControl *)sender {self.sortMode=@[@"recent",@"title",@"author",@"series"][MAX(0,MIN(3,sender.selectedSegmentIndex))];if(self.sortModeChanged)self.sortModeChanged(self.sortMode);}
- (void)updateSearchScopeVisibility {
    self.scopeControl.hidden=!self.searchEditing&&self.search.text.length==0&&self.scopeControl.selectedSegmentIndex==0;
    [self.view setNeedsLayout];
}
- (void)scopeChanged:(UISegmentedControl *)sender {[self searchBar:self.search selectedScopeButtonIndexDidChange:sender.selectedSegmentIndex];}
- (void)searchBarTextDidBeginEditing:(UISearchBar *)bar {self.searchEditing=YES;[self updateSearchScopeVisibility];}
- (void)searchBarTextDidEndEditing:(UISearchBar *)bar {self.searchEditing=NO;[self updateSearchScopeVisibility];}
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {[self updateRows];}
- (void)searchBar:(UISearchBar *)bar selectedScopeButtonIndexDidChange:(NSInteger)index {
    self.scopeControl.selectedSegmentIndex=MAX(0,MIN(3,index));[self updateRows];
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {[bar resignFirstResponder];}
- (void)updateRows {
    [self updateSearchScopeVisibility];
    NSArray *fields=@[@"",@"tags",@"languages",@"series"];NSInteger index=self.scopeControl.selectedSegmentIndex;
    self.visibleRows=RBCatalogSearch(self.records?:@[],self.sortMode,self.search.text,index>=0&&index<(NSInteger)fields.count?fields[index]:nil);
    if(self.loading)self.status.text=@"Updating library…";
    else if(self.loadError)self.status.text=[NSString stringWithFormat:@"Could not refresh the library. %@\nPull down to try again.",self.loadError.localizedDescription];
    else if(!self.records.count)self.status.text=@"No books yet\nAdd an EPUB from Sources, or copy it to Minstrel’s Documents.";
    else if(!self.visibleRows.count)self.status.text=@"No matching books\nTry a different search or choose All.";
    else if(self.visibleRows.count==self.records.count)self.status.text=[NSString stringWithFormat:@"%lu %@",(unsigned long)self.records.count,self.records.count==1?@"book":@"books"];
    else self.status.text=[NSString stringWithFormat:@"%lu of %lu books",(unsigned long)self.visibleRows.count,(unsigned long)self.records.count];
    [self.tableView reloadData];[self.view setNeedsLayout];
}
- (void)refreshCatalog {
    if(!self.loader)return;
    if(self.loading){self.refreshAgain=YES;return;}
    self.loading=YES;self.loadError=nil;[self updateRows];self.refreshItem.enabled=NO;
    __weak RBLibraryController *weakSelf=self;
    self.loader(^(NSArray *rows,NSDictionary *statistics,NSError *error){
        RBLibraryController *controller=weakSelf;if(!controller)return;
        controller.loading=NO;controller.loadError=error;controller.statistics=statistics;
        if(rows)controller.records=rows;
        [controller.refreshControl endRefreshing];controller.refreshItem.enabled=YES;[controller updateRows];
        if(controller.refreshAgain){controller.refreshAgain=NO;[controller refreshCatalog];}
    });
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return self.visibleRows.count;}
- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if(indexPath.row<0||(NSUInteger)indexPath.row>=self.visibleRows.count)return RBLibraryRowHeight();
    return RBLibraryHeightForBook(self.visibleRows[indexPath.row],table.bounds.size.width);
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    RBLibraryCell *cell=[table dequeueReusableCellWithIdentifier:@"book"];
    if(!cell)cell=[[RBLibraryCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"book"];
    cell.bookTitle.font=[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];cell.author.font=[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    for(UILabel *label in @[cell.metadataLabel,cell.compatibilityLabel,cell.readingLabel,cell.listeningLabel])label.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    [cell showBook:self.visibleRows[indexPath.row]];return cell;
}
- (void)tableView:(UITableView *)table accessoryButtonTappedForRowWithIndexPath:(NSIndexPath *)indexPath {
    if((NSUInteger)indexPath.row>=self.visibleRows.count)return;
    NSDictionary *book=self.visibleRows[indexPath.row];__weak RBLibraryController *weak=self;
    RBBookDetails *details=[[RBBookDetails alloc] initWithRow:book warning:RBLibraryCompatibility(book) open:^(NSDictionary *target){
        RBLibraryController *list=weak;if(!list)return;
        if(RBLibraryRejected(book)){
            list.navigationController.topViewController.navigationItem.prompt=RBLibraryCompatibility(book);return;
        }
        if(![book[@"identity"] isEqual:RBPublicationFileIdentity(book[@"path"])]){
            list.navigationController.topViewController.navigationItem.prompt=@"Book changed. Refresh Library.";return;
        }
        NSMutableDictionary *selection=[book mutableCopy];selection[@"target"]=target;
        void(^open)(NSDictionary *)=list.selection;
        [list dismissViewControllerAnimated:YES completion:^{if(open)open(selection);}];
    }];
    [self.navigationController pushViewController:details animated:YES];
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if(indexPath.row<0||(NSUInteger)indexPath.row>=self.visibleRows.count)return;
    NSDictionary *row=self.visibleRows[indexPath.row];void(^selection)(NSDictionary *)=self.selection;
    if(RBLibraryRejected(row)){
        [table deselectRowAtIndexPath:indexPath animated:YES];
        UIAlertController *alert=[UIAlertController alertControllerWithTitle:row[@"title"] message:RBLibraryCompatibility(row) preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    [self dismissViewControllerAnimated:YES completion:^{if(selection)selection(row);}];
}
@end
