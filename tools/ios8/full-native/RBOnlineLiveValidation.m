#if defined(RB_VALIDATION_MAILBOX) && RB_VALIDATION_MAILBOX
#import "RBOnlineLiveValidation.h"
#import "RBValidationMailbox.h"
#import "RBOPDSCatalog.h"
#import "RBOPDSController.h"
#import "RBRangeClient.h"
#import "RBRemotePublication.h"
#import "RBStorytellerAcquisition.h"
#import "RBStorytellerLogin.h"
#import "RBTextAudit.h"
#import "RBOnlineReadingWindow.h"
#import <AVFoundation/AVFoundation.h>
#import <dispatch/dispatch.h>
#include <math.h>

// Opt-in developer check. Only the normal authorization takes place before
// the authenticated catalog GET. All publication access is by bounded range.
static NSString *const Server=@"https://192.168.137.1:18443";
static NSString *const Edition=@"f497582d78b60c685d2d879addd57f5c98c8edc8a5d608965df9c8079fed4a4f";
static NSTimeInterval Now(void){return NSProcessInfo.processInfo.systemUptime;}
// Comparisons and logical operators produce int in Objective-C. The private
// report schema uses property-list booleans for every result flag.
static NSNumber *Flag(BOOL passed){return passed?@YES:@NO;}
static NSString *CachePath(NSString *part){
    NSString *base=NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES).firstObject;
    return [base stringByAppendingPathComponent:part];
}
static BOOL MatchesTitle(NSString *value){
    if(![value isKindOfClass:NSString.class]||!value.length||value.length>80)return NO;
    NSCharacterSet *breaks=[NSCharacterSet characterSetWithCharactersInString:@" \t\n\r\u00a0-‐‑–—,;:."];
    NSMutableArray *words=[NSMutableArray array];
    for(NSString *word in [value.lowercaseString componentsSeparatedByCharactersInSet:breaks])
        if(word.length)[words addObject:word];
    return [@[@"moby dick",@"moby dick or the whale",@"moby dick the whale"]
        containsObject:[words componentsJoinedByString:@" "]];
}

// The network implementation still checks every 206, strong ETag, size and
// hash. Verify the known edition on the first one-byte probe, before reading
// the directory. Counters measure successful payloads, excluding TLS overhead.
@interface RBLiveRanges : RBRangeClient {
    NSUInteger _reserved,_bytes,_requests;
    BOOL _accepted;
}
- (NSUInteger)bytes;
- (NSUInteger)requests;
- (BOOL)accepted;
@end
@implementation RBLiveRanges
- (NSUInteger)bytes {@synchronized(self){return _bytes;}}
- (NSUInteger)requests {@synchronized(self){return _requests;}}
- (BOOL)accepted {@synchronized(self){return _accepted;}}
- (BOOL)probe:(NSError **)error {
    BOOL valid=[super probe:error]&&self.size==1235991820ULL&&self.validator.length&&[self.sha256 isEqual:Edition];
    @synchronized(self){_accepted=valid;if(valid){_bytes++;_requests++;}}
    if(!valid)[self cancel];
    return valid;
}
- (NSData *)readFrom:(uint64_t)offset length:(NSUInteger)length error:(NSError **)error {
    @synchronized(self){
        if(!_accepted||length>32u*1024*1024-_reserved)return nil;
        _reserved+=length;
    }
    NSData *data=[super readFrom:offset length:length error:error];
    if(data)@synchronized(self){_bytes+=data.length;_requests++;}
    return data;
}
@end

// Diagnostics for the reader's own private cache, compiled only in Checks.
@interface RBRemotePublication (RBOnlineChecks)
@property(nonatomic,strong) RBRangeClient *client;
@property(nonatomic,copy) NSString *source;
@property(nonatomic,readonly) NSString *root;
@property(nonatomic,readonly) NSCondition *gate;
@property(nonatomic,readonly) NSSet *running;
@property(nonatomic,readonly) BOOL preparing;
@property(nonatomic,readonly) RBTextAudit *preparedIndex;
@end

