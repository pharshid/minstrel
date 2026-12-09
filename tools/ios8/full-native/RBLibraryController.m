#import "RBLibraryController.h"
#import "RBLibraryCatalog.h"

@interface RBLibraryCell : UITableViewCell
@property(nonatomic,strong) UIImageView *coverView;
@property(nonatomic,strong) UILabel *coverPlaceholder;
@property(nonatomic,strong) UILabel *bookTitle;
@property(nonatomic,strong) UILabel *author;
@property(nonatomic,strong) UILabel *metadataLabel;
@property(nonatomic,strong) UILabel *readingLabel;
@property(nonatomic,strong) UILabel *listeningLabel;
@property(nonatomic,strong) UIProgressView *readingBar;
@property(nonatomic,strong) UIProgressView *listeningBar;
- (void)showBook:(NSDictionary *)book;
@end
@implementation RBLibraryCell
- (UILabel *)label:(CGFloat)size weight:(BOOL)bold {
    UILabel *label=[UILabel new];label.font=bold?[UIFont boldSystemFontOfSize:size]:[UIFont systemFontOfSize:size];
    label.textColor=[UIColor darkTextColor];label.backgroundColor=[UIColor clearColor];
    label.isAccessibilityElement=NO;[self.contentView addSubview:label];return label;
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if((self=[super initWithStyle:style reuseIdentifier:identifier])){
        self.coverView=[UIImageView new];self.coverView.contentMode=UIViewContentModeScaleAspectFit;self.coverView.backgroundColor=[UIColor colorWithWhite:.94 alpha:1];
        self.coverView.isAccessibilityElement=NO;[self.contentView addSubview:self.coverView];
        self.coverPlaceholder=[self label:12 weight:NO];self.coverPlaceholder.numberOfLines=0;self.coverPlaceholder.textAlignment=NSTextAlignmentCenter;
        self.coverPlaceholder.textColor=[UIColor colorWithWhite:.35 alpha:1];
        self.bookTitle=[self label:18 weight:YES];self.bookTitle.numberOfLines=2;
        self.author=[self label:14 weight:NO];self.author.textColor=[UIColor darkGrayColor];
        self.metadataLabel=[self label:12 weight:NO];
        self.readingLabel=[self label:12 weight:NO];self.listeningLabel=[self label:12 weight:NO];
        self.readingBar=[[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        self.listeningBar=[[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        self.readingBar.progressTintColor=[UIColor colorWithRed:.20 green:.39 blue:.70 alpha:1];
        self.listeningBar.progressTintColor=[UIColor colorWithRed:.10 green:.48 blue:.38 alpha:1];
        for(UIProgressView *bar in @[self.readingBar,self.listeningBar]){bar.isAccessibilityElement=NO;[self.contentView addSubview:bar];}
        self.isAccessibilityElement=YES;
    }return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width=self.contentView.bounds.size.width;
    CGFloat coverWidth=82,left=106,right=MAX(0,width-left-12);
    self.coverView.frame=CGRectMake(12,12,coverWidth,123);
    self.coverPlaceholder.frame=CGRectInset(self.coverView.frame,5,4);
    self.bookTitle.frame=CGRectMake(left,8,right,43);
    self.author.frame=CGRectMake(left,53,right,20);
    self.metadataLabel.frame=CGRectMake(left,74,right,17);
    self.readingLabel.frame=CGRectMake(left,95,right,17);
    self.readingBar.frame=CGRectMake(left,115,right,2);
    self.listeningLabel.frame=CGRectMake(left,124,right,17);
    self.listeningBar.frame=CGRectMake(left,144,right,2);
}
- (void)showBook:(NSDictionary *)book {
    NSData *thumbnail=book[@"cover"];
    self.coverView.image=thumbnail.length?[UIImage imageWithData:thumbnail]:nil;
    self.coverPlaceholder.hidden=self.coverView.image!=nil;
    self.coverPlaceholder.text=book[@"coverStatus"]?:@"No cover";
    self.bookTitle.text=book[@"title"];self.author.text=[book[@"author"] length]?book[@"author"]:@"Unknown author";
    NSMutableArray *details=[NSMutableArray array];
    for(NSString *field in @[@"series",@"languages",@"tags"]){
        if([book[field] count])[details addObject:[book[field] componentsJoinedByString:@", "]];
    }
    self.metadataLabel.text=[details componentsJoinedByString:@" • "];
    self.readingLabel.text=book[@"readingText"];self.listeningLabel.text=book[@"listeningText"];
    self.readingBar.progress=[book[@"readingProgress"] floatValue];self.listeningBar.progress=[book[@"listeningProgress"] floatValue];
    self.accessoryType=[book[@"selected"] boolValue]?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;
    self.accessibilityTraits=UIAccessibilityTraitButton|([book[@"selected"] boolValue]?UIAccessibilityTraitSelected:0);
    self.accessibilityLabel=[NSString stringWithFormat:@"%@, %@. %@. %@. %@.",self.bookTitle.text,self.author.text,self.metadataLabel.text,self.readingLabel.text,self.listeningLabel.text];
    self.accessibilityHint=@"Opens the saved book";
    [self setNeedsLayout];
}
@end

@interface RBLibraryController ()<UISearchBarDelegate>
@property(nonatomic,copy) RBLibraryLoader loader;
@property(nonatomic,copy) void(^selection)(NSDictionary *);
@property(nonatomic,strong) NSArray *records;
@property(nonatomic,readwrite) NSArray *visibleRows;
@property(nonatomic,strong) UISearchBar *search;
@property(nonatomic,strong) UISegmentedControl *sortControl;
@property(nonatomic,strong) UILabel *status;
@property(nonatomic,strong) UIView *headerView;
@property(nonatomic) BOOL loading,refreshAgain,appeared;
@property(nonatomic,strong) NSDictionary *statistics;
@property(nonatomic,strong) NSError *loadError;
@end
@implementation RBLibraryController
- (instancetype)initWithLoader:(RBLibraryLoader)loader selection:(void(^)(NSDictionary *))selection {
    if((self=[super initWithStyle:UITableViewStylePlain])){
        self.title=@"Library";self.loader=loader;self.selection=selection;
        self.records=@[];self.visibleRows=@[];self.sortMode=@"recent";
    }return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refreshCatalog)];
    self.navigationItem.rightBarButtonItem.accessibilityLabel=@"Refresh library";
    self.tableView.rowHeight=162;
    self.headerView=[[UIView alloc] initWithFrame:CGRectMake(0,0,self.tableView.bounds.size.width,158)];
    self.headerView.backgroundColor=[UIColor whiteColor];
    self.search=[[UISearchBar alloc] initWithFrame:CGRectZero];self.search.placeholder=@"Search library";self.search.delegate=self;
    self.search.scopeButtonTitles=@[@"All",@"Tag",@"Language",@"Series"];
    self.search.showsScopeBar=YES;
    self.search.accessibilityLabel=@"Search local library";
    self.sortControl=[[UISegmentedControl alloc] initWithItems:@[@"Recent",@"Title",@"Author",@"Series"]];
    self.sortControl.accessibilityLabel=@"Sort library";
    [self.sortControl addTarget:self action:@selector(sortChanged:) forControlEvents:UIControlEventValueChanged];
    self.status=[UILabel new];self.status.font=[UIFont systemFontOfSize:12];self.status.textColor=[UIColor darkGrayColor];self.status.numberOfLines=2;
    self.status.textAlignment=NSTextAlignmentCenter;
    for(UIView *v in @[self.search,self.sortControl,self.status])[self.headerView addSubview:v];
    self.tableView.tableHeaderView=self.headerView;
    self.refreshControl=[UIRefreshControl new];[self.refreshControl addTarget:self action:@selector(refreshCatalog) forControlEvents:UIControlEventValueChanged];
    [self updateSortControl];[self refreshCatalog];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if(self.appeared)[self refreshCatalog];
    self.appeared=YES;
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];CGFloat w=self.tableView.bounds.size.width;
    self.search.frame=CGRectMake(0,0,w,84);self.sortControl.frame=CGRectMake(12,89,MAX(0,w-24),30);
    self.status.frame=CGRectMake(8,121,MAX(0,w-16),35);
}
- (void)close {[self dismissViewControllerAnimated:YES completion:nil];}
- (void)updateSortControl {self.sortControl.selectedSegmentIndex=[self.sortMode isEqual:@"title"]?1:[self.sortMode isEqual:@"author"]?2:[self.sortMode isEqual:@"series"]?3:0;}
- (void)setSortMode:(NSString *)mode {
    _sortMode=[@[@"recent",@"title",@"author",@"series"] containsObject:mode?:@""]?[mode copy]:@"recent";
    [self updateSortControl];[self updateRows];
}
- (void)sortChanged:(UISegmentedControl *)sender {self.sortMode=@[@"recent",@"title",@"author",@"series"][MAX(0,MIN(3,sender.selectedSegmentIndex))];if(self.sortModeChanged)self.sortModeChanged(self.sortMode);}
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {[self updateRows];}
- (void)searchBar:(UISearchBar *)bar selectedScopeButtonIndexDidChange:(NSInteger)index {[self updateRows];}
- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {[bar resignFirstResponder];}
- (void)updateRows {
    NSArray *fields=@[@"",@"tags",@"languages",@"series"];
    NSInteger index=self.search.selectedScopeButtonIndex;
    self.visibleRows=RBCatalogSearch(self.records?:@[],self.sortMode,self.search.text, index>=0 && index<(NSInteger)fields.count?fields[index]:nil);
    if(self.loading)self.status.text=@"Scanning changed books…";
    else if(self.loadError)self.status.text=[NSString stringWithFormat:@"Library unavailable: %@",self.loadError.localizedDescription];
    else if(!self.records.count)self.status.text=@"No local EPUBs in Downloads or Documents.";
    else self.status.text=[NSString stringWithFormat:@"%lu of %lu books • Saved positions\nReading: section position; listening: source time when known",(unsigned long)self.visibleRows.count,(unsigned long)self.records.count];
    [self.tableView reloadData];
}
- (void)refreshCatalog {
    if(!self.loader)return;
    if(self.loading){self.refreshAgain=YES;return;}
    self.loading=YES;self.loadError=nil;[self updateRows];
    self.navigationItem.rightBarButtonItem.enabled=NO;
    __weak RBLibraryController *weakSelf=self;
    self.loader(^(NSArray *rows,NSDictionary *statistics,NSError *error){
        RBLibraryController *controller=weakSelf;if(!controller)return;
        controller.loading=NO;controller.loadError=error;controller.statistics=statistics;
        if(rows)controller.records=rows;
        [controller.refreshControl endRefreshing];controller.navigationItem.rightBarButtonItem.enabled=YES;
        [controller updateRows];
        if(controller.refreshAgain){controller.refreshAgain=NO;[controller refreshCatalog];}
    });
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return self.visibleRows.count;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    RBLibraryCell *cell=[table dequeueReusableCellWithIdentifier:@"book"];
    if(!cell)cell=[[RBLibraryCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"book"];
    [cell showBook:self.visibleRows[indexPath.row]];return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if(indexPath.row>=self.visibleRows.count)return;
    NSDictionary *row=self.visibleRows[indexPath.row];void(^selection)(NSDictionary *)=self.selection;
    [self dismissViewControllerAnimated:YES completion:^{if(selection)selection(row);}];
}
@end
