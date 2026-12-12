#import "RBBookBackupController.h"
#import "RBStudy.h"
#import "RBLocalLibrary.h"
#import "RBArchiveService.h"
#import "RBOPDSCatalog.h"
#import "RBReaderStyle.h"
#import "RBLocalization.h"
#import <CommonCrypto/CommonDigest.h>
#import <sys/stat.h>
#import <errno.h>
#import <fcntl.h>
#import <unistd.h>

// MTBK0001 | original EPUB bytes | SHA-256 of those bytes (binary).
// No path, URL, credentials or application state is taken from the payload.
// This is an integrity check, not encryption or sender authentication.
static const unsigned char RBBackupMagic[8]={'M','T','B','K','0','0','0','1'};
enum { RBBackupExtra=sizeof(RBBackupMagic)+CC_SHA256_DIGEST_LENGTH };

static BOOL RBExactIO(int fd,void *buffer,size_t bytes,BOOL writing) {
    unsigned char *p=buffer;
    while(bytes){
        ssize_t n=writing?write(fd,p,bytes):read(fd,p,bytes);
        if(n<0&&errno==EINTR)continue;
        if(n<=0)return NO;
        bytes-=(size_t)n;p+=n;
    }
    return YES;
}

static BOOL RBSpaceForCopy(NSString *directory,uint64_t bytes) {
    NSDictionary *stats=[[NSFileManager defaultManager] attributesOfFileSystemForPath:directory error:nil];
    return [stats[NSFileSystemFreeSize] unsignedLongLongValue]>=bytes+RBBackupExtra+64ULL*1024*1024;
}

// With output == -1, verify an already completed file without creating a copy.
static NSData *RBBackupPayload(NSString *path,BOOL archive,int output,NSString *directory) {
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_NONBLOCK);
    if(fd<0)return nil;
    struct stat status;
    uint64_t overhead=archive?RBBackupExtra:0;
    BOOL ok=fstat(fd,&status)==0&&S_ISREG(status.st_mode)&&status.st_size>(int64_t)overhead&&
        (uint64_t)status.st_size-overhead<=RBOPDSDownloadLimit;
    uint64_t left=ok?(uint64_t)status.st_size-overhead:0;
    unsigned char buffer[32768],digest[CC_SHA256_DIGEST_LENGTH];
    if(ok&&output>=0)ok=RBSpaceForCopy(directory,left);
    if(ok&&archive){
        ok=RBExactIO(fd,buffer,sizeof(RBBackupMagic),NO);
        for(unsigned i=0;ok&&i<sizeof(RBBackupMagic);i++)ok=buffer[i]==RBBackupMagic[i];
    }else if(ok&&output>=0){
        for(unsigned i=0;i<sizeof(RBBackupMagic);i++)buffer[i]=RBBackupMagic[i];
        ok=RBExactIO(output,buffer,sizeof(RBBackupMagic),YES);
    }
    CC_SHA256_CTX hash;
    CC_SHA256_Init(&hash);
    uint64_t sinceCheck=0;
    while(ok&&left){
        size_t n=(size_t)MIN((uint64_t)sizeof(buffer),left);
        ok=RBExactIO(fd,buffer,n,NO);
        if(!ok)break;
        CC_SHA256_Update(&hash,buffer,(CC_LONG)n);
        if(output>=0)ok=RBExactIO(output,buffer,n,YES);
        left-=n;sinceCheck+=n;
        if(output>=0&&sinceCheck>=4*1024*1024){
            @autoreleasepool {ok=ok&&RBSpaceForCopy(directory,left);}
            sinceCheck=0;
        }
    }
    CC_SHA256_Final(digest,&hash);
    if(ok&&archive){
        ok=RBExactIO(fd,buffer,sizeof(digest),NO);
        for(unsigned i=0;ok&&i<sizeof(digest);i++)ok=buffer[i]==digest[i];
    }else if(ok&&output>=0)ok=RBExactIO(output,digest,sizeof(digest),YES);
    if(ok)ok=read(fd,buffer,1)==0;
    close(fd);
    return ok?[NSData dataWithBytes:digest length:sizeof(digest)]:nil;
}

