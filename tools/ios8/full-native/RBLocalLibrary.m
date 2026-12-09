#import "RBLocalLibrary.h"
#import <sys/stat.h>
#import "RBArchiveService.h"
#import "RBBookIdentity.h"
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
@end
@implementation RBSelectionController
- (instancetype)initWithTitle:(NSString *)title entries:(NSArray *)entries selection:(void(^)(NSDictionary *))selection {
    if((self=[super initWithStyle:UITableViewStylePlain])){
        self.title=title;self.entries=[entries copy];self.filtered=self.entries;self.selection=selection;
    }return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    UISearchBar *search=[[UISearchBar alloc] initWithFrame:CGRectMake(0,0,self.tableView.bounds.size.width,44)];
    search.placeholder=@"Find";search.delegate=self;self.tableView.tableHeaderView=search;
    self.tableView.rowHeight=60;
}
- (void)cancel {[self dismissViewControllerAnimated:YES completion:nil];}
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {
    if(!text.length)self.filtered=self.entries;
    else{
        NSMutableArray *result=[NSMutableArray array];
        for(NSDictionary *entry in self.entries){
            if([entry[@"title"] rangeOfString:text options:NSCaseInsensitiveSearch].location!=NSNotFound||[(entry[@"detail"]?:@"") rangeOfString:text options:NSCaseInsensitiveSearch].location!=NSNotFound)[result addObject:entry];
        }self.filtered=result;
    }
    [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return self.filtered.count;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"entry"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"entry"];
    NSDictionary *entry=self.filtered[indexPath.row];
    cell.textLabel.text=entry[@"title"];cell.detailTextLabel.text=entry[@"detail"];cell.textLabel.numberOfLines=2;
    cell.accessoryType=[entry[@"selected"] boolValue]?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *entry=self.filtered[indexPath.row];void(^select)(NSDictionary *)=self.selection;
    [self dismissViewControllerAnimated:YES completion:^{if(select)select(entry);}];
}
@end
