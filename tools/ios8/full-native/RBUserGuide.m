#import "RBUserGuide.h"
#import "RBReaderStyle.h"
#import "RBLocalization.h"
#import "RBWelcome.h"

// English headings are stable internal destinations. Resolve first, then
// translate paragraphs individually so incomplete packs remain searchable.
static NSDictionary *RBGuideDestinations(void) {
    return @{@"reading":@"Quick reading help", @"audio":@"Read and listen independently",
             @"study":@"Find a passage and keep it", @"appearance":@"Fonts and custom CSS",
             @"progress":@"Reading and listening progress", @"recovery":@"If a book will not open",
             @"language":@"Change the interface language", @"import":@"Open your first book",
             @"assets":@"Book details and illustrations", @"server":@"Backup and restore",
             @"parallel":@"Parallel and facing pages", @"accessibility":@"Reading with VoiceOver"};
}
static NSArray *RBGuideTopics(void) {
    NSString *path=[[NSBundle mainBundle] pathForResource:@"UserGuide" ofType:@"plist"];
    NSArray *source=path?[NSArray arrayWithContentsOfFile:path]:nil;
    NSMutableArray *result=[NSMutableArray arrayWithCapacity:source.count];
    for(NSDictionary *topic in source){
        NSMutableArray *lines=[NSMutableArray array];
        for(NSString *line in [topic[@"text"] componentsSeparatedByString:@"\n"])
            [lines addObject:RBL(line)];
        NSString *body=[lines componentsJoinedByString:@"\n"];
        // Never apply UTF-16 ranges from the original language to a translation.
        [result addObject:@{@"source":topic[@"title"],@"title":RBL(topic[@"title"]),
            @"text":body,@"bold":[body isEqual:topic[@"text"]]?topic[@"bold"]:@[]}];
    }
    return result;
}

static NSRange RBGuideMatch(NSString *text, NSString *query) {
    return query.length ? [text rangeOfString:query options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch]
                        : NSMakeRange(NSNotFound,0);
}

@interface RBGuideTopicController : UIViewController
@property(nonatomic,copy) NSDictionary *topic;
@property(nonatomic,copy) NSString *query;
@property(nonatomic,strong) UITextView *body;
@end

@implementation RBGuideTopicController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=self.topic[@"title"];
    if(self.navigationController.viewControllers.firstObject==self){
        self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(closeHelp)];
        self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:RBL(@"All topics") style:UIBarButtonItemStylePlain target:self action:@selector(allTopics)];
    }
    self.body=[[UITextView alloc] initWithFrame:self.view.bounds];
    self.body.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    self.body.editable=NO;
#if RB_IOS6
    // Read-only text views already support selection. Inset the viewport
    // because this version of UIKit predates text containers.
    self.view.backgroundColor=self.body.backgroundColor;
    self.body.frame=CGRectInset(self.view.bounds,12,12);
#else
    self.body.textContainerInset=UIEdgeInsetsMake(20,18,24,18);
    self.body.selectable=YES;
#endif
    self.body.dataDetectorTypes=UIDataDetectorTypeNone;
    self.body.accessibilityHint=RBL(@"Touch and hold to select and copy guide text.");
    self.body.accessibilityIdentifier=@"guide-topic";
    [self.view addSubview:self.body];
    [self refreshText:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshText:)
        name:UIContentSizeCategoryDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshLanguage:)
        name:RBLocalizationDidChangeNotification object:nil];
}
- (void)refreshLanguage:(NSNotification *)note {
    for(NSDictionary *item in RBGuideTopics())if([item[@"source"] isEqual:self.topic[@"source"]]){
        self.topic=item;self.title=item[@"title"];
        self.navigationItem.leftBarButtonItem.title=RBL(@"All topics");
        self.body.accessibilityHint=RBL(@"Touch and hold to select and copy guide text.");
        [self refreshText:nil];
        break;
    }
}
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}
- (void)closeHelp {[self dismissViewControllerAnimated:YES completion:nil];}
- (void)allTopics {[self.navigationController pushViewController:[RBUserGuideController new] animated:YES];}
- (void)refreshText:(NSNotification *)note {
    UIFont *body=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    UIFont *heading=[UIFont boldSystemFontOfSize:body.pointSize+4];
    UIFont *bold=[UIFont boldSystemFontOfSize:body.pointSize];
    NSMutableParagraphStyle *style=[NSMutableParagraphStyle new];
    style.paragraphSpacing=5;style.alignment=NSTextAlignmentNatural;
    style.lineSpacing=2;
    NSMutableAttributedString *contents=[[NSMutableAttributedString alloc]
        initWithString:[self.title stringByAppendingString:@"\n\n"]
        attributes:@{NSFontAttributeName:heading,NSForegroundColorAttributeName:RBReaderAccent(nil)}];
    NSUInteger offset=contents.length;
    [contents appendAttributedString:[[NSAttributedString alloc] initWithString:self.topic[@"text"]
        attributes:@{NSFontAttributeName:body,NSParagraphStyleAttributeName:style,
                     NSForegroundColorAttributeName:[UIColor colorWithWhite:.13 alpha:1]}]];
    for(NSArray *pair in self.topic[@"bold"]){
        NSUInteger start=[pair[0] unsignedIntegerValue],length=[pair[1] unsignedIntegerValue];
        if(start<=contents.length-offset && length<=contents.length-offset-start)
            [contents addAttribute:NSFontAttributeName value:bold range:NSMakeRange(offset+start,length)];
    }
    NSRange hit=RBGuideMatch(contents.string,self.query);
    if(hit.location!=NSNotFound)
        [contents addAttribute:NSBackgroundColorAttributeName value:RBReaderNarrationHighlight(nil) range:hit];
    NSRange previous=self.body.selectedRange;
    self.body.attributedText=contents;
    if(note && previous.location!=NSNotFound && NSMaxRange(previous)<=contents.length)
        self.body.selectedRange=previous;
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    NSRange hit=RBGuideMatch(self.body.text,self.query);
    if(hit.location!=NSNotFound)[self.body scrollRangeToVisible:hit];
    UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification,self.body);
}
@end

