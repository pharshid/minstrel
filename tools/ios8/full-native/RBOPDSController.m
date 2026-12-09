#import "RBOPDSController.h"
#import "RBOPDSCatalog.h"
#import <fcntl.h>
#import <unistd.h>
#import <sys/stat.h>
#import <errno.h>
#import <dirent.h>

// Transfer state and this ownership set are confined to the main queue.
static NSMutableSet *ActivePartials;
static BOOL CleanedPartials;
static void RemoveOrphanedPartials(NSString *folder) {
    if(CleanedPartials)return;CleanedPartials=YES;
    DIR *directory=opendir(folder.fileSystemRepresentation);if(!directory)return;
    struct dirent *entry;NSUInteger examined=0;
    while(examined++<512&&(entry=readdir(directory))){
        NSString *name=[NSString stringWithUTF8String:entry->d_name];
        if(![name.pathExtension isEqual:@"part"]||![[NSUUID alloc] initWithUUIDString:name.stringByDeletingPathExtension])continue;
        NSString *path=[folder stringByAppendingPathComponent:name];
        struct stat status;
        if(![ActivePartials containsObject:path]&&lstat(path.fileSystemRepresentation,&status)==0&&S_ISREG(status.st_mode))
            unlink(path.fileSystemRepresentation);
    }
    closedir(directory);
}

