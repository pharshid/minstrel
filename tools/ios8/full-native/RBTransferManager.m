#import "RBTransferManager.h"
#import "RBArchiveService.h"
#import "RBTransferTask.h"
#import "RBParallelDownload.h"
#import "RBTransferRecord.h"
#import "RBStorytellerLogin.h"
#import "RBLocalLibrary.h"
#import "RBLocalization.h"
#import "RBStorytellerAcquisition.h"
#import "RBRemotePublication.h"
#import "RBStandaloneAudioSession.h"
#import "RBAudiobooks.h"
#import "RBReaderStyle.h"

NSString *const RBTransferQueueChangedNotification=@"RBTransferQueueChanged";
NSString *const RBTransferSavedNotification=@"RBTransferSaved";
static NSString *const ProgressChanged=@"RBTransferProgressChanged";
static const NSUInteger MaxActiveDownloads=2;
typedef enum {Queued,Downloading,Retrying,Verifying,Pausing,Paused,Failed,Finished,Cancelling} RBTransferState;
static BOOL CanPause(RBTransferState state) {
    return state==Downloading||state==Retrying||state==Verifying;
}

static NSString *RBTransferSize(uint64_t bytes) {
    return [NSByteCountFormatter stringFromByteCount:(long long)bytes countStyle:NSByteCountFormatterCountStyleFile];
}
static NSString *TimeLeft(double seconds) {
    if(seconds<60)return [NSString stringWithFormat:@"%.0f s left",MAX(1,ceil(seconds))];
    if(seconds<3600)return [NSString stringWithFormat:@"%.0f min left",ceil(seconds/60)];
    return [NSString stringWithFormat:@"%.1f h left",seconds/3600];
}

@interface RBTransferJob : NSObject
@property(nonatomic,strong) RBTransferRecord *record;
@property(nonatomic,strong) RBStorytellerSession *session;
@property(nonatomic,strong) RBOPDSTransfer *task;
@property(nonatomic) RBTransferState state;
@property(nonatomic) uint64_t ticket,sampleBytes;
@property(nonatomic) double sampleTime,speed;
@property(nonatomic) BOOL resumeOnReturn,savingManifest;
@property(nonatomic,copy) NSString *message,*savedPath,*savedIdentity;
@property(nonatomic,copy) void (^imported)(NSString *);
@end
@implementation RBTransferJob
- (BOOL)progress:(uint64_t)bytes total:(int64_t)total at:(double)now {
    if(total==RBTransferVerifying||total==RBTransferRetrying||total==RBTransferCheckingPrefix){
        self.sampleTime=0;self.speed=0;
        self.state=total==RBTransferRetrying?Retrying:Verifying;
        NSString *phase=total==RBTransferCheckingPrefix?@"Checking saved progress…":
            total==RBTransferVerifying?@"Verifying download…":@"Retrying connection…";
        self.message=bytes?[NSString stringWithFormat:@"%@ · %@",phase,RBTransferSize(bytes)]:phase;
        return YES;
    }
    // Count only new bytes. A resume, retry or changed file starts a new sample.
    double elapsed=now-self.sampleTime;
    if(self.sampleTime<=0||bytes<self.sampleBytes)self.speed=0;
    else {
        if(elapsed<0.4)return NO;
        double rate=(bytes-self.sampleBytes)/elapsed;
        self.speed=self.speed>0?self.speed*0.65+rate*0.35:rate;
    }
    self.sampleTime=now;self.sampleBytes=bytes;self.state=Downloading;
    NSMutableString *status=[NSMutableString string];
    if(total>0&&bytes<(uint64_t)total)
        [status appendFormat:@"%.1f%% · %@ of %@",MIN(99.9,100.0*bytes/total),RBTransferSize(bytes),RBTransferSize((uint64_t)total)];
    else [status appendFormat:@"Downloaded %@",RBTransferSize(bytes)];
    if(self.speed>=1){
        [status appendFormat:@" · %@/s",RBTransferSize((uint64_t)self.speed)];
        if(total>0&&bytes<(uint64_t)total)[status appendFormat:@" · %@",TimeLeft((total-bytes)/self.speed)];
    }
    self.message=status;return YES;
}
@end