static NSString *RBBackupBase(NSString *path) {
    NSString *source=path.lastPathComponent.stringByDeletingPathExtension;
    NSMutableCharacterSet *allowed=[[NSCharacterSet alphanumericCharacterSet] mutableCopy];
    [allowed addCharactersInString:@" -_"];
    NSMutableString *base=[NSMutableString string];
    [source enumerateSubstringsInRange:NSMakeRange(0,source.length) options:NSStringEnumerationByComposedCharacterSequences
                           usingBlock:^(NSString *part,NSRange range,NSRange enclosing,BOOL *stop){
        if([part rangeOfCharacterFromSet:allowed.invertedSet].location==NSNotFound)[base appendString:part];
        else [base appendString:@"-"];
        if(base.length>=56)*stop=YES;
    }];
    NSString *result=[base stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    return result.length&&[result lengthOfBytesUsingEncoding:NSUTF8StringEncoding]<=180?result:@"Minstrel";
}

static NSString *RBWriteBookCopy(NSString *source,NSString *identity,NSString *directory,NSData *restoreDigest,NSString **message) {
    BOOL restore=restoreDigest!=nil;
    if(message)*message=RBL(@"The selected file changed or is unavailable. Select it again.");
    if(!identity||![RBPublicationFileIdentity(source) isEqual:identity])return nil;
    if(!restore&&!RBOPDSValidateDownload(source,RBOPDSEPUB,NULL)){
        if(message)*message=RBL(@"This EPUB could not be verified.");
        return nil;
    }
    if(message)*message=RBL(@"Could not write and verify the copy. Check the file and available storage.");
    NSString *temporary=[directory stringByAppendingPathComponent:[@".mt-copy-" stringByAppendingString:[NSUUID UUID].UUIDString]];
    int fd=open(temporary.fileSystemRepresentation,O_WRONLY|O_EXCL|O_CREAT|O_NOFOLLOW,0600);
    if(fd<0)return nil;
    NSData *digest=RBBackupPayload(source,restore,fd,directory);
    BOOL ok=digest&&(!restore||[digest isEqual:restoreDigest])&&fsync(fd)==0;
    if(close(fd)!=0)ok=NO;
    if(ok)ok=[RBPublicationFileIdentity(source) isEqual:identity]&&[digest isEqual:RBBackupPayload(temporary,!restore,-1,nil)];
    if(ok&&restore&&!RBOPDSValidateDownload(temporary,RBOPDSEPUB,NULL)){
        ok=NO;if(message)*message=RBL(@"This backup does not contain a supported EPUB.");
    }
    if(ok){
        NSString *base=RBBackupBase(source);
        if(restore)base=[base stringByAppendingString:@" - Restored"];
        for(NSUInteger i=1;i<=1000;i++){
            NSString *name=i==1?base:[NSString stringWithFormat:@"%@ (%lu)",base,(unsigned long)i];
            NSString *destination=[directory stringByAppendingPathComponent:[name stringByAppendingPathExtension:restore?@"epub":@"mtbook"]];
            int result=RBOPDSPublish(temporary.fileSystemRepresentation,destination.fileSystemRepresentation);
            if(!result){if(message)*message=nil;return destination;}
            if(result!=EEXIST)break;
        }
    }
    unlink(temporary.fileSystemRepresentation);
    return nil;
}

BOOL RBValidateBookBackup(NSString *fixture) {
    NSString *directory=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    NSFileManager *manager=[NSFileManager defaultManager];
    if(![manager createDirectoryAtPath:directory withIntermediateDirectories:NO attributes:nil error:nil])return NO;
    NSString *archive=RBWriteBookCopy(fixture,RBPublicationFileIdentity(fixture),directory,nil,NULL);
    BOOL ok=archive!=nil;
    if(archive){
        NSData *digest=RBBackupPayload(archive,YES,-1,nil);
        NSString *identity=RBPublicationFileIdentity(archive);
        if(digest){
            NSString *first=RBWriteBookCopy(archive,identity,directory,digest,NULL);
            NSString *second=RBWriteBookCopy(archive,identity,directory,digest,NULL);
            ok=first&&second&&![first isEqual:second]&&[digest isEqual:RBBackupPayload(fixture,NO,-1,nil)]&&
                [digest isEqual:RBBackupPayload(first,NO,-1,nil)]&&[digest isEqual:RBBackupPayload(second,NO,-1,nil)];
            int fd=open(archive.fileSystemRepresentation,O_WRONLY|O_APPEND|O_NOFOLLOW);
            unsigned char byte=0;
            ok=ok&&fd>=0&&RBExactIO(fd,&byte,1,YES);
            if(fd>=0)close(fd);
            ok=ok&&!RBBackupPayload(archive,YES,-1,nil)&&
                !RBWriteBookCopy(archive,RBPublicationFileIdentity(archive),directory,digest,NULL)&&
                [manager contentsOfDirectoryAtPath:directory error:nil].count==3;
        }else ok=NO;
    }
    return [manager removeItemAtPath:directory error:nil]&&ok;
}

static NSString *RBBackupDocuments(void) {
    return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject];
}