@interface RBLivePublication : RBRemotePublication
@property(nonatomic,strong) NSCondition *audioGate;
@property(nonatomic,strong) NSMutableSet *warmed;
@property(nonatomic) BOOL warmFailed;
- (BOOL)waitForTracks:(NSArray *)tracks;
- (RBTextAudit *)waitForPreview;
- (BOOL)discard;
@end
@implementation RBLivePublication
// Leave all preexisting Checks cache generations alone. Each test generation
// gets an independent random source and is removed explicitly at the end.
- (void)trim:(NSString *)base {}
- (void)cancel {
    [super cancel];
    [self.audioGate lock];[self.audioGate broadcast];[self.audioGate unlock];
}
- (NSString *)audioArchive:(NSString *)member error:(NSError **)error {
    NSString *path=[super audioArchive:member error:error];
    [self.audioGate lock];
    if(path)[self.warmed addObject:member];else self.warmFailed=YES;
    [self.audioGate broadcast];[self.audioGate unlock];
    return path;
}
- (BOOL)waitForTracks:(NSArray *)tracks {
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:75];
    [self.audioGate lock];
    while(!self.cancelled&&!self.warmFailed&&self.warmed.count<tracks.count&&[self.audioGate waitUntilDate:deadline]){}
    BOOL ok=!self.cancelled&&!self.warmFailed&&[self.warmed isEqualToSet:[NSSet setWithArray:tracks]];
    [self.audioGate unlock];return ok;
}
- (RBTextAudit *)waitForPreview {
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:45];
    [self.gate lock];
    while(!self.cancelled&&self.preparing&&[self.gate waitUntilDate:deadline]){}
    RBTextAudit *book=(!self.cancelled&&!self.preparing)?self.preparedIndex:nil;
    [self.gate unlock];return book;
}
- (BOOL)discard {
    [self cancel];
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:10];
    [self.gate lock];
    while((self.preparing||self.running.count)&&[self.gate waitUntilDate:deadline]){}
    BOOL idle=!self.preparing&&!self.running.count;
    [self.gate unlock];
    if(!idle)return NO;
    NSString *path=self.root;
    if(!path)return YES;
    NSString *name=path.lastPathComponent;
    NSCharacterSet *hex=[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"];
    if(![path.stringByDeletingLastPathComponent isEqual:CachePath(@"MinstrelOnline-v1")]||
       name.length!=64||[name rangeOfCharacterFromSet:hex.invertedSet].location!=NSNotFound)return NO;
    NSFileManager *fm=NSFileManager.defaultManager;
    return ![fm fileExistsAtPath:path]||[fm removeItemAtPath:path error:nil];
}
@end

static BOOL SilentPreparation(NSString *path,NSDictionary *cue){
    if(!path.length||!cue)return NO;
    @autoreleasepool {
        @try {
            AVAudioPlayer *player=[[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:path] error:nil];
            player.volume=0;
            BOOL ok=player&&[player prepareToPlay]&&!player.playing&&player.volume==0&&
                isfinite(player.duration)&&player.duration>0&&player.duration>=[cue[@"end"] doubleValue];
            [player stop];return ok;
        }@catch(NSException *exception){return NO;}
    }
}

