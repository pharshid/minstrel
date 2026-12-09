#import "RBStorytellerLiveValidation.h"
#import "RBStorytellerLiveReaderValidation.h"
#import "RBStorytellerLogin.h"
#import "RBStorytellerAcquisition.h"
#import "RBStorytellerPosition.h"
#import "RBStorytellerSync.h"
#import "RBOPDSController.h"
#import "RBOPDSCatalog.h"
#import "RBTextAudit.h"
#import "RBReadingPositionCoordinator.h"
#import <dispatch/dispatch.h>
#import <math.h>

// This exact independently generated fixture contains one spoken SMIL
// fragment and a second untimed section. No personal book may be modified.
static NSString *const FixtureSHA=@"bd91e78b36f5bd81bbcb11ec6e6f716b52899a83bf1f9b157d4f25a5e97b1eb0";
static NSString *const FixtureTitle=@"Native Timed Plain Fixture";
static NSString *const FixtureChapter=@"Book/reader.xhtml";
static NSString *const FixtureNoteChapter=@"Book/notes.xhtml";
static NSString *const FixtureFragment=@"spoken";

static NSString *Argument(NSArray *arguments,NSString *prefix){
    NSString *value=nil;
    for(NSString *arg in arguments)if([arg hasPrefix:prefix]){
        if(value)return nil;value=[arg substringFromIndex:prefix.length];
    }
    return value;
}
static NSString *UUIDValue(NSString *value){
    if(value.length!=36)return nil;
    NSString *uuid=[[[NSUUID alloc] initWithUUIDString:value] UUIDString];
    return uuid&&[uuid caseInsensitiveCompare:value]==NSOrderedSame?uuid.lowercaseString:nil;
}
static NSString *ReportPath(void){
    return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject stringByAppendingPathComponent:@"native-storyteller-live-result.plist"];
}
@interface RBSTLiveValidationController : UIViewController
@property(nonatomic,strong) NSURL *origin;
@property(nonatomic,copy) NSString *bookUUID,*formatUUID,*localPath;
@property(nonatomic,strong) RBStorytellerSession *account;
@property(nonatomic,strong) id transfer;
@property(nonatomic,strong) RBStorytellerSync *sync;
@property(nonatomic,strong) NSMutableDictionary *report,*checks;
@property(nonatomic,strong) UILabel *label;
@property(nonatomic,strong) NSDictionary *rendered,*locator;
@property(nonatomic,strong) NSNumber *publishedTimestamp;
@property(nonatomic) BOOL started,finished;
@end