static NSArray *RBBookBackups(void) {
    NSFileManager *manager=[NSFileManager defaultManager];
    NSString *directory=RBBackupDocuments();
    NSMutableArray *result=[NSMutableArray array];
    for(NSString *file in [[manager contentsOfDirectoryAtPath:directory error:nil] sortedArrayUsingSelector:@selector(localizedStandardCompare:)]){
        if(![file.pathExtension.lowercaseString isEqual:@"mtbook"]||[file hasPrefix:@"."])continue;
        NSString *path=[directory stringByAppendingPathComponent:file];
        NSDictionary *attrs=[manager attributesOfItemAtPath:path error:nil];
        if(![attrs.fileType isEqual:NSFileTypeRegular])continue;
        NSString *identity=RBPublicationFileIdentity(path);
        if(identity)[result addObject:@{@"title":file,@"path":path,@"identity":identity,
            @"detail":[NSByteCountFormatter stringFromByteCount:attrs.fileSize countStyle:NSByteCountFormatterCountStyleFile]}];
    }
    return result;
}

@implementation RBBookBackupController {
    NSArray *_books,*_backups;
    BOOL _busy;
    NSString *_message;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=RBL(@"Book backups");
    RBStyleTableView(self.tableView);
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refresh)];
    if(self.navigationController.viewControllers.firstObject==self)
        self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    [self refresh];
}

- (void)done {[self dismissViewControllerAnimated:YES completion:nil];}

- (void)status:(NSString *)message busy:(BOOL)busy {
    _busy=busy;_message=message;
    self.navigationItem.rightBarButtonItem.enabled=!busy;
    self.navigationItem.leftBarButtonItem.enabled=!busy;
    self.navigationItem.hidesBackButton=busy;
    [self.tableView reloadData];
    [self.tableView setContentOffset:CGPointZero animated:NO];
    if(message)UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,message);
}