@interface RBOnlineExercise : NSObject
@property(atomic) BOOL cancelled;
@property(atomic,strong) RBLivePublication *active;
@property(nonatomic,strong) NSMutableDictionary *checks,*timings,*counts;
@property(nonatomic,copy) NSString *phase;
@property(nonatomic,copy) void(^progress)(NSString *);
@property(nonatomic,strong) NSSet *originalImages;
@property(nonatomic,strong) NSMutableSet *generatedImages;
- (void)cancel;
- (BOOL)exercise:(NSURL *)file session:(RBStorytellerSession *)session;
@end
@implementation RBOnlineExercise
- (void)cancel {self.cancelled=YES;[self.active cancel];}
- (BOOL)check:(NSString *)name passed:(BOOL)passed {
    self.checks[name]=Flag(passed);return passed&&!self.cancelled;
}
- (void)step:(NSString *)phase label:(NSString *)label {
    self.phase=phase;
    dispatch_async(dispatch_get_main_queue(),^{if(self.progress)self.progress(label);});
}
- (NSDictionary *)render:(NSString *)path reader:(RBTextAudit *)reader {
    if(!path.length||self.cancelled)return nil;
    NSDictionary *page=[reader renderChapter:path error:nil];
    for(NSDictionary *image in page[@"images"]){
        NSString *preview=image[@"previewPath"];
        if([preview.stringByDeletingLastPathComponent isEqual:CachePath(@"NativeTextImagePreviews-v1")]&&
           [preview.pathExtension isEqual:@"png"]&&![self.originalImages containsObject:preview.lastPathComponent])
            [self.generatedImages addObject:preview];
    }
    return page;
}
- (BOOL)verifyArtwork:(NSDictionary *)title reader:(RBTextAudit *)reader {
    [self step:@"artwork" label:@"Loading the title illustration…"];
    NSDictionary *image=[title[@"images"] firstObject];
    NSString *member=image[@"source"];
    if(![self check:@"titleImagePending" passed:[image[@"pending"] boolValue]&&member.length>0])return NO;
    double start=Now();
    if(![self check:@"imageMaterialized" passed:[reader.online materialize:member inFolder:reader.cache error:nil]])return NO;
    NSDictionary *full=[self render:reader.chapterPaths.firstObject reader:reader];
    NSDictionary *visible=[full[@"images"] firstObject];
    self.timings[@"titleImageSeconds"]=@(Now()-start);
    return [self check:@"imageRendered" passed:[visible[@"source"] isEqual:member]&&
        ![visible[@"pending"] boolValue]&&[visible[@"supported"] boolValue]&&
        [visible[@"width"] integerValue]>0&&[visible[@"height"] integerValue]>0&&
        [full[@"selectableText"] isEqual:title[@"selectableText"]]];
}
- (BOOL)verifyReading:(RBTextAudit *)reader meter:(RBLiveRanges *)meter {
    [self step:@"chapter" label:@"Opening the first chapter and checking narration cues…"];
    NSString *one=@"epub/text/chapter-1.xhtml",*two=@"epub/text/chapter-2.xhtml";
    NSUInteger index=[reader.chapterPaths indexOfObject:one];
    if(![self check:@"adjacentSpine" passed:index!=NSNotFound&&index+1<reader.chapterPaths.count&&
         [reader.chapterPaths[index+1] isEqual:two]])return NO;
    double start=Now();
    RBOnlineReadingWindow *window=[[RBOnlineReadingWindow alloc] initWithReader:reader options:reader.renderOptions];
    NSDictionary *first=[window displayChapter:one error:nil];
    self.timings[@"firstChapterSeconds"]=@(Now()-start);
    self.counts[@"firstChapterCharacters"]=@([first[@"text"] length]);
    self.counts[@"firstChapterCues"]=first[@"matched"]?:@0;
    NSDictionary *firstCue=[reader.cuesByChapter[one] firstObject],*nextCue=[reader.cuesByChapter[two] firstObject];
    NSString *current=firstCue[@"audio"],*next=nextCue[@"audio"];
    if(![self check:@"firstChapterMapped" passed:[first[@"text"] length]>100&&[first[@"total"] integerValue]==106&&
        [first[@"matched"] isEqual:first[@"total"]]&&current.length&&next.length&&![current isEqual:next]])return NO;
    [self step:@"narration" label:@"Preparing two narration tracks silently…"];
    RBLivePublication *remote=self.active;
    NSArray *tracks=@[current,next];
    start=Now();
    // Use the reader's background scheduler. Include just the visible and
    // adjacent tracks, leaving the rest of the audiobook on the server.
    [remote warmChapters:@[two] audio:tracks inFolder:reader.cache lease:reader];
    NSString *file=[reader extractAudio:current error:nil];
    BOOL ready=!self.cancelled&&SilentPreparation(file,firstCue);
    self.timings[@"currentAudioSeconds"]=@(Now()-start);
    if(![self check:@"currentAudioPrepared" passed:ready])return NO;
    if(![self check:@"adjacentWarmed" passed:[remote waitForTracks:tracks]&&
        [remote hasCachedChapter:two inFolder:reader.cache]])return NO;
    self.timings[@"bothTracksCachedSeconds"]=@(Now()-start);
    NSUInteger requests=meter.requests;
    [self step:@"adjacent" label:@"Checking the next chapter from the reading cache…"];
    start=Now();
    BOOL prepared=[window prepareIfCached:two];
    self.timings[@"prepareAdjacentTextSeconds"]=@(Now()-start);
    start=Now();
    NSDictionary *ahead=[window displayChapter:two error:nil];
    self.timings[@"preparedForwardSeconds"]=@(Now()-start);
    if(![self check:@"preparedForward" passed:prepared&&ahead&&window.reusedChapterCount==1])return NO;
    // Keep an independent uncached render as a reference for content and cost.
    start=Now();
    NSDictionary *following=[self render:two reader:reader];
    self.timings[@"adjacentChapterSeconds"]=@(Now()-start);
    self.counts[@"adjacentChapterCues"]=following[@"matched"]?:@0;
    if(![self check:@"adjacentChapterMapped" passed:[ahead[@"selectableText"] isEqual:following[@"selectableText"]]&&
        [ahead[@"ranges"] isEqual:following[@"ranges"]]&&[ahead[@"matched"] isEqual:following[@"matched"]]&&[following[@"text"] length]>100&&
        [following[@"total"] integerValue]==64&&[following[@"matched"] isEqual:following[@"total"]]])return NO;
    start=Now();
    BOOL primed=[reader prefetchAudio:next protecting:current error:nil];
    NSString *other=primed?[reader extractAudio:next error:nil]:nil;
    BOOL playable=reader.audioPrefetchHit&&reader.audioCacheHit&&reader.audioCacheCount==2&&
        !self.cancelled&&SilentPreparation(other,nextCue);
    self.timings[@"adjacentAudioSeconds"]=@(Now()-start);
    if(![self check:@"adjacentAudioPrepared" passed:playable])return NO;
    [self step:@"back" label:@"Checking the return to chapter one…"];
    start=Now();
    NSDictionary *back=[window displayChapter:one error:nil];
    self.timings[@"preparedBackSeconds"]=@(Now()-start);
    if(![self check:@"preparedReturn" passed:back==first&&window.reusedChapterCount==2])return NO;
    [window invalidate];
    start=Now();
    NSDictionary *again=[self render:one reader:reader];
    self.timings[@"backRenderSeconds"]=@(Now()-start);
    if(![self check:@"returnedToFirstChapter" passed:[again[@"selectableText"] isEqual:first[@"selectableText"]]&&
        [again[@"matched"] isEqual:first[@"matched"]]&&[file isEqual:[reader extractAudio:current error:nil]]&&reader.audioCacheHit])return NO;
    return [self check:@"cachedNavigationWithoutRequests" passed:requests==meter.requests];
}
- (BOOL)measure:(RBLivePublication *)remote meter:(RBLiveRanges *)meter preview:(BOOL)preview {
    NSString *prefix=preview?@"primed":@"cold";
    RBTextAudit *prepared=nil;
    if(preview){
        [self step:@"preview" label:@"Preparing a fresh catalog preview…"];
        double began=Now();
        [remote beginPreview];prepared=[remote waitForPreview];
        self.timings[@"catalogPreparationSeconds"]=@(Now()-began);
        if(![self check:@"previewPinned" passed:meter.accepted])return NO;
        if(![self check:@"previewIndexed" passed:prepared&&!prepared.indexCacheHit&&!prepared.structureCacheHit])return NO;
    }
    [self step:prefix label:preview?@"Opening from the catalog preview…":@"Opening the book over Wi-Fi…"];
    NSUInteger previous=meter.bytes;
    double start=Now();
    RBTextAudit *reader=[remote openForReading:nil];
    double opened=Now();
    NSString *first=reader.chapterPaths.firstObject;
    NSDictionary *title=[self render:first reader:reader];
    self.timings[[prefix stringByAppendingString:@"OpenSeconds"]]=@(opened-start);
    self.timings[[prefix stringByAppendingString:@"RenderSeconds"]]=@(Now()-start);
    self.counts[[prefix stringByAppendingString:@"TitlePayloadBytes"]]=@(meter.bytes);
    if(!preview&&![self check:@"coldPinned" passed:meter.accepted])return NO;
    if(![self check:[prefix stringByAppendingString:@"Title"] passed:reader&&reader.online==remote&&
        !remote.offlinePath&&MatchesTitle(reader.bookTitle)&&reader.chapterPaths.count==145&&
        [first.lastPathComponent isEqual:@"titlepage.xhtml"]&&[title[@"text"] length]>0])return NO;
    if(preview)return [self check:@"previewReusedWithoutRequests" passed:reader==prepared&&meter.bytes==previous];
    if(![self check:@"coldIndex" passed:!reader.indexCacheHit&&!reader.structureCacheHit])return NO;
    return [self verifyArtwork:title reader:reader]&&[self verifyReading:reader meter:meter];
}
- (BOOL)open:(NSURL *)file session:(RBStorytellerSession *)session preview:(BOOL)preview {
    if(self.cancelled||!session.isValid)return NO;
    RBLivePublication *remote=[[RBLivePublication alloc] initWithURL:file session:session];
    RBLiveRanges *meter=[[RBLiveRanges alloc] initWithURL:file session:session];
    if(!remote||!meter)return NO;
    remote.client=meter;
    remote.source=NSUUID.UUID.UUIDString;
    remote.audioGate=[NSCondition new];remote.warmed=[NSMutableSet set];
    self.active=remote;
    BOOL ok=NO,clean=NO;
    @try {
        if(!self.cancelled)ok=[self measure:remote meter:meter preview:preview];
    }@finally{
        clean=[remote discard];
        self.active=nil;
        self.checks[preview?@"previewCacheReleased":@"coldCacheReleased"]=Flag(clean);
        self.counts[preview?@"previewPayloadBytes":@"coldPayloadBytes"]=@(meter.bytes);
        self.counts[preview?@"previewRequests":@"coldRequests"]=@(meter.requests);
    }
    return ok&&clean&&!self.cancelled;
}
- (BOOL)exercise:(NSURL *)file session:(RBStorytellerSession *)session {
    self.checks=[NSMutableDictionary dictionary];self.timings=[NSMutableDictionary dictionary];
    self.counts=[NSMutableDictionary dictionary];self.phase=@"prepare";
    if(!session.isValid||![session.origin.absoluteString isEqual:Server]||
       !RBSTReadaloudBookUUID(session.origin,file))return NO;
    NSString *directory=CachePath(@"NativeTextImagePreviews-v1");
    NSFileManager *fm=NSFileManager.defaultManager;
    NSArray *existing=[fm fileExistsAtPath:directory]?[fm contentsOfDirectoryAtPath:directory error:nil]:@[];
    if(!existing)return NO;
    self.originalImages=[NSSet setWithArray:existing];self.generatedImages=[NSMutableSet set];
    BOOL ok=NO,clean=YES;
    @try {
        @autoreleasepool {ok=[self open:file session:session preview:NO];}
        if(ok)@autoreleasepool {ok=[self open:file session:session preview:YES];}
    }@finally{
        for(NSString *file in self.generatedImages)
            if([fm fileExistsAtPath:file]&&![fm removeItemAtPath:file error:nil])clean=NO;
        self.checks[@"newPreviewsReleased"]=Flag(clean);
    }
    return ok&&clean&&session.isValid&&!self.cancelled;
}
@end