static NSError *TransferError(NSString *message) {
    return [NSError errorWithDomain:@"Minstrel.OPDSTransfer" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
}
static NSString *SafeFilename(NSString *title) {
    NSMutableString *name=[NSMutableString string];
    NSMutableCharacterSet *allowed=[[NSCharacterSet alphanumericCharacterSet] mutableCopy];
    [allowed addCharactersInString:@" -_."];
    [title enumerateSubstringsInRange:NSMakeRange(0,title.length) options:NSStringEnumerationByComposedCharacterSequences
        usingBlock:^(NSString *part,NSRange range,NSRange enclosing,BOOL *stop){
            if(name.length+part.length>80){*stop=YES;return;}
            [name appendString:[part rangeOfCharacterFromSet:allowed.invertedSet].location==NSNotFound?part:@"-"];
        }];
    NSString *trimmed=[name stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" .-"]];
    return trimmed.length?trimmed:@"Publication";
}
@interface RBOPDSTransfer : NSObject <NSURLSessionDataDelegate,NSURLSessionTaskDelegate>
@property(nonatomic,strong) NSURL *URL;
@property(nonatomic) RBOPDSKind kind;
@property(nonatomic,copy) NSString *directory,*title,*temporary;
@property(nonatomic,strong) NSMutableData *feed;
@property(nonatomic,strong) NSURLSession *session;
@property(nonatomic,strong) NSURLSessionDataTask *task;
@property(nonatomic) int descriptor;
@property(nonatomic) uint64_t bytes,nextDiskCheck;
@property(nonatomic) int64_t expected;
@property(nonatomic) double lastProgress;
@property(nonatomic) NSUInteger redirects;
@property(nonatomic) BOOL finished,receivedResponse;
@property(nonatomic,copy) void(^progress)(uint64_t,int64_t);
@property(nonatomic,copy) void(^completion)(NSDictionary *,NSError *);
- (void)start;
- (void)cancel;
@end
@implementation RBOPDSTransfer
- (instancetype)init {
    if((self=[super init])){_descriptor=-1;_expected=-1;_nextDiskCheck=8ULL*1024*1024;}
    return self;
}
- (NSMutableURLRequest *)requestForURL:(NSURL *)url {
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:45];
    request.HTTPMethod=@"GET";request.HTTPShouldHandleCookies=NO;
    [request setValue:self.kind==RBOPDSCatalog?@"application/opds+json, application/atom+xml, application/opds-publication+json":@"application/epub+zip, audio/mpeg, audio/mp4, application/octet-stream" forHTTPHeaderField:@"Accept"];
    [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    return request;
}
- (void)start {
    if(self.finished)return;
    self.URL=RBOPDSURL(self.URL.absoluteString,nil);
    if(!self.URL){[self finish:nil error:TransferError(@"Enter a complete HTTP or HTTPS address without a username or password.")];return;}
    NSURLSessionConfiguration *configuration=[NSURLSessionConfiguration ephemeralSessionConfiguration];
    configuration.HTTPCookieStorage=nil;configuration.HTTPShouldSetCookies=NO;
    configuration.URLCredentialStorage=nil;configuration.URLCache=nil;
    configuration.timeoutIntervalForResource=60*60;
    self.session=[NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:[NSOperationQueue mainQueue]];
    self.task=[self.session dataTaskWithRequest:[self requestForURL:self.URL]];
    [self.task resume];
}
- (void)finish:(NSDictionary *)result error:(NSError *)error {
    if(self.finished)return;self.finished=YES;
    if(self.descriptor>=0){close(self.descriptor);self.descriptor=-1;}
    if(self.temporary){unlink(self.temporary.fileSystemRepresentation);[ActivePartials removeObject:self.temporary];self.temporary=nil;}
    [self.task cancel];[self.session invalidateAndCancel];self.task=nil;self.session=nil;
    void(^completion)(NSDictionary *,NSError *)=self.completion;
    self.completion=nil;self.progress=nil;self.feed=nil;
    if(completion)completion(result,error);
}
- (void)cancel {[self finish:nil error:TransferError(@"Cancelled. No unfinished file was added.")];}
- (BOOL)spaceAvailable {
    NSDictionary *attributes=[[NSFileManager defaultManager] attributesOfFileSystemForPath:self.directory error:nil];
    if(!attributes)return YES; // Write errors still stop and remove the temporary file.
    uint64_t available=[attributes[NSFileSystemFreeSize] unsignedLongLongValue],reserve=64ULL*1024*1024;
    uint64_t remaining=self.expected>0&&(uint64_t)self.expected>self.bytes?(uint64_t)self.expected-self.bytes:1;
    return available>reserve&&remaining<=available-reserve;
}
- (BOOL)prepareTemporary {
    NSString *folder=[self.directory stringByAppendingPathComponent:@".opds-partials"];
    struct stat status;
    if(lstat(folder.fileSystemRepresentation,&status)!=0){
        if(errno!=ENOENT||mkdir(folder.fileSystemRepresentation,0700)!=0)return NO;
    }else if(!S_ISDIR(status.st_mode))return NO;
    if(!ActivePartials)ActivePartials=[NSMutableSet set];
    RemoveOrphanedPartials(folder);
    NSString *name=[[[NSUUID UUID] UUIDString] stringByAppendingPathExtension:@"part"];
    self.temporary=[folder stringByAppendingPathComponent:name];
    self.descriptor=open(self.temporary.fileSystemRepresentation,O_CREAT|O_EXCL|O_WRONLY|O_NOFOLLOW,0600);
    if(self.descriptor>=0)[ActivePartials addObject:self.temporary];
    else self.temporary=nil; // An O_EXCL collision is not a file we own.
    return self.descriptor>=0;
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))completionHandler {
    NSURL *url=RBOPDSURL(request.URL.absoluteString,nil);
    BOOL allowed=!self.finished&&url&&RBOPDSRedirectAllowed(self.URL.absoluteString.UTF8String,url.absoluteString.UTF8String,(unsigned)self.redirects);
    if(!allowed){
        completionHandler(nil);
        if(!self.finished)[self finish:nil error:TransferError(@"The catalog redirected to an unsupported address, downgraded HTTPS, or exceeded five redirects.")];
        return;
    }
    self.redirects++;self.URL=url;
    // A fresh GET carries no credentials, cookies, referrer or caller headers.
    completionHandler([self requestForURL:url]);
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition,NSURLCredential *))completionHandler {
    if([challenge.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust])
        completionHandler(NSURLSessionAuthChallengePerformDefaultHandling,nil);
    else completionHandler(NSURLSessionAuthChallengeCancelAuthenticationChallenge,nil);
}
- (void)URLSession:(NSURLSession *)session didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition,NSURLCredential *))completionHandler {
    if([challenge.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust])
        completionHandler(NSURLSessionAuthChallengePerformDefaultHandling,nil);
    else completionHandler(NSURLSessionAuthChallengeCancelAuthenticationChallenge,nil);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
    didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    NSHTTPURLResponse *http=[response isKindOfClass:[NSHTTPURLResponse class]]?(NSHTTPURLResponse *)response:nil;
    NSURL *url=RBOPDSURL(response.URL.absoluteString,nil);
    NSString *failure=nil;
    if(self.finished){completionHandler(NSURLSessionResponseCancel);return;}
    if(!http||!url||self.receivedResponse)failure=@"The server did not return a supported HTTP response.";
    else if(http.statusCode!=200)
        failure=http.statusCode==401||http.statusCode==403?@"This catalog requires access or authentication that Minstrel does not support.":[NSString stringWithFormat:@"The server returned HTTP %ld.",(long)http.statusCode];
    uint64_t limit=self.kind==RBOPDSCatalog?RBOPDSFeedLimit:RBOPDSDownloadLimit;
    self.expected=response.expectedContentLength;
    // NSURLSession may decode a response even though identity was requested.
    // In that case Content-Length is encoded size; streaming limits still
    // count every delivered byte, and only unknown-length progress is shown.
    for(NSString *field in http.allHeaderFields)
        if([field caseInsensitiveCompare:@"Content-Encoding"]==NSOrderedSame&&
           ![[[http.allHeaderFields[field] description] lowercaseString] isEqual:@"identity"])
            self.expected=-1;
    if(!failure&&self.expected>0&&(uint64_t)self.expected>limit)
        failure=self.kind==RBOPDSCatalog?@"Catalog is larger than 256 KiB. Choose a smaller or paginated feed.":@"Download is larger than the 2 GiB limit.";
    if(!failure&&self.kind!=RBOPDSCatalog){
        NSString *mime=response.MIMEType.lowercaseString;
        RBOPDSKind returned=RBOPDSKindForType(mime.UTF8String);
        BOOL generic=!mime.length||[@[@"application/octet-stream",@"binary/octet-stream",@"application/zip"] containsObject:mime];
        if(!generic&&returned!=self.kind)failure=@"The download response has a different file format than the catalog advertised.";
        else if(![self spaceAvailable])failure=@"There is not enough free storage for this download.";
        else if(![self prepareTemporary])failure=@"Could not create a temporary download file.";
    }else if(!failure)self.feed=[NSMutableData data];
    if(failure){completionHandler(NSURLSessionResponseCancel);[self finish:nil error:TransferError(failure)];return;}
    self.receivedResponse=YES;self.URL=url;
    completionHandler(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if(self.finished)return;
    uint64_t limit=self.kind==RBOPDSCatalog?RBOPDSFeedLimit:RBOPDSDownloadLimit;
    if(!self.receivedResponse||!RBOPDSBytesFit(self.bytes,data.length,limit)){
        [self finish:nil error:TransferError(self.kind==RBOPDSCatalog?@"Catalog exceeded the 256 KiB limit.":@"Download exceeded the 2 GiB limit.")];return;
    }
    if(self.kind==RBOPDSCatalog)[self.feed appendData:data];
    else{
        const unsigned char *cursor=data.bytes;NSUInteger remaining=data.length;
        while(remaining){
            ssize_t count=write(self.descriptor,cursor,remaining);
            if(count<0&&errno==EINTR)continue;
            if(count<=0){[self finish:nil error:TransferError(@"Could not write the download. Check free storage.")];return;}
            cursor+=count;remaining-=(NSUInteger)count;
        }
    }
    self.bytes+=data.length;
    if(self.kind!=RBOPDSCatalog&&self.bytes>=self.nextDiskCheck){
        self.nextDiskCheck=self.bytes+8ULL*1024*1024;
        if(![self spaceAvailable]){[self finish:nil error:TransferError(@"Free storage became too low. The unfinished download was removed.")];return;}
    }
    double now=[NSDate timeIntervalSinceReferenceDate];
    if(self.progress&&now-self.lastProgress>=0.15){self.lastProgress=now;self.progress(self.bytes,self.expected);}
}
- (void)publishDownload {
    NSString *base=SafeFilename(self.title?:@"Publication"),*extension=RBOPDSFileExtension(self.kind);
    for(NSUInteger i=0;i<1000;i++){
        NSString *name=i?[NSString stringWithFormat:@"%@ (%lu).%@",base,(unsigned long)i+1,extension]:[base stringByAppendingPathExtension:extension];
        NSString *destination=[self.directory stringByAppendingPathComponent:name];
        int result=RBOPDSPublish(self.temporary.fileSystemRepresentation,destination.fileSystemRepresentation);
        if(!result){
            [ActivePartials removeObject:self.temporary];self.temporary=nil;
            [self finish:@{@"path":destination,@"kind":@(self.kind)} error:nil];return;
        }
        if(result!=EEXIST)break;
    }
    [self finish:nil error:TransferError(@"Could not publish the completed file. Existing books were kept.")];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if(self.finished)return;
    if(error){[self finish:nil error:TransferError(@"The transfer failed. Check the connection and the catalog address. No unfinished file was added.")];return;}
    if(!self.receivedResponse||!self.bytes){[self finish:nil error:TransferError(@"The server returned an empty file.")];return;}
    if(self.expected>=0&&self.bytes!=(uint64_t)self.expected){[self finish:nil error:TransferError(@"The transfer ended before the complete file arrived.")];return;}
    if(self.descriptor>=0){
        int result=fsync(self.descriptor);int closed=close(self.descriptor);self.descriptor=-1;
        if(result||closed){[self finish:nil error:TransferError(@"Could not finish saving the download.")];return;}
    }
    NSData *feed=[self.feed copy];NSString *path=[self.temporary copy];NSURL *url=self.URL;RBOPDSKind kind=self.kind;
    if(self.progress)self.progress(self.bytes,-2);
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
        NSError *failure=nil;NSDictionary *catalog=nil;
        if(kind==RBOPDSCatalog)catalog=RBOPDSParseCatalog(feed,url,&failure);
        else RBOPDSValidateDownload(path,kind,&failure);
        dispatch_async(dispatch_get_main_queue(),^{
            if(self.finished)return;
            if(failure)[self finish:nil error:failure];
            else if(kind==RBOPDSCatalog)[self finish:catalog error:nil];
            else [self publishDownload];
        });
    }});
}
@end

