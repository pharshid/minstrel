#import "RBPersonalBackup.h"
#import "RBPortableLocation.h"
#import "RBPublicationModel.h"
#import "RBTextAudit.h"
#import "RBArchiveService.h"
#import "RBStudyStore.h"
#import "RBStudyMerge.h"
#import "RBReadingUI.h"
#import "RBReadingStore.h"
#import "RBReadingPositionCoordinator.h"
#import "RBReaderStyle.h"
#import "RBLocalization.h"
#import "RBWebDAV.h"
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>

static NSString *RBBackupDocuments(void) {
    return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
}
static NSData *RBBackupBytes(NSDictionary *snapshot) {
    if(!snapshot||![NSJSONSerialization isValidJSONObject:snapshot])return nil;
    NSData *data=[NSJSONSerialization dataWithJSONObject:snapshot options:0 error:nil];
    return data.length&&data.length<=RBStudyByteLimit?data:nil;
}
static NSData *RBBackupRead(NSString *path) {
    if(!path.length)return nil;
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_NONBLOCK);
    if(fd<0)return nil;
    struct stat s;
    if(fstat(fd,&s)||!S_ISREG(s.st_mode)||s.st_size<=0||s.st_size>RBStudyByteLimit){close(fd);return nil;}
    NSMutableData *data=[NSMutableData dataWithLength:(NSUInteger)s.st_size];
    NSUInteger offset=0;
    while(offset<data.length){
        ssize_t count=read(fd,(unsigned char *)data.mutableBytes+offset,data.length-offset);
        if(count<=0)break;
        offset+=count;
    }
    close(fd);return offset==data.length?data:nil;
}
static BOOL RBBackupString(id s,NSUInteger max) {
    return [s isKindOfClass:[NSString class]]&&[s length]>0&&[s length]<=max;
}
static NSDictionary *RBBackupDecode(NSData *data,NSString *edition) {
    if(!data.length||data.length>RBStudyByteLimit||!edition.length)return nil;
    NSDictionary *record=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if(![record isKindOfClass:[NSDictionary class]]||![record[@"format"] isEqual:@"Minstrel backup"]||
       ![record[@"version"] isEqual:@1]||![edition isEqual:record[@"edition"]]||
       !RBBackupString(record[@"revision"],64)||![[NSUUID alloc] initWithUUIDString:record[@"revision"]]||
       ![record[@"position"] isKindOfClass:[NSDictionary class]]||!RBValidatedReadingPosition(record[@"position"],nil)||
       ![record[@"locators"] isKindOfClass:[NSDictionary class]]||!RBStudyParse(record[@"study"],nil))return nil;
    if(record[@"preferences"]&&![record[@"preferences"] isKindOfClass:[NSDictionary class]])return nil;
    for(NSString *name in @[@"collection",@"deleted"]){
        NSArray *elements=record[name];
        if(![elements isKindOfClass:[NSArray class]]||elements.count>20000)return nil;
        for(id value in elements)if(!RBBackupString(value,4096))return nil;
    }
    return record;
}
static NSString *RBEndpointKey(NSString *edition,NSURL *url,NSString *user) {
    return RBAnnotationFingerprint([NSString stringWithFormat:@"%@\n%@\n%@",edition,url.absoluteString,user?:@""]);
}
static NSString *RBEndpointFile(NSString *scope,NSString *name) {
    if(!scope.length)return nil;
    NSString *root=[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,NSUserDomainMask,YES).firstObject stringByAppendingPathComponent:@"Backup-v1"];
    NSString *dir=[root stringByAppendingPathComponent:scope];
    if(!dir||![[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil])return nil;
    return [dir stringByAppendingPathComponent:name];
}
static BOOL RBWriteRevision(NSString *scope,NSString *name,NSData *data) {
    NSString *path=RBEndpointFile(scope,name);
    return path&&data.length&&[data writeToFile:path options:NSDataWritingAtomic error:nil];
}
static BOOL RBRetainCopy(NSData *data) {
    NSString *name=[NSString stringWithFormat:@"Minstrel-%@.minstrel.json",[NSUUID UUID].UUIDString];
    NSString *path=[RBBackupDocuments() stringByAppendingPathComponent:name];
    return data.length&&path&&[data writeToFile:path options:NSDataWritingWithoutOverwriting error:nil];
}
NSDictionary *RBBackupValidation(void) {
    NSString *edition=RBAnnotationFingerprint(@"synthetic edition");
    NSDictionary *study=@{@"format":@"Minstrel Text study",@"version":@2,@"records":@[]};
    NSDictionary *fixture=@{@"format":@"Minstrel backup",@"version":@1,@"revision":[NSUUID UUID].UUIDString,
        @"position":RBValidatedReadingPosition(@{@"chapter":@"a.xhtml"},nil),@"study":study,@"locators":@{},
        @"edition":edition,@"deleted":@[],@"collection":@[]};
    NSData *bytes=RBBackupBytes(fixture);
    NSURL *url=[NSURL URLWithString:@"https://example.invalid/account/book.json"];
    BOOL isolation=![RBEndpointKey(edition,url,@"a") isEqual:RBEndpointKey(edition,url,@"b")];
    BOOL valid=[RBBackupDecode(bytes,edition) isEqual:fixture]&&!RBBackupDecode(bytes,@"other edition");
    NSMutableDictionary *bad=[fixture mutableCopy];bad[@"position"]=@{@"offset":@-1};
    BOOL rejected=!RBBackupDecode(RBBackupBytes(bad),edition);
    BOOL roundTrip=NO,strict=NO;
#ifdef RB_VALIDATION_MAILBOX
    NSString *path=[[NSBundle mainBundle].resourcePath stringByAppendingPathComponent:@"R1/Minstrel-R1-single.epub"];
    RBTextAudit *publication=[RBTextAudit new];
    if([publication prepareBookAtPath:path error:nil]){
        NSString *chapter=publication.chapterPaths.firstObject;
        RBPublicationModel *model=[[RBPublicationModel modelsAtPath:path error:nil] firstObject];
        NSDictionary *rendered=[publication renderChapter:chapter error:nil];
        NSDictionary *original=RBValidatedReadingPosition(@{@"chapter":chapter,@"textAnchor":@1},nil);
        NSDictionary *places=RBPortableLocations(publication,model,original,rendered);
        NSString *digest=RBEditionDigest(path,publication.publicationIdentity);
        if(places&&digest){
            NSMutableDictionary *actual=[fixture mutableCopy];
            actual[@"edition"]=digest;actual[@"locators"]=places;actual[@"position"]=original;
            NSDictionary *copy=RBBackupDecode(RBBackupBytes(actual),digest);
            NSDictionary *again=RBPortableLocations(publication,model,copy[@"position"],rendered);
            roundTrip=RBEquivalentLocations(again,copy[@"locators"]);
            NSMutableDictionary *shifted=[original mutableCopy];shifted[@"textAnchor"]=@2;
            strict=!RBEquivalentLocations(RBPortableLocations(publication,model,shifted,rendered),copy[@"locators"])&&
                !RBEditionDigest(path,@"other");
        }
    }
#endif
    return @{@"ok":@(valid&&isolation&&rejected&&roundTrip&&strict),@"revision":@(valid),@"isolation":@(isolation),
        @"badAnchor":@(rejected),@"epubRoundTrip":@(roundTrip),@"changedPosition":@(strict)};
}