@interface RBOnlineLiveController : UIViewController
@property(nonatomic,strong) NSDate *startedAt;
@property(nonatomic,strong) UILabel *label;
@property(nonatomic,strong) RBStorytellerSession *account;
@property(nonatomic,strong) RBOnlineExercise *exercise;
@property(nonatomic,strong) id transfer;
@property(nonatomic,strong) NSMutableDictionary *checks,*timings;
@property(nonatomic,copy) NSString *stopReason;
@property(nonatomic) BOOL started,finished,working,wasIdleDisabled;
@property(nonatomic) NSUInteger timerGeneration;
@end

@implementation RBOnlineLiveController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"Online Reading Check";
    self.view.backgroundColor=UIColor.whiteColor;
    self.label=[[UILabel alloc] initWithFrame:CGRectInset(self.view.bounds,32,32)];
    self.label.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    self.label.numberOfLines=0;self.label.font=[UIFont systemFontOfSize:20];
    self.label.textAlignment=NSTextAlignmentCenter;self.label.text=@"Preparing temporary sign-in…";
    [self.view addSubview:self.label];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
        target:self action:@selector(cancel)];
}
- (void)finish:(BOOL)passed phase:(NSString *)phase {
    if(self.finished)return;
    self.finished=YES;self.timerGeneration++;
    [self.account invalidate];self.account=nil;self.transfer=nil;
    self.navigationItem.rightBarButtonItem=nil;
    if(self.navigationController.topViewController!=self)[self.navigationController popToViewController:self animated:NO];
    UIApplication.sharedApplication.idleTimerDisabled=self.wasIdleDisabled;
    // The report accepts only local phase names and scalar measurements.
    // Never persist the login status, response, URL, title, errors or content.
    RBOnlineExercise *done=self.working?nil:self.exercise;
    if(done.checks)[self.checks addEntriesFromDictionary:done.checks];
    if(done.timings)[self.timings addEntriesFromDictionary:done.timings];
    NSDictionary *report=@{@"startedAt":self.startedAt,@"finishedAt":[NSDate date],
        @"phase":self.stopReason?:phase,@"ok":Flag(passed&&!self.stopReason),
        @"checks":self.checks,@"timings":self.timings,@"counts":done.counts?:@{}};
    NSString *docs=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    BOOL saved=[report writeToFile:[docs stringByAppendingPathComponent:@"native-online-live.plist"] atomically:YES];
    self.label.text=!saved?@"Could not save the test results.":self.stopReason?
        ([self.stopReason isEqual:@"cancelled"]?@"Check cancelled.":@"The check timed out."):
        passed?@"Online reading, illustrations and silent narration preparation passed.":
        @"Online reading check failed. The saved library was left untouched.";
    self.exercise=nil;
    if(saved&&!self.working)RBFinishStandaloneMeasurement();
}
- (void)stop:(NSString *)reason {
    if(self.finished||self.stopReason)return;
    self.stopReason=reason;
    [self.account invalidate];
    RBSTCancelValidationTransfer(self.transfer);
    [self.exercise cancel];
    if(!self.working){[self finish:NO phase:reason];return;}
    self.label.text=@"Closing temporary reading files…";
    __weak RBOnlineLiveController *weak=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,15*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        if(weak.working&&!weak.finished){
            weak.checks[@"cleanupCompleted"]=@NO;
            [weak finish:NO phase:reason];
        }
    });
}
- (void)cancel {[self stop:@"cancelled"];}
- (void)timeoutAfter:(NSUInteger)seconds {
    NSUInteger generation=++self.timerGeneration;
    __weak RBOnlineLiveController *weak=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)seconds*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        if(weak.timerGeneration==generation)[weak stop:@"timedOut"];
    });
}
- (void)startReading:(NSURL *)file {
    self.working=YES;
    RBOnlineExercise *exercise=[RBOnlineExercise new];self.exercise=exercise;
    RBStorytellerSession *session=self.account;
    __weak RBOnlineLiveController *weak=self;
    exercise.progress=^(NSString *label){
        RBOnlineLiveController *owner=weak;
        if(owner&&!owner.finished&&!owner.stopReason)owner.label.text=label;
    };
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
        BOOL ok=[exercise exercise:file session:session];
        [session invalidate];
        dispatch_async(dispatch_get_main_queue(),^{
            RBOnlineLiveController *owner=weak;
            if(!owner||owner.finished)return;
            owner.working=NO;
            [owner finish:ok phase:ok?@"passed":exercise.phase];
        });
    }});
}
- (void)loadCatalog {
    [self timeoutAfter:180];
    self.label.text=@"Checking the approved library…";
    NSURL *url=[NSURL URLWithString:@"/opds/v2/books" relativeToURL:self.account.origin].absoluteURL;
    double start=Now();
    __weak RBOnlineLiveController *weak=self;
    self.transfer=RBSTValidationTransfer(self.account,url,YES,@"",^(NSDictionary *catalog,NSError *error){
        RBOnlineLiveController *owner=weak;
        if(!owner||owner.finished||owner.stopReason)return;
        owner.transfer=nil;
        owner.timings[@"catalogSeconds"]=@(Now()-start);
        NSArray *rows=[catalog[@"rows"] isKindOfClass:NSArray.class]?catalog[@"rows"]:nil;
        // A missing optional search template can mark this server's feed
        // partial. Require an untruncated page, one literal acquisition and
        // the pinned edition itself before trusting any publication data.
        BOOL valid=!error&&owner.account.isValid&&rows&&rows.count<RBOPDSRowLimit&&
            [url.absoluteString isEqual:[catalog[@"URL"] absoluteString]];
        for(NSDictionary *item in rows){
            NSURL *page=item[@"URL"];
            if([item[@"kind"] integerValue]==RBOPDSCatalog&&[page.path isEqual:url.path]&&
               page.query.length&&[page.query rangeOfString:@"page="].location!=NSNotFound)valid=NO;
        }
        owner.checks[@"catalog"]=Flag(valid);
        if(!valid){[owner finish:NO phase:@"catalog"];return;}
        NSUInteger matches=0;NSURL *file=nil;
        for(NSDictionary *row in rows){
            NSURL *candidate=row[@"URL"];
            if([row[@"kind"] integerValue]==RBOPDSEPUB&&MatchesTitle(row[@"title"])&&
               [candidate isKindOfClass:NSURL.class]&&RBSTReadaloudBookUUID(owner.account.origin,candidate)){
                matches++;file=candidate;
            }
        }
        owner.checks[@"uniqueReadAlong"]=Flag(matches==1);
        if(matches!=1){[owner finish:NO phase:@"selection"];return;}
        [owner startReading:file];
    });
    if(!self.transfer)[self finish:NO phase:@"catalog"];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if(self.started)return;
    self.started=YES;self.startedAt=[NSDate date];
    self.checks=[NSMutableDictionary dictionary];self.timings=[NSMutableDictionary dictionary];
    self.wasIdleDisabled=UIApplication.sharedApplication.idleTimerDisabled;
    UIApplication.sharedApplication.idleTimerDisabled=YES;
    [self timeoutAfter:600];
    NSURL *origin=RBStorytellerOrigin(Server);
    __weak RBOnlineLiveController *weak=self;
    // The standard ephemeral login renders its own authorization instructions.
    // Ignore its status objects completely, including the user approval code.
    RBStorytellerLoginController *login=RBStorytellerValidationLogin(origin,^(NSDictionary *unused){},
        ^(RBStorytellerSession *session){
            RBOnlineLiveController *owner=weak;
            if(!owner||owner.finished||owner.stopReason){[session invalidate];return;}
            owner.account=session;
            BOOL valid=session.isValid&&[session.origin.absoluteString isEqual:Server];
            owner.checks[@"approved"]=Flag(valid);
            if(!valid){[owner finish:NO phase:@"approval"];return;}
            [owner.navigationController popToViewController:owner animated:NO];
            [owner loadCatalog];
        });
    if(!login){[self finish:NO phase:@"approval"];return;}
    login.navigationItem.hidesBackButton=YES;
    login.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
        target:self action:@selector(cancel)];
    [self.navigationController pushViewController:login animated:NO];
}
@end

UIViewController *RBOnlineLiveRoot(NSArray *arguments){
    if(![NSBundle.mainBundle.bundleIdentifier isEqual:@"local.dev.minstreltext.validation"]||
       ![arguments containsObject:@"--verify-online-live"])return nil;
    return [[UINavigationController alloc] initWithRootViewController:[RBOnlineLiveController new]];
}
#endif