@interface RBOPDSController ()
@property(nonatomic,strong) NSDictionary *catalog;
@property(nonatomic,strong) NSURL *initialURL;
@property(nonatomic,strong) RBOPDSTransfer *transfer;
@property(nonatomic,strong) UILabel *messageLabel;
@property(nonatomic,copy) void(^importCompletion)(NSString *);
@property(nonatomic) BOOL appeared;
@end
@implementation RBOPDSController
- (instancetype)init {return [self initWithImportCompletion:nil];}
- (instancetype)initWithImportCompletion:(void (^)(NSString *))completion {
    if((self=[super initWithStyle:UITableViewStylePlain]))self.importCompletion=completion;
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];self.title=@"Online Catalogs";self.tableView.rowHeight=76;
    UILabel *footer=[[UILabel alloc] initWithFrame:CGRectMake(16,0,320,108)];
    footer.autoresizingMask=UIViewAutoresizingFlexibleWidth;footer.numberOfLines=0;footer.textAlignment=NSTextAlignmentCenter;
    footer.font=[UIFont systemFontOfSize:14];
    footer.text=@"Browse an OPDS catalog by its HTTP or HTTPS address.\nEPUB, M4B and MP3 downloads • Up to 2 GiB\nKeep this screen open while downloading.";
    self.messageLabel=footer;self.tableView.tableFooterView=footer;
    [self updateButton];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(backgrounded:) name:UIApplicationDidEnterBackgroundNotification object:nil];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if(!self.appeared){self.appeared=YES;if(self.initialURL)[self loadCatalog:self.initialURL];}
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if(self.isMovingFromParentViewController||self.isBeingDismissed||self.navigationController.isBeingDismissed)[self.transfer cancel];
}
- (void)dealloc {[[NSNotificationCenter defaultCenter] removeObserver:self];[self.transfer cancel];}
- (void)backgrounded:(NSNotification *)note {[self.transfer cancel];}
- (void)updateButton {
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:self.transfer?@"Stop":@"URL"
        style:UIBarButtonItemStylePlain target:self action:self.transfer?@selector(stop):@selector(enterURL)];
}
- (void)stop {[self.transfer cancel];}
- (void)enterURL {
    if(self.transfer)return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Open OPDS Catalog" message:@"Enter an HTTP or HTTPS catalog address. Account sign-in and DRM downloads are not supported." preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field){
        field.placeholder=@"https://example.org/catalog";field.keyboardType=UIKeyboardTypeURL;
        field.autocapitalizationType=UITextAutocapitalizationTypeNone;field.autocorrectionType=UITextAutocorrectionTypeNo;
    }];
    UITextField *addressField=alert.textFields.firstObject;
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Open" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSString *text=[addressField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSURL *url=RBOPDSURL(text,nil);
        if(url)[self loadCatalog:url];else [self showMessage:@"Enter a complete HTTP or HTTPS address without a username or password." title:@"Catalog address"];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)showMessage:(NSString *)message title:(NSString *)title {
    self.navigationItem.prompt=title;self.messageLabel.text=message;
    if(!self.view.window||self.presentedViewController||self.isMovingFromParentViewController||
       self.isBeingDismissed||self.navigationController.isBeingDismissed||
       [UIApplication sharedApplication].applicationState!=UIApplicationStateActive)return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)beginURL:(NSURL *)url kind:(RBOPDSKind)kind title:(NSString *)title {
    if(self.transfer)return;
    RBOPDSTransfer *transfer=[RBOPDSTransfer new];transfer.URL=url;transfer.kind=kind;transfer.title=title;
    transfer.directory=[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject];
    __weak RBOPDSController *weakSelf=self;__weak RBOPDSTransfer *weakTransfer=transfer;
    transfer.progress=^(uint64_t bytes,int64_t expected){
        RBOPDSController *owner=weakSelf;
        if(owner.transfer!=weakTransfer)return;
        if(expected==-2)owner.navigationItem.prompt=kind==RBOPDSCatalog?@"Reading catalog…":@"Checking completed file…";
        else owner.navigationItem.prompt=[NSString stringWithFormat:@"%@ %@%@",kind==RBOPDSCatalog?@"Loading":@"Downloading",
            [NSByteCountFormatter stringFromByteCount:(long long)bytes countStyle:NSByteCountFormatterCountStyleFile],
            expected>0?[NSString stringWithFormat:@" / %@",[NSByteCountFormatter stringFromByteCount:expected countStyle:NSByteCountFormatterCountStyleFile]]:@""];
    };
    transfer.completion=^(NSDictionary *result,NSError *error){
        RBOPDSController *owner=weakSelf;
        if(!owner||owner.transfer!=weakTransfer)return;
        owner.transfer=nil;[owner updateButton];[owner.tableView reloadData];
        if(error){[owner showMessage:error.localizedDescription title:@"Transfer stopped"];return;}
        if(kind==RBOPDSCatalog){
            owner.catalog=result;owner.title=result[@"title"];
            NSUInteger count=[result[@"rows"] count];
            owner.navigationItem.prompt=[result[@"partial"] boolValue]?@"Some catalog entries exceed supported limits":count?nil:@"No supported downloads or catalog links";
            [owner.tableView reloadData];
        }else{
            NSString *path=result[@"path"];
            if(owner.importCompletion)owner.importCompletion(path);
            [owner showMessage:[NSString stringWithFormat:@"%@ is ready in %@.",path.lastPathComponent,kind==RBOPDSEPUB?@"Library":@"Audiobooks"] title:@"Download saved"];
        }
    };
    self.messageLabel.text=kind==RBOPDSCatalog?@"Catalog links open when selected. Downloads require confirmation.":@"Keep this screen open while downloading. Stop removes the unfinished file.";
    self.transfer=transfer;self.navigationItem.prompt=kind==RBOPDSCatalog?@"Loading catalog…":@"Starting download…";
    [self updateButton];[self.tableView reloadData];[transfer start];
}
- (void)loadCatalog:(NSURL *)url {[self beginURL:url kind:RBOPDSCatalog title:nil];}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.catalog?[self.catalog[@"rows"] count]:1;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[tableView dequeueReusableCellWithIdentifier:@"opds"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"opds"];
    cell.textLabel.numberOfLines=2;cell.detailTextLabel.numberOfLines=1;
    if(!self.catalog){cell.textLabel.text=@"Enter catalog URL";cell.detailTextLabel.text=@"Browse an OPDS 1.2 or OPDS 2.0 catalog";cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;}
    else{
        NSDictionary *row=self.catalog[@"rows"][indexPath.row];RBOPDSKind kind=[row[@"kind"] unsignedIntegerValue];
        cell.textLabel.text=row[@"title"];
        cell.detailTextLabel.text=[NSString stringWithFormat:@"%@ • %@",kind==RBOPDSCatalog?@"Open catalog":[NSString stringWithFormat:@"Download %@",RBOPDSFormatName(kind)],[row[@"URL"] host]];
        cell.accessoryType=kind==RBOPDSCatalog?UITableViewCellAccessoryDisclosureIndicator:UITableViewCellAccessoryNone;
    }
    cell.userInteractionEnabled=!self.transfer;cell.textLabel.enabled=!self.transfer;cell.detailTextLabel.enabled=!self.transfer;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if(self.transfer)return;
    if(!self.catalog){[self enterURL];return;}
    NSDictionary *row=self.catalog[@"rows"][indexPath.row];RBOPDSKind kind=[row[@"kind"] unsignedIntegerValue];
    if(kind==RBOPDSCatalog){
        if(self.navigationController.viewControllers.count>=12){[self showMessage:@"Return to an earlier catalog before opening another level." title:@"Catalog depth limit"];return;}
        RBOPDSController *next=[[RBOPDSController alloc] initWithImportCompletion:self.importCompletion];next.initialURL=row[@"URL"];
        [self.navigationController pushViewController:next animated:YES];return;
    }
    NSString *message=[NSString stringWithFormat:@"Download this %@ from %@ to App Documents?",RBOPDSFormatName(kind),[row[@"URL"] host]];
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:row[@"title"] message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Download" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){[self beginURL:row[@"URL"] kind:kind title:row[@"title"]];}]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end