@interface RBUserGuideController () <UISearchBarDelegate>
@property(nonatomic,strong) UISearchBar *search;
@property(nonatomic,copy) NSArray *topics;
@property(nonatomic,copy) NSArray *visibleTopics;
@property(nonatomic,copy) NSString *query;
@end

@implementation RBUserGuideController
+ (UIViewController *)helpForTopic:(NSString *)topic {
    NSString *title=RBGuideDestinations()[topic];
    for(NSDictionary *item in RBGuideTopics())if([item[@"source"] isEqual:title]){
        RBGuideTopicController *detail=[RBGuideTopicController new];detail.topic=item;return detail;
    }
    return [self new];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=RBL(@"User guide");
    RBStyleTableView(self.tableView);
    RBStyleNavigationController(self.navigationController);
    if(self.navigationController.viewControllers.firstObject==self)
        self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc]
            initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(closeGuide)];
    self.search=[[UISearchBar alloc] initWithFrame:CGRectMake(0,0,self.tableView.bounds.size.width,52)];
#if !RB_IOS6
    self.search.searchBarStyle=UISearchBarStyleMinimal;
    self.tableView.keyboardDismissMode=UIScrollViewKeyboardDismissModeOnDrag;
#endif
    self.search.delegate=self;
    self.tableView.tableHeaderView=self.search;
    [self languageChanged:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(languageChanged:)
        name:RBLocalizationDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshTopics:)
        name:UIContentSizeCategoryDidChangeNotification object:nil];
}
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}
- (void)closeGuide {
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)languageChanged:(NSNotification *)note {
    self.title=RBL(@"User guide");self.search.placeholder=RBL(@"Search the guide");
    self.search.accessibilityLabel=self.search.placeholder;
    NSString *language=RBL(@"Language");
    if(![language isEqual:@"Language"])language=[language stringByAppendingString:@" / Language"];
    NSArray *actions=@[@{@"title":language,@"text":RBL(@"Import a translation"),@"route":@"language"},
                       @{@"title":RBL(@"Replay introduction"),@"text":RBL(@"Getting started"),@"route":@"welcome"}];
    self.topics=[actions arrayByAddingObjectsFromArray:RBGuideTopics()];
    [self refreshTopics:note];
}
- (void)refreshTopics:(NSNotification *)note {
    self.query=[self.search.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSMutableArray *results=[NSMutableArray array];
    for(NSDictionary *topic in self.topics){
        if(!self.query.length || RBGuideMatch(topic[@"title"],self.query).location!=NSNotFound ||
           RBGuideMatch(topic[@"text"],self.query).location!=NSNotFound)
            [results addObject:topic];
    }
    self.visibleTopics=results;
    self.tableView.backgroundView=nil;
    if(!results.count){
        UILabel *message=[UILabel new];
        message.numberOfLines=0;message.textAlignment=NSTextAlignmentCenter;
        message.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        message.text=self.topics.count>2?RBL(@"No matching topics.\nTry a shorter word."):RBL(@"The offline guide is unavailable.");
        self.tableView.backgroundView=message;
    }
    [self.tableView reloadData];
}
#if RB_IOS6
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    [self.search resignFirstResponder];
}
#endif
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {
    [self refreshTopics:nil];
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {
    [bar resignFirstResponder];
    NSString *format=RBLPlural(@"%@ topic",@"%@ topics",self.visibleTopics.count);
    NSString *message=[NSString stringWithFormat:format,RBLNumber(@(self.visibleTopics.count))];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,message);
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.visibleTopics.count;
}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)index {
    NSString *title=self.visibleTopics[index.row][@"title"];
    UIFont *font=[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    CGRect rect=[title boundingRectWithSize:CGSizeMake(MAX(1,tableView.bounds.size.width-88),CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingUsesFontLeading
        attributes:@{NSFontAttributeName:font} context:nil];
    return MAX(56,ceil(rect.size.height)+24);
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[tableView dequeueReusableCellWithIdentifier:@"topic"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"topic"];
    RBStyleCell(cell);
    cell.textLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    cell.textLabel.numberOfLines=0;
    cell.textLabel.text=self.visibleTopics[index.row][@"title"];
    cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    cell.accessibilityTraits=UIAccessibilityTraitButton;
    cell.accessibilityLabel=cell.textLabel.text;
    NSString *route=self.visibleTopics[index.row][@"route"];
    cell.textLabel.textAlignment=NSTextAlignmentNatural;
    cell.accessibilityHint=[route isEqual:@"language"]?RBL(@"Choose a language or preview a translation."):
        ([route isEqual:@"welcome"]?RBL(@"Opens the introduction."):RBL(@"Opens this guide topic."));
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)index {
    [self.search resignFirstResponder];
    [tableView deselectRowAtIndexPath:index animated:YES];
    NSString *route=self.visibleTopics[index.row][@"route"];
    if([route isEqual:@"language"]){[self.navigationController pushViewController:[RBLanguageController new] animated:YES];return;}
    if([route isEqual:@"welcome"]){[self.navigationController pushViewController:[RBWelcomeController new] animated:YES];return;}
    RBGuideTopicController *detail=[RBGuideTopicController new];
    detail.topic=self.visibleTopics[index.row];
    detail.query=self.query;
    [self.navigationController pushViewController:detail animated:YES];
}
@end
