#import "RBNarrationGapValidation.h"
#import "RBReadingPositionCoordinator.h"
#import "RBPlaybackControls.h"
#import "RBPlaybackSession.h"
#import "RBTextAudit.h"
#import <objc/runtime.h>

@interface UIViewController (RBNarrationGapEntryPoints)
- (void)openPublication:(NSString *)path;
- (void)navigateToChapter:(NSInteger)chapter fragment:(NSString *)fragment;
- (void)setFollowPlayback:(BOOL)follow;
- (void)playNarration;
- (BOOL)savePosition;
@end

static const char RBGapKey;
static double RBGapUptime(void) {return [NSProcessInfo processInfo].systemUptime;}
static NSString *RBGapDocument(NSString *name) {
    return [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:name];
}

@interface RBNarrationGapValidation : NSObject
@property(nonatomic,weak) UIViewController *reader;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) NSMutableDictionary *report,*checks;
@property(nonatomic,strong) NSMutableArray *heard;
@property(nonatomic,copy) NSArray *books;
@property(nonatomic) NSUInteger phase;
@property(nonatomic) double began,deadline;
@property(nonatomic) BOOL done;
@end

@implementation RBNarrationGapValidation
- (RBPlaybackSession *)playback {return [self.reader valueForKey:@"playback"];}
- (RBReadingPositionCoordinator *)positions {return [self.reader valueForKey:@"positionCoordinator"];}
- (NSString *)section:(NSString *)key {return [[[self.reader valueForKey:key] lastPathComponent] stringByDeletingPathExtension]?:@"";}
- (BOOL)playAvailable {return [[self.reader valueForKey:@"playbackControls"] playButton].enabled;}
- (void)advance:(NSUInteger)phase timeout:(double)timeout {
    self.phase=phase;self.began=RBGapUptime();self.deadline=self.began+timeout;
}
- (void)finish:(BOOL)ok error:(NSString *)error {
    if(self.done)return;self.done=YES;[self.timer invalidate];self.timer=nil;
    [self.playback pause];[self.reader savePosition];
    self.report[@"ok"]=@(ok);self.report[@"checkCount"]=@(self.checks.count);self.report[@"finishedAt"]=[NSDate date];
    self.report[@"phase"]=@(self.phase);self.report[@"heard"]=self.heard;
    self.report[@"display"]=[self section:@"chapterPath"];self.report[@"listening"]=[self section:@"listeningChapterPath"];
    self.report[@"playbackState"]=@(self.playback.state);
    if(error.length)self.report[@"error"]=error;
    for(NSString *path in self.books)[[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    [self.report writeToFile:RBGapDocument(@"native-gaps-result.plist") atomically:YES];
    [(UILabel *)[self.reader valueForKey:@"status"] setText:ok?@"Narration gap tests passed":error];
    objc_setAssociatedObject(self.reader,&RBGapKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (BOOL)check:(BOOL)value name:(NSString *)name {
    self.checks[name]=@(value);if(!value)[self finish:NO error:name];return value;
}
- (void)start:(UIViewController *)reader {
    self.reader=reader;self.checks=[NSMutableDictionary dictionary];self.heard=[NSMutableArray array];
    self.report=[@{@"runID":[NSUUID UUID].UUIDString,@"mode":@"narration-gaps",@"startedAt":[NSDate date],@"checks":self.checks} mutableCopy];
    [[NSFileManager defaultManager] removeItemAtPath:RBGapDocument(@"native-gaps-result.plist") error:nil];
    self.playback.muted=YES;self.playback.playbackRate=1;
    // Two copies have separate identities, so each starts without a saved place.
    NSString *source=[[NSBundle mainBundle] pathForResource:@"Minstrel-gaps" ofType:@"epub" inDirectory:@"Gaps"];
    self.books=@[RBGapDocument(@"Minstrel-gaps-1.epub"),RBGapDocument(@"Minstrel-gaps-2.epub")];
    for(NSString *path in self.books){
        [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
        if(!source||![[NSFileManager defaultManager] copyItemAtPath:source toPath:path error:nil]){[self finish:NO error:@"Bundled fixture unavailable"];return;}
    }
    self.timer=[NSTimer timerWithTimeInterval:0.05 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
    [self advance:0 timeout:60];[reader openPublication:self.books[0]];
}
- (void)tick:(NSTimer *)timer {
    if(self.done)return;
    UIViewController *r=self.reader;if(!r){[self.timer invalidate];return;}
    if(RBGapUptime()>self.deadline){[self finish:NO error:[NSString stringWithFormat:@"Timed out in phase %lu",(unsigned long)self.phase]];return;}
    NSString *listening=[self section:@"listeningChapterPath"];
    if(self.phase>0&&self.phase<4&&self.playback.state==RBPlaybackPlaying&&listening.length&&![self.heard.lastObject isEqual:listening])[self.heard addObject:listening];
    if([[r valueForKey:@"busy"] boolValue]||[[r valueForKey:@"typographyRendering"] boolValue]||[[r valueForKey:@"displayLoading"] boolValue])return;
    RBTextAudit *book=[r valueForKey:@"publication"];
    NSString *display=[self section:@"chapterPath"];BOOL playing=self.playback.state==RBPlaybackPlaying;
    switch(self.phase){
    case 0:{
        if([UIApplication sharedApplication].applicationState!=UIApplicationStateActive||!display.length)return;
        NSArray *one=nil,*three=nil,*broken=nil;
        for(NSString *path in book.chapterPaths){
            NSString *name=[path.lastPathComponent stringByDeletingPathExtension];
            if([name isEqual:@"one"])one=book.cuesByChapter[path];
            if([name isEqual:@"three"])three=book.cuesByChapter[path];
            if([name isEqual:@"broken"])broken=book.cuesByChapter[path];
        }
        self.report[@"skippedCueCount"]=@(book.skippedCueCount);self.report[@"timedChapterCount"]=@(book.timedChapterCount);
        if(![self check:book.chapterPaths.count==8&&book.timedChapterCount==4&&book.skippedCueCount==5 name:@"unusableTimingDoesNotBlockBook"])return;
        if(![self check:one.count==2&&[one[0][@"fragment"] isEqual:@"p1"]&&[one[1][@"fragment"] isEqual:@"p4"] name:@"usableTimingPreserved"])return;
        if(![self check:three.count==2&&[three[1][@"fragment"] isEqual:@"p3"] name:@"clipPastAudioEndIgnored"])return;
        if(![self check:broken&&!broken.count name:@"sectionWithoutUsableTimingIsText"])return;
        if(![self check:[display isEqual:@"cover"]&&!self.positions.listeningPosition&&self.positions.followsPlayback&&self.playback.state==RBPlaybackIdle name:@"opensOnSilentCover"])return;
        if(![self check:[self playAvailable] name:@"playAvailableOnCover"])return;
        [r playNarration];[self advance:1 timeout:30];break;
    }
    case 1:
        if(!playing||![listening isEqual:@"one"]||![display isEqual:@"one"])return;
        if(![self check:self.positions.followsPlayback name:@"coverPlayStartsAndFollowsFirstNarration"])return;
        [self advance:2 timeout:60];break;
    case 2:
        if(listening.length||![display isEqual:@"end"])return;
        if(![self check:[self.heard isEqual:@[@"one",@"two",@"three"]] name:@"continuesPastSilentSections"])return;
        if(![self check:!playing&&!self.positions.followsPlayback name:@"stopsAtTextAfterLastNarration"])return;
        [self advance:4 timeout:60];[r openPublication:self.books[1]];break;
    case 4:
        if(![book.bookPath isEqual:self.books[1]]||![display isEqual:@"cover"]||self.positions.listeningPosition)return;
        [r navigateToChapter:1 fragment:@""];[self advance:5 timeout:30];break;
    case 5:
        if(![display isEqual:@"one"])return;
        if(![self check:self.playback.state==RBPlaybackIdle&&[self playAvailable] name:@"playAvailableAfterPagingFromCover"])return;
        [r navigateToChapter:0 fragment:@""];[self advance:6 timeout:30];break;
    case 6:
        if(![display isEqual:@"cover"])return;
        if(![self check:!self.positions.followsPlayback name:@"pagingTurnsFollowOff"])return;
        [r playNarration];[self advance:7 timeout:30];break;
    case 7:
        if(!playing)return;
        if(self.playback.chapterTime<.4)return;
        if(![self check:[listening isEqual:@"one"]&&[display isEqual:@"cover"] name:@"followOffKeepsCoverWhilePlaying"])return;
        [r setFollowPlayback:YES];[self advance:8 timeout:30];break;
    case 8:
        if(![display isEqual:listening]||!listening.length)return;
        [self check:self.positions.followsPlayback name:@"followOnRevealsNarration"];
        [self finish:YES error:nil];break;
    }
}
@end

void RBRunNarrationGapValidation(UIViewController *reader) {
    RBNarrationGapValidation *test=[RBNarrationGapValidation new];
    objc_setAssociatedObject(reader,&RBGapKey,test,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [test start:reader];
}
