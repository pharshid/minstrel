#import "RBStorytellerLiveReaderValidation.h"
#import "RBStorytellerReader.h"
#import "RBStorytellerLogin.h"
#import "RBStorytellerAcquisition.h"
#import "RBStorytellerPosition.h"
#import "RBReadingPositionCoordinator.h"
#import "RBReadingStore.h"
#import "RBTextAudit.h"
#import "RBPlaybackSession.h"
#import <math.h>

static NSString *const TestChapter=@"Book/reader.xhtml";
static NSString *const NoteChapter=@"Book/notes.xhtml";
static NSString *const TestHash=@"bd91e78b36f5bd81bbcb11ec6e6f716b52899a83bf1f9b157d4f25a5e97b1eb0";
static NSString *const TestBook=@"3f8c2495-40f3-468f-b143-264b6f5322e2";
static NSString *const TestFormat=@"fdc4bc7c-52b9-47d1-ba14-282e46d69b5f";
@interface UIViewController (RBSTLiveReaderEntry)
- (void)openPublication:(NSString *)path;
- (void)replaceStorytellerSession:(RBStorytellerSession *)account;
- (BOOL)storytellerReaderReady;
- (void)beginManualReading;
- (void)navigateToChapter:(NSInteger)index fragment:(NSString *)fragment;
- (void)showContents;
- (BOOL)savePosition;
@end
@interface RBStorytellerReaderController (RBSTLiveReaderEntry)
- (void)done;
@end
static NSString *ReportPath(void) {
    return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject stringByAppendingPathComponent:@"native-storyteller-live-result.plist"];
}
static UINavigationController *Modal(UIViewController *reader){
    UINavigationController *nav=[reader.presentedViewController isKindOfClass:[UINavigationController class]]?(UINavigationController *)reader.presentedViewController:nil;
    return nav&&!nav.isBeingPresented&&!nav.isBeingDismissed?nav:nil;
}
static RBStorytellerReaderController *Sync(UIViewController *reader){
    UIViewController *top=Modal(reader).topViewController;
    return [top isKindOfClass:[RBStorytellerReaderController class]]?(id)top:nil;
}
static BOOL Select(UITableViewController *controller,NSString *key,id value,NSString *rowsKey){
    if(!controller)return NO;
    NSArray *rows=[controller valueForKey:rowsKey];
    for(NSUInteger i=0;i<rows.count;i++)if([rows[i][key] isEqual:value]){
        [controller tableView:controller.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:i inSection:0]];
        return YES;
    }
    return NO;
}
static BOOL Action(RBStorytellerReaderController *sync,NSString *action) {
    return Select(sync,@"action",action,@"rows");
}
static BOOL HasAction(RBStorytellerReaderController *sync,NSString *action){
    for(NSDictionary *row in [sync valueForKey:@"rows"])if([row[@"action"] isEqual:action])return YES;
    return NO;
}
@interface RBSTLiveReaderTest : NSObject
@property(nonatomic,strong) UIViewController *reader;
@property(nonatomic,strong) RBStorytellerSession *account;
@property(nonatomic,copy) NSString *path;
@property(nonatomic,copy) NSDictionary *binding,*locator,*before,*reading,*listening;
@property(nonatomic,strong) NSMutableDictionary *report,*checks;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) NSNumber *oldTimestamp;
@property(nonatomic) long long confirmStartedAt;
@property(nonatomic) NSUInteger step;
@property(nonatomic) NSTimeInterval stepStarted;
@property(nonatomic) BOOL finished;
@end
@implementation RBSTLiveReaderTest
- (void)phase:(NSString *)message {
    self.report[@"phase"]=@"readerUI";self.report[@"message"]=message;
    self.report[@"readerStep"]=@(self.step);self.report[@"updatedAt"]=[NSDate date];
    [self.report writeToFile:ReportPath() atomically:YES];
}
- (void)advance:(NSString *)message {
    self.step++;self.stepStarted=[NSProcessInfo processInfo].systemUptime;
    [self phase:message];
}
- (void)finish:(BOOL)ok message:(NSString *)message {
    if(self.finished)return;self.finished=YES;
    [self.timer invalidate];self.timer=nil;
    RBStorytellerReaderController *sync=Sync(self.reader);
    // Do not retry a write on failure. Invalidate the user-approved
    // transient session and cancel any outstanding operation.
    if(sync)[sync done];
    [self.reader replaceStorytellerSession:nil];[self.account invalidate];self.account=nil;
    self.report[@"ok"]=@(ok);self.report[@"phase"]=ok?@"passed":@"failed";
    self.report[@"finishedAt"]=[NSDate date];self.report[@"message"]=message;
    if(!ok&&sync)self.report[@"lastReaderStatus"]=[sync valueForKey:@"message"]?:@"";
    [self.report writeToFile:ReportPath() atomically:YES];
    [(UILabel *)[self.reader valueForKey:@"status"] setText:message];
}
- (BOOL)check:(BOOL)value name:(NSString *)name {
    self.checks[name]=@(value);
    [self.report writeToFile:ReportPath() atomically:YES];
    if(!value)[self finish:NO message:[@"Live reader assertion failed: " stringByAppendingString:name]];
    return value;
}
- (BOOL)matchesRemote:(RBStorytellerReaderController *)sync {
    NSDictionary *response=[sync valueForKey:@"remoteResult"];
    return [response[@"status"] isEqual:@"remote"]&&
        [response[@"remote"][@"locator"] isEqual:self.locator]&&
        [response[@"metadata"] isEqual:self.binding]&&
        [[sync valueForKey:@"targetLocator"] isEqual:self.locator]&&
        [[sync valueForKey:@"previewText"] length]>0&&
        [response[@"remote"][@"timestamp"] longLongValue]>=1000000000000LL;
}
- (BOOL)stored:(RBReadingPositionCoordinator *)positions {
    RBReadingStore *store=[self.reader valueForKey:@"readingStore"];
    NSString *key=[self.reader valueForKey:@"readingKey"];
    return key.length&&[[store positionForBook:key error:nil] isEqual:positions.snapshot];
}
- (void)start {
    self.report[@"testScope"]=@"Authenticated acquisition and actual reader row actions on the designated generated fixture only. Republish its already verified shared sentence once; no personal book or ordinary reader data changes.";
    self.report[@"readerLiveValidation"]=@YES;self.report[@"positionWriteAttempted"]=@NO;
    self.report[@"positionWriteAcknowledged"]=@NO;
    self.stepStarted=[NSProcessInfo processInfo].systemUptime;
    [self phase:@"Opening the downloaded test EPUB in the ordinary native reader."];
    [self.reader replaceStorytellerSession:self.account];
    [self.reader openPublication:self.path];
    self.timer=[NSTimer timerWithTimeInterval:0.25 target:self selector:@selector(tick) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
}
- (void)tick {
    if(self.finished)return;
    if([NSProcessInfo processInfo].systemUptime-self.stepStarted>80){
        [self finish:NO message:@"Live reader step timed out; no automatic retry."];return;
    }
    if([UIApplication sharedApplication].applicationState!=UIApplicationStateActive)return;
    UIViewController *r=self.reader;
    RBTextAudit *publication=[r valueForKey:@"publication"];
    RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
    RBPlaybackSession *playback=[r valueForKey:@"playback"];
    RBStorytellerReaderController *sync=Sync(r);
    if(self.step>0&&(![publication.bookPath isEqual:self.path]||!self.account.isValid)){
        [self finish:NO message:@"The test publication or approved account changed."];return;
    }
    switch(self.step){
    case 0:{
        if(![r storytellerReaderReady]||playback.state!=RBPlaybackPaused)return;
        if(![self check:[publication.bookPath isEqual:self.path]&&
            [publication.chapterPaths isEqual:@[TestChapter,NoteChapter]]&&
            [positions.listeningPosition[@"fragment"] isEqual:@"spoken"]&&
            [r valueForKey:@"storytellerSession"]==self.account name:@"liveReaderOpenedVerifiedAcquiredBook"])return;
        [r beginManualReading];[playback seekToCue:0 offset:0.2 autoplay:NO];
        [self advance:@"Preparing a distinct paused listening anchor."];break;
    }
    case 1:{
        if(![r storytellerReaderReady]||playback.state!=RBPlaybackPaused||playback.time<0.15)return;
        [r navigateToChapter:1 fragment:nil];[self advance:@"Opening the untimed reading section."];break;
    }
    case 2:{
        if(![r storytellerReaderReady]||![[r valueForKey:@"chapterPath"] isEqual:NoteChapter]||r.presentedViewController)return;
        [r showContents];[self advance:@"Opening the real Contents menu."];break;
    }
    case 3:{
        UINavigationController *nav=Modal(r);if(!nav)return;
        if(![self check:Select((UITableViewController *)nav.topViewController,@"storyteller",@YES,@"filtered") name:@"liveReaderContentsSelection"])return;
        [self advance:@"Opening authenticated Storyteller Sync."];break;
    }
    case 4:{
        if(!sync||!HasAction(sync,@"pull"))return;
        self.before=positions.snapshot;self.listening=positions.listeningPosition;
        if(![self check:[positions.readingPosition[@"chapter"] isEqual:NoteChapter]&&
            [self.listening[@"offset"] doubleValue]>=0.15&&[sync valueForKey:@"account"]==self.account name:@"liveReaderDistinctLocalAnchorsAndSession"])return;
        Action(sync,@"pull");[self advance:@"Pulling the shared sentence through the production UI."];break;
    }
    case 5:{
        if(!sync||!HasAction(sync,@"applyReading"))return;
        if(![self check:[self matchesRemote:sync]&&[positions.snapshot isEqual:self.before] name:@"liveReaderRemotePreviewWithoutMutation"])return;
        self.oldTimestamp=[sync valueForKey:@"remoteResult"][@"remote"][@"timestamp"];
        self.report[@"originalServerTimestamp"]=self.oldTimestamp;
        Action(sync,@"applyReading");[self advance:@"Applying the remote sentence to reading only."];break;
    }
    case 6:{
        if(r.presentedViewController||![r storytellerReaderReady])return;
        NSDictionary *rendered=[r valueForKey:@"chapter"];
        NSRange range=[rendered[@"ranges"][@"spoken"] rangeValue];
        if(![self check:range.length&&[[r valueForKey:@"chapterPath"] isEqual:TestChapter]&&
            [positions.readingPosition[@"chapter"] isEqual:TestChapter]&&[positions.readingPosition[@"textAnchor"] unsignedIntegerValue]==range.location&&
            [positions.listeningPosition isEqual:self.listening]&&[self stored:positions]&&!positions.followsPlayback&&playback.state!=RBPlaybackPlaying
            name:@"liveReaderReadingOnlyCommit"])return;
        [r navigateToChapter:1 fragment:nil];[self advance:@"Returning reading to the untimed section."];break;
    }
    case 7:{
        if(![r storytellerReaderReady]||![[r valueForKey:@"chapterPath"] isEqual:NoteChapter]||r.presentedViewController)return;
        [r showContents];[self advance:@"Reopening Contents for a second live pull."];break;
    }
    case 8:{
        UINavigationController *nav=Modal(r);if(!nav)return;
        if(!Select((UITableViewController *)nav.topViewController,@"storyteller",@YES,@"filtered")){
            [self finish:NO message:@"Could not reopen the Storyteller Contents entry."];return;
        }
        [self advance:@"Preparing the listening-only application."];break;
    }
    case 9:{
        if(!sync||!HasAction(sync,@"pull"))return;
        self.before=positions.snapshot;self.reading=positions.readingPosition;
        Action(sync,@"pull");[self advance:@"Pulling the unchanged shared sentence."];break;
    }
    case 10:{
        if(!sync||!HasAction(sync,@"applyListening"))return;
        if(![self check:[self matchesRemote:sync]&&
            [[sync valueForKey:@"remoteResult"][@"remote"][@"timestamp"] isEqual:self.oldTimestamp]&&
            [positions.snapshot isEqual:self.before] name:@"liveReaderSecondPullPreservesBothAnchors"])return;
        Action(sync,@"applyListening");[self advance:@"Applying to listening without autoplay."];break;
    }
    case 11:{
        if(r.presentedViewController||![r storytellerReaderReady])return;
        NSDictionary *anchor=positions.listeningPosition;
        if(![self check:playback.state==RBPlaybackIdle&&[positions.readingPosition isEqual:self.reading]&&
            [[r valueForKey:@"chapterPath"] isEqual:NoteChapter]&&[anchor[@"chapter"] isEqual:TestChapter]&&
            [anchor[@"fragment"] isEqual:@"spoken"]&&[anchor[@"cue"] isEqual:@0]&&[anchor[@"offset"] isEqual:@0]&&
            !positions.followsPlayback&&[self stored:positions] name:@"liveReaderListeningOnlyCommitNoAutoplay"])return;
        [r showContents];[self advance:@"Opening the publication preview."];break;
    }
    case 12:{
        UINavigationController *nav=Modal(r);if(!nav)return;
        if(!Select((UITableViewController *)nav.topViewController,@"storyteller",@YES,@"filtered")){
            [self finish:NO message:@"Could not reopen the Storyteller Contents entry."];return;
        }
        [self advance:@"Selecting the saved listening sentence."];break;
    }
    case 13:{
        if(!sync||!HasAction(sync,@"listening"))return;
        self.before=positions.snapshot;Action(sync,@"listening");
        [self advance:@"Preparing explicit publication confirmation."];break;
    }
    case 14:{
        if(!sync||!HasAction(sync,@"confirmPublish"))return;
        if(![self check:[[sync valueForKey:@"targetLocator"] isEqual:self.locator]&&
            ![sync valueForKey:@"remoteResult"]&&[[sync valueForKey:@"previewText"] length]>0&&
            [positions.snapshot isEqual:self.before] name:@"liveReaderPublishPreviewRequiresConfirmation"])return;
        self.confirmStartedAt=(long long)floor([NSDate date].timeIntervalSince1970*1000.0);
        if(self.confirmStartedAt<=self.oldTimestamp.longLongValue){
            [self finish:NO message:@"Device clock is not later than the existing test position. No write sent."];return;
        }
        self.report[@"positionWriteAttempted"]=@YES;self.report[@"confirmStartedAt"]=@(self.confirmStartedAt);
        [self.report writeToFile:ReportPath() atomically:YES];
        // The exact fixture hash, book/format UUID, and existing shared
        // locator were checked. Confirm once; never retry a failed write.
        Action(sync,@"confirmPublish");[self advance:@"Publishing the same synthetic test sentence once."];break;
    }
    case 15:{
        if(!sync||[sync valueForKey:@"operation"]||[[sync valueForKey:@"preparing"] boolValue])return;
        if(![self check:[[sync valueForKey:@"message"] isEqual:@"Storyteller accepted the shared sentence. The local anchors were not changed."]&&
            [positions.snapshot isEqual:self.before]&&[self stored:positions] name:@"liveReaderPublicationAcknowledgedWithoutLocalMutation"])return;
        self.report[@"positionWriteAcknowledged"]=@YES;
        if(!Action(sync,@"pull")){[self finish:NO message:@"Could not start publication readback."];return;}
        [self advance:@"Reading back the new server timestamp."];break;
    }
    case 16:{
        if(!sync||!HasAction(sync,@"applyReading"))return;
        NSNumber *stamp=[sync valueForKey:@"remoteResult"][@"remote"][@"timestamp"];
        long long now=(long long)floor([NSDate date].timeIntervalSince1970*1000.0);
        if(![self check:[self matchesRemote:sync]&&stamp.longLongValue>self.oldTimestamp.longLongValue&&
            stamp.longLongValue>=self.confirmStartedAt&&stamp.longLongValue<=now&&
            [positions.snapshot isEqual:self.before] name:@"liveReaderPublicationReadback"])return;
        self.report[@"publishedTimestamp"]=stamp;
        Action(sync,@"discard");
        if(!Action(sync,@"logout")){[self finish:NO message:@"Could not clear the approved test session."];return;}
        if(![self check:!self.account.isValid&&![r valueForKey:@"storytellerSession"]&&HasAction(sync,@"login") name:@"liveReaderSignOut"])return;
        [self finish:YES message:@"Live Storyteller reader acquisition, pull, separate anchor commits and publication readback passed."];break;
    }
    }
}
@end

BOOL RBSTBeginLiveReaderValidation(UIWindow *window,RBStorytellerSession *account,NSString *path,NSDictionary *binding,NSDictionary *locator,NSMutableDictionary *report){
    if(![[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"]||
        ![[NSProcessInfo processInfo].arguments containsObject:@"--verify-storyteller-reader-live"]||!window||!account.isValid||
        ![binding[@"bookUUID"] isEqual:TestBook]||![binding[@"formatUUID"] isEqual:TestFormat]||
        ![binding[@"sha256"] isEqual:TestHash]||![binding[@"userID"] isEqual:account.userID.lowercaseString]||
        ![binding[@"origin"] isEqual:account.origin.absoluteString]||
        ![locator isEqual:@{@"href":TestChapter,@"type":@"application/xhtml+xml",@"locations":@{@"fragments":@[@"spoken"]}}])return NO;
    UIViewController *reader=RBSTMakeLiveReader();if(!reader)return NO;
    RBSTLiveReaderTest *test=[RBSTLiveReaderTest new];test.reader=reader;test.account=account;test.path=path;
    test.binding=binding;test.locator=locator;test.report=report;
    test.checks=report[@"checks"];window.rootViewController=reader;[window makeKeyAndVisible];
    (void)reader.view;[test start];return YES;
}
