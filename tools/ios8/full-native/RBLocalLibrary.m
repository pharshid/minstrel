#import "RBLocalLibrary.h"
#import <sys/stat.h>
#import "RBArchiveService.h"
#import "RBBookIdentity.h"
#import "RBReaderStyle.h"
#import <math.h>
@implementation RBLocalLibrary
+ (NSString *)legacyBookPath {
    return @"/var/mobile/Media/Downloads/Moby-Dick (Frank Muller, read-along).epub";
}
+ (NSArray *)books {
    NSArray *roots=@[@"/var/mobile/Media/Downloads",[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject]];
    NSMutableArray *books=[NSMutableArray array];
    for(NSString *root in roots){
        NSArray *names=[[[NSFileManager defaultManager] contentsOfDirectoryAtPath:root error:nil] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
        for(NSString *name in names){
            if(books.count>=500)break;
            if(![name.pathExtension.lowercaseString isEqual:@"epub"]||[name hasPrefix:@"."])continue;
            NSString *path=[root stringByAppendingPathComponent:name];
            struct stat st;
            if(lstat(path.fileSystemRepresentation,&st)!=0||!S_ISREG(st.st_mode)||st.st_size<=0)continue;
            NSString *identity=RBPublicationFileIdentity(path);if(!identity)continue;
            [books addObject:@{@"title":name.stringByDeletingPathExtension,@"detail":[NSString stringWithFormat:@"%@ • %@",[root isEqual:roots.firstObject]?@"Downloads":@"App Documents",[NSByteCountFormatter stringFromByteCount:st.st_size countStyle:NSByteCountFormatterCountStyleFile]],@"path":path,@"identity":identity,@"bytes":@(st.st_size)}];
        }
    }
    return books;
}
+ (NSString *)readingKeyForPath:(NSString *)path identity:(NSString *)identity {
    if(!path.length||!identity.length)return nil;
    return RBStableBookKey([([path isEqual:[self legacyBookPath]]?@"Moby-Dick|renderer-v1|":@"publication|renderer-v1|") stringByAppendingString:identity]);
}
+ (BOOL)containsPath:(NSString *)path {
    if(!path.length)return NO;
    for(NSDictionary *entry in [self books])if([entry[@"path"] isEqual:path])return YES;
    return NO;
}
@end

@interface RBSelectionController ()<UISearchBarDelegate>
@property(nonatomic,strong) NSArray *entries;
@property(nonatomic,strong) NSArray *filtered;
@property(nonatomic,copy) void(^selection)(NSDictionary *);
@property(nonatomic,strong) UISearchBar *searchBar;
@property(nonatomic,strong) UILabel *emptyLabel;
@property(nonatomic,copy) NSString *query;
@property(nonatomic) CGFloat measuredWidth;
@end
@implementation RBSelectionController
- (instancetype)initWithTitle:(NSString *)title entries:(NSArray *)entries selection:(void(^)(NSDictionary *))selection {
    if((self=[super initWithStyle:UITableViewStylePlain])){
        self.title=title;self.entries=[entries copy]?:@[];self.filtered=self.entries;self.selection=selection;
    }return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];RBStyleTableView(self.tableView);RBStyleNavigationController(self.navigationController);
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(cancel)];
    BOOL chapters=[self.title isEqual:@"Contents"],bookmarks=[self.title isEqual:@"Bookmarks"];
    // Search earns its space in chapter/bookmark lists and larger collections.
    if(chapters||bookmarks||self.entries.count>12){
        self.searchBar=[[UISearchBar alloc] initWithFrame:CGRectMake(0,0,self.tableView.bounds.size.width,56)];
        self.searchBar.placeholder=chapters?@"Find a chapter":bookmarks?@"Find a bookmark":@"Search this list";
        self.searchBar.accessibilityLabel=self.searchBar.placeholder;self.searchBar.searchBarStyle=UISearchBarStyleMinimal;
        self.searchBar.autocorrectionType=UITextAutocorrectionTypeNo;self.searchBar.delegate=self;
        self.tableView.tableHeaderView=self.searchBar;
    }
    self.tableView.keyboardDismissMode=UIScrollViewKeyboardDismissModeOnDrag;
    self.emptyLabel=[UILabel new];self.emptyLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.emptyLabel.textColor=RBReaderSecondary(nil);self.emptyLabel.textAlignment=NSTextAlignmentCenter;self.emptyLabel.numberOfLines=0;
    self.emptyLabel.isAccessibilityElement=YES;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(contentSizeChanged:) name:UIContentSizeCategoryDidChangeNotification object:nil];
    [self updateEmptyState];
}
- (void)dealloc {[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (void)contentSizeChanged:(NSNotification *)notification {
    self.emptyLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];[self.tableView reloadData];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];CGFloat width=self.tableView.bounds.size.width;
    if(fabs(width-self.measuredWidth)>0.5){self.measuredWidth=width;[self.tableView reloadData];}
}
- (void)updateEmptyState {
    self.emptyLabel.text=self.query.length?@"No matching items.\nTry another word.":[self.title isEqual:@"Bookmarks"]?@"No bookmarks yet.":[self.title isEqual:@"Contents"]?@"No chapters found.":@"No items yet.";
    self.tableView.backgroundView=self.filtered.count?nil:self.emptyLabel;
}
- (void)cancel {[self dismissViewControllerAnimated:YES completion:nil];}
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {
    self.query=[text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if(!self.query.length)self.filtered=self.entries;
    else{
        NSMutableArray *result=[NSMutableArray array];NSStringCompareOptions options=NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch;
        for(NSDictionary *entry in self.entries){
            if([(entry[@"title"]?:@"") rangeOfString:self.query options:options].location!=NSNotFound||[(entry[@"detail"]?:@"") rangeOfString:self.query options:options].location!=NSNotFound)[result addObject:entry];
        }self.filtered=result;
    }
    [self updateEmptyState];[self.tableView reloadData];
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {[bar resignFirstResponder];}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return self.filtered.count;}
- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *entry=self.filtered[indexPath.row];
    BOOL accessory=[entry[@"selected"] boolValue]||[entry[@"disclosure"] boolValue];
    CGFloat width=MAX(100,table.bounds.size.width-32-(accessory?36:0)-([entry[@"icon"] length]?40:0));
    UIFont *body=[UIFont preferredFontForTextStyle:UIFontTextStyleBody],*detail=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    CGRect titleBounds=[(entry[@"title"]?:@"") boundingRectWithSize:CGSizeMake(width,CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName:body} context:nil];
    CGRect detailBounds=[(entry[@"detail"]?:@"") boundingRectWithSize:CGSizeMake(width,CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName:detail} context:nil];
    return MAX(52,ceil(titleBounds.size.height)+ceil(detailBounds.size.height)+(detailBounds.size.height>0?28:24));
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"entry"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"entry"];
    RBStyleCell(cell);NSDictionary *entry=self.filtered[indexPath.row];BOOL selected=[entry[@"selected"] boolValue],enabled=!entry[@"enabled"]||[entry[@"enabled"] boolValue];
    cell.textLabel.text=entry[@"title"];cell.detailTextLabel.text=entry[@"detail"];cell.textLabel.numberOfLines=0;cell.detailTextLabel.numberOfLines=0;
    cell.imageView.image=RBReaderIcon(entry[@"icon"],24);cell.imageView.tintColor=RBReaderAccent(nil);
    cell.accessoryType=selected?UITableViewCellAccessoryCheckmark:[entry[@"disclosure"] boolValue]?UITableViewCellAccessoryDisclosureIndicator:UITableViewCellAccessoryNone;
    cell.userInteractionEnabled=enabled;cell.selectionStyle=enabled?UITableViewCellSelectionStyleDefault:UITableViewCellSelectionStyleNone;
    cell.textLabel.textColor=enabled?[UIColor colorWithWhite:0.13 alpha:1]:RBReaderSecondary(nil);
    cell.isAccessibilityElement=YES;cell.accessibilityLabel=[entry[@"detail"] length]?[NSString stringWithFormat:@"%@. %@",entry[@"title"]?:@"",entry[@"detail"]]:entry[@"title"];
    cell.accessibilityHint=entry[@"hint"];cell.accessibilityValue=selected?@"Selected":nil;
    cell.accessibilityTraits=UIAccessibilityTraitButton|(selected?UIAccessibilityTraitSelected:0)|(enabled?0:UIAccessibilityTraitNotEnabled);
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if(indexPath.row>=(NSInteger)self.filtered.count)return;
    NSDictionary *entry=self.filtered[indexPath.row];if(entry[@"enabled"]&&![entry[@"enabled"] boolValue])return;
    void(^select)(NSDictionary *)=self.selection;
    [self.view endEditing:YES];[table deselectRowAtIndexPath:indexPath animated:YES];
    [self dismissViewControllerAnimated:YES completion:^{if(select)select(entry);}];
}
@end