- (void)refresh {
    if(_busy)return;
    [self status:RBL(@"Looking for books…") busy:YES];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
        NSArray *books=[RBLocalLibrary books],*backups=RBBookBackups();
        dispatch_async(dispatch_get_main_queue(),^{
            self->_books=books;self->_backups=backups;
            [self status:nil busy:NO];
        });
    }});
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {return 2;}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section?_books.count:_backups.count;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if(section)return RBL(@"Create a backup from a library EPUB");
    return _message?:RBL(@"Verify, restore or share a backup");
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if(section)return RBL(@"Each backup contains the original EPUB only. Reading positions, notes and imported fonts stay in this app. Allow room for a full copy plus 64 MiB.");
    return RBL(@"Use iTunes File Sharing to copy .mtbook files into or out of Documents. Backups are unencrypted. Only restore trusted files.");
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    RBStyleCell(cell);
    NSDictionary *entry=(index.section?_books:_backups)[index.row];
    cell.textLabel.text=entry[@"title"];cell.textLabel.numberOfLines=2;
    cell.detailTextLabel.text=entry[@"detail"];
    cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    cell.accessibilityTraits|=UIAccessibilityTraitButton;
    return cell;
}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)index {return 86;}

- (void)copyBook:(NSDictionary *)entry restoring:(NSData *)digest {
    if(_busy)return;
    [self status:digest?RBL(@"Restoring and verifying a new copy…"):RBL(@"Creating and verifying backup…") busy:YES];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
        NSString *message=nil;
        NSString *path=RBWriteBookCopy(entry[@"path"],entry[@"identity"],RBBackupDocuments(),digest,&message);
        NSArray *books=[RBLocalLibrary books],*backups=RBBookBackups();
        dispatch_async(dispatch_get_main_queue(),^{
            self->_books=books;self->_backups=backups;
            [self status:path?[NSString stringWithFormat:@"%@ · %@",RBL(@"Saved in Documents"),path.lastPathComponent]:message busy:NO];
            if(path&&digest&&self.restored)self.restored();
        });
    }});
}

- (void)shareBackup:(NSDictionary *)entry {
    if(![RBPublicationFileIdentity(entry[@"path"]) isEqual:entry[@"identity"]]){
        [self status:RBL(@"The backup changed. Refresh and verify it again.") busy:NO];return;
    }
    NSURL *url=[NSURL fileURLWithPath:entry[@"path"]];
    RBStudyShare(self,url);
}

- (void)confirm:(NSDictionary *)entry restoring:(NSData *)digest {
    NSString *info;
    if(digest){
        NSMutableString *hex=[NSMutableString string];
        const unsigned char *bytes=digest.bytes;
        for(NSUInteger i=0;i<digest.length;i++)[hex appendFormat:@"%02x",bytes[i]];
        info=[NSString stringWithFormat:@"%@\n%@\n%@\nSHA-256\n%@",entry[@"title"],entry[@"detail"],
              RBL(@"Checksum verified. Restore creates a new EPUB. Only share books you have permission to share."),hex];
    }else info=[NSString stringWithFormat:@"%@\n%@\n%@",entry[@"title"],entry[@"detail"],RBL(@"Save an unencrypted copy of the EPUB in Documents?")];
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:digest?RBL(@"Backup details"):RBL(@"Create backup") message:info preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:RBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    __weak RBBookBackupController *owner=self;
    [alert addAction:[UIAlertAction actionWithTitle:digest?RBL(@"Restore a copy"):RBL(@"Create backup") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        [owner copyBook:entry restoring:digest];
    }]];
    if(digest)[alert addAction:[UIAlertAction actionWithTitle:RBL(@"Share backup") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        [owner shareBackup:entry];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)index {
    [tableView deselectRowAtIndexPath:index animated:YES];
    if(_busy)return;
    if(index.section){[self confirm:_books[index.row] restoring:nil];return;}
    NSDictionary *entry=_backups[index.row];
    [self status:RBL(@"Verifying backup…") busy:YES];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
        NSData *digest=RBBackupPayload(entry[@"path"],YES,-1,nil);
        BOOL valid=digest&&[RBPublicationFileIdentity(entry[@"path"]) isEqual:entry[@"identity"]];
        dispatch_async(dispatch_get_main_queue(),^{
            [self status:valid?nil:RBL(@"The backup is damaged, unsupported or has changed.") busy:NO];
            if(valid&&self.view.window)[self confirm:entry restoring:digest];
        });
    }});
}
@end