// Jobs, their tickets and their callbacks belong to the main thread. The two
// network tasks share the serial transfer queue for writes and state changes.
@interface RBTransferManager ()
@property(nonatomic,strong) NSMutableArray *jobs;
@property(nonatomic,strong) NSMutableDictionary *verifiedCopies,*olderCopies,*checkingCopies;
@property(nonatomic,strong) dispatch_queue_t verificationWorker;
@property(nonatomic) BOOL scanningCopies;
@property(nonatomic) BOOL restoring,restored,background,ownsIdleTimer,requestedCheckpoint;
@property(nonatomic) UIBackgroundTaskIdentifier checkpointTask;
@property(nonatomic) uint64_t nextTicket;
@end
@implementation RBTransferManager
+ (instancetype)sharedManager {
    static RBTransferManager *manager;static dispatch_once_t once;
    dispatch_once(&once,^{manager=[self new];});return manager;
}
- (instancetype)init {
    if((self=[super init])){_jobs=[NSMutableArray array];_checkpointTask=UIBackgroundTaskInvalid;}
    return self;
}
- (NSString *)savedPathForURL:(NSURL *)url session:(RBStorytellerSession *)session {
    for(RBTransferJob *job in [self.jobs reverseObjectEnumerator]){
        if(job.state==Finished&&job.session==session&&job.savedPath.length&&
           [job.record.source.absoluteString isEqual:url.absoluteString]&&
           [job.savedIdentity isEqual:RBPublicationFileIdentity(job.savedPath)])return job.savedPath;
    }
    return nil;
}
// Reading and offline acquisition share this index even if the user dismisses
// the catalog before an older receipt has finished verification. The UI never
// waits for the full book digest. Only the matching offline action is held.
- (void)notifyCatalogCopies {
    [[NSNotificationCenter defaultCenter] postNotificationName:RBTransferQueueChangedNotification object:self];
}
- (void)refreshCatalogCopies {
    if(self.scanningCopies)return;
    self.scanningCopies=YES;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW,0),^{@autoreleasepool{
        NSString *docs=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
        NSMutableDictionary *matches=[NSMutableDictionary dictionary],*older=[NSMutableDictionary dictionary];
        for(NSDictionary *entry in [RBLocalLibrary books]){
            NSString *file=entry[@"path"];
            if(![file.stringByDeletingLastPathComponent isEqual:docs])continue;
            NSDictionary *proof=RBSTLoadAcquiredBinding(RBSTBindingDirectory(),file.lastPathComponent);
            NSArray *fields=[proof[@"fingerprint"] componentsSeparatedByString:@":"];
            if(fields.count!=3||![fields[1] isEqual:[entry[@"bytes"] stringValue]])continue;
            NSString *key=[RBRemotePublication catalogKeyForBinding:proof];
            if(!key)continue;
            NSString *known=[RBLocalLibrary verifiedOnlineKeyForPath:file identity:entry[@"identity"]];
            if([known isEqual:[RBRemotePublication readingKeyForBinding:proof]])matches[key]=entry;
            else if(!known)older[key]=@[entry,proof];
        }
        dispatch_async(dispatch_get_main_queue(),^{
            self.scanningCopies=NO;
            self.verifiedCopies=matches;self.olderCopies=older;
            [self notifyCatalogCopies];
        });
    }});
}
- (void)finishCheckingCopy:(NSArray *)candidate key:(NSString *)key approved:(BOOL)ok {
    if(self.checkingCopies[key]!=candidate)return;
    [self.checkingCopies removeObjectForKey:key];
    // A rescan during verification may have replaced this source. In that
    // case the new candidate must receive its own decision.
    if([self.olderCopies[key] isEqual:candidate]){
        [self.olderCopies removeObjectForKey:key];
        if(ok)self.verifiedCopies[key]=candidate[0];
    }
    [self notifyCatalogCopies];
}
- (NSString *)catalogPathForURL:(NSURL *)url session:(RBStorytellerSession *)session {
    if(session&&!session.valid)return nil;
    NSString *saved=[self savedPathForURL:url session:session];
    if(saved)return saved;
    NSString *key=[RBRemotePublication catalogKeyForURL:url session:session];
    if(!key)return nil;
    NSDictionary *entry=self.verifiedCopies[key];
    if(entry&&[entry[@"identity"] isEqual:RBPublicationFileIdentity(entry[@"path"])])return entry[@"path"];
    NSArray *candidate=self.olderCopies[key];
    if(candidate&&!self.checkingCopies[key]){
        if(!self.checkingCopies)self.checkingCopies=[NSMutableDictionary dictionary];
        if(!self.verificationWorker){
            self.verificationWorker=dispatch_queue_create("minstrel.catalog.verify",DISPATCH_QUEUE_SERIAL);
            dispatch_set_target_queue(self.verificationWorker,dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW,0));
        }
        self.checkingCopies[key]=candidate;
        dispatch_async(self.verificationWorker,^{@autoreleasepool{
            NSDictionary *item=candidate[0];
            BOOL ok=[RBLocalLibrary verifyHistoricalPath:item[@"path"] identity:item[@"identity"] binding:candidate[1]
                cancelled:^BOOL{return !session.valid;}];
            dispatch_async(dispatch_get_main_queue(),^{
                [self finishCheckingCopy:candidate key:key approved:ok];
            });
        }});
    }
    return nil;
}
- (BOOL)checkingCopyForURL:(NSURL *)url session:(RBStorytellerSession *)session {
    if(!session.valid)return NO;
    NSString *key=[RBRemotePublication catalogKeyForURL:url session:session];
    if(!key||[self catalogPathForURL:url session:session])return NO;
    return self.scanningCopies||self.checkingCopies[key]!=nil;
}
- (NSString *)statusForURL:(NSURL *)url session:(RBStorytellerSession *)session {
    NSString *status=nil;
    for(RBTransferJob *job in self.jobs){
        if(job.session!=session||![job.record.source.absoluteString isEqual:url.absoluteString])continue;
        switch(job.state){
            case Queued:return @"Queued";
            case Downloading:case Retrying:return @"Downloading";
            case Verifying:return @"Verifying";
            case Cancelling:case Pausing:return @"Stopping";
            case Paused:status=@"Paused";break;
            case Failed:status=@"Retry";break;
            case Finished:if(!status&&[job.savedIdentity isEqual:RBPublicationFileIdentity(job.savedPath)])status=@"Saved";break;
        }
    }
    return status;
}
- (void)endCheckpointTask {
    if(self.checkpointTask==UIBackgroundTaskInvalid)return;
    UIBackgroundTaskIdentifier task=self.checkpointTask;
    self.checkpointTask=UIBackgroundTaskInvalid;
    [[UIApplication sharedApplication] endBackgroundTask:task];
}
- (void)changed {
    BOOL active=NO;
    for(RBTransferJob *job in self.jobs)if(job.task){active=YES;break;}
    UIApplication *app=[UIApplication sharedApplication];
    if(active&&!self.background&&!app.idleTimerDisabled){
        app.idleTimerDisabled=YES;self.ownsIdleTimer=YES;
    }else if((!active||self.background)&&self.ownsIdleTimer){
        app.idleTimerDisabled=NO;self.ownsIdleTimer=NO;
    }
    // Ask only for time to checkpoint paused files, never background downloads.
    if(!active||!self.background)[self endCheckpointTask];
    else if(!self.requestedCheckpoint){
        self.requestedCheckpoint=YES;
        self.checkpointTask=[app beginBackgroundTaskWithExpirationHandler:^{[self endCheckpointTask];}];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:RBTransferQueueChangedNotification object:self];
}
- (void)saveNewJob:(RBTransferJob *)job {
    // A public job can wait behind two downloads. Persist it now and wait for
    // this write before starting its task or discarding a cancelled manifest.
    RBTransferRecord *record=job.record;
    if(!record.persistent)return;
    job.savingManifest=YES;
    [RBTransferQueue() addOperationWithBlock:^{
        BOOL saved=[record prepareWithCancellation:nil];
        dispatch_async(dispatch_get_main_queue(),^{
            job.savingManifest=NO;
            if(![self.jobs containsObject:job]){
                [RBTransferQueue() addOperationWithBlock:^{[record discard];}];return;
            }
            if(!saved){job.state=Failed;job.message=@"Could not save this download. Check storage and tap to retry.";}
            [self advance];
        });
    }];
}
- (void)restore {
    if(self.restored||self.restoring)return;self.restoring=YES;
    NSNotificationCenter *center=[NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(suspend:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(suspend:) name:UIApplicationWillTerminateNotification object:nil];
    [center addObserver:self selector:@selector(foreground:) name:UIApplicationWillEnterForegroundNotification object:nil];
    [RBTransferQueue() addOperationWithBlock:^{
        NSArray *records=[RBTransferRecord restoreRecords];
        dispatch_async(dispatch_get_main_queue(),^{
            // A catalog may enqueue a public URL while the disk scan is running.
            // Reuse its saved prefix before creating any new manifests.
            NSMutableArray *fresh=[self.jobs mutableCopy];
            for(RBTransferRecord *record in records){
                RBTransferJob *match=nil;
                for(RBTransferJob *job in fresh)if(job.record.persistent&&job.record.kind==record.kind&&
                    [job.record.source.absoluteString isEqual:record.source.absoluteString]){match=job;break;}
                if(match){match.record=record;[fresh removeObjectIdenticalTo:match];continue;}
                RBTransferJob *job=[RBTransferJob new];job.record=record;
                job.state=Paused;job.message=@"Paused after restart · Tap to resume";
                [self.jobs addObject:job];
            }
            for(RBTransferJob *job in fresh)[self saveNewJob:job];
            self.restoring=NO;self.restored=YES;[self advance];
        });
    }];
}
- (void)suspend:(NSNotification *)note {
    self.background=YES;
    if([note.name isEqual:UIApplicationWillTerminateNotification])self.requestedCheckpoint=YES;
    for(RBTransferJob *job in self.jobs)if(CanPause(job.state)){
        job.resumeOnReturn=YES;job.state=Pausing;job.message=@"Saving progress…";[job.task pause];
    }
    [self changed];
}
- (void)foreground:(NSNotification *)note {self.background=NO;self.requestedCheckpoint=NO;[self advance];}
- (void)pause:(RBTransferJob *)job {
    if(![self.jobs containsObject:job])return;
    if(job.state==Queued){job.state=Paused;job.message=@"Paused · Tap to resume";}
    else if(CanPause(job.state)){job.state=Pausing;job.message=@"Pausing…";[job.task pause];}
    [self changed];
}
- (void)remove:(RBTransferJob *)job {
    if(![self.jobs containsObject:job])return;
    if(job.task){
        job.state=Cancelling;job.message=@"Cancelling…";[job.task cancel];
    }else{
        [self.jobs removeObjectIdenticalTo:job];
        if(job.savingManifest){[self advance];return;}
        RBTransferRecord *record=job.record;
        if(job.state!=Finished)[RBTransferQueue() addOperationWithBlock:^{[record discard];}];
    }
    [self changed];
}
- (void)forgetSession:(RBStorytellerSession *)session {
    if(session)for(RBTransferJob *job in [self.jobs copy])if(job.session==session)[self remove:job];
}
- (BOOL)hasDuplicate:(RBTransferJob *)job {
    BOOL adding=![self.jobs containsObject:job];
    for(RBTransferJob *old in self.jobs){
        if(old==job||old.state==Finished)continue;
        if((old.task||old.state==Queued||(adding&&old.session==job.session))&&
            [old.record.source.absoluteString isEqual:job.record.source.absoluteString])return YES;
    }
    return NO;
}
- (void)resume:(RBTransferJob *)job {
    if(![self.jobs containsObject:job]||(job.state!=Paused&&job.state!=Failed)||self.background)return;
    if([self hasDuplicate:job]){job.message=@"Already in the queue · Check the other copy";[self changed];return;}
    job.ticket=++_nextTicket;job.state=Queued;job.message=@"Queued";[self advance];
}
- (BOOL)add:(RBTransferJob *)job {
    [self restore];
    if(self.jobs.count>=64||[self hasDuplicate:job])return NO;
    job.ticket=++_nextTicket;job.state=Queued;job.message=@"Queued";
    [self.jobs addObject:job];
    if(self.restored)[self saveNewJob:job];
    [self advance];return YES;
}
- (RBOPDSTransfer *)newTask {return [RBOPDSTransfer new];}
- (void)start:(RBTransferJob *)job parallel:(BOOL)parallel {
    RBOPDSTransfer *task=[self newTask];
    task.record=job.record;task.URL=job.record.source;task.title=job.record.title;task.kind=job.record.kind;
    task.storytellerSession=job.session;task.allowsParallelRanges=parallel;
    task.directory=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    job.task=task;job.state=Downloading;job.message=@"Connecting…";job.sampleTime=0;
    __weak RBTransferManager *weakSelf=self;
    __weak RBTransferJob *weakJob=job;
    __weak RBOPDSTransfer *owner=task;
    task.progress=^(uint64_t bytes,int64_t total){
        RBTransferJob *item=weakJob;
        if(!item.task||item.task!=owner||!CanPause(item.state))return;
        RBTransferState before=item.state;
        if(![item progress:bytes total:total at:[NSProcessInfo processInfo].systemUptime])return;
        if(before!=item.state)[weakSelf changed];
        else [[NSNotificationCenter defaultCenter] postNotificationName:ProgressChanged object:item];
    };
    task.completion=^(NSDictionary *result,NSError *error){
        RBTransferJob *item=weakJob;
        if(!item.task||item.task!=owner)return;
        [weakSelf finish:item result:result error:error];
    };
    [task start];
}
- (void)finish:(RBTransferJob *)job result:(NSDictionary *)result error:(NSError *)error {
    job.task=nil;
    BOOL storageError=[error.domain isEqual:NSCocoaErrorDomain];
    // Out-of-order bytes counted in the live meter do not survive a pause.
    BOOL complete=!storageError&&job.record.canResumeVerification;
    uint64_t saved=!storageError&&job.record.bytes<job.record.total&&
        (job.record.etag.length||job.record.boundMetadata)?job.record.bytes:0;
    if(result[@"path"]){
        // Publication can win the race with a late pause or cancellation.
        BOOL clearing=job.state==Cancelling;
        job.savedPath=result[@"path"];job.savedIdentity=result[@"fileIdentity"];job.state=Finished;
        NSString *location=job.record.kind==RBOPDSEPUB?@"Library":@"Audiobooks";
        NSString *binding=[result[@"editionVerified"] boolValue]?([result[@"bindingSaved"] boolValue]?@" · Sync available":@" · Sync unavailable"):@"";
        job.message=[NSString stringWithFormat:@"Saved in %@ · %@%@",location,[result[@"path"] lastPathComponent],binding];
        if(clearing)[self.jobs removeObjectIdenticalTo:job];
        if(job.imported)job.imported(result[@"path"]);job.imported=nil;
        if(job.record.kind==RBOPDSEPUB&&self==[RBTransferManager sharedManager])
            [[NSNotificationCenter defaultCenter] postNotificationName:RBTransferSavedNotification object:self];
    }else if(job.state==Cancelling)[self remove:job];
    else if(job.state==Pausing&&!storageError){
        if(job.resumeOnReturn){
            job.resumeOnReturn=NO;job.state=Queued;job.message=@"Queued";
        }else{
            job.state=Paused;
            job.message=complete?@"Paused · File downloaded · Tap to resume verification":
                saved?[NSString stringWithFormat:@"Paused · %@ saved · Tap to resume",RBTransferSize(saved)]:@"Paused · Tap to restart";
        }
    }else{
        job.resumeOnReturn=NO;job.state=Failed;
        NSString *prefix=complete?@"File kept for verification · ":
            saved?[NSString stringWithFormat:@"%@ saved · ",RBTransferSize(saved)]:@"";
        job.message=[NSString stringWithFormat:@"%@%@ · Tap to retry",prefix,error.localizedDescription?:@"Transfer failed"];
    }
    [self advance];
}
- (void)advance {
    if(self.restored&&!self.background){
        // Keep the display order stable. Manual resumes join the tail. Pausing
        // and cancelling jobs own their slots until cleanup acknowledges them.
        NSUInteger active=0;BOOL rangesInUse=NO;
        for(RBTransferJob *job in self.jobs)if(job.task){
            active++;if(job.task.allowsParallelRanges)rangesInUse=YES;
        }
        while(active<MaxActiveDownloads){
            RBTransferJob *next=nil;
            for(RBTransferJob *job in self.jobs)
                if(job.state==Queued&&(!next||job.ticket<next.ticket))next=job;
            if(!next||next.savingManifest)break;
            if(next.session&&![next.session authorizationForURL:next.record.source]){
                next.state=Failed;next.message=@"Sign in again and download from the catalog.";continue;
            }
            BOOL parallel=!rangesInUse&&next.session&&next.record.kind==RBOPDSEPUB;
            [self start:next parallel:parallel];
            active++;if(parallel)rangesInUse=YES;
        }
    }
    [self changed];
}
@end

// Exercise the real scheduler with inert tasks. No network, manifests, app
// lifecycle observers, idle timer changes or shared queue state in this fixture.
@interface RBQueueTestTask : RBOPDSTransfer
@end
@implementation RBQueueTestTask
- (void)start {}
- (void)pause {}
- (void)cancel {}
@end
@interface RBQueueTestManager : RBTransferManager
@end
@implementation RBQueueTestManager
- (RBOPDSTransfer *)newTask {return [RBQueueTestTask new];}
- (void)changed {}
@end
@interface RBCopyFixtureSession : RBStorytellerSession
@end
@implementation RBCopyFixtureSession
- (BOOL)isValid {return YES;}
- (NSURL *)origin {return RBStorytellerOrigin(@"https://catalog.example");}
- (NSString *)userID {return @"11111111-1111-4111-8111-111111111111";}
@end
@interface RBQueueTestSession : RBStorytellerSession
@end
@implementation RBQueueTestSession
- (NSString *)authorizationForURL:(NSURL *)url {return [url.host isEqual:@"catalog.example"]?@"fixture":nil;}
@end
static RBTransferJob *FixtureJob(NSString *address,RBStorytellerSession *session) {
    RBTransferJob *job=[RBTransferJob new];job.session=session;
    job.record=[[RBTransferRecord alloc] initWithURL:[NSURL URLWithString:address] kind:RBOPDSEPUB title:@"Fixture" sessionOnly:YES];
    return job;
}
NSDictionary *RBTransferQueueValidation(void) {
    RBTransferManager *manager=[RBQueueTestManager new];manager.restored=YES;
    RBStorytellerSession *session=[RBQueueTestSession new];
    RBTransferJob *a=FixtureJob(@"https://catalog.example/a.epub",session);
    RBTransferJob *b=FixtureJob(@"https://catalog.example/b.epub",session);
    RBTransferJob *c=FixtureJob(@"https://catalog.example/c.epub",session);
    RBTransferJob *d=FixtureJob(@"https://catalog.example/d.epub",session);
    [manager add:a];[manager add:b];[manager add:c];[manager add:d];
    BOOL capped=a.task&&b.task&&a.task.allowsParallelRanges&&!b.task.allowsParallelRanges&&!c.task&&!d.task;
    BOOL unique=![manager add:FixtureJob(c.record.source.absoluteString,session)];
    if(b.task.progress)b.task.progress(500,RBTransferCheckingPrefix);
    BOOL phases=b.state==Verifying&&[b.message hasPrefix:@"Checking saved progress"];
    if(b.task.progress)b.task.progress(500,RBTransferRetrying);
    phases=phases&&b.state==Retrying;
    if(b.task.progress)b.task.progress(500,RBTransferVerifying);
    phases=phases&&[[manager statusForURL:b.record.source session:session] isEqual:@"Verifying"];
    [manager pause:a];BOOL drains=a.task&&!c.task;
    if(a.task.completion)a.task.completion(nil,nil);
    drains=drains&&a.state==Paused&&c.task.allowsParallelRanges;
    [manager resume:a];
    NSString *file=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    BOOL created=[[@"a" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:file options:NSDataWritingWithoutOverwriting error:nil];
    NSMutableString *published=[file mutableCopy];
    if(b.task.completion)b.task.completion(@{@"path":published,@"fileIdentity":RBPublicationFileIdentity(file)?:@""},nil);
    [published appendString:@".changed"];
    BOOL saved=created&&[[manager savedPathForURL:b.record.source session:session] isEqual:file]&&
        ![manager savedPathForURL:b.record.source session:nil]&&
        ![manager savedPathForURL:b.record.source session:[RBQueueTestSession new]]&&
        ![manager savedPathForURL:c.record.source session:session];
    BOOL fair=d.task&&!a.task&&[[manager statusForURL:b.record.source session:session] isEqual:@"Saved"];
    BOOL replaced=created&&[[@"b" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:file atomically:YES]&&
        ![manager savedPathForURL:b.record.source session:session]&&![manager statusForURL:b.record.source session:session];
    if(created)[NSFileManager.defaultManager removeItemAtPath:file error:nil];
    RBOPDSTransfer *old=c.task;
    [manager suspend:nil];
    if(old.completion)old.completion(nil,nil);
    BOOL lifecycle=!a.task&&!c.task&&d.state==Pausing;
    [manager foreground:nil];
    if(d.task.completion)d.task.completion(nil,nil);
    lifecycle=lifecycle&&c.task&&c.task!=old&&d.task&&!a.task;
    if(old.completion)old.completion(nil,nil);
    if(old.progress)old.progress(10,-2);
    BOOL stale=c.task&&c.state==Downloading;
    [manager pause:a];[manager remove:c];
    BOOL cancelling=c.task&&c.state==Cancelling;
    if(c.task.completion)c.task.completion(@{@"path":@"c.epub"},nil);
    cancelling=cancelling&&![manager.jobs containsObject:c]&&a.state==Paused;
    RBTransferJob *denied=FixtureJob(@"https://other.example/book.epub",session);
    [manager add:denied];
    [manager suspend:nil];
    if(d.task.completion)d.task.completion(nil,[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil]);
    [manager foreground:nil];
    BOOL diskFailure=d.state==Failed&&!d.task&&a.state==Paused;
    RBTransferJob *meter=[RBTransferJob new];
    [meter progress:1024 total:4096 at:1];[meter progress:2048 total:4096 at:2];
    BOOL rate=meter.speed==1024&&[meter.message rangeOfString:@"2 s left"].location!=NSNotFound;
    [meter progress:256 total:4096 at:3];
    // The test manager owns a synthetic pending receipt. No job, file or
    // authenticated service is involved in these state transitions.
    RBTransferManager *index=[RBQueueTestManager new];
    RBCopyFixtureSession *reader=[RBCopyFixtureSession new];
    NSURL *one=[NSURL URLWithString:@"https://catalog.example/api/v2/books/22222222-2222-4222-8222-222222222222/files?format=readaloud"];
    NSURL *two=[NSURL URLWithString:@"https://catalog.example/api/v2/books/33333333-3333-4333-8333-333333333333/files?format=readaloud"];
    NSString *copyKey=[RBRemotePublication catalogKeyForURL:one session:reader];
    index.scanningCopies=YES;
    BOOL duringScan=[index checkingCopyForURL:one session:reader]&&![index checkingCopyForURL:one session:nil]&&
        ![index checkingCopyForURL:a.record.source session:reader];
    index.scanningCopies=NO;
    NSArray *receipt=@[@{@"path":@"unused.epub"},@{}];
    index.checkingCopies=[NSMutableDictionary dictionary];
    if(copyKey)index.checkingCopies[copyKey]=receipt;
    index.olderCopies=[index.checkingCopies mutableCopy];
    BOOL scoped=[index checkingCopyForURL:one session:reader]&&![index checkingCopyForURL:two session:reader];
    if(copyKey)[index finishCheckingCopy:@[] key:copyKey approved:NO];
    BOOL stillPending=[index checkingCopyForURL:one session:reader];
    if(copyKey)[index finishCheckingCopy:receipt key:copyKey approved:NO];
    BOOL released=![index checkingCopyForURL:one session:reader]&&!index.checkingCopies.count&&!index.olderCopies.count;
    return @{@"transferTwoJobsOneRangeWindow":@(capped),@"transferNoDuplicateURL":@(unique),
        @"transferLocalCheckProtectsOnlySignedReadaloud":@(duringScan&&scoped),
        @"transferLocalCheckRejectsStaleAndReleasesFailure":@(stillPending&&released),
        @"transferReplacedFileIsNotSaved":@(replaced),@"transferSavedPathSessionAndCopy":@(saved),@"transferQueuePhases":@(phases),@"transferPauseBeforeReuse":@(drains),
        @"transferResumeFIFO":@(fair),@"transferForegroundResume":@(lifecycle),
        @"transferIgnoresOldCallbacks":@(stale),@"transferCancelAtPublication":@(cancelling),
        @"transferRechecksAuthorization":@(denied.state==Failed&&!denied.task),
        @"transferCheckpointFailureStopsResume":@(diskFailure),@"transferSpeedAndETA":@(rate&&meter.speed==0)};
}

@interface RBTransferController ()
@property(nonatomic,copy) void (^imported)(NSString *);
@end
@implementation RBTransferController
- (instancetype)init {return [self initWithImportCompletion:nil];}
- (instancetype)initWithImportCompletion:(void (^)(NSString *))completion {
    if((self=[super initWithStyle:UITableViewStyleGrouped]))_imported=[completion copy];return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];self.title=@"Downloads & streams";RBStyleTableView(self.tableView);
    self.tableView.rowHeight=MAX(84,[UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight*4+20);
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh:) name:RBTransferQueueChangedNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshProgress:) name:ProgressChanged object:nil];
    [[RBTransferManager sharedManager] restore];
}
- (void)dealloc {[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (void)refresh:(NSNotification *)note {[self.tableView reloadData];}
- (void)refreshProgress:(NSNotification *)note {
    RBTransferJob *job=note.object;
    NSUInteger row=[[RBTransferManager sharedManager].jobs indexOfObjectIdenticalTo:job];
    if(row==NSNotFound)return;
    UITableViewCell *cell=[self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:1]];
    cell.detailTextLabel.text=job.message;cell.accessibilityValue=job.message;
    [cell setNeedsLayout];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {return 2;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return section?[RBTransferManager sharedManager].jobs.count:2;
}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    return section?@"Download queue":@"Direct file address";
}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    return section?@"Two books can download at once. Tap a book to pause, resume, retry or cancel. Downloads keep the screen awake and pause in the background. They resume when you return. A changed file restarts from the beginning.":@"EPUB, MP3 and M4B files up to 2 GiB. Public download addresses are kept privately until completion. Signed-in downloads and addresses containing a query are available only during this session.";
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"job"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"job"];
    RBStyleCell(cell);cell.detailTextLabel.numberOfLines=3;cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    if(index.section){
        RBTransferJob *job=[RBTransferManager sharedManager].jobs[index.row];
        cell.textLabel.text=job.record.title;cell.detailTextLabel.text=job.message;
        cell.accessibilityValue=job.message;
    }else{
        cell.accessibilityValue=nil;
        cell.textLabel.text=index.row?@"Stream audio":@"Download a file";
        cell.detailTextLabel.text=index.row?@"Listen over the network without importing a file":@"Add a book or audiobook to the library";
    }
    return cell;
}
- (void)enqueueURL:(NSURL *)url kind:(RBOPDSKind)kind title:(NSString *)title session:(RBStorytellerSession *)session {
    url=RBOPDSURL(url.absoluteString,nil);
    if(!url||!RBOPDSFileExtension(kind)||(session&&![session authorizationForURL:url])){
        self.navigationItem.prompt=@"Unsupported file or address";return;
    }
    if(kind==RBOPDSEPUB&&[[RBTransferManager sharedManager] checkingCopyForURL:url session:session]){
        self.navigationItem.prompt=RBL(@"Checking the saved copy on this iPad. You can read now.");return;
    }
    RBTransferJob *job=[RBTransferJob new];job.session=session;job.imported=self.imported;
    job.record=[[RBTransferRecord alloc] initWithURL:url kind:kind title:title.length?title:@"Publication" sessionOnly:session!=nil];
    self.navigationItem.prompt=[[RBTransferManager sharedManager] add:job]?nil:@"Already queued or queue full";
}
+ (void)streamURL:(NSURL *)url title:(NSString *)title from:(UIViewController *)controller {
    [[RBStandaloneAudioSession sharedSession] loadRemoteURL:url title:title];
    RBAudiobooks *player=[RBAudiobooks currentPlayerController];
    if(player)[controller.navigationController pushViewController:player animated:YES];
}
- (void)enterAddress:(BOOL)stream {
    NSString *help=stream?@"Enter a direct MP3 or M4B address. Streaming uses network data. Tap Play when ready.":@"Enter a direct file address and choose the file type. Archives, protected files and purchase links are unsupported.";
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:stream?@"Stream audio":@"Download" message:help preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field){
        field.placeholder=@"https://example.org/file";field.keyboardType=UIKeyboardTypeURL;
        field.autocapitalizationType=UITextAutocapitalizationTypeNone;field.autocorrectionType=UITextAutocorrectionTypeNo;
    }];
    UITextField *field=alert.textFields.firstObject;
    for(NSNumber *option in stream?@[@(RBOPDSMP3)]:@[@(RBOPDSEPUB),@(RBOPDSMP3),@(RBOPDSM4B)]){
        RBOPDSKind kind=option.unsignedIntValue;
        [alert addAction:[UIAlertAction actionWithTitle:stream?@"Stream":RBOPDSFormatName(kind) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            NSURL *url=RBOPDSURL([field.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]],nil);
            if(!url){self.navigationItem.prompt=@"Enter an HTTP(S) URL without credentials";return;}
            NSString *title=url.lastPathComponent.stringByDeletingPathExtension;
            if(stream)[RBTransferController streamURL:url title:title from:self];
            else [self enqueueURL:url kind:kind title:title session:nil];
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    if(!index.section){[self enterAddress:index.row!=0];return;}
    RBTransferManager *manager=[RBTransferManager sharedManager];
    if(index.row>=manager.jobs.count)return;
    RBTransferJob *job=manager.jobs[index.row];BOOL done=job.state==Finished;
    RBOPDSTransfer *presented=job.task;
    NSString *message=[NSString stringWithFormat:@"%@\n%@ · %@%@",job.message,job.record.source.host,
        RBOPDSFormatName(job.record.kind),job.record.persistent?@"":@" · Session only"];
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:job.record.title message:message preferredStyle:UIAlertControllerStyleAlert];
    if(job.state==Queued||CanPause(job.state))
        [alert addAction:[UIAlertAction actionWithTitle:@"Pause" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){if(!presented||job.task==presented)[manager pause:job];}]];
    if(job.state==Failed||job.state==Paused)
        [alert addAction:[UIAlertAction actionWithTitle:job.state==Failed?@"Retry":@"Resume" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[manager resume:job];}]];
    [alert addAction:[UIAlertAction actionWithTitle:done?@"Clear from list":@"Cancel download" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a){
        if(done||(!presented&&job.state!=Finished)||(presented&&job.task==presented))[manager remove:job];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end
