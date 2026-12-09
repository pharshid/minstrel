#import "RBStorytellerReader.h"
#import "RBStorytellerLogin.h"
#import "RBStorytellerSync.h"
#import "RBStorytellerPosition.h"
#import "RBStorytellerAcquisition.h"
#import "RBReadingPositionCoordinator.h"
#import "RBTextAudit.h"
#import <dispatch/dispatch.h>
#import <math.h>

static NSString *ExactChapter(RBTextAudit *publication,id href){
    if(![href isKindOfClass:[NSString class]]||[href lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>RBSTHrefLimit||
       [href rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location!=NSNotFound)return nil;
    char bytes[RBSTMemberLimit+1];if(!RBSTDecodeMember([href UTF8String],bytes,sizeof(bytes)))return nil;
    NSString *decoded=[NSString stringWithUTF8String:bytes],*match=nil;
    for(NSString *path in publication.chapterPaths)if(decoded&&[path compare:decoded options:NSLiteralSearch]==NSOrderedSame){
        if(match)return nil;match=path;
    }
    return match;
}
static NSString *ChapterTitle(RBTextAudit *publication,NSString *chapter){
    return publication.chapterTitles[chapter]?:chapter.lastPathComponent;
}
static NSString *Sentence(NSDictionary *preview,NSDictionary *rendered){
    NSString *text=[rendered[@"text"] string];
    NSRange range=[preview[@"range"] rangeValue];
    if(!range.length||range.location>=text.length||range.length>text.length-range.location)return nil;
    NSRange excerpt=[text rangeOfComposedCharacterSequencesForRange:NSMakeRange(range.location,MIN((NSUInteger)320,range.length))];
    NSString *sentence=[text substringWithRange:excerpt];
    return excerpt.length<range.length?[sentence stringByAppendingString:@"…"]:sentence;
}
static BOOL MatchesAccount(RBStorytellerSession *account,NSDictionary *binding){
    return account.isValid&&[account.origin.absoluteString isEqual:binding[@"origin"]]&&
        [account.userID caseInsensitiveCompare:binding[@"userID"]]==NSOrderedSame;
}
@interface RBStorytellerReaderController ()
@property(nonatomic,strong) RBTextAudit *publication;
@property(nonatomic,copy) NSDictionary *binding,*snapshot,*options;
@property(nonatomic,strong) dispatch_queue_t worker;
@property(nonatomic,strong) RBStorytellerSession *account;
@property(nonatomic,copy) BOOL(^current)(void);
@property(nonatomic,copy) void(^sessionChanged)(RBStorytellerSession *);
@property(nonatomic,copy) void(^pullRequiredChanged)(BOOL);
@property(nonatomic,copy) BOOL(^apply)(NSDictionary *,NSString *,NSDictionary *,BOOL);
@property(nonatomic,strong) RBStorytellerSync *operation;
@property(nonatomic,copy) NSArray *rows;
@property(nonatomic,copy) NSString *message,*targetChapter,*previewText;
@property(nonatomic,strong) NSDictionary *targetRender,*targetLocator,*remoteResult;
@property(nonatomic) BOOL preparing,closed,requiresPull,previewListening,writeInFlight;
@property(nonatomic) NSUInteger intent;
@end
@implementation RBStorytellerReaderController
- (instancetype)initWithPublication:(RBTextAudit *)publication
    binding:(NSDictionary *)binding snapshot:(NSDictionary *)snapshot
    options:(NSDictionary *)options worker:(dispatch_queue_t)worker
    account:(RBStorytellerSession *)account current:(BOOL (^)(void))current
    sessionChanged:(void (^)(RBStorytellerSession *))sessionChanged
    requiresPull:(BOOL)requiresPull pullRequiredChanged:(void (^)(BOOL))pullRequiredChanged
    apply:(BOOL (^)(NSDictionary *,NSString *,NSDictionary *,BOOL))apply {
    if(!(self=[super initWithStyle:UITableViewStyleGrouped]))return nil;
    self.publication=publication;self.binding=binding;self.snapshot=snapshot;self.options=options;self.worker=worker;
    self.current=current;self.sessionChanged=sessionChanged;self.pullRequiredChanged=pullRequiredChanged;self.apply=apply;
    self.requiresPull=requiresPull;self.account=MatchesAccount(account,binding)?account:nil;
    self.message=@"One shared sentence per Storyteller account/book. Your reading and listening anchors remain separate. Narration stays paused.";
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];self.title=@"Storyteller Sync";
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"Done" style:UIBarButtonItemStyleDone target:self action:@selector(done)];
    self.tableView.rowHeight=66;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(backgrounded:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [self rebuild];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];[self rebuild];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if(self.isBeingDismissed||self.navigationController.isBeingDismissed||self.isMovingFromParentViewController){
        self.closed=YES;self.intent++;[self.operation cancel];[self clearPreview];
    }
}
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];[self.operation cancel];
}
- (void)clearPreview {
    self.targetChapter=nil;self.targetRender=nil;self.targetLocator=nil;self.remoteResult=nil;self.previewText=nil;
}
- (void)setPullRequired:(BOOL)value {
    self.requiresPull=value;if(self.pullRequiredChanged)self.pullRequiredChanged(value);
}
- (void)backgrounded:(NSNotification *)note {
    // Device-code approval may legitimately visit a browser. Network position
    // actions and prepared previews must not continue across backgrounding.
    if(self.remoteResult)[self setPullRequired:YES];
    self.intent++;self.preparing=NO;[self clearPreview];
    if(self.operation){[self.operation cancel];self.message=@"Position request cancelled on backgrounding. A dispatched write may still have reached the server.";}
    else self.message=@"Returned from background. Choose a new position action.";
    [self rebuild];
}
- (BOOL)contextValid {
    return !self.closed&&self.current&&self.current()&&[UIApplication sharedApplication].applicationState==UIApplicationStateActive;
}
- (void)failStale {
    if(self.remoteResult||self.targetLocator)[self setPullRequired:YES];
    self.intent++;self.preparing=NO;[self clearPreview];self.message=@"The book, location, playback, or appearance changed. Pull again before publishing.";[self rebuild];
}
- (void)done {
    if(self.operation){self.message=@"Stopping request. A dispatched write may still have reached the server.";[self.operation cancel];[self rebuild];return;}
    if(self.remoteResult&&!self.targetRender)[self setPullRequired:YES];
    self.closed=YES;self.intent++;self.preparing=NO;[self clearPreview];
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)rebuild {
    NSMutableArray *rows=[NSMutableArray array];
    NSString *identity=MatchesAccount(self.account,self.binding)?[NSString stringWithFormat:@"Signed in as %@",self.account.username]:@"Not signed in to the acquiring account";
    [rows addObject:@{@"title":self.binding[@"origin"]?:@"Bound server",@"detail":identity}];
    [rows addObject:@{@"title":@"Status",@"detail":self.message?:@""}];
    if(self.preparing||self.operation){
        [rows addObject:@{@"title":@"Cancel request",@"detail":@"Do not start another action while the current request finishes.",@"action":@"cancel"}];
    }else if(!MatchesAccount(self.account,self.binding)){
        [rows addObject:@{@"title":@"Sign in",@"detail":@"Approve a device code for the account that downloaded this EPUB.",@"action":@"login"}];
    }else if(self.targetRender&&self.targetLocator){
        [rows addObject:@{@"title":ChapterTitle(self.publication,self.targetChapter),@"detail":self.previewText?:@""}];
        if(self.remoteResult){
            NSNumber *stamp=self.remoteResult[@"remote"][@"timestamp"];
            NSDate *date=[NSDate dateWithTimeIntervalSince1970:stamp.doubleValue/1000.0];
            NSString *when=[NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterMediumStyle];
            [rows addObject:@{@"title":@"Server sentence",@"detail":when?:@""}];
            [rows addObject:@{@"title":@"Apply to reading",@"detail":@"Move the reading anchor only; keep the exact saved listening position.",@"action":@"applyReading"}];
            [rows addObject:@{@"title":@"Apply to listening",@"detail":@"Save the start of this narration cue only; keep reading where it is. No autoplay.",@"action":@"applyListening"}];
        }else{
            [rows addObject:@{@"title":self.previewListening?@"Publish listening sentence":@"Publish reading sentence",
                @"detail":@"Explicitly replace the shared server sentence. Local anchors will not move.",@"action":@"confirmPublish"}];
        }
        [rows addObject:@{@"title":@"Discard preview",@"action":@"discard"}];
    }else{
        [rows addObject:@{@"title":@"Pull shared sentence",@"detail":@"Inspect the server position before changing either local anchor.",@"action":@"pull"}];
        if(!self.requiresPull){
            [rows addObject:@{@"title":@"Publish saved reading sentence",@"detail":@"Requires the saved reading anchor to be inside one verified narrated sentence.",@"action":@"reading"}];
            if([self.snapshot[@"resource"] length])[rows addObject:@{@"title":@"Publish saved listening sentence",@"detail":@"Share the current saved cue; intra-cue offset is not transmitted.",@"action":@"listening"}];
        }else [rows addObject:@{@"title":@"Pull required before publishing",@"detail":@"A prior write had an uncertain result or conflict. Inspect the current server sentence first."}];
        [rows addObject:@{@"title":@"Sign out",@"detail":@"Clear this session and its matching remembered account.",@"action":@"logout"}];
    }
    self.rows=rows;[self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {return self.rows.count;}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *row=self.rows[indexPath.row];
    NSString *detail=row[@"detail"];
    CGFloat width=MAX(160,tableView.bounds.size.width-58);
    CGRect bounds=[detail?:@"" boundingRectWithSize:CGSizeMake(width,CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:15]} context:nil];
    return MAX(56,ceil(bounds.size.height)+36);
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[tableView dequeueReusableCellWithIdentifier:@"storyteller-sync"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"storyteller-sync"];
    NSDictionary *row=self.rows[indexPath.row];cell.textLabel.text=row[@"title"];cell.textLabel.numberOfLines=0;
    cell.detailTextLabel.text=row[@"detail"];cell.detailTextLabel.numberOfLines=0;cell.detailTextLabel.font=[UIFont systemFontOfSize:15];
    cell.selectionStyle=row[@"action"]?UITableViewCellSelectionStyleDefault:UITableViewCellSelectionStyleNone;
    cell.accessoryType=row[@"action"]?UITableViewCellAccessoryDisclosureIndicator:UITableViewCellAccessoryNone;
    cell.accessibilityTraits=row[@"action"]?UIAccessibilityTraitButton:UIAccessibilityTraitStaticText;
    return cell;
}
- (void)login {
    if(![self contextValid]){[self failStale];return;}
    NSURL *origin=RBStorytellerOrigin(self.binding[@"origin"]);if(!origin)return;
    __weak RBStorytellerReaderController *weakSelf=self;
    RBStorytellerLoginController *login=[[RBStorytellerLoginController alloc] initWithOrigin:origin completion:^(RBStorytellerSession *account){
        RBStorytellerReaderController *owner=weakSelf;
        if(!owner||owner.closed||![owner.navigationController.viewControllers containsObject:owner]){[account invalidate];return;}
        if(!MatchesAccount(account,owner.binding)){[account invalidate];owner.message=@"This is not the account that acquired the book. Sign in to the acquiring account.";}
        else{owner.account=account;if(owner.sessionChanged)owner.sessionChanged(account);owner.message=@"Account verified. Choose a position action.";}
        [owner.navigationController popToViewController:owner animated:YES];[owner rebuild];
    }];
    [self.navigationController pushViewController:login animated:YES];
}
- (void)prepareChapter:(NSString *)chapter completion:(void (^)(NSDictionary *))completion {
    if(!chapter.length||![self.publication.chapterPaths containsObject:chapter]||!self.worker){self.message=@"The position does not identify a readable chapter.";[self rebuild];return;}
    NSUInteger intent=++self.intent;self.preparing=YES;self.message=@"Resolving the exact native sentence…";[self rebuild];
    RBTextAudit *publication=self.publication;NSDictionary *options=self.options;
    __weak RBStorytellerReaderController *weakSelf=self;
    dispatch_async(self.worker,^{@autoreleasepool{
        publication.renderOptions=options;
        NSDictionary *rendered=[publication renderChapter:chapter error:nil];
        dispatch_async(dispatch_get_main_queue(),^{
            RBStorytellerReaderController *owner=weakSelf;
            if(!owner||owner.closed||owner.intent!=intent)return;
            owner.preparing=NO;
            if(![owner contextValid]){[owner failStale];return;}
            if(!rendered){owner.message=@"The native chapter could not be prepared.";[owner rebuild];return;}
            completion(rendered);
        });
    }});
}
- (void)preparePublish:(BOOL)listening {
    if(self.requiresPull||![self contextValid]){[self failStale];return;}
    RBReadingPositionCoordinator *positions=[[RBReadingPositionCoordinator alloc] initWithSnapshot:self.snapshot defaultChapter:nil];
    NSDictionary *anchor=listening?positions.listeningPosition:positions.readingPosition;
    NSString *chapter=anchor[@"chapter"];
    [self clearPreview];__weak RBStorytellerReaderController *weakSelf=self;
    [self prepareChapter:chapter completion:^(NSDictionary *rendered){
        RBStorytellerReaderController *owner=weakSelf;if(!owner)return;
        NSDictionary *locator=listening?RBSTLocatorForListening(chapter,rendered,anchor):RBSTLocatorForReading(chapter,rendered,[anchor[@"textAnchor"] unsignedIntegerValue]);
        NSDictionary *preview=locator?RBSTResolveLocator(locator,chapter,rendered):nil;
        NSString *sentence=preview?Sentence(preview,rendered):nil;
        if(!sentence.length){owner.message=@"The saved anchor is not inside one unique verified narrated sentence. Return to the book and choose a timed passage.";[owner rebuild];return;}
        owner.targetChapter=chapter;owner.targetRender=rendered;owner.targetLocator=locator;owner.previewText=sentence;owner.previewListening=listening;
        owner.message=listening?@"Confirm publication of the saved listening sentence. The exact local audio offset is preserved.":@"Confirm publication of the saved reading sentence. The local reading anchor is preserved.";
        [owner rebuild];
    }];
}
- (void)receiveResult:(NSDictionary *)result {
    self.operation=nil;
    if(!self.account.isValid){
        self.account=nil;if(self.sessionChanged)self.sessionChanged(nil);
    }
    NSString *status=result[@"status"];
    BOOL wrote=self.writeInFlight;self.writeInFlight=NO;
    if([status isEqual:@"writeOutcomeUnknown"]||[status hasPrefix:@"conflict"])[self setPullRequired:YES];
    else if([status isEqual:@"noPosition"]||(wrote&&([status isEqual:@"published"]||[status isEqual:@"failed"]||[status isEqual:@"cancelled"])))[self setPullRequired:NO];
    [self clearPreview];
    self.message=result[@"message"]?:@"The position request ended.";
    if(self.closed)return;
    if(![self contextValid]){
        if([status isEqual:@"remote"]||[status isEqual:@"conflict"])[self setPullRequired:YES];
        [self failStale];return;
    }
    if(![status isEqual:@"remote"]&&![status isEqual:@"conflict"]){[self rebuild];return;}
    self.remoteResult=result;
    [self setPullRequired:YES]; // Clear only after the remote sentence is fully previewable.
    NSString *chapter=ExactChapter(self.publication,result[@"remote"][@"locator"][@"href"]);
    if(!chapter){self.message=@"The remote sentence does not identify an exact chapter in this edition. Pull again before publishing.";[self rebuild];return;}
    __weak RBStorytellerReaderController *weakSelf=self;
    [self prepareChapter:chapter completion:^(NSDictionary *rendered){
        RBStorytellerReaderController *owner=weakSelf;if(!owner)return;
        NSDictionary *preview=RBSTPreviewRemote(result[@"remote"],result[@"edition"],owner.binding,chapter,rendered);
        NSString *sentence=preview?Sentence(preview,rendered):nil;
        if(!sentence.length){[owner setPullRequired:YES];owner.message=@"The remote sentence is not uniquely verified in the prepared chapter. No local anchor changed; pull again before publishing.";[owner rebuild];return;}
        if([status isEqual:@"remote"])[owner setPullRequired:NO];
        owner.targetChapter=chapter;owner.targetRender=rendered;owner.targetLocator=preview[@"locator"];owner.previewText=sentence;owner.remoteResult=result;
        owner.message=[status isEqual:@"conflict"]?@"Server conflict. The remote sentence is shown; no overwrite was attempted.":@"Remote sentence verified. Explicitly choose which local anchor to update.";
        [owner rebuild];
    }];
}
- (void)startPosition:(BOOL)publish {
    if(self.operation||self.preparing||![self contextValid]||!MatchesAccount(self.account,self.binding)){[self failStale];return;}
    if(publish&&(self.requiresPull||!self.targetLocator||self.remoteResult))return;
    NSNumber *timestamp=publish?@((long long)floor([NSDate date].timeIntervalSince1970*1000.0)):nil;
    __weak RBStorytellerReaderController *weakSelf=self;
    self.operation=[RBStorytellerSync operationForSession:self.account localPath:self.publication.bookPath
        locator:publish?self.targetLocator:nil chapter:self.targetChapter rendered:self.targetRender timestamp:timestamp completion:^(NSDictionary *result){
        [weakSelf receiveResult:result];
    }];
    if(!self.operation){self.message=@"The account or saved edition association no longer matches.";[self clearPreview];[self rebuild];return;}
    self.writeInFlight=publish;
    // Conservatively block another publication for this binding if the
    // sheet is destroyed before the transport reports a definite outcome.
    if(publish)[self setPullRequired:YES];
    self.message=@"Rechecking local SHA-256 and live server edition. Keep this screen open.";
    [self clearPreview];[self rebuild];[self.operation start];
}
- (void)performAction:(NSString *)action {
    if(!action||self.closed)return;
    if([action isEqual:@"cancel"]){if(self.operation)[self.operation cancel];else{
        if(self.remoteResult&&!self.targetRender)[self setPullRequired:YES];
        self.intent++;self.preparing=NO;[self clearPreview];self.message=@"Cancelled.";[self rebuild];
    }return;}
    if(self.preparing||self.operation)return;
    if([action isEqual:@"discard"]){[self clearPreview];self.message=@"Preview discarded. No local anchor changed.";[self rebuild];return;}
    if([action isEqual:@"logout"]){
        BOOL removed=[self.account forgetAndInvalidate];self.account=nil;if(self.sessionChanged)self.sessionChanged(nil);
        self.message=removed?@"Signed out.":@"Active session cleared; remembered-account removal failed. Use Forget on sign-in.";[self clearPreview];[self rebuild];return;
    }
    if(![self contextValid]){[self failStale];return;}
    if([action isEqual:@"login"]){[self login];return;}
    if(!MatchesAccount(self.account,self.binding)){[self clearPreview];[self rebuild];return;}
    if([action isEqual:@"pull"])[self startPosition:NO];
    else if([action isEqual:@"reading"]||[action isEqual:@"listening"])[self preparePublish:[action isEqual:@"listening"]];
    else if([action isEqual:@"confirmPublish"])[self startPosition:YES];
    else if([action isEqual:@"applyReading"]||[action isEqual:@"applyListening"]){
        if(!self.remoteResult||!self.targetRender||!self.apply)return;
        BOOL ok=self.apply(self.remoteResult,self.targetChapter,self.targetRender,[action isEqual:@"applyListening"]);
        if(ok){[self setPullRequired:NO];[self done];}else{[self setPullRequired:YES];[self clearPreview];self.message=@"The verified location could not be committed. No local anchor was applied. Pull again before publishing.";[self rebuild];}
    }
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if(indexPath.row<(NSInteger)self.rows.count)[self performAction:self.rows[indexPath.row][@"action"]];
}
@end