@implementation RBSTLiveValidationController
- (void)viewDidLoad {
    [super viewDidLoad];self.title=@"Storyteller Live Test";
    self.view.backgroundColor=[UIColor whiteColor];
    self.label=[[UILabel alloc] initWithFrame:CGRectInset(self.view.bounds,24,24)];
    self.label.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    self.label.numberOfLines=0;self.label.textAlignment=NSTextAlignmentCenter;
    [self.view addSubview:self.label];
    self.report=[@{@"runID":[NSUUID UUID].UUIDString,@"startedAt":[NSDate date],@"origin":self.origin.absoluteString,
        @"bookUUID":self.bookUUID,@"formatUUID":self.formatUUID,@"fixtureSHA256":FixtureSHA,
        @"testScope":@"Only generated read-aloud fixture; publish only when no position exists.",@"sessionPersisted":@NO,
        @"positionWriteAttempted":@NO,@"positionWriteAcknowledged":@NO} mutableCopy];
    self.checks=[NSMutableDictionary dictionary];self.report[@"checks"]=self.checks;
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"Cancel" style:UIBarButtonItemStylePlain target:self action:@selector(cancelTest)];
    [self updatePhase:@"preparing" message:@"Preparing ordinary device authorization. The test will download only the synthetic fixture and perform a position round trip only if its remote position is empty."];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if(self.started)return;self.started=YES;
    __weak RBSTLiveValidationController *weakSelf=self;
    RBStorytellerLoginController *login=RBStorytellerValidationLogin(self.origin,^(NSDictionary *status){
        RBSTLiveValidationController *owner=weakSelf;
        if(!owner||owner.finished)return;
        owner.report[@"login"]=status;
        [owner updatePhase:status[@"phase"] message:status[@"message"]];
    },^(RBStorytellerSession *session){
        RBSTLiveValidationController *owner=weakSelf;
        if(!owner||owner.finished){[session invalidate];return;}
        owner.account=session;[owner.report removeObjectForKey:@"login"];
        owner.checks[@"liveDeviceAuthorizationAndAccountVerified"]=@(session.isValid);
        [owner.navigationController popToViewController:owner animated:YES];
        [owner loadCatalog];
    });
    if(!login){[self finish:NO message:@"Could not create the isolated sign-in controller."];return;}
    [self.navigationController pushViewController:login animated:NO];
}
- (void)updatePhase:(NSString *)phase message:(NSString *)message {
    self.report[@"phase"]=phase?:@"unknown";self.report[@"message"]=message?:@"";
    self.report[@"updatedAt"]=[NSDate date];self.label.text=message;
    [self.report writeToFile:ReportPath() atomically:YES];
}
- (void)finish:(BOOL)ok message:(NSString *)message {
    if(self.finished)return;self.finished=YES;
    [self.account invalidate];self.account=nil;self.transfer=nil;self.sync=nil;
    [self.report removeObjectForKey:@"login"];
    self.report[@"ok"]=@(ok);self.report[@"finishedAt"]=[NSDate date];
    self.navigationItem.rightBarButtonItem=nil;
    [self updatePhase:ok?@"passed":@"failed" message:message];
}
- (void)cancelTest {
    if(self.finished)return;
    if(self.sync){[self updatePhase:@"cancelling" message:@"Cancelling position operation; a dispatched write may still have reached the server."];[self.sync cancel];return;}
    RBSTCancelValidationTransfer(self.transfer);
    [self finish:NO message:@"Validation cancelled."];
}
- (void)loadCatalog {
    if(self.finished||!self.account.isValid){[self finish:NO message:@"The user-approved session is no longer valid."];return;}
    [self updatePhase:@"catalog" message:@"Reading the authenticated Storyteller catalog."];
    NSURL *url=[NSURL URLWithString:@"/opds/v2/books" relativeToURL:self.origin].absoluteURL;
    __weak RBSTLiveValidationController *weakSelf=self;
    self.transfer=RBSTValidationTransfer(self.account,url,YES,@"",^(NSDictionary *catalog,NSError *error){
        RBSTLiveValidationController *owner=weakSelf;
        if(!owner||owner.finished)return;owner.transfer=nil;
        if(error||!catalog){[owner finish:NO message:error.localizedDescription?:@"Could not load the catalog."];return;}
        NSArray *rows=[catalog[@"rows"] isKindOfClass:[NSArray class]]?catalog[@"rows"]:nil;
        NSURL *file=nil;NSUInteger count=0;
        for(NSDictionary *row in rows){
            if([row[@"kind"] integerValue]==RBOPDSEPUB&&[RBSTReadaloudBookUUID(owner.origin,row[@"URL"]) isEqual:owner.bookUUID]){
                count++;file=row[@"URL"];
            }
        }
        owner.checks[@"liveAuthenticatedOPDSCatalog"]=@YES;
        owner.checks[@"liveCatalogContainsExactlyOneFixtureAcquisition"]=@(count==1&&file!=nil);
        owner.report[@"catalogSupportedRows"]=@(rows.count);
        if(count!=1||!file){[owner finish:NO message:@"The authenticated catalog did not expose the expected synthetic read-aloud acquisition."];return;}
        [owner acquireFile:file];
    });
    if(!self.transfer)[self finish:NO message:@"Could not start the exact authenticated catalog request."];
}
- (void)acquireFile:(NSURL *)file {
    [self updatePhase:@"acquisition" message:@"Downloading and verifying the synthetic read-aloud EPUB."];
    __weak RBSTLiveValidationController *weakSelf=self;
    self.transfer=RBSTValidationTransfer(self.account,file,NO,FixtureTitle,^(NSDictionary *result,NSError *error){
        RBSTLiveValidationController *owner=weakSelf;
        if(!owner||owner.finished)return;owner.transfer=nil;
        if(error||!result){[owner finish:NO message:error.localizedDescription?:@"Read-aloud download failed."];return;}
        NSString *path=result[@"path"];
        NSDictionary *binding=RBSTLoadAcquiredBinding(RBSTBindingDirectory(),path.lastPathComponent);
        BOOL valid=[result[@"editionVerified"] boolValue]&&[result[@"bindingSaved"] boolValue]&&
            [binding[@"sha256"] isEqual:FixtureSHA]&&[binding[@"bookUUID"] isEqual:owner.bookUUID]&&
            [binding[@"formatUUID"] isEqual:owner.formatUUID]&&[binding[@"origin"] isEqual:owner.origin.absoluteString];
        owner.checks[@"liveDownloadVerifiedAndBindingSaved"]=@(valid);
        if(!valid){[owner finish:NO message:@"The acquired edition did not match the independently generated fixture. No position write was attempted."];return;}
        owner.localPath=path;owner.report[@"downloadFilename"]=path.lastPathComponent;
        owner.report[@"downloadSHA256"]=binding[@"sha256"];
        [owner renderFixtureWithBinding:binding];
    });
    if(!self.transfer)[self finish:NO message:@"Could not start the exact read-aloud acquisition."];
}
- (void)renderFixtureWithBinding:(NSDictionary *)binding {
    [self updatePhase:@"rendering" message:@"Preparing the downloaded EPUB with the ordinary native renderer."];
    NSString *path=self.localPath;
    __weak RBSTLiveValidationController *weakSelf=self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{
        @autoreleasepool {
            RBStorytellerEdition *proof=[RBStorytellerEdition verifyLocalPath:path metadata:binding cancelled:nil];
            RBTextAudit *publication=[RBTextAudit new];
            NSError *error=nil;NSDictionary *rendered=nil;
            BOOL prepared=proof&&[publication prepareBookAtPath:path error:&error]&&
                [publication.bookTitle isEqual:FixtureTitle]&&publication.chapterPaths.count==2&&
                [publication.chapterPaths containsObject:FixtureChapter]&&[publication.chapterPaths containsObject:FixtureNoteChapter];
            if(prepared)rendered=[publication renderChapter:FixtureChapter error:&error];
            NSValue *range=rendered[@"ranges"][FixtureFragment];
            NSDictionary *locator=range&&[rendered[@"cues"] count]==1&&range.rangeValue.length?
                RBSTLocatorForReading(FixtureChapter,rendered,range.rangeValue.location):nil;
            NSDictionary *resolved=locator?RBSTResolveLocator(locator,FixtureChapter,rendered):nil;
            BOOL valid=prepared&&[resolved[@"fragment"] isEqual:FixtureFragment]&&[resolved[@"cue"] isEqual:@0]&&[proof matchesLocalFileAndMetadata:binding];
            dispatch_async(dispatch_get_main_queue(),^{
                RBSTLiveValidationController *owner=weakSelf;if(!owner||owner.finished)return;
                owner.checks[@"liveDownloadedFixtureHashAndRenderedSentence"]=@(valid);
                if(!valid){[owner finish:NO message:error.localizedDescription?:@"The verified fixture did not render its expected single spoken fragment."];return;}
                owner.rendered=rendered;owner.locator=locator;
                if([[NSProcessInfo processInfo].arguments containsObject:@"--verify-storyteller-reader-live"]){
                    if(!RBSTBeginLiveReaderValidation(owner.view.window,owner.account,owner.localPath,binding,locator,owner.report)){
                        [owner finish:NO message:@"The exact synthetic reader validation handoff was refused."];return;
                    }
                    owner.finished=YES;owner.account=nil;
                }else [owner pullInitial];
            });
        }
    });
}
- (void)startPositionWithTimestamp:(NSNumber *)timestamp completion:(void (^)(NSDictionary *))completion {
    if(self.finished)return;
    if(self.sync||!self.account.isValid){[self finish:NO message:@"The session or position operation is no longer available."];return;}
    __weak RBSTLiveValidationController *weakSelf=self;
    self.sync=[RBStorytellerSync operationForSession:self.account localPath:self.localPath
        locator:timestamp?self.locator:nil chapter:FixtureChapter rendered:self.rendered timestamp:timestamp completion:^(NSDictionary *result){
        RBSTLiveValidationController *owner=weakSelf;if(!owner||owner.finished)return;
        owner.sync=nil;owner.report[@"lastPositionStatus"]=result[@"status"]?:@"unknown";
        if([result[@"status"] isEqual:@"writeOutcomeUnknown"]){
            owner.report[@"uncertainProposal"]=result[@"proposal"]?:@{};
            [owner finish:NO message:result[@"message"]];return;
        }
        completion(result);
    }];
    if(!self.sync){[self finish:NO message:@"Could not construct a bound position operation."];return;}
    [self.sync start];
}
- (BOOL)verifyRemote:(NSDictionary *)result expectedTimestamp:(NSNumber *)timestamp {
    NSDictionary *response=result[@"remote"];
    if(![response[@"locator"] isEqual:self.locator]||
       (timestamp&&![response[@"timestamp"] isEqual:timestamp]))return NO;
    NSDictionary *preview=RBSTPreviewRemote(response,result[@"edition"],result[@"metadata"],FixtureChapter,self.rendered);
    if(![preview[@"fragment"] isEqual:FixtureFragment])return NO;
    // In-memory local anchors only, never the ordinary reader's database.
    RBReadingPositionCoordinator *positions=[[RBReadingPositionCoordinator alloc] initWithSnapshot:nil defaultChapter:FixtureNoteChapter];
    [positions recordReadingChapter:FixtureNoteChapter textAnchor:3];
    NSDictionary *cue=[self.rendered[@"cues"] firstObject];
    [positions recordListeningChapter:FixtureChapter cueIndex:0 cue:cue offset:0.2 textAnchor:[preview[@"textAnchor"] unsignedIntegerValue]];
    NSDictionary *original=positions.snapshot,*reading=positions.readingPosition,*listening=positions.listeningPosition;
    NSDictionary *readPreview=RBSTSnapshotWithSharedSentence(original,response[@"locator"],FixtureChapter,self.rendered,NO);
    NSDictionary *listenPreview=RBSTSnapshotWithSharedSentence(original,response[@"locator"],FixtureChapter,self.rendered,YES);
    RBReadingPositionCoordinator *r=[[RBReadingPositionCoordinator alloc] initWithSnapshot:readPreview defaultChapter:nil];
    RBReadingPositionCoordinator *l=[[RBReadingPositionCoordinator alloc] initWithSnapshot:listenPreview defaultChapter:nil];
    BOOL preserved=readPreview&&listenPreview&&[r.listeningPosition isEqual:listening]&&
        [l.readingPosition isEqual:reading]&&[l.listeningPosition[@"offset"] isEqual:@0]&&
        !r.followsPlayback&&!l.followsPlayback&&[positions.snapshot isEqual:original];
    self.checks[@"liveRemotePreviewPreservesIndependentLocalAnchors"]=@(preserved);
    return preserved;
}
- (void)pullInitial {
    [self updatePhase:@"initialPull" message:@"Verifying the current server edition and reading its shared position."];
    __weak RBSTLiveValidationController *weakSelf=self;
    [self startPositionWithTimestamp:nil completion:^(NSDictionary *result){
        RBSTLiveValidationController *owner=weakSelf;if(!owner||owner.finished)return;
        NSString *status=result[@"status"];
        owner.checks[@"liveInitialPositionRequest"]=@([status isEqual:@"remote"]||[status isEqual:@"noPosition"]);
        if([status isEqual:@"remote"]){
            BOOL valid=[owner verifyRemote:result expectedTimestamp:nil];
            owner.report[@"roundTripSkipped"]=@"An existing remote position was preserved; no write attempted.";
            [owner finish:valid message:valid?@"Live authorization, acquisition and remote preview passed. Existing position preserved.":@"Existing remote position is not the expected test sentence; it was not changed."];
            return;
        }
        if(![status isEqual:@"noPosition"]){[owner finish:NO message:result[@"message"]?:@"Initial position request failed."];return;}
        owner.checks[@"liveInitialPositionWasEmpty"]=@YES;
        [owner publishFixture];
    }];
}
- (void)publishFixture {
    // The test was explicitly launched for this synthetic book and verified
    // the remote position was empty. No automatic retry or personal-book write.
    self.publishedTimestamp=@((long long)floor([NSDate date].timeIntervalSince1970*1000.0));
    self.report[@"positionWriteAttempted"]=@YES;self.report[@"proposalTimestamp"]=self.publishedTimestamp;
    [self updatePhase:@"publish" message:@"Publishing one test sentence to the empty synthetic book position."];
    __weak RBSTLiveValidationController *weakSelf=self;
    [self startPositionWithTimestamp:self.publishedTimestamp completion:^(NSDictionary *result){
        RBSTLiveValidationController *owner=weakSelf;if(!owner||owner.finished)return;
        BOOL ok=[result[@"status"] isEqual:@"published"];
        owner.checks[@"livePositionPOST204"]=@(ok);owner.report[@"positionWriteAcknowledged"]=@(ok);
        if(!ok){[owner finish:NO message:result[@"message"]?:@"Position publication failed."];return;}
        [owner verifyPublishedPosition];
    }];
}
- (void)verifyPublishedPosition {
    [self updatePhase:@"verifyPublished" message:@"Reading back the accepted sentence and its original timestamp."];
    __weak RBSTLiveValidationController *weakSelf=self;
    [self startPositionWithTimestamp:nil completion:^(NSDictionary *result){
        RBSTLiveValidationController *owner=weakSelf;if(!owner||owner.finished)return;
        BOOL ok=[result[@"status"] isEqual:@"remote"]&&[owner verifyRemote:result expectedTimestamp:owner.publishedTimestamp];
        owner.checks[@"livePositionReadbackMatchesPublication"]=@(ok);
        if(!ok){[owner finish:NO message:result[@"message"]?:@"The accepted position did not read back exactly."];return;}
        [owner verifyConflict];
    }];
}
- (void)verifyConflict {
    NSNumber *stale=@(self.publishedTimestamp.longLongValue-1);
    [self updatePhase:@"conflict" message:@"Verifying that an older test proposal is rejected and the accepted sentence remains."];
    __weak RBSTLiveValidationController *weakSelf=self;
    [self startPositionWithTimestamp:stale completion:^(NSDictionary *result){
        RBSTLiveValidationController *owner=weakSelf;if(!owner||owner.finished)return;
        BOOL ok=[result[@"status"] isEqual:@"conflict"]&&[result[@"proposal"][@"timestamp"] isEqual:stale]&&
            [owner verifyRemote:result expectedTimestamp:owner.publishedTimestamp];
        owner.checks[@"liveOlderProposal409PreservesNewerPosition"]=@(ok);
        [owner finish:ok message:ok?@"Live Storyteller authorization, OPDS, verified EPUB acquisition, position round trip and conflict rejection passed.":result[@"message"]?:@"The expected position conflict was not verified."];
    }];
}
@end

UIViewController *RBStorytellerLiveValidationRoot(NSArray *arguments){
    if(![[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"])return nil;
    NSString *address=Argument(arguments,@"--verify-storyteller-live=");
    if(!address)return nil;
    NSURL *origin=RBStorytellerOrigin(address);
    NSString *book=UUIDValue(Argument(arguments,@"--storyteller-validation-book="));
    NSString *format=UUIDValue(Argument(arguments,@"--storyteller-validation-format="));
    if(!origin||!book||!format)return nil;
    RBSTLiveValidationController *controller=[RBSTLiveValidationController new];
    controller.origin=origin;controller.bookUUID=book;controller.formatUUID=format;
    return [[UINavigationController alloc] initWithRootViewController:controller];
}
