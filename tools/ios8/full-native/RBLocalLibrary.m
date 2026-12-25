#import "RBLocalLibrary.h"
#import <sys/stat.h>
#import "RBArchiveService.h"
#import "RBBookIdentity.h"
#import "RBRemotePublication.h"
#import "RBStorytellerPosition.h"
#import "RBStorytellerAcquisition.h"
#import "RBReaderStyle.h"
#import <math.h>
@implementation RBLocalLibrary
#ifdef RB_VALIDATION_MAILBOX
// The app delegate selects a mode before launching its reader. Library scans
// also run on worker queues, so each scan takes one synchronized snapshot.
static BOOL RBUsesValidationReference;
+ (void)setUsesValidationReference:(BOOL)enabled {
    BOOL isolated=[[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"];
    @synchronized(self){RBUsesValidationReference=enabled&&isolated;}
}
+ (BOOL)usesValidationReference {
    @synchronized(self){return RBUsesValidationReference;}
}
#endif
+ (NSString *)legacyBookPath {
#ifdef RB_VALIDATION_MAILBOX
    if([self usesValidationReference]){
        NSString *documents=[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject];
        return [documents stringByAppendingPathComponent:@"Minstrel-reference-fixture.epub"];
    }
#endif
    return @"/var/mobile/Media/Downloads/Moby-Dick (Frank Muller, read-along).epub";
}
+ (NSArray *)books {
    NSString *documents=[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject];
    NSArray *roots=@[@"/var/mobile/Media/Downloads",documents];
#ifdef RB_VALIDATION_MAILBOX
    BOOL fixtures=[self usesValidationReference];
    if(fixtures)roots=@[documents];
#endif
    NSMutableArray *books=[NSMutableArray array];
    for(NSString *root in roots){
        NSArray *names=[[[NSFileManager defaultManager] contentsOfDirectoryAtPath:root error:nil] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
        for(NSString *name in names){
            if(books.count>=500)break;
#ifdef RB_VALIDATION_MAILBOX
            if(fixtures&&![name hasPrefix:@"Minstrel-"])continue;
#endif
            if(![name.pathExtension.lowercaseString isEqual:@"epub"]||[name hasPrefix:@"."])continue;
            NSString *path=[root stringByAppendingPathComponent:name];
            struct stat st;
            if(lstat(path.fileSystemRepresentation,&st)!=0||!S_ISREG(st.st_mode)||st.st_size<=0)continue;
            NSString *identity=RBPublicationFileIdentity(path);if(!identity)continue;
            [books addObject:@{@"title":name.stringByDeletingPathExtension,@"detail":[NSString stringWithFormat:@"%@ • %@",[root isEqual:documents]?@"App Documents":@"Downloads",[NSByteCountFormatter stringFromByteCount:st.st_size countStyle:NSByteCountFormatterCountStyleFile]],@"path":path,@"identity":identity,@"bytes":@(st.st_size)}];
        }
    }
    return books;
}
// Metadata for local reading only. A mapping never authorizes a network
// request or substitutes for the full-file digest used by Storyteller sync.
// Use the existing remount-stable identity. A path or matching title alone
// cannot attach a different book to the reader's notes and bookmarks.
static NSString *RBLocalKey(NSString *path,NSString *identity){
    if(!path.length||!identity.length)return nil;
    return RBStableBookKey([([path isEqual:[RBLocalLibrary legacyBookPath]]?@"Moby-Dick|renderer-v1|":@"publication|renderer-v1|") stringByAppendingString:identity]);
}
static BOOL RBIsOnlineKey(NSString *key){
    return [key isKindOfClass:NSString.class]&&key.length==71&&[key hasPrefix:@"online|"]&&
        [[key substringFromIndex:7] rangeOfCharacterFromSet:
            [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet]].location==NSNotFound;
}
static NSString *RBReadingLink(NSString *local){
    return [@"RBVerifiedReadAlong.v1." stringByAppendingString:local];
}
+ (NSString *)readingKeyForPath:(NSString *)path identity:(NSString *)identity {
    NSString *local=RBLocalKey(path,identity);
    if(![local hasPrefix:@"publication|renderer-v1|v2:"])return local;
    NSString *linked=[NSUserDefaults.standardUserDefaults objectForKey:RBReadingLink(local)];
    return RBIsOnlineKey(linked)?linked:local;
}
+ (NSString *)verifiedOnlineKeyForPath:(NSString *)path identity:(NSString *)identity {
    NSString *local=RBLocalKey(path,identity);
    if(![local hasPrefix:@"publication|renderer-v1|v2:"])return nil;
    NSUserDefaults *settings=NSUserDefaults.standardUserDefaults;
    NSString *key=[settings objectForKey:RBReadingLink(local)];
    if(!key)key=[settings objectForKey:[@"RBHistoricalReadAlong.v1." stringByAppendingString:local]];
    return RBIsOnlineKey(key)?key:nil;
}
+ (BOOL)verifyHistoricalPath:(NSString *)path identity:(NSString *)identity binding:(NSDictionary *)binding
                 cancelled:(BOOL(^)(void))cancelled {
    // Older versions kept a receipt by filename only. Verify it once on a
    // worker while browsing. Never replace an existing user's study key.
    NSString *docs=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    if(NSThread.isMainThread||![path.stringByDeletingLastPathComponent isEqual:docs]||
       ![identity isEqual:RBPublicationFileIdentity(path)])return NO;
    NSString *local=RBLocalKey(path,identity);
    if(![local hasPrefix:@"publication|renderer-v1|v2:"])return NO;
    NSString *key=[RBRemotePublication readingKeyForBinding:binding];
    if(!RBIsOnlineKey(key))return NO;
    NSString *known=[self verifiedOnlineKeyForPath:path identity:identity];
    if(known)return [known isEqual:key];
    RBStorytellerEdition *proof=[RBStorytellerEdition verifyLocalPath:path metadata:binding cancelled:cancelled];
    if(!proof||(cancelled&&cancelled())||![identity isEqual:RBPublicationFileIdentity(path)]||
       ![proof matchesLocalFileAndMetadata:RBSTLoadAcquiredBinding(RBSTBindingDirectory(),path.lastPathComponent)])return NO;
    @synchronized(self){
        known=[self verifiedOnlineKeyForPath:path identity:identity];
        if(known)return [known isEqual:key];
        [NSUserDefaults.standardUserDefaults setObject:key forKey:[@"RBHistoricalReadAlong.v1." stringByAppendingString:local]];
        return [[self verifiedOnlineKeyForPath:path identity:identity] isEqual:key];
    }
}
+ (BOOL)linkPublishedFile:(NSString *)path identity:(NSString *)identity toReadingKey:(NSString *)key {
    NSString *docs=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    if(![path.stringByDeletingLastPathComponent isEqual:docs]||!RBIsOnlineKey(key)||
       ![identity isEqual:RBPublicationFileIdentity(path)])return NO;
    NSString *local=RBLocalKey(path,identity);
    if(![local hasPrefix:@"publication|renderer-v1|v2:"])return NO;
    NSString *field=RBReadingLink(local);
    NSUserDefaults *settings=NSUserDefaults.standardUserDefaults;
    @synchronized(self){
        id prior=[settings objectForKey:field];
        if(prior)return [prior isEqual:key];
        if([settings objectForKey:[@"RBHistoricalReadAlong.v1." stringByAppendingString:local]])return NO;
        [settings setObject:key forKey:field];
        return [[settings objectForKey:field] isEqual:key];
    }
}
+ (BOOL)containsPath:(NSString *)path {
    if(!path.length)return NO;
    for(NSDictionary *entry in [self books])if([entry[@"path"] isEqual:path])return YES;
    return NO;
}
+ (NSString *)currentPathForSavedPath:(NSString *)path {
    if(![path isKindOfClass:[NSString class]]||!path.length)return nil;
    if([self containsPath:path])return path;
    NSString *documents=[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject];
    NSString *home=documents.stringByDeletingLastPathComponent,*folder=path.stringByDeletingLastPathComponent;
    NSString *container=folder.stringByDeletingLastPathComponent;
    // Accept only the Documents folder of a sibling container, whose name is a
    // UUID. A book deleted from this container must not resolve to another.
    if(![folder.lastPathComponent isEqual:documents.lastPathComponent]||[container isEqual:home]||
       ![container.stringByDeletingLastPathComponent isEqual:home.stringByDeletingLastPathComponent]||
       ![[NSUUID alloc] initWithUUIDString:container.lastPathComponent])return nil;
    NSString *moved=[documents stringByAppendingPathComponent:path.lastPathComponent];
    return [self containsPath:moved]?moved:nil;
}
@end

static CGFloat RBMenuTextHeight(NSString *text,UIFont *font,CGFloat width) {
    if(!text.length)return 0;
    CGRect rect=[text boundingRectWithSize:CGSizeMake(MAX(1,width),CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingUsesFontLeading
        attributes:@{NSFontAttributeName:font} context:nil];
    return MAX(ceil(font.lineHeight),ceil(rect.size.height));
}

// One text column for all rows, even when some entries have no icon.
// Measure and lay out the same width so iOS 8 subtitle cells do not
// truncate a wrapped title or vertically overlap a detail line.
@interface RBSelectionCell : UITableViewCell
@property(nonatomic) BOOL reserveIcon;
@property(nonatomic) CGFloat measuredTextWidth;
@end
@implementation RBSelectionCell
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds=self.contentView.bounds;
    CGFloat left=self.reserveIcon?56:20;
    CGFloat width=MAX(1,MIN(self.measuredTextWidth,CGRectGetWidth(bounds)-left-20));
    CGFloat titleHeight=RBMenuTextHeight(self.textLabel.text,self.textLabel.font,width);
    CGFloat detailHeight=RBMenuTextHeight(self.detailTextLabel.text,self.detailTextLabel.font,width);
    CGFloat gap=detailHeight?4:0;
    CGFloat y=MAX(0,floor((CGRectGetHeight(bounds)-titleHeight-detailHeight-gap)/2));
    self.textLabel.frame=CGRectMake(left,y,width,titleHeight);
    self.detailTextLabel.frame=CGRectMake(left,y+titleHeight+gap,width,detailHeight);
    self.detailTextLabel.hidden=detailHeight==0;
    self.imageView.frame=CGRectMake(20,floor((CGRectGetHeight(bounds)-24)/2),24,24);
    self.imageView.contentMode=UIViewContentModeCenter;
    self.imageView.hidden=!self.imageView.image;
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
@property(nonatomic) BOOL reserveIcon;
@end
@implementation RBSelectionController
- (instancetype)initWithTitle:(NSString *)title entries:(NSArray *)entries selection:(void(^)(NSDictionary *))selection {
    if((self=[super initWithStyle:UITableViewStylePlain])){
        self.title=title;self.entries=[entries copy]?:@[];self.filtered=self.entries;self.selection=selection;
        for(NSDictionary *entry in self.entries)if([entry[@"icon"] length]){self.reserveIcon=YES;break;}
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
        self.searchBar.accessibilityLabel=self.searchBar.placeholder;
#ifndef RB_IOS6
    self.searchBar.searchBarStyle=UISearchBarStyleMinimal;
#endif
        self.searchBar.autocorrectionType=UITextAutocorrectionTypeNo;self.searchBar.delegate=self;
        self.tableView.tableHeaderView=self.searchBar;
    }
#ifndef RB_IOS6
    self.tableView.keyboardDismissMode=UIScrollViewKeyboardDismissModeOnDrag;
#endif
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
- (CGFloat)textWidthForEntry:(NSDictionary *)entry table:(UITableView *)table {
    BOOL accessory=[entry[@"selected"] boolValue]||[entry[@"disclosure"] boolValue];
    return MAX(1,table.bounds.size.width-40-(self.reserveIcon?36:0)-(accessory?44:0));
}
- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *entry=self.filtered[indexPath.row];
    CGFloat width=[self textWidthForEntry:entry table:table];
    UIFont *body=[UIFont preferredFontForTextStyle:UIFontTextStyleBody],*detail=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    CGFloat titleHeight=RBMenuTextHeight(entry[@"title"],body,width),detailHeight=RBMenuTextHeight(entry[@"detail"],detail,width);
    return MAX(52,titleHeight+detailHeight+(detailHeight?4:0)+24);
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    RBSelectionCell *cell=(RBSelectionCell *)[table dequeueReusableCellWithIdentifier:@"entry"];
    if(!cell)cell=[[RBSelectionCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"entry"];
    RBStyleCell(cell);NSDictionary *entry=self.filtered[indexPath.row];BOOL selected=[entry[@"selected"] boolValue],enabled=!entry[@"enabled"]||[entry[@"enabled"] boolValue];
    cell.reserveIcon=self.reserveIcon;cell.measuredTextWidth=[self textWidthForEntry:entry table:table];
    cell.textLabel.text=entry[@"title"];cell.detailTextLabel.text=entry[@"detail"];cell.textLabel.numberOfLines=0;cell.detailTextLabel.numberOfLines=0;
    cell.textLabel.lineBreakMode=NSLineBreakByWordWrapping;cell.detailTextLabel.lineBreakMode=NSLineBreakByWordWrapping;
    cell.imageView.image=RBReaderIcon(entry[@"icon"],24);cell.imageView.tintColor=RBReaderAccent(nil);
    cell.accessoryType=selected?UITableViewCellAccessoryCheckmark:[entry[@"disclosure"] boolValue]?UITableViewCellAccessoryDisclosureIndicator:UITableViewCellAccessoryNone;
#ifndef RB_IOS6
    cell.separatorInset=UIEdgeInsetsMake(0,self.reserveIcon?56:20,0,20);
#endif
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
