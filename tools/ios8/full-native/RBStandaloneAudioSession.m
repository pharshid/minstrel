#import "RBStandaloneAudioSession.h"
#import "RBID3Metadata.h"
#import "RBRemoteAudioSource.h"
#import "RBTransferRecord.h"
#import "RBAudiobookTime.h"
#import "RBAudioSessionCoordinator.h"
#import "RBPlaybackControls.h"
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>
#import <sys/stat.h>
#import <math.h>

NSString * const RBStandaloneAudioSessionDidChangeNotification=@"RBStandaloneAudioSessionDidChange";
NSString * const RBStandaloneAudioSessionWillPlayNotification=@"RBStandaloneAudioSessionWillPlay";

static NSString *RBAudioFileIdentity(NSString *path) {
    struct stat s;
    if(!path.length||lstat(path.fileSystemRepresentation,&s)||!S_ISREG(s.st_mode)||s.st_size<=0)return nil;
    return [NSString stringWithFormat:@"RBAudiobook/%@/%@/%llu/%lld/%lld/%ld",path.stringByDeletingLastPathComponent.lastPathComponent,path.lastPathComponent,(unsigned long long)s.st_ino,(long long)s.st_size,(long long)s.st_mtimespec.tv_sec,s.st_mtimespec.tv_nsec];
}
static NSString *RBAudioMetadata(NSArray *items,NSString *key) {
    for(AVMetadataItem *item in items)if([item.commonKey isEqual:key]&&item.stringValue.length){
        NSString *text=item.stringValue;return text.length>1024?[text substringToIndex:1024]:text;
    }
    return nil;
}
// Preferred languages can miss a chapter track whose title locale is not among
// the user's choices. Query the actual chapter locales only as a fallback;
// these synchronous AVAsset reads stay on the existing metadata worker.
static NSArray *RBAudioChapterGroups(AVAsset *asset,NSDictionary *__autoreleasing *receipt) {
    NSArray *groups=[asset chapterMetadataGroupsBestMatchingPreferredLanguages:NSLocale.preferredLanguages];
    NSUInteger preferredCount=groups.count,attempts=0;
    NSArray *locales=asset.availableChapterLocales?:@[];
    NSMutableArray *localeIdentifiers=[NSMutableArray array];
    NSString *selectedLocale=@"",*selection=preferredCount?@"preferred":@"none";
    // A malformed asset must not cause an unbounded series of locale queries.
    NSUInteger localeLimit=MIN(locales.count,(NSUInteger)32);
    for(NSUInteger i=0;i<localeLimit;i++){
        NSLocale *locale=locales[i];
        if([locale isKindOfClass:NSLocale.class])[localeIdentifiers addObject:locale.localeIdentifier?:@""];
    }
    if(!preferredCount){
        for(NSUInteger i=0;i<localeLimit;i++){
            NSLocale *locale=locales[i];if(![locale isKindOfClass:NSLocale.class])continue;
            attempts++;
            NSArray *candidate=[asset chapterMetadataGroupsWithTitleLocale:locale containingItemsWithCommonKeys:nil];
            if(candidate.count){groups=candidate;selectedLocale=locale.localeIdentifier?:@"";selection=@"availableLocale";break;}
        }
    }
    if(receipt)*receipt=@{@"preferredGroupCount":@(preferredCount),@"availableLocaleCount":@(locales.count),@"availableLocales":localeIdentifiers,@"fallbackAttempts":@(attempts),@"selection":selection,@"selectedLocale":selectedLocale,@"groupCount":@(groups.count)};
    return groups?:@[];
}
// A retired item can outlive the session's current selection while AVFoundation
// metadata is still reading its file. Its lease is released on main only after
// that work completes and the player is destroyed.
@interface RBAudioItemLease : NSObject
@property(nonatomic,copy) NSString *path,*identity,*resumeKey;
@property(nonatomic,copy) BOOL (^validate)(void);
@property(nonatomic,copy) void (^released)(void);
@property(nonatomic,copy) void (^disposed)(void);
@property(nonatomic,strong) AVAudioPlayer *player;
@property(nonatomic) NSUInteger pendingLoads;
@property(nonatomic) BOOL retired;
- (void)retire;
- (void)releaseIfUnused;
@end
@implementation RBAudioItemLease
- (void)retire {self.retired=YES;self.player.delegate=nil;[self.player stop];self.player=nil;[self releaseIfUnused];}
- (void)releaseIfUnused {
    if(!self.retired||self.pendingLoads)return;
    void (^release)(void)=self.released;self.released=nil;self.validate=nil;if(release)release();
    void (^done)(void)=self.disposed;self.disposed=nil;if(done)done();
}
- (void)dealloc {_player.delegate=nil;[_player stop];void (^release)(void)=_released;if(release)release();}
@end