@interface RBPersonalBackup ()
@property(nonatomic,strong) RBReadingStore *store;
@property(nonatomic,strong) RBTextAudit *publication;
@property(nonatomic,strong) RBPublicationModel *model;
@property(nonatomic,strong) dispatch_queue_t worker;
@property(nonatomic,strong) NSDictionary *position,*options,*locators,*preview,*rendered,*remote;
@property(nonatomic,copy) NSString *book,*edition,*message,*scope,*etag;
@property(nonatomic,strong) NSURL *url;
@property(nonatomic,copy) NSString *username,*password;
@property(nonatomic,strong) NSArray *rows,*files;
@property(nonatomic,strong) RBWebDAV *client;
@property(nonatomic) BOOL busy,includeAppearance,missing;
@property(nonatomic) NSUInteger generation;
@end

@implementation RBPersonalBackup
- (instancetype)initWithStore:(RBReadingStore *)store book:(NSString *)book publication:(RBTextAudit *)publication
                      options:(NSDictionary *)options worker:(dispatch_queue_t)worker position:(NSDictionary *)position {
    if((self=[super initWithStyle:UITableViewStyleGrouped])){
        _store=store;_book=[book copy];_publication=publication;_options=[options copy];_worker=worker;_position=[position copy];
        _client=[RBWebDAV new];
    }
    return self;
}
- (void)dealloc {[_client cancel];}
- (void)done {
    self.generation++;[self.client cancel];self.password=nil;
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)viewDidLoad {
    [super viewDidLoad];RBStyleTableView(self.tableView);self.title=RBL(@"Backup & restore");
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    [self status:RBL(@"Verifying this edition and the saved passages…") busy:YES];
    RBTextAudit *publication=self.publication;NSDictionary *position=self.position,*options=self.options;
    __weak RBPersonalBackup *weak=self;
    dispatch_async(self.worker,^{@autoreleasepool{
        NSString *digest=RBEditionDigest(publication.bookPath,publication.publicationIdentity);
        RBPublicationModel *model=[[RBPublicationModel modelsAtPath:publication.bookPath error:nil] firstObject];
        NSDictionary *previous=publication.renderOptions;publication.renderOptions=options;
        NSDictionary *chapter=[publication renderChapter:position[@"chapter"] error:nil];
        publication.renderOptions=previous;
        NSDictionary *locators=RBPortableLocations(publication,model,position,chapter);
        dispatch_async(dispatch_get_main_queue(),^{
            RBPersonalBackup *s=weak;if(!s)return;
            s.edition=digest;s.model=model;s.locators=locators;
            [s listFiles];
            [s status:digest&&locators?RBL(@"Backups contain this book’s positions, notes, bookmarks, vocabulary and saved image references. No book, fonts or account data are included."):RBL(@"This edition or its saved position could not be verified. Reopen the book and try again.") busy:NO];
        });
    }});
}
- (void)listFiles {
    NSMutableArray *names=[NSMutableArray array];
    for(NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:RBBackupDocuments() error:nil]){
        if([name.lowercaseString hasSuffix:@".minstrel.json"]&&![name hasPrefix:@"."])[names addObject:name];
    }
    self.files=[names sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
}
- (void)status:(NSString *)message busy:(BOOL)busy {
    self.message=message;self.busy=busy;
    NSMutableArray *rows=[NSMutableArray arrayWithObject:@[@"status",message?:@"",self.publication.bookTitle?:@""]];
    if(!busy&&self.edition&&self.locators){
        [rows addObject:@[@"preferences",RBL(@"Include reading appearance"),self.includeAppearance?RBL(@"On"):RBL(@"Off")]];
        [rows addObject:@[@"save",RBL(@"Save a local backup"),RBL(@"Creates a new .minstrel.json file in Documents")]];
        if(self.preview){
            NSDictionary *p=self.preview[@"position"];
            [rows addObject:@[@"reading",RBL(@"Restore reading position"),[NSString stringWithFormat:@"%@ · %@",[p[@"chapter"] lastPathComponent],p[@"textAnchor"]]]];
            if([p[@"resource"] length])[rows addObject:@[@"audio",RBL(@"Restore listening position"),[NSString stringWithFormat:@"%@ · %@",[p[@"resource"] lastPathComponent],p[@"cue"]]]];
            [rows addObject:@[@"study",RBL(@"Review study records"),RBLNumber(@([self.preview[@"study"][@"records"] count]))]];
            if(self.preview[@"preferences"])[rows addObject:@[@"style",RBL(@"Apply saved appearance"),RBL(@"Uses fonts available on this iPad")]];
            if([self.preview[@"collection"] count])[rows addObject:@[@"images",RBL(@"Add saved illustrations"),RBLNumber(@([self.preview[@"collection"] count]))]];
        }
        if(!self.url)[rows addObject:@[@"connect",RBL(@"Review a personal server backup"),RBL(@"Enter a private HTTPS WebDAV file address")]];
        else{
            [rows addObject:@[@"fetch",RBL(@"Refresh server copy"),self.url.absoluteString]];
            if(self.missing||self.etag){
                [rows addObject:@[@"publish",self.missing?RBL(@"Create server backup"):RBL(@"Review changes before upload"),RBL(@"Sends this book’s positions and merged study records")]];
                if([[NSFileManager defaultManager] fileExistsAtPath:RBEndpointFile(self.scope,@"pending")])
                    [rows addObject:@[@"retry",RBL(@"Retry pending upload"),RBL(@"Requires an unchanged server revision")]];
            }
            if(self.etag)[rows addObject:@[@"delete",RBL(@"Delete server copy"),RBL(@"This iPad keeps its local data")]];
            [rows addObject:@[@"disconnect",RBL(@"Disconnect"),RBL(@"Forget the address and sign-in for this session")]];
        }
        for(NSString *name in self.files)[rows addObject:@[@"file",RBL(@"Preview local backup"),name]];
    }
    self.rows=rows;[self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return self.rows.count;}
- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)index {return index.row?82:126;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    NSArray *row=self.rows[index.row];
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];RBStyleCell(cell);
    cell.textLabel.text=row[1];cell.textLabel.numberOfLines=index.row?2:5;cell.detailTextLabel.text=row[2];cell.detailTextLabel.numberOfLines=2;
    if(!index.row)cell.selectionStyle=UITableViewCellSelectionStyleNone;
    else if([row[0] isEqual:@"preferences"])cell.accessoryType=self.includeAppearance?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;
    else cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}
