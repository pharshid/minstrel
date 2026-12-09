#import "RBStorytellerReader.h"
#import "RBStorytellerLogin.h"
#import "RBStorytellerSync.h"
#import "RBStorytellerPosition.h"
#import "RBStorytellerAcquisition.h"
#import "RBReadingPositionCoordinator.h"
#import "RBTextAudit.h"
#import "RBReaderStyle.h"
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
// Keep transport diagnostics and acceptance evidence unchanged; only the
// presentation translates technical terms into an actionable reader message.
static NSString *SyncDisplayMessage(NSString *message){
    static NSDictionary *messages;static dispatch_once_t once;
    dispatch_once(&once,^{messages=@{
        @"Storyteller accepted the shared sentence. The local anchors were not changed.":@"Saved to Storyteller. Your reading and listening places are unchanged.",
        @"The publication may have reached the server. Pull before retrying; retain the original timestamp.":@"The save wasn't confirmed. Check the server position before trying again.",
        @"The server rejected the publication as a conflict. The current remote sentence could not be verified; the original proposal is retained.":@"Storyteller has a different position. Check it before saving again.",
        @"Conflict lookup cancelled. The original proposal is retained.":@"The server check was cancelled. Check its position before saving again.",
        @"Cancelled before a position write.":@"Cancelled. Nothing was saved to Storyteller.",
        @"No remote position is currently available.":@"There is no saved position on Storyteller yet.",
        @"Sign in to the same server and account that acquired this edition.":@"Sign in to the Storyteller account that downloaded this book.",
        @"The local EPUB no longer matches its saved edition association.":@"This copy of the book has changed. Download it from Storyteller again before syncing.",
        @"Local edition changed. No new position request was sent.":@"This copy of the book changed before syncing. Download it again before trying to sync.",
        @"The bound account or position request is no longer valid.":@"The account or saved position changed. Sign in again and check the server position.",
        @"Position and edition requests cannot follow redirects.":@"Storyteller redirected this request. Check that you are using the server's current address.",
        @"The Storyteller account session was rejected. Sign in again.":@"Sign in to Storyteller again to continue.",
        @"Session rejected. Saved-account removal failed; forget the account before signing in again.":@"Use Forget on the sign-in screen, then sign in again.",
        @"Unexpected position or edition response.":@"Storyteller returned an unexpected response. Check the server and try again.",
        @"This account is not permitted to access the requested position or edition.":@"This account does not have access to the book or its position. Check your Storyteller account.",
        @"The bound publication was not found.":@"This book is no longer available on Storyteller. Check the server library.",
        @"Invalid, changed or oversized server edition/position response.":@"Storyteller couldn't verify this book and position. Check the server before trying again.",
        @"The server read-aloud hash, ETag or edition has changed. Reacquire the book.":@"This book has changed on Storyteller. Download the updated copy before syncing.",
        @"The position or edition response exceeded its bound.":@"Storyteller returned a response that couldn't be read. Check the server before trying again.",
        @"Could not complete the trusted HTTPS edition/position request.":@"Storyteller couldn't be reached securely. Check the connection and server address, then try again.",
        @"The server's read-aloud edition changed or is unavailable. Reacquire the book.":@"This book has changed or is unavailable on Storyteller. Download its current copy before syncing.",
        @"The server's edition changed during verification.":@"The book changed on Storyteller while it was being checked. Download the current copy before syncing.",
        @"The server did not return the exact one-byte edition check.":@"Storyteller couldn't verify this copy of the book. Check the server before trying again.",
        @"Unexpected position write response.":@"Storyteller couldn't confirm the saved position. Check its position before trying again.",
        @"Remote position is not a supported verified-account sentence.":@"The server position couldn't be matched to a sentence in this book. Choose another position on Storyteller."
    };});
    return messages[message?:@""]?:message?:@"";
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
@property(nonatomic,copy) NSString *message,*targetChapter,*previewText,*announcedMessage;
@property(nonatomic) CGFloat measuredWidth;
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
    self.message=@"Sync one saved sentence with Storyteller. Your reading and listening places stay separate.";
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];self.title=@"Storyteller sync";RBStyleTableView(self.tableView);RBStyleNavigationController(self.navigationController);
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(backgrounded:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(contentSizeChanged:) name:UIContentSizeCategoryDidChangeNotification object:nil];
    [self rebuild];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];[self rebuild];
}
- (void)contentSizeChanged:(NSNotification *)notification {[self.tableView reloadData];}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];CGFloat width=self.tableView.bounds.size.width;
    if(fabs(width-self.measuredWidth)>0.5){self.measuredWidth=width;[self.tableView reloadData];}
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
    if(self.operation){[self.operation cancel];self.message=self.writeInFlight?@"The request stopped when you left Minstrel. A save already sent may still complete.":@"The request stopped when you left Minstrel. Choose an action to try again.";}
    else self.message=@"Choose an action to continue syncing.";
    [self rebuild];
}
- (BOOL)contextValid {
    return !self.closed&&self.current&&self.current()&&[UIApplication sharedApplication].applicationState==UIApplicationStateActive;
}
- (void)failStale {
    if(self.remoteResult||self.targetLocator)[self setPullRequired:YES];
    self.intent++;self.preparing=NO;[self clearPreview];self.message=@"Your book or position changed. Check the server position again before saving.";[self rebuild];
}
- (void)done {
    if(self.operation){self.message=self.writeInFlight?@"Stopping the request. A save already sent may still complete.":@"Stopping the request…";[self.operation cancel];[self rebuild];return;}
    if(self.remoteResult&&!self.targetRender)[self setPullRequired:YES];
    self.closed=YES;self.intent++;self.preparing=NO;[self clearPreview];
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)rebuild {
    NSMutableArray *rows=[NSMutableArray array];
    NSString *identity=MatchesAccount(self.account,self.binding)?[NSString stringWithFormat:@"Signed in as %@",self.account.username]:@"Sign in to the account that downloaded this book.";
    [rows addObject:@{@"title":@"Storyteller account",@"detail":[NSString stringWithFormat:@"%@\n%@",self.binding[@"origin"]?:@"",identity]}];
    NSString *displayMessage=SyncDisplayMessage(self.message);
    [rows addObject:@{@"title":self.preparing||self.operation?@"Working…":self.targetRender?@"Review position":@"Sync position",@"detail":displayMessage,@"busy":@(self.preparing||self.operation!=nil)}];
    if(self.preparing||self.operation){
        [rows addObject:@{@"title":@"Cancel request",@"detail":self.writeInFlight?@"A save already sent to Storyteller may still complete.":@"Stop checking this position.",@"action":@"cancel"}];
    }else if(!MatchesAccount(self.account,self.binding)){
        [rows addObject:@{@"title":@"Sign in",@"detail":@"Use the account that downloaded this book.",@"action":@"login",@"disclosure":@YES}];
    }else if(self.targetRender&&self.targetLocator){
        [rows addObject:@{@"title":ChapterTitle(self.publication,self.targetChapter),@"detail":self.previewText?:@""}];
        if(self.remoteResult){
            NSNumber *stamp=self.remoteResult[@"remote"][@"timestamp"];
            NSDate *date=[NSDate dateWithTimeIntervalSince1970:stamp.doubleValue/1000.0];
            NSString *when=[NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle];
            [rows addObject:@{@"title":@"Saved on Storyteller",@"detail":when?:@""}];
            [rows addObject:@{@"title":@"Use for reading",@"detail":@"Move your reading place to this sentence. Your listening place stays as it is.",@"action":@"applyReading",@"icon":@"bookmark"}];
            [rows addObject:@{@"title":@"Use for listening",@"detail":@"Save this sentence as your listening place. Your reading place stays as it is, and playback stays paused.",@"action":@"applyListening",@"icon":@"headphones"}];
        }else{
            [rows addObject:@{@"title":self.previewListening?@"Save listening place to server":@"Save reading place to server",
                @"detail":@"Replace this book's saved position on Storyteller. Your two local places stay as they are.",@"action":@"confirmPublish",@"icon":self.previewListening?@"headphones":@"bookmark"}];
        }
        [rows addObject:@{@"title":@"Cancel preview",@"action":@"discard"}];
    }else{
        [rows addObject:@{@"title":@"Check server position",@"detail":@"Preview your saved sentence before choosing whether to use it here.",@"action":@"pull",@"icon":@"download",@"disclosure":@YES}];
        if(!self.requiresPull){
            [rows addObject:@{@"title":@"Save reading place…",@"detail":@"Review the narrated sentence at your reading place before saving it.",@"action":@"reading",@"icon":@"bookmark",@"disclosure":@YES}];
            if([self.snapshot[@"resource"] length])[rows addObject:@{@"title":@"Save listening place…",@"detail":@"Storyteller will resume from the start of the sentence.",@"action":@"listening",@"icon":@"headphones",@"disclosure":@YES}];
        }else [rows addObject:@{@"title":@"Check the server before saving",@"detail":@"Review the current server position before trying another save."}];
        [rows addObject:@{@"title":@"Sign out",@"detail":@"Clear this session and the remembered sign-in on this iPad.",@"action":@"logout"}];
    }
    self.rows=rows;[self.tableView reloadData];
    if(self.isViewLoaded&&self.view.window&&![self.announcedMessage isEqual:displayMessage]){
        self.announcedMessage=displayMessage;
        if(UIAccessibilityIsVoiceOverRunning()&&displayMessage.length)UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,displayMessage);
    }
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {return self.rows.count;}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *row=self.rows[indexPath.row];
    CGFloat width=MAX(100,tableView.bounds.size.width-72-([row[@"icon"] length]?40:0)-([row[@"disclosure"] boolValue]||[row[@"busy"] boolValue]?36:0));
    UIFont *body=[UIFont preferredFontForTextStyle:UIFontTextStyleBody],*detail=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    CGRect titleBounds=[(row[@"title"]?:@"") boundingRectWithSize:CGSizeMake(width,CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName:body} context:nil];
    CGRect detailBounds=[(row[@"detail"]?:@"") boundingRectWithSize:CGSizeMake(width,CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName:detail} context:nil];
    return MAX(52,ceil(titleBounds.size.height)+ceil(detailBounds.size.height)+(detailBounds.size.height>0?28:24));
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[tableView dequeueReusableCellWithIdentifier:@"storyteller-sync"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"storyteller-sync"];
    RBStyleCell(cell);NSDictionary *row=self.rows[indexPath.row];NSString *action=row[@"action"];
    cell.textLabel.text=row[@"title"];cell.textLabel.numberOfLines=0;cell.detailTextLabel.text=row[@"detail"];cell.detailTextLabel.numberOfLines=0;
    cell.textLabel.textColor=action?RBReaderAccent(nil):[UIColor colorWithWhite:0.13 alpha:1];
    cell.imageView.image=RBReaderIcon(row[@"icon"],24);cell.imageView.tintColor=RBReaderAccent(nil);
    cell.selectionStyle=action?UITableViewCellSelectionStyleDefault:UITableViewCellSelectionStyleNone;
    cell.accessoryView=nil;cell.accessoryType=[row[@"disclosure"] boolValue]?UITableViewCellAccessoryDisclosureIndicator:UITableViewCellAccessoryNone;
    if([row[@"busy"] boolValue]){UIActivityIndicatorView *spinner=[[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];[spinner startAnimating];cell.accessoryView=spinner;}
    cell.isAccessibilityElement=YES;cell.accessibilityLabel=[row[@"detail"] length]?[NSString stringWithFormat:@"%@. %@",row[@"title"]?:@"",row[@"detail"]]:row[@"title"];
    cell.accessibilityValue=[row[@"busy"] boolValue]?@"In progress":nil;
    cell.accessibilityTraits=action?UIAccessibilityTraitButton:UIAccessibilityTraitStaticText;
    return cell;
}
- (void)login {
    if(![self contextValid]){[self failStale];return;}
    NSURL *origin=RBStorytellerOrigin(self.binding[@"origin"]);if(!origin)return;
    __weak RBStorytellerReaderController *weakSelf=self;
    RBStorytellerLoginController *login=[[RBStorytellerLoginController alloc] initWithOrigin:origin completion:^(RBStorytellerSession *account){
        RBStorytellerReaderController *owner=weakSelf;
        if(!owner||owner.closed||![owner.navigationController.viewControllers containsObject:owner]){[account invalidate];return;}
        if(!MatchesAccount(account,owner.binding)){[account invalidate];owner.message=@"Sign in to the account that downloaded this book.";}
        else{owner.account=account;if(owner.sessionChanged)owner.sessionChanged(account);owner.message=@"Signed in. Choose a position to check or save.";}
        [owner.navigationController popToViewController:owner animated:YES];[owner rebuild];
    }];
    [self.navigationController pushViewController:login animated:YES];
}
- (void)prepareChapter:(NSString *)chapter completion:(void (^)(NSDictionary *))completion {
    if(!chapter.length||![self.publication.chapterPaths containsObject:chapter]||!self.worker){self.message=@"This position couldn't be matched to a readable chapter.";[self rebuild];return;}
    NSUInteger intent=++self.intent;self.preparing=YES;self.message=@"Preparing the sentence preview…";[self rebuild];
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
            if(!rendered){owner.message=@"This chapter couldn't be opened. Try opening it in the reader first.";[owner rebuild];return;}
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
        if(!sentence.length){owner.message=@"This place is outside a verified narrated sentence. Choose a narrated passage in the book and try again.";[owner rebuild];return;}
        owner.targetChapter=chapter;owner.targetRender=rendered;owner.targetLocator=locator;owner.previewText=sentence;owner.previewListening=listening;
        owner.message=listening?@"Review this listening sentence before saving it. Your exact listening time stays saved on this iPad.":@"Review this reading sentence before saving it. Your reading place stays saved on this iPad.";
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
    if(!chapter){self.message=@"The server position can't be matched to a chapter in this copy. Check the server position before saving.";[self rebuild];return;}
    __weak RBStorytellerReaderController *weakSelf=self;
    [self prepareChapter:chapter completion:^(NSDictionary *rendered){
        RBStorytellerReaderController *owner=weakSelf;if(!owner)return;
        NSDictionary *preview=RBSTPreviewRemote(result[@"remote"],result[@"edition"],owner.binding,chapter,rendered);
        NSString *sentence=preview?Sentence(preview,rendered):nil;
        if(!sentence.length){[owner setPullRequired:YES];owner.message=@"This server position can't be matched to one narrated sentence in this copy. Check the server position before saving.";[owner rebuild];return;}
        if([status isEqual:@"remote"])[owner setPullRequired:NO];
        owner.targetChapter=chapter;owner.targetRender=rendered;owner.targetLocator=preview[@"locator"];owner.previewText=sentence;owner.remoteResult=result;
        owner.message=[status isEqual:@"conflict"]?@"Storyteller has a different position. Review its saved sentence below before choosing what to use.":@"Choose whether to use this sentence for reading or listening.";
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
    if(!self.operation){self.message=@"The account or this copy of the book has changed. Sign in again or download the book from Storyteller.";[self clearPreview];[self rebuild];return;}
    self.writeInFlight=publish;
    // Conservatively block another publication for this binding if the
    // sheet is destroyed before the transport reports a definite outcome.
    if(publish)[self setPullRequired:YES];
    self.message=@"Checking that this copy matches the book on Storyteller…";
    [self clearPreview];[self rebuild];[self.operation start];
}
- (void)performAction:(NSString *)action {
    if(!action||self.closed)return;
    if([action isEqual:@"cancel"]){if(self.operation)[self.operation cancel];else{
        if(self.remoteResult&&!self.targetRender)[self setPullRequired:YES];
        self.intent++;self.preparing=NO;[self clearPreview];self.message=@"Cancelled.";[self rebuild];
    }return;}
    if(self.preparing||self.operation)return;
    if([action isEqual:@"discard"]){[self clearPreview];self.message=@"Preview closed. Your reading and listening places are unchanged.";[self rebuild];return;}
    if([action isEqual:@"logout"]){
        BOOL removed=[self.account forgetAndInvalidate];self.account=nil;if(self.sessionChanged)self.sessionChanged(nil);
        self.message=removed?@"Signed out.":@"Signed out here, but the remembered account couldn't be removed. Use Forget on the sign-in screen.";[self clearPreview];[self rebuild];return;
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
        if(ok){[self setPullRequired:NO];[self done];}else{[self setPullRequired:YES];[self clearPreview];self.message=@"This position couldn't be saved on the iPad. Check the server position before trying again.";[self rebuild];}
    }
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if(indexPath.row<(NSInteger)self.rows.count)[self performAction:self.rows[indexPath.row][@"action"]];
}
@end