@interface RBStandaloneAudioSession () <AVAudioPlayerDelegate>
@property(nonatomic,strong) RBAudioItemLease *item;
@property(nonatomic,strong) RBRemoteAudioSource *stream;
@property(nonatomic) BOOL restoreStreamTime;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,readwrite,copy) NSString *path,*resumeKey,*title,*author,*errorMessage;
@property(nonatomic,readwrite,copy) NSArray *chapters;
@property(nonatomic,copy) NSDictionary *chapterMetadataDiagnostics;
@property(nonatomic,readwrite) BOOL loading,ownsPlayback,finished;
@property(nonatomic) BOOL wantsPlayback,interrupted,resumeAfterInterruption,failed;
@property(nonatomic) NSUInteger generation,playerGeneration,pendingLoads,releaseCount,saveTicks;
@property(nonatomic) double selectedRate,pendingPosition;
@property(nonatomic) RBListeningPolicy listeningPolicy;
@property(nonatomic,strong) NSMutableArray *closingCompletions;
@property(nonatomic,copy) NSString *sessionIdentifier;
@end

@implementation RBStandaloneAudioSession
+ (instancetype)sharedSession {
    static RBStandaloneAudioSession *session;static dispatch_once_t once;
    dispatch_once(&once,^{session=[RBStandaloneAudioSession new];});return session;
}
- (instancetype)init {
    if((self=[super init])){
        _chapters=@[];_chapterMetadataDiagnostics=@{};_selectedRate=1;_sessionIdentifier=[NSUUID UUID].UUIDString;_closingCompletions=[NSMutableArray array];
        NSNotificationCenter *center=[NSNotificationCenter defaultCenter];
        for(NSString *name in @[UIApplicationDidEnterBackgroundNotification,UIApplicationWillTerminateNotification,UIApplicationDidBecomeActiveNotification,AVAudioSessionInterruptionNotification,AVAudioSessionRouteChangeNotification,AVAudioSessionMediaServicesWereResetNotification])
            [center addObserver:self selector:@selector(handleAudioNotification:) name:name object:nil];
    }return self;
}
- (void)dealloc {[[NSNotificationCenter defaultCenter] removeObserver:self];[_timer invalidate];[_stream invalidate];[_item retire];}
- (BOOL)ready {return (self.stream?self.stream.ready:self.item.player!=nil)&&!self.loading&&!self.failed;}
- (BOOL)streaming {return self.stream!=nil;}
- (BOOL)seekable {return self.ready&&(!self.stream||self.stream.seekable);}
- (NSString *)streamStatus {
    if(!self.stream)return nil;
    if(self.loading)return @"Checking the direct audio stream…";
    if(self.stream.buffering)return @"Buffering audio…";
    if(self.finished)return self.seekable?@"Finished. Tap Play to replay.":@"Finished. Reopen this stream to replay.";
    if(!self.seekable)return @"Streaming · Seeking is unavailable. Download to listen offline.";
    return self.resumeKey.length?@"Streaming · Download to listen offline.":@"Streaming · Position is available only in this session.";
}
- (BOOL)playing {return self.ready&&(self.stream?self.wantsPlayback:self.item.player.playing);}
- (double)duration {double value=self.stream?self.stream.duration:self.item.player.duration;return isfinite(value)&&value>0?value:0;}
- (double)currentTime {return self.finished?self.duration:RBAudiobookPosition(self.stream?self.stream.currentTime:self.item.player.currentTime,self.duration,0);}
- (double)playbackRate {return RBClampedPlaybackRate(self.selectedRate);}
- (NSUInteger)activeChapter {
    NSUInteger found=NSNotFound;double time=self.currentTime;
    for(NSUInteger i=0;i<self.chapters.count;i++){if([self.chapters[i][@"time"] doubleValue]<=time)found=i;else break;}return found;
}
- (BOOL)sourceIsCurrent:(RBAudioItemLease *)item {
    return item&&!item.retired&&item.identity.length&&[item.identity isEqual:RBAudioFileIdentity(item.path)]&&(!item.validate||item.validate());
}
- (void)changed {[[NSNotificationCenter defaultCenter] postNotificationName:RBStandaloneAudioSessionDidChangeNotification object:self];}
- (void)cancelAutomaticResume {self.interrupted=NO;self.resumeAfterInterruption=NO;}
- (void)stopClock {[_timer invalidate];_timer=nil;}
- (void)startClock {
    [self stopClock];self.saveTicks=0;
    self.timer=[NSTimer timerWithTimeInterval:1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
}
- (RBSleepMode)sleepMode {return _listeningPolicy.mode;}
- (double)sleepRemaining {return RBSleepRemaining(&_listeningPolicy,[NSDate timeIntervalSinceReferenceDate],[NSProcessInfo processInfo].systemUptime);}
- (BOOL)configureSleepMode:(RBSleepMode)mode duration:(double)seconds {
    if(mode!=RBSleepOff&&!self.ready)return NO;
    BOOL ok=RBSleepArm(&_listeningPolicy,mode,seconds,[NSDate timeIntervalSinceReferenceDate],[NSProcessInfo processInfo].systemUptime);
    if(ok){if(mode==RBSleepCountdown&&!self.timer)[self startClock];else if(mode==RBSleepOff&&!self.playing)[self stopClock];[self changed];}return ok;
}
- (BOOL)expireSleepAtTrackEnd:(BOOL)ended {
    if(!RBSleepConsume(&_listeningPolicy,[NSDate timeIntervalSinceReferenceDate],[NSProcessInfo processInfo].systemUptime,ended))return NO;
    [self pause];self.errorMessage=@"Sleep timer ended";[self changed];return YES;
}
- (void)tick:(NSTimer *)timer {if([self expireSleepAtTrackEnd:NO])return;if(++self.saveTicks%5==0)[self savePosition];[self changed];}
- (void)drainClosingCompletions {
    if(self.pendingLoads)return;NSArray *callbacks=[self.closingCompletions copy];[self.closingCompletions removeAllObjects];
    for(void (^callback)(void) in callbacks)callback();
}
- (void)savePosition {
    if(self.stream){if(!self.stream.ready||self.restoreStreamTime)return;}
    else if(!self.item.player)return;
    if(!self.resumeKey.length)return;
    NSUserDefaults *settings=[NSUserDefaults standardUserDefaults];
    [settings setDouble:self.currentTime forKey:self.resumeKey];
    [settings setDouble:self.playbackRate forKey:[self.resumeKey stringByAppendingString:@"/rate"]];
}
- (void)loadRemoteURL:(NSURL *)url title:(NSString *)title {
    NSAssert([NSThread isMainThread],@"Streaming requires main thread");
    url=RBOPDSURL(url.absoluteString,nil);if(!url)return;
    if((self.ready||self.loading)&&[self.stream.URL.absoluteString isEqual:url.absoluteString])return;
    [self close];
    RBRemoteAudioSource *stream=[[RBRemoteAudioSource alloc] initWithURL:url];self.stream=stream;
    self.path=[@"stream/" stringByAppendingString:RBTransferIdentity(url.absoluteString)];
    self.title=title.length?title:@"Audio stream";self.author=url.host;
    self.loading=YES;self.selectedRate=1;self.restoreStreamTime=NO;
    __weak RBStandaloneAudioSession *weakSelf=self;__weak RBRemoteAudioSource *weakStream=stream;
    stream.changed=^{
        RBStandaloneAudioSession *s=weakSelf;RBRemoteAudioSource *current=weakStream;
        if(!current||s.stream!=current)return;
        if(s.loading&&current.ready){
            s.loading=NO;s.playerGeneration++;s.resumeKey=current.editionKey;
            NSUserDefaults *settings=NSUserDefaults.standardUserDefaults;
            NSString *key=s.resumeKey;
            if(key.length){
                NSString *speed=[key stringByAppendingString:@"/rate"];
                s.selectedRate=[settings objectForKey:speed]?RBClampedPlaybackRate([settings doubleForKey:speed]):1;
                s.pendingPosition=RBAudiobookPosition([settings doubleForKey:key],current.duration,1);
                s.restoreStreamTime=s.pendingPosition>0;
            }
        }
        // Never start audio on a late readiness or seek callback.
        if(s.restoreStreamTime&&current.seekable&&[current seekTo:s.pendingPosition])s.restoreStreamTime=NO;
        [s changed];
    };
    stream.failed=^(NSString *message){
        RBStandaloneAudioSession *s=weakSelf;
        if(!weakStream||s.stream!=weakStream)return;
        [s pause];s.failed=YES;s.loading=NO;s.errorMessage=message;[s changed];
    };
    stream.ended=^{
        RBStandaloneAudioSession *s=weakSelf;
        if(weakStream&&s.stream==weakStream)[s finishSourceSuccessfully:YES];
    };
    [stream prepare];[self changed];
}
- (void)loadFilePath:(NSString *)path resumeKey:(NSString *)resumeKey validateSource:(BOOL(^)(void))validateSource released:(void(^)(void))released {
    NSAssert([NSThread isMainThread],@"Standalone audio commands require main thread");
    if(self.stream)[self close];
    NSString *identity=RBAudioFileIdentity(path),*key=resumeKey.length?resumeKey:identity;
    BOOL same=[self.path isEqual:path]&&[self.resumeKey isEqual:key]&&[self sourceIsCurrent:self.item];
    if(same&&(self.ready||self.loading)){
        // A newly prepared duplicate lease is not adopted by the current item.
        if(released)released();[self changed];return;
    }
    [self savePosition];[self stopClock];self.wantsPlayback=NO;[self cancelAutomaticResume];RBListeningBookChanged(&_listeningPolicy);
    [self.item retire];self.item=nil;self.generation++;
    self.path=[path copy];self.resumeKey=[key copy];self.title=path.lastPathComponent.stringByDeletingPathExtension?:@"Audiobook";
    self.author=nil;self.chapters=@[];self.chapterMetadataDiagnostics=@{};self.finished=NO;self.errorMessage=nil;self.failed=NO;
    RBAudioItemLease *item=[RBAudioItemLease new];item.path=[path copy];item.identity=identity;item.resumeKey=key;item.validate=[validateSource copy];
    __weak RBStandaloneAudioSession *weakSelf=self;
    item.released=^{if(released)released();RBStandaloneAudioSession *s=weakSelf;s.releaseCount++;};
    self.item=item;
    NSUserDefaults *settings=[NSUserDefaults standardUserDefaults];NSString *rateKey=[key stringByAppendingString:@"/rate"];
    double rate=rateKey&&[settings objectForKey:rateKey]?[settings doubleForKey:rateKey]:1;
    [self beginLoading:item position:key?[settings doubleForKey:key]:0 rate:rate];
}
- (void)beginLoading:(RBAudioItemLease *)item position:(double)position rate:(double)rate {
    NSUInteger generation=++self.generation;self.loading=YES;self.failed=NO;self.finished=NO;self.selectedRate=RBClampedPlaybackRate(rate);self.pendingPosition=position;
    self.pendingLoads++;item.pendingLoads++;[self changed];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{
        __block AVAudioPlayer *player=nil;NSMutableArray *chapters=[NSMutableArray array];NSDictionary *chapterMetadata=@{};NSString *title=nil,*author=nil;__block NSString *problem=nil;
        @autoreleasepool {
            if(![self sourceIsCurrent:item])problem=@"This audio file changed or is no longer available. Open it again from Audiobooks.";
            else {
                NSError *error=nil;NSURL *url=[NSURL fileURLWithPath:item.path];
                player=[[AVAudioPlayer alloc] initWithContentsOfURL:url error:&error];
                if(!player||!isfinite(player.duration)||player.duration<=0){player=nil;problem=@"This audio file could not be decoded. Choose another file or retry.";}
                else {
                    AVURLAsset *asset=[AVURLAsset URLAssetWithURL:url options:nil];
                    title=RBAudioMetadata(asset.commonMetadata,@"title");author=RBAudioMetadata(asset.commonMetadata,@"artist");
                    if(!title.length||!author.length){
                        NSDictionary *tags=RBID3Metadata(item.path);
                        if(!title.length)title=tags[@"title"];
                        if(!author.length)author=tags[@"artist"]?:tags[@"albumArtist"];
                    }
                    for(AVTimedMetadataGroup *group in RBAudioChapterGroups(asset,&chapterMetadata)){
                        double seconds=CMTimeGetSeconds(group.timeRange.start);
                        if(!isfinite(seconds)||seconds<0||seconds>=player.duration)continue;
                        [chapters addObject:@{@"name":RBAudioMetadata(group.items,@"title")?:[NSString stringWithFormat:@"Chapter %lu",(unsigned long)chapters.count+1],@"time":@(seconds)}];
                        if(chapters.count>=2000)break;
                    }
                    [chapters sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){return [a[@"time"] compare:b[@"time"]];}];
                    if(![self sourceIsCurrent:item]){[player stop];player=nil;problem=@"This audio file changed while loading. Open it again from Audiobooks.";}
                }
            }
        } // All temporary metadata objects are drained before lease release.
        dispatch_async(dispatch_get_main_queue(),^{
            self.pendingLoads--;item.pendingLoads--;
            if(item.retired||self.item!=item||self.generation!=generation){[player stop];player=nil;[item releaseIfUnused];[self drainClosingCompletions];return;}
            if(player&&![self sourceIsCurrent:item]){[player stop];player=nil;problem=@"This audio file changed while loading. Open it again from Audiobooks.";}
            item.player=player;player.delegate=self;player.enableRate=YES;player.rate=self.playbackRate;
            player.currentTime=RBAudiobookPosition(position,player.duration,1);
            self.playerGeneration+=player?1:0;self.loading=NO;self.failed=player==nil;self.errorMessage=problem;
            self.chapters=player?chapters:@[];self.chapterMetadataDiagnostics=chapterMetadata;if(title.length)self.title=title;self.author=author;
            player=nil; // Transfer the sole playback reference before observers can close the item.
            [self changed];[self drainClosingCompletions];
        });
    });
}
- (void)reload {
    if(self.stream){
        NSURL *url=self.stream.URL;NSString *title=self.title;
        [self close];[self loadRemoteURL:url title:title];return;
    }
    if(!self.item||self.loading)return;
    double time=self.item.player?self.currentTime:self.pendingPosition,rate=self.playbackRate;
    [self pause];self.item.player.delegate=nil;[self.item.player stop];self.item.player=nil;
    [self beginLoading:self.item position:time rate:rate];
}
- (BOOL)play {
    NSAssert([NSThread isMainThread],@"Standalone audio commands require main thread");
    if(!self.ready)return NO;
    [self expireSleepAtTrackEnd:NO];[self cancelAutomaticResume];
    if(!self.stream&&![self sourceIsCurrent:self.item]){[self pause];self.failed=YES;self.errorMessage=@"This audio file changed or was removed. Open it again from Audiobooks.";[self changed];return NO;}
    self.ownsPlayback=YES;
    [[NSNotificationCenter defaultCenter] postNotificationName:RBStandaloneAudioSessionWillPlayNotification object:self];
    if(!self.ownsPlayback||!self.ready)return NO;
    if(self.stream){
        self.restoreStreamTime=NO;
        if((self.finished||self.currentTime>=self.duration)&&![self.stream seekTo:0]){
            [self reload];return NO;
        }
        self.finished=NO;
    }else if(self.finished||self.item.player.currentTime>=self.duration){self.item.player.currentTime=0;self.finished=NO;}
    NSError *error=nil;self.item.player.rate=self.playbackRate;
    BOOL started=[RBAudioSessionCoordinator activatePlayback:&error]&&(self.stream?[self.stream playAtRate:self.playbackRate]:[self.item.player play]);
    self.wantsPlayback=started;self.errorMessage=started?nil:@"Playback is unavailable. Tap Play to retry.";
    if(started)[self startClock];else [self stopClock];[self changed];return started;
}
- (void)pause {
    [self cancelAutomaticResume];self.wantsPlayback=NO;[self.stream pause];[self.item.player pause];[self savePosition];
    if(_listeningPolicy.mode!=RBSleepCountdown)[self stopClock];[self changed];
}
- (void)toggle {if(self.playing||self.wantsPlayback)[self pause];else [self play];}
- (void)seekTo:(double)seconds {
    if(!self.ready||!isfinite(seconds))return;
    [self cancelAutomaticResume];self.finished=NO;
    double target=RBAudiobookPosition(seconds,self.duration,0);
    if(self.stream){
        if(![self.stream seekTo:target]){self.errorMessage=@"This position is unavailable on the server.";[self changed];return;}
        self.errorMessage=nil;self.restoreStreamTime=NO;
    }else self.item.player.currentTime=target;
    [self savePosition];[self changed];
}
- (void)skipBy:(double)seconds {if(isfinite(seconds))[self seekTo:self.currentTime+seconds];}
- (void)setPlaybackRate:(double)rate {
    if(!isfinite(rate))return;[self cancelAutomaticResume];self.selectedRate=RBClampedPlaybackRate(rate);
    if(self.stream&&self.wantsPlayback)[self.stream playAtRate:self.selectedRate];
    self.item.player.rate=self.selectedRate;[self savePosition];[self changed];
}
- (void)yieldToOtherPlayback {
    self.ownsPlayback=NO;RBSleepCancel(&_listeningPolicy);[self pause];
}
- (void)close {[self closeWithCompletion:nil];}
- (void)closeWithCompletion:(void(^)(void))completion {
    [self savePosition];[self stopClock];[self cancelAutomaticResume];RBSleepCancel(&_listeningPolicy);self.wantsPlayback=NO;self.ownsPlayback=NO;
    [self.stream invalidate];self.stream=nil;self.restoreStreamTime=NO;
    RBAudioItemLease *item=self.item;self.item=nil;self.generation++;self.loading=NO;self.failed=NO;self.finished=NO;
    self.path=nil;self.resumeKey=nil;self.title=nil;self.author=nil;self.errorMessage=nil;self.chapters=@[];self.chapterMetadataDiagnostics=@{};
    if(completion)[self.closingCompletions addObject:[completion copy]];
    [item retire];[self changed];[self drainClosingCompletions];
}
- (void)handleAudioNotification:(NSNotification *)note {
    if(![NSThread isMainThread]){dispatch_async(dispatch_get_main_queue(),^{[self handleAudioNotification:note];});return;}
    if([note.name isEqual:UIApplicationDidEnterBackgroundNotification]||[note.name isEqual:UIApplicationWillTerminateNotification]){
        [self savePosition];[[NSUserDefaults standardUserDefaults] synchronize];return;
    }
    if([note.name isEqual:UIApplicationDidBecomeActiveNotification]){[self expireSleepAtTrackEnd:NO];[self changed];return;}
    if([note.name isEqual:AVAudioSessionRouteChangeNotification]){
        if([note.userInfo[AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue]==AVAudioSessionRouteChangeReasonOldDeviceUnavailable){
            [self pause];if(self.path){self.errorMessage=@"Audio output disconnected. Tap Play when you are ready.";[self changed];}
        }return;
    }
    if([note.name isEqual:AVAudioSessionInterruptionNotification]){
        NSNumber *kind=note.userInfo[AVAudioSessionInterruptionTypeKey];if(!kind)return;
        if(kind.unsignedIntegerValue==AVAudioSessionInterruptionTypeBegan){
            [RBAudioSessionCoordinator invalidateForNotification:note];
            if(!self.interrupted)self.resumeAfterInterruption=self.ownsPlayback&&self.wantsPlayback&&self.ready;
            self.interrupted=YES;self.wantsPlayback=NO;[self.stream pause];[self.item.player pause];[self savePosition];[self stopClock];
            if(self.path)self.errorMessage=@"Playback interrupted";[self changed];
        }else if(kind.unsignedIntegerValue==AVAudioSessionInterruptionTypeEnded){
            BOOL resume=self.interrupted&&self.resumeAfterInterruption&&self.ownsPlayback&&([note.userInfo[AVAudioSessionInterruptionOptionKey] unsignedIntegerValue]&AVAudioSessionInterruptionOptionShouldResume);
            [self cancelAutomaticResume];
            if(resume){if(![self expireSleepAtTrackEnd:NO])[self play];}
            else{if(self.path)self.errorMessage=@"Paused after interruption. Tap Play to continue.";[self changed];}
        }return;
    }
    if([note.name isEqual:AVAudioSessionMediaServicesWereResetNotification]){
        [RBAudioSessionCoordinator invalidateForNotification:note];
        if(self.stream){[self reload];return;}
        if(!self.item)return;
        double time=self.item.player?self.currentTime:self.pendingPosition,rate=self.playbackRate;[self pause];
        self.item.player.delegate=nil;[self.item.player stop];self.item.player=nil;
        self.errorMessage=@"Audio was reset. Tap Play after the audiobook reloads.";
        [self beginLoading:self.item position:time rate:rate];
    }
}
- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)ok {
    if(player!=self.item.player)return;
    [self finishSourceSuccessfully:ok];
}
- (void)finishSourceSuccessfully:(BOOL)ok {
    self.finished=ok;self.wantsPlayback=NO;[self cancelAutomaticResume];[self savePosition];[self stopClock];
    self.errorMessage=ok?nil:@"Audio ended unexpectedly. Tap Play to retry.";[self expireSleepAtTrackEnd:ok];[self changed];
}
- (void)audioPlayerDecodeErrorDidOccur:(AVAudioPlayer *)player error:(NSError *)error {
    if(player!=self.item.player)return;[self pause];self.failed=YES;self.errorMessage=@"Unable to decode this audio. Retry or choose another file.";[self changed];
}
- (NSDictionary *)nowPlayingInfo {
    if(!self.ownsPlayback||!self.ready)return nil;
    NSUInteger chapter=self.activeChapter;NSString *chapterTitle=chapter<self.chapters.count?self.chapters[chapter][@"name"]:nil;
    // Publish the successful Play result immediately. Pause, interruption,
    // failure and finish clear wantsPlayback before notifying observers.
    // The public playing getter still reports the actual decoder; system
    // Now Playing readback can acknowledge a correct publication later.
    BOOL advancing=self.wantsPlayback&&!self.interrupted&&!self.finished;
    NSMutableDictionary *info=[@{MPMediaItemPropertyTitle:chapterTitle?:self.title?:@"Audiobook",MPMediaItemPropertyAlbumTitle:self.title?:@"Minstrel",MPMediaItemPropertyPlaybackDuration:@(self.duration),MPNowPlayingInfoPropertyElapsedPlaybackTime:@(self.currentTime),MPNowPlayingInfoPropertyPlaybackRate:@(advancing?self.playbackRate:0)} mutableCopy];
#if !RB_IOS6
    info[MPNowPlayingInfoPropertyDefaultPlaybackRate]=@(self.playbackRate);
#endif
    if(self.author.length)info[MPMediaItemPropertyArtist]=self.author;
    if(chapter!=NSNotFound){info[MPNowPlayingInfoPropertyPlaybackQueueIndex]=@(chapter);info[MPNowPlayingInfoPropertyPlaybackQueueCount]=@(self.chapters.count);}
    return info;
}
- (NSDictionary *)diagnostics {
    return @{@"sessionID":self.sessionIdentifier,@"playerGeneration":@(self.playerGeneration),@"loadGeneration":@(self.generation),@"releaseCount":@(self.releaseCount),@"pendingLoads":@(self.pendingLoads),@"sourceValid":@(self.stream?self.stream.ready:[self sourceIsCurrent:self.item]),@"streaming":@(self.streaming),@"loading":@(self.loading),@"ready":@(self.ready),@"playing":@(self.playing),@"ownsPlayback":@(self.ownsPlayback),@"wantsPlayback":@(self.wantsPlayback),@"finished":@(self.finished),@"currentTime":@(self.currentTime),@"duration":@(self.duration),@"playbackRate":@(self.playbackRate),@"interrupted":@(self.interrupted),@"resumeAfterInterruption":@(self.resumeAfterInterruption),@"sleepMode":@(self.sleepMode),@"sleepRemaining":@(self.sleepRemaining),@"chapterCount":@(self.chapters.count),@"chapterMetadata":self.chapterMetadataDiagnostics?:@{}};
}
@end