- (NSString *)collectionKey {return [@"illustrations.v1." stringByAppendingString:self.model.edition];}
- (NSDictionary *)snapshot {
    if(![self.publication.publicationIdentity isEqual:RBPublicationFileIdentity(self.publication.bookPath)])return nil;
    NSDictionary *study=RBStudySnapshot(self.store,self.book,self.publication.bookTitle,nil);
    if(!study||!RBStudyParse(study,nil))return nil;
    NSArray *deleted=RBStudyDeleted(self.book,study);
    if(!deleted)return nil;
    NSArray *group=[[NSUserDefaults standardUserDefaults] arrayForKey:self.collectionKey]?:@[];
    NSMutableDictionary *s=[@{@"format":@"Minstrel backup",@"version":@1,@"edition":self.edition,
        @"revision":[NSUUID UUID].UUIDString,@"created":@((long long)[NSDate date].timeIntervalSince1970),
        @"position":self.position,@"locators":self.locators,@"study":study,@"collection":group,@"deleted":deleted} mutableCopy];
    if(self.includeAppearance){
        NSMutableDictionary *safe=[RBValidatedReadingOptions(self.options) mutableCopy];
        [safe removeObjectsForKeys:@[@"brightness",@"brightnessMode",@"importedFontID"]];s[@"preferences"]=safe;
    }
    return s;
}
- (void)review:(NSData *)data server:(BOOL)server etag:(NSString *)etag {
    self.preview=nil;self.rendered=nil;
    [self status:RBL(@"Checking edition, text, and audio…") busy:YES];
    NSUInteger generation=++self.generation;__weak RBPersonalBackup *weak=self;
    NSString *edition=self.edition;RBPublicationModel *model=self.model;RBTextAudit *publication=self.publication;
    NSDictionary *options=self.options;
    dispatch_async(self.worker,^{@autoreleasepool{
        NSDictionary *record=RBBackupDecode(data,edition);
        NSDictionary *p=record?RBValidatedReadingPosition(record[@"position"],nil):nil;
        NSString *chapter=p[@"chapter"];
        NSDictionary *rendered=nil;
        if(chapter.length&&[publication.chapterPaths containsObject:chapter]&&
           [publication.publicationIdentity isEqual:RBPublicationFileIdentity(publication.bookPath)]){
            NSDictionary *previous=publication.renderOptions;publication.renderOptions=options;
            rendered=[publication renderChapter:chapter error:nil];publication.renderOptions=previous;
        }
        NSDictionary *proof=rendered?RBPortableLocations(publication,model,p,rendered):nil;
        BOOL verified=RBEquivalentLocations(proof,record[@"locators"]);
        dispatch_async(dispatch_get_main_queue(),^{
            RBPersonalBackup *s=weak;if(!s||generation!=s.generation)return;
            if(!verified){[s status:RBL(@"Invalid snapshot or changed edition. Nothing was restored.") busy:NO];return;}
            s.preview=record;s.rendered=rendered;
            if(server){s.remote=record;s.etag=etag;}
            [s status:server&&!etag?RBL(@"This server did not send a strong ETag. Restore is available. Upload and deletion are disabled."):RBL(@"Verified this edition. Choose one position or review the saved records. Nothing has changed yet.") busy:NO];
        });
    }});
}
- (void)confirm:(NSString *)title detail:(NSString *)detail action:(NSString *)action work:(void(^)(void))work {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:title message:detail preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:action style:UIAlertActionStyleDefault handler:^(UIAlertAction *sender){work();}]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)connect {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Personal server" message:RBL(@"Use a separate HTTPS file per book. Credentials are optional and used only until disconnect. Review downloads this snapshot.") preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f){f.placeholder=@"https://example.org/books/book.json";f.autocapitalizationType=UITextAutocapitalizationTypeNone;f.autocorrectionType=UITextAutocorrectionTypeNo;f.keyboardType=UIKeyboardTypeURL;}];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f){f.placeholder=RBL(@"Account (optional)");f.autocapitalizationType=UITextAutocapitalizationTypeNone;f.autocorrectionType=UITextAutocorrectionTypeNo;}];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f){f.placeholder=RBL(@"Password (optional)");f.secureTextEntry=YES;}];
    NSArray *fields=a.textFields;
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Review" style:UIAlertActionStyleDefault handler:^(UIAlertAction *sender){
        NSURL *url=[NSURL URLWithString:[fields[0] text]];
        if(![RBWebDAV validURL:url]){[self status:RBL(@"Enter an HTTPS file address without a query, fragment or embedded user information.") busy:NO];return;}
        self.username=[fields[1] text];self.password=[fields[2] text];self.url=url;
        self.scope=RBEndpointKey(self.edition,url,self.username);[self fetch];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)clearRemote {
    self.etag=nil;self.missing=NO;self.remote=nil;self.preview=nil;self.rendered=nil;
}
- (void)fetch {
    [self clearRemote];[self status:RBL(@"Reading the server revision…") busy:YES];
    __weak RBPersonalBackup *weak=self;
    [self.client send:@"GET" url:self.url user:self.username password:self.password body:nil etag:nil completion:^(NSInteger code,NSData *bytes,NSString *tag,NSError *error){
        RBPersonalBackup *s=weak;if(!s)return;
        if(!error&&code==404){s.missing=YES;[s status:RBL(@"No backup at this address. You can create one with an explicit upload.") busy:NO];return;}
        if(error||code!=200){[s status:RBL(@"Could not read the backup. Check your connection, file address and account.") busy:NO];return;}
        [s review:bytes server:YES etag:tag];
    }];
}
- (void)write:(NSData *)body remove:(BOOL)remove baseline:(NSData *)baseline {
    if(!self.scope||(!self.etag&&(!self.missing||remove)))return;
    if(self.remote&&!RBRetainCopy(RBBackupBytes(self.remote))){
        [self status:RBL(@"Could not save a local copy of the previous revision. The server was left unchanged.") busy:NO];return;
    }
    // Keep the unmerged local snapshot as our comparison point. A remote
    // edit that has not been imported must not turn into a local edit on retry.
    if(!remove&&(!RBWriteRevision(self.scope,@"outgoing",body)||!RBWriteRevision(self.scope,@"pending",baseline))){
        [self status:RBL(@"Could not stage the upload on this iPad.") busy:NO];return;
    }
    [self status:remove?RBL(@"Deleting the reviewed revision…"):RBL(@"Saving this revision…") busy:YES];
    __weak RBPersonalBackup *weak=self;
    [self.client send:remove?@"DELETE":@"PUT" url:self.url user:self.username password:self.password body:body etag:self.etag completion:^(NSInteger code,NSData *bytes,NSString *tag,NSError *error){
        RBPersonalBackup *s=weak;if(!s)return;
        [s clearRemote];[s listFiles];
        if(!error&&(code==409||code==412)){
            [s status:RBL(@"Another client changed the server copy. Refresh and review both versions before uploading again. Local edits were retained.") busy:NO];return;
        }
        if(error||!(code==200||code==201||code==204)){
            [s status:RBL(@"Could not confirm the change. Refresh the server copy before retrying.") busy:NO];return;
        }
        if(!remove&&!RBWriteRevision(s.scope,@"base",baseline)){
            [s status:RBL(@"Server saved. Could not record the base revision. Refresh before continuing.") busy:NO];return;
        }
        if(remove)[[NSFileManager defaultManager] removeItemAtPath:RBEndpointFile(s.scope,@"base") error:nil];
        [[NSFileManager defaultManager] removeItemAtPath:RBEndpointFile(s.scope,@"pending") error:nil];
        [[NSFileManager defaultManager] removeItemAtPath:RBEndpointFile(s.scope,@"outgoing") error:nil];
        [s status:remove?RBL(@"Server copy deleted. A local backup is in Documents."):RBL(@"Server backup saved. Refresh to review the current revision.") busy:NO];
    }];
}
- (void)upload:(BOOL)preferLocal retry:(BOOL)retry resolved:(BOOL)resolved {
    NSDictionary *base=RBBackupDecode(RBBackupRead(RBEndpointFile(self.scope,@"base")),self.edition);
    NSDictionary *local=retry?RBBackupDecode(RBBackupRead(RBEndpointFile(self.scope,@"pending")),self.edition):self.snapshot;
    if(!local){[self status:RBL(@"Backup is incomplete or exceeds the size limit.") busy:NO];return;}
    NSString *revision=self.remote[@"revision"]?:@"";
    NSData *sent=retry?RBBackupRead(RBEndpointFile(self.scope,@"outgoing")):nil;
    NSDictionary *prior=sent?RBBackupDecode(sent,self.edition):nil;
    if(retry&&[local[@"revision"] isEqual:revision]&&[prior isEqual:self.remote]){
        if(RBWriteRevision(self.scope,@"base",RBBackupBytes(local))){
            [[NSFileManager defaultManager] removeItemAtPath:RBEndpointFile(self.scope,@"pending") error:nil];
            [[NSFileManager defaultManager] removeItemAtPath:RBEndpointFile(self.scope,@"outgoing") error:nil];
        }
        [self status:RBL(@"The server already has this revision. No upload was sent.") busy:NO];return;
    }
    if(retry&&(![local[@"baseRevision"] isEqual:revision]||![local[@"condition"] isEqual:self.etag?:@"*"]||
               ![prior[@"revision"] isEqual:local[@"revision"]])){
        [self status:RBL(@"The server revision changed. Review changes and create a fresh upload.") busy:NO];return;
    }
    if(retry){
        [self confirm:RBL(@"Retry upload?") detail:self.url.absoluteString action:RBL(@"Upload") work:^{
            [self write:sent remove:NO baseline:RBBackupBytes(local)];
        }];return;
    }
    NSDictionary *result=RBStudyMerge(self.missing?nil:base,local,self.remote,preferLocal,nil);
    if(!result){[self status:RBL(@"The records could not be merged safely. Save separate local copies for review.") busy:NO];return;}
    if(!resolved&&[result[@"conflicts"] unsignedIntegerValue]){
        NSString *message=[NSString stringWithFormat:RBL(@"%@ records have competing edits. Choose which version to keep on the server. A copy of the prior server revision will be saved in Documents."),RBLNumber(result[@"conflicts"])];
        UIAlertController *ask=[UIAlertController alertControllerWithTitle:@"Resolve study edits" message:message preferredStyle:UIAlertControllerStyleAlert];
        [ask addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [ask addAction:[UIAlertAction actionWithTitle:@"Keep this iPad’s edits" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[self upload:YES retry:retry resolved:YES];}]];
        [ask addAction:[UIAlertAction actionWithTitle:@"Keep server edits" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[self upload:NO retry:retry resolved:YES];}]];
        [self presentViewController:ask animated:YES completion:nil];return;
    }
    NSMutableDictionary *out=[local mutableCopy];out[@"study"]=result[@"study"];out[@"deleted"]=result[@"deleted"];out[@"baseRevision"]=revision;
    NSMutableSet *collection=[NSMutableSet setWithArray:local[@"collection"]];
    if(self.remote)[collection addObjectsFromArray:self.remote[@"collection"]];
    out[@"collection"]=[collection.allObjects sortedArrayUsingSelector:@selector(compare:)];
    if(!out[@"preferences"]&&self.remote[@"preferences"])out[@"preferences"]=self.remote[@"preferences"];
    NSData *body=RBBackupBytes(out);
    if(!RBBackupDecode(body,self.edition)){[self status:RBL(@"The merged backup exceeds a limit or failed verification.") busy:NO];return;}
    NSString *message=[NSString stringWithFormat:RBL(@"Send %@ study records and %@ saved image references to %@? %@ records will be removed. Reading moves from %@ to %@ and listening from %@ to %@. A previous server revision is saved in Documents."),
        RBLNumber(@([result[@"study"][@"records"] count])),RBLNumber(@(collection.count)),self.url.host,RBLNumber(result[@"removed"]),
        [self.remote[@"position"][@"chapter"] lastPathComponent]?:@"—",[local[@"position"][@"chapter"] lastPathComponent],
        [self.remote[@"position"][@"resource"] lastPathComponent]?:@"—",[local[@"position"][@"resource"] lastPathComponent]?:@"—"];
    NSMutableDictionary *baseline=[local mutableCopy];baseline[@"baseRevision"]=revision;baseline[@"condition"]=self.etag?:@"*";
    NSData *beforeMerge=RBBackupBytes(baseline);
    [self confirm:RBL(@"Save server backup?") detail:message action:RBL(@"Upload") work:^{[self write:body remove:NO baseline:beforeMerge];}];
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    if(self.busy||!index.row)return;
    NSArray *row=self.rows[index.row];NSString *key=row[0];
    if([key isEqual:@"preferences"]){self.includeAppearance=!self.includeAppearance;[self status:self.message busy:NO];}
    else if([key isEqual:@"save"]){
        NSData *bytes=RBBackupBytes(self.snapshot);BOOL ok=RBBackupDecode(bytes,self.edition)&&RBRetainCopy(bytes);
        [self listFiles];[self status:ok?RBL(@"New backup saved in Documents."):RBL(@"Check storage, the book edition and the 8 MiB backup limit.") busy:NO];
    }else if([key isEqual:@"file"]){
        NSString *path=[RBBackupDocuments() stringByAppendingPathComponent:row[2]];
        [self status:RBL(@"Opening local backup…") busy:YES];
        dispatch_async(self.worker,^{@autoreleasepool{
            NSData *data=RBBackupRead(path);
            dispatch_async(dispatch_get_main_queue(),^{[self review:data server:NO etag:nil];});
        }});
    }else if([key isEqual:@"reading"]||[key isEqual:@"audio"]){
        BOOL audio=[key isEqual:@"audio"];
        [self confirm:row[1] detail:RBL(@"Only this position will change. Audio will stay paused.") action:RBL(@"Restore") work:^{
            NSDictionary *proof=@{@"edition":self.edition,@"locators":self.preview[@"locators"]};
            if(!self.apply||!self.apply(RBValidatedReadingPosition(self.preview[@"position"],nil),self.rendered,audio,proof))
                [self status:RBL(@"The reader changed or the position could not be saved. Reopen Backup & restore.") busy:NO];
        }];
    }else if([key isEqual:@"study"]){
        UIViewController *view=RBStudyImportPreview(self.preview[@"study"],self.store,self.book,self.publication,self.options,self.worker);
        if(view)[self.navigationController pushViewController:view animated:YES];
    }else if([key isEqual:@"style"]){
        NSMutableDictionary *prefs=[self.options mutableCopy];NSDictionary *saved=self.preview[@"preferences"];
        for(NSString *k in @[@"theme",@"fontFamily",@"fontSize",@"lineHeightMultiple",@"horizontalMargin",@"verticalMargin",@"customCSS",@"overlayVersion"])
            if(saved[k])prefs[k]=saved[k];
        if(self.appearance)self.appearance(RBValidatedReadingOptions(prefs));
    }else if([key isEqual:@"images"]){
        NSUserDefaults *settings=[NSUserDefaults standardUserDefaults];NSMutableSet *kept=[NSMutableSet setWithArray:[settings arrayForKey:self.collectionKey]?:@[]];
        NSSet *incoming=[NSSet setWithArray:self.preview[@"collection"]];
        for(NSDictionary *item in self.model.assets)if([item[@"type"] hasPrefix:@"image/"]&&[incoming containsObject:item[@"path"]])[kept addObject:item[@"path"]];
        [settings setObject:kept.allObjects forKey:self.collectionKey];[self status:RBL(@"Added matching illustrations to Saved.") busy:NO];
    }else if([key isEqual:@"connect"])[self connect];
    else if([key isEqual:@"fetch"])[self fetch];
    else if([key isEqual:@"publish"]||[key isEqual:@"retry"])[self upload:YES retry:[key isEqual:@"retry"] resolved:NO];
    else if([key isEqual:@"delete"]){
        [self confirm:RBL(@"Delete this server copy?") detail:self.url.absoluteString action:RBL(@"Delete") work:^{[self write:nil remove:YES baseline:nil];}];
    }else if([key isEqual:@"disconnect"]){
        [self clearRemote];self.url=nil;self.username=nil;self.password=nil;self.scope=nil;
        [self status:RBL(@"Disconnected. Your files and pending changes remain on this iPad.") busy:NO];
    }
}
@end