// Explicit fixture-only entry point: invokes delegate methods with local response
// objects and tiny temporary files. It never creates or starts an NSURLSession.
NSDictionary *RBOPDSTransferNativeValidation(void) {
    if(![NSThread isMainThread]||ActivePartials.count)
        return @{@"opdsTransferFixtureHasExclusiveMainQueue":@NO};
    NSString *directory=[NSTemporaryDirectory() stringByAppendingPathComponent:[@"opds-fixture-" stringByAppendingString:[NSUUID UUID].UUIDString]];
    NSString *folder=[directory stringByAppendingPathComponent:@".opds-partials"];
    NSFileManager *files=[NSFileManager defaultManager];
    if(![files createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil])
        return @{@"opdsTransferFixtureDirectory":@NO};
    NSMutableDictionary *checks=[NSMutableDictionary dictionary];
    NSMutableSet *priorActive=ActivePartials;BOOL priorCleaned=CleanedPartials;
    ActivePartials=[NSMutableSet set];CleanedPartials=NO;
    NSString *orphan=[folder stringByAppendingPathComponent:[[NSUUID UUID].UUIDString stringByAppendingPathExtension:@"part"]];
    NSString *active=[folder stringByAppendingPathComponent:[[NSUUID UUID].UUIDString stringByAppendingPathExtension:@"part"]];
    NSString *unowned=[folder stringByAppendingPathComponent:@"keep-user-file.txt"];
    NSData *tiny=[@"test" dataUsingEncoding:NSUTF8StringEncoding];
    BOOL written=[tiny writeToFile:orphan atomically:NO]&&[tiny writeToFile:active atomically:NO]&&[tiny writeToFile:unowned atomically:NO];
    [ActivePartials addObject:active];RemoveOrphanedPartials(folder);
    checks[@"opdsOrphanCleanupPreservesActiveAndOtherFiles"]=@(written&&![files fileExistsAtPath:orphan]&&[files fileExistsAtPath:active]&&[files fileExistsAtPath:unowned]);
    [ActivePartials removeObject:active];
    NSURL *url=[NSURL URLWithString:@"https://catalog.example/book.epub"];
    RBOPDSTransfer *(^transfer)(void)=^{
        RBOPDSTransfer *item=[RBOPDSTransfer new];item.kind=RBOPDSEPUB;item.URL=url;item.directory=directory;item.title=@"Fixture";return item;
    };
    NSHTTPURLResponse *(^response)(NSString *)=^(NSString *length){
        NSMutableDictionary *headers=[@{@"Content-Type":@"application/epub+zip"} mutableCopy];
        if(length)headers[@"Content-Length"]=length;
        return [[NSHTTPURLResponse alloc] initWithURL:url statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:headers];
    };
    RBOPDSTransfer *cancelled=transfer();__block NSUInteger callbacks=0;__block BOOL noResult=NO,accepted=NO;
    cancelled.completion=^(NSDictionary *result,NSError *error){callbacks++;noResult=!result&&error!=nil;};
    [cancelled URLSession:nil dataTask:nil didReceiveResponse:response(@"4") completionHandler:^(NSURLSessionResponseDisposition disposition){accepted=disposition==NSURLSessionResponseAllow;}];
    NSString *temporary=[cancelled.temporary copy];
    [cancelled URLSession:nil dataTask:nil didReceiveData:tiny];
    BOOL staged=temporary&&[files fileExistsAtPath:temporary];
    [cancelled cancel];
    [cancelled URLSession:nil dataTask:nil didReceiveData:tiny];
    [cancelled URLSession:nil task:nil didCompleteWithError:nil];
    checks[@"opdsCancellationRemovesPartialAndIgnoresStaleCallbacks"]=@(accepted&&staged&&callbacks==1&&noResult&&cancelled.finished&&![files fileExistsAtPath:temporary]);

    RBOPDSTransfer *oversized=transfer();__block BOOL rejected=NO;
    [oversized URLSession:nil dataTask:nil didReceiveResponse:response(@"2147483649") completionHandler:^(NSURLSessionResponseDisposition disposition){rejected=disposition==NSURLSessionResponseCancel;}];
    checks[@"opdsOversizedHeaderRejectedBeforeFile"]=@(rejected&&oversized.finished&&!oversized.temporary);

    RBOPDSTransfer *shortFile=transfer();
    [shortFile URLSession:nil dataTask:nil didReceiveResponse:response(@"8") completionHandler:^(NSURLSessionResponseDisposition disposition){}];
    NSString *shortPath=[shortFile.temporary copy];
    [shortFile URLSession:nil dataTask:nil didReceiveData:tiny];
    [shortFile URLSession:nil task:nil didCompleteWithError:nil];
    checks[@"opdsIncompleteLengthNeverPublished"]=@(shortPath&&shortFile.finished&&![files fileExistsAtPath:shortPath]&&![files fileExistsAtPath:[directory stringByAppendingPathComponent:@"Fixture.epub"]]);

    RBOPDSTransfer *boundary=transfer();
    [boundary URLSession:nil dataTask:nil didReceiveResponse:response(nil) completionHandler:^(NSURLSessionResponseDisposition disposition){}];
    NSString *boundaryPath=[boundary.temporary copy];boundary.bytes=RBOPDSDownloadLimit-1;
    [boundary URLSession:nil dataTask:nil didReceiveData:tiny];
    checks[@"opdsStreamLimitUses64BitCounter"]=@(boundaryPath&&boundary.finished&&![files fileExistsAtPath:boundaryPath]);

    RBOPDSTransfer *redirect=transfer();__block BOOL denied=NO;
    NSURLRequest *downgrade=[NSURLRequest requestWithURL:[NSURL URLWithString:@"http://catalog.example/book.epub"]];
    [redirect URLSession:nil task:nil willPerformHTTPRedirection:nil newRequest:downgrade completionHandler:^(NSURLRequest *request){denied=request==nil;}];
    checks[@"opdsTransferRejectsHTTPSDowngrade"]=@(denied&&redirect.finished);
    [cancelled cancel];[oversized cancel];[shortFile cancel];[boundary cancel];[redirect cancel];
    ActivePartials=priorActive;CleanedPartials=priorCleaned;
    [files removeItemAtPath:directory error:nil];return checks;
}
