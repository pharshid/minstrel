#import "RBValidationMailbox.h"

#if defined(RB_VALIDATION_MAILBOX) && RB_VALIDATION_MAILBOX
#import "RBValidationBackground.h"
#import "RBValidationArguments.h"
#import <UIKit/UIKit.h>
#import <CommonCrypto/CommonDigest.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>

static NSString *const RBMailboxBundle=@"local.dev.minstreltext.validation";
static NSString *const RBRequest=@"minstrel-request.json";
static NSString *const RBStatus=@"minstrel-status.json";
static NSString *const RBReady=@"minstrel-ready.json";

// Used by the isolated connectivity probe as well as this exit guard.
NSString *const RBStandaloneHealthArgument=@"--verify-storyteller-health=https://192.168.137.1:18443";

void RBFinishStandaloneMeasurement(void) {
    // On iOS 6 opening an already running app doesn't pass a second set of
    // launch arguments. Allow the result label to appear, then exit just the
    // completed standalone Checks process. The next launch has a fresh cache.
    NSArray *args=NSProcessInfo.processInfo.arguments;
    if(![NSBundle.mainBundle.bundleIdentifier isEqual:RBMailboxBundle]||args.count!=2)return;
    NSString *flag=args.lastObject;
    if(![flag isEqual:@"--verify-online-fixture"]&&![flag isEqual:@"--verify-online-live"]&&
       ![flag isEqual:RBStandaloneHealthArgument])return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{
        exit(EXIT_SUCCESS);
    });
}

static BOOL RBRegular(NSString *path,struct stat *info) {
    return path.length&&lstat(path.fileSystemRepresentation,info)==0&&S_ISREG(info->st_mode);
}

// Read one bounded, regular file from a fixed mailbox location. Opening the
// descriptor before measuring it keeps a concurrent atomic replacement apart.
static NSData *RBReadFile(NSString *path,NSUInteger limit) {
    if(!path.length)return nil;
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_NONBLOCK);
    if(fd<0)return nil;
    struct stat s;
    if(fstat(fd,&s)!=0||!S_ISREG(s.st_mode)||s.st_size<=0||(uint64_t)s.st_size>limit){close(fd);return nil;}
    NSMutableData *data=[NSMutableData dataWithLength:(NSUInteger)s.st_size];
    uint8_t *bytes=data.mutableBytes;
    NSUInteger offset=0;
    while(offset<data.length){
        ssize_t n=read(fd,bytes+offset,data.length-offset);
        if(n<0&&errno==EINTR)continue;
        if(n<=0)break;
        offset+=(NSUInteger)n;
    }
    close(fd);
    return offset==data.length?data:nil;
}
static id RBReadJSON(NSString *path,NSUInteger limit) {
    NSData *data=RBReadFile(path,limit);
    return data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
}
static BOOL RBWriteJSON(NSDictionary *record,NSString *path) {
    NSData *data=[NSJSONSerialization dataWithJSONObject:record options:0 error:nil];
    return data.length&&[data writeToFile:path options:NSDataWritingAtomic error:nil];
}
static BOOL RBToken(NSString *value,NSUInteger maxLength) {
    if(![value isKindOfClass:[NSString class]]||!value.length||value.length>maxLength)return NO;
    for(NSUInteger i=0;i<value.length;i++){
        unichar c=[value characterAtIndex:i];
        if(!(c>='a'&&c<='z')&&!(c>='A'&&c<='Z')&&!(c>='0'&&c<='9')&&c!='-'&&c!='_'&&c!='.')return NO;
    }
    return [value rangeOfString:@".."].location==NSNotFound;
}
static BOOL RBValidRequestID(NSString *value) {
    if(![value isKindOfClass:[NSString class]]||value.length!=36)return NO;
    NSUUID *uuid=[[NSUUID alloc] initWithUUIDString:value];
    return [uuid.UUIDString.lowercaseString isEqual:value];
}
static NSDictionary *RBAllowedSuites(NSBundle *bundle) {
    id manifest=RBReadJSON([bundle pathForResource:@"MinstrelSuites" ofType:@"json"],256*1024);
    if(![manifest isKindOfClass:[NSArray class]]||[manifest count]>256)return nil;
    NSMutableDictionary *allowed=[NSMutableDictionary dictionary];
    for(NSDictionary *entry in manifest){
        if(![entry isKindOfClass:[NSDictionary class]])return nil;
        if(![entry[@"group"] isEqual:@"automatic"]&&![entry[@"group"] isEqual:@"cold"]&&
           ![entry[@"group"] isEqual:@"background"]&&![entry[@"group"] isEqual:@"observation"])continue;
        NSString *name=entry[@"name"],*report=entry[@"report"];
        NSArray *args=entry[@"args"];
        NSNumber *timeout=entry[@"timeout"];
        if(!RBToken(name,96)||allowed[name]||!RBToken(report,160)||![report hasPrefix:@"native-"]||
           ![report hasSuffix:@".plist"]||![args isKindOfClass:[NSArray class]]||!args.count||args.count>32||
           ![timeout isKindOfClass:[NSNumber class]]||!isfinite(timeout.doubleValue)||
           timeout.doubleValue<1||timeout.doubleValue>10800)return nil;
        for(NSString *arg in args){
            if(![arg isKindOfClass:[NSString class]]||![arg hasPrefix:@"--"]||arg.length>256||
               [arg rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location!=NSNotFound)return nil;
        }
        allowed[name]=entry;
    }
    return allowed.count?[allowed copy]:nil;
}
// Hold only the view whose report the host asked to photograph. A reader
// preview ends before the complete reader test and has no final "ok" flag.
static BOOL RBReadyForObservation(NSDictionary *suite,NSDictionary *report) {
    if(![suite[@"group"] isEqual:@"observation"]||report[@"error"]||
       [report[@"unavailable"] isEqual:@YES]||(report[@"ok"]&&![report[@"ok"] isEqual:@YES]))return NO;
    NSString *name=suite[@"name"];
    if([name isEqual:@"library-observation"])
        return [report[@"mode"] isEqual:@"catalog-observation"]&&[report[@"ok"] isEqual:@YES];
    return [name hasPrefix:@"preview-"]&&[report[@"observationOnly"] isEqual:@YES]&&
           [report[@"preview"] isEqual:[name substringFromIndex:[@"preview-" length]]];
}

static NSString *RBDigestHex(NSData *data) {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes,(CC_LONG)data.length,digest);
    NSMutableString *hex=[NSMutableString stringWithCapacity:2*sizeof(digest)];
    for(NSUInteger i=0;i<sizeof(digest);i++)[hex appendFormat:@"%02x",digest[i]];
    return hex;
}

@implementation RBValidationMailbox {
    NSString *_documents,*_ledger,*_claim,*_version,*_session;
    NSString *_identifier,*_name,*_failure;
    NSDictionary *_suites,*_suite,*_result;
    BOOL (^_idle)(void);
    BOOL (^_run)(NSDictionary *suite);
    RBMailboxTeardown _teardown;
    NSTimer *_timer;
    NSData *_coldRequest;
    NSTimeInterval _nextBeat,_deadline,_observationPausedAt;
    BOOL _observing;
    NSUInteger _sequence;
    BOOL _recover,_blocked,_stopped,_tearingDown,_quiesced,_failedTeardown;
}

+ (instancetype)startWithIdle:(BOOL (^)(void))idle run:(BOOL (^)(NSDictionary *suite))run
                     teardown:(RBMailboxTeardown)teardown {
    static BOOL started=NO;
    NSBundle *bundle=[NSBundle mainBundle];
    if(![NSThread isMainThread]||started||!idle||!run||!teardown||
       ![bundle.bundleIdentifier isEqual:RBMailboxBundle])return nil;
    RBValidationMailbox *box=[self new];
    box->_version=[bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    box->_session=[NSUUID UUID].UUIDString.lowercaseString;
    box->_suites=RBAllowedSuites(bundle);
    NSString *support=[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,NSUserDomainMask,YES) lastObject];
    box->_documents=[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) lastObject];
    box->_ledger=[support stringByAppendingPathComponent:@"MinstrelValidationMailbox"];
    box->_claim=[box->_ledger stringByAppendingPathComponent:@"active.json"];
    if(!box->_documents.length||!box->_version.length||!box->_session.length||!box->_suites||
       !box->_ledger.length||![[NSFileManager defaultManager] createDirectoryAtPath:box->_ledger
        withIntermediateDirectories:YES attributes:nil error:nil])return nil;
    started=YES;
    box->_idle=[idle copy];box->_run=[run copy];box->_teardown=[teardown copy];
    box->_recover=YES;
    // At launch the application can still be inactive. Capture eligibility
    // now, but claim the request only on the first foreground idle tick.
    box->_coldRequest=RBReadFile([box->_documents stringByAppendingPathComponent:RBRequest],4096);
    NSNotificationCenter *center=[NSNotificationCenter defaultCenter];
    [center addObserver:box selector:@selector(activate:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [center addObserver:box selector:@selector(suspend:) name:UIApplicationWillResignActiveNotification object:nil];
    if([UIApplication sharedApplication].applicationState==UIApplicationStateActive)[box activate:nil];
    return box;
}

- (void)activate:(NSNotification *)note {
    if(_stopped||_timer)return;
    if(_observing&&_observationPausedAt>0){
        _deadline+=[NSProcessInfo processInfo].systemUptime-_observationPausedAt;
        _observationPausedAt=0;
    }
    _nextBeat=0;
    _timer=[NSTimer timerWithTimeInterval:.25 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
}
- (void)suspend:(NSNotification *)note {
    if(_observing&&_timer)_observationPausedAt=[NSProcessInfo processInfo].systemUptime;
    [_timer invalidate];_timer=nil;
}
- (void)stop {
    if(![NSThread isMainThread]){dispatch_async(dispatch_get_main_queue(),^{[self stop];});return;}
    _stopped=YES;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self suspend:nil];
    _idle=nil;_run=nil;_teardown=nil;
}
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (NSString *)document:(NSString *)name {return [_documents stringByAppendingPathComponent:name];}
- (NSMutableDictionary *)identity {
    return [@{@"pid":@(getpid()),@"version":_version,@"session":_session} mutableCopy];
}
- (void)heartbeat:(BOOL)busy {
    NSTimeInterval now=[NSProcessInfo processInfo].systemUptime;
    if(now<_nextBeat)return;
    NSMutableDictionary *ready=[self identity];
    ready[@"busy"]=@(busy||_blocked);ready[@"blocked"]=@(_blocked);
    ready[@"sequence"]=@(++_sequence);
    ready[@"heartbeat"]=@([NSDate date].timeIntervalSince1970);
    if(_identifier)ready[@"id"]=_identifier;
    if(RBWriteJSON(ready,[self document:RBReady]))_nextBeat=now+1;
}

- (BOOL)publish:(NSString *)state detail:(NSString *)detail {
    NSMutableDictionary *status=[self identity];
    status[@"id"]=_identifier?:@"";status[@"suite"]=_name?:@"";
    status[@"state"]=state;status[@"detail"]=detail;
    if([state isEqual:@"finished"]&&_result)[status addEntriesFromDictionary:_result];
    return RBWriteJSON(status,[self document:RBStatus]);
}

- (void)finish:(NSString *)state detail:(NSString *)detail {
    // Keep active.json until the terminal status is safely published. If the
    // process dies first, a new process reports interruption, never success.
    if(![self publish:state detail:detail]||unlink(_claim.fileSystemRepresentation)!=0)_blocked=YES;
    _identifier=nil;_name=nil;_suite=nil;_result=nil;_failure=nil;
    _tearingDown=_quiesced=_failedTeardown=NO;
    _nextBeat=0;
}

// The private ledger is outside the file-sharing directory. Record each UUID
// permanently before starting any work or removing an earlier report.
- (int)reserveID {
    NSString *marker=[_ledger stringByAppendingPathComponent:_identifier];
    int fd=open(marker.fileSystemRepresentation,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0600);
    if(fd<0)return errno;
    int error=0;
    if(write(fd,"1",1)!=1||fsync(fd)!=0)error=EIO;
    if(close(fd)!=0)error=EIO;
    return error;
}

- (void)recoverInterruptedRequest {
    struct stat s;
    if(lstat(_claim.fileSystemRepresentation,&s)!=0){
        if(errno!=ENOENT)_blocked=YES;
        return;
    }
    id request=RBReadJSON(_claim,4096);
    if([request isKindOfClass:[NSDictionary class]]&&RBValidRequestID(request[@"id"])){
        _identifier=request[@"id"];
        _name=RBToken(request[@"suite"],96)?request[@"suite"]:@"";
        int error=[self reserveID];
        if(error&&error!=EEXIST){_blocked=YES;return;}
        id status=RBReadJSON([self document:RBStatus],8192);
        // A crash after publishing and before unlinking the claim must not
        // change an already visible terminal result.
        BOOL terminal=[status isKindOfClass:[NSDictionary class]]&&[status[@"id"] isEqual:_identifier]&&
            [status[@"suite"] isEqual:_name]&&([status[@"state"] isEqual:@"finished"]||[status[@"state"] isEqual:@"error"]);
        if(!terminal){[self finish:@"error" detail:@"The previous validation process stopped. Use a new request ID."];return;}
    }
    if(unlink(_claim.fileSystemRepresentation)!=0)_blocked=YES;
    _identifier=nil;_name=nil;
}

- (void)endRunWithFailure:(NSString *)failure timedOut:(BOOL)timedOut {
    _observing=NO;_observationPausedAt=0;
    _tearingDown=YES;_failure=failure;
    _deadline=[NSProcessInfo processInfo].systemUptime+15;
    NSString *identifier=_identifier;
    __weak RBValidationMailbox *weakSelf=self;
    _teardown(_suite,timedOut,^(BOOL idle){
        dispatch_async(dispatch_get_main_queue(),^{
            RBValidationMailbox *box=weakSelf;
            if(!box||box->_stopped||![box->_identifier isEqual:identifier]||!box->_tearingDown)return;
            if(idle)box->_quiesced=YES;
            else box->_failedTeardown=YES;
        });
    });
    if(timedOut){
        // A delayed writer could otherwise satisfy a later request for the
        // same suite. Only process termination guarantees that it is gone.
        _blocked=YES;
        [self finish:@"error" detail:failure];
    }
}

- (void)pollRun {
    NSTimeInterval now=[NSProcessInfo processInfo].systemUptime;
    if(_tearingDown){
        if(_failedTeardown||now>=_deadline){
            _blocked=YES;
            [self finish:@"error" detail:@"Validation did not become idle. Restart the checks app."];
        }else if(_quiesced&&_idle()){
            if(_failure)[self finish:@"error" detail:_failure];
            else [self finish:@"finished" detail:@"Fresh report captured. Evaluate its checks on the host."];
        }
        return;
    }
    NSString *issue=[RBValidationBackground failure];
    if(issue){[self endRunWithFailure:issue timedOut:YES];return;}
    if(_observing){
        if(now>=_deadline)[self endRunWithFailure:nil timedOut:NO];
        return;
    }
    if(now>=_deadline){
        [self endRunWithFailure:@"Validation timed out. Restart the checks app." timedOut:YES];
        return;
    }
    NSString *path=[self document:_suite[@"report"]];
    struct stat s;
    if(lstat(path.fileSystemRepresentation,&s)!=0&&errno==ENOENT)return;
    NSData *data=RBReadFile(path,16*1024*1024);
    id plist=data?[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:nil]:nil;
    if(![plist isKindOfClass:[NSDictionary class]]||![plist count]){
        [self endRunWithFailure:@"Expected a nonempty property list report under 16 MiB." timedOut:NO];
        return;
    }
    NSString *copy=[NSString stringWithFormat:@"minstrel-%@.plist",_identifier];
    NSString *target=[self document:copy];
    if(lstat(target.fileSystemRepresentation,&s)==0||errno!=ENOENT||
       ![data writeToFile:target options:NSDataWritingAtomic error:nil]){
        [self endRunWithFailure:@"Could not preserve a fresh report for this request." timedOut:NO];
        return;
    }
    _result=@{@"report":copy,@"sourceReport":_suite[@"report"],@"sha256":RBDigestHex(data),@"bytes":@(data.length)};
    if(RBReadyForObservation(_suite,plist)){
        if(![self publish:@"observing" detail:@"View ready for a system screenshot for 10 foreground seconds."]){
            [self endRunWithFailure:@"Could not publish observation status." timedOut:NO];
            return;
        }
        // Keep polling and sending busy heartbeats without blocking drawing.
        // The fresh report is already frozen. Do not copy it a second time.
        _observing=YES;
        _deadline=[NSProcessInfo processInfo].systemUptime+10;
        return;
    }
    [self endRunWithFailure:nil timedOut:NO];
}

// A cold job submitted to a warm process must be left in Documents for the
// next launch. Record a separate, private ticket so the same job can never
// request a second exit, even if the host retries or a launch cannot read it.
- (NSString *)coldTicket:(NSString *)identifier {
    return [_ledger stringByAppendingPathComponent:[@"cold-" stringByAppendingString:identifier]];
}

- (BOOL)requestColdRestart:(NSString *)incoming {
    NSData *data=RBReadFile(incoming,4096);
    if(!data||[_coldRequest isEqual:data])return NO;
    id request=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if(![request isKindOfClass:[NSDictionary class]]||[request count]!=3||
       !RBValidRequestID(request[@"id"])||!RBToken(request[@"suite"],96)||
       ![request[@"version"] isEqual:_version])return NO;
    NSString *identifier=request[@"id"],*name=request[@"suite"];
    if(![_suites[name][@"group"] isEqual:@"cold"]||![[NSBundle mainBundle].bundleIdentifier isEqual:RBMailboxBundle])return NO;
    NSString *ticket=[self coldTicket:identifier];
    NSString *used=[_ledger stringByAppendingPathComponent:identifier];
    NSString *output=[self document:[NSString stringWithFormat:@"minstrel-%@.plist",identifier]];
    struct stat s;
    for(NSString *path in @[used,ticket,output]){
        if(lstat(path.fileSystemRepresentation,&s)==0||errno!=ENOENT)return NO;
    }

    // Let the current timer invocation unwind. Check both reader quiescence
    // and the exact queued bytes once more before authorizing an exit.
    [self suspend:nil];
    dispatch_async(dispatch_get_main_queue(),^{
        if(self->_stopped)return;
        if([UIApplication sharedApplication].applicationState!=UIApplicationStateActive)return;
        if(self->_blocked||self->_suite||!self->_idle()||![data isEqual:RBReadFile(incoming,4096)]){
            [self activate:nil];
            return;
        }
        self->_identifier=identifier;
        self->_name=name;
        self->_nextBeat=0;
        [self heartbeat:YES];
        if(!RBFlushValidationDefaults([NSUserDefaults standardUserDefaults])||
           ![data writeToFile:ticket options:NSDataWritingAtomic error:nil]||
           ![self publish:@"restarting" detail:@"Cold request queued. Relaunch Minstrel Checks without resubmitting."]){
            // Do not repeatedly attempt an exit when persistence is unavailable.
            self->_blocked=YES;
            [self reserveID];
            [self publish:@"error" detail:@"Could not prepare a cold restart. Use a new request ID."];
            self->_nextBeat=0;
            [self heartbeat:YES];
            [self stop];
            return;
        }
        [self stop];
        // Validation-only, idle process. No other process is addressed.
        exit(EXIT_SUCCESS);
    });
    return YES;
}

- (void)claimRequest {
    NSString *incoming=[self document:RBRequest];
    struct stat s;
    if(lstat(incoming.fileSystemRepresentation,&s)!=0&&errno==ENOENT)return;
    if([self requestColdRestart:incoming])return;
    if(!RBRegular(incoming,&s)||rename(incoming.fileSystemRepresentation,_claim.fileSystemRepresentation)!=0){
        _blocked=YES;_nextBeat=0;
        [self publish:@"error" detail:@"Could not claim the validation request."];
        return;
    }
    NSData *data=RBReadFile(_claim,4096);
    BOOL cold=[_coldRequest isEqual:data];
    _coldRequest=nil;
    id request=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
    if(![request isKindOfClass:[NSDictionary class]]||!RBValidRequestID(request[@"id"])){
        [self finish:@"error" detail:@"The request needs a lowercase UUID."];
        return;
    }
    _identifier=request[@"id"];
    _name=RBToken(request[@"suite"],96)?request[@"suite"]:@"";
    int error=[self reserveID];
    if(error){
        if(error!=EEXIST)_blocked=YES;
        [self finish:@"error" detail:error==EEXIST?@"This request ID was already consumed.":@"Could not persist the request ID."];
        return;
    }
    NSString *ticket=[self coldTicket:_identifier];
    if(lstat(ticket.fileSystemRepresentation,&s)==0||errno!=ENOENT){
        // The permanent consumed-ID marker now owns replay prevention.
        if(!cold||![data isEqual:RBReadFile(ticket,4096)]||unlink(ticket.fileSystemRepresentation)!=0){
            [self finish:@"error" detail:@"Cold restart request changed or was not queued at launch."];
            return;
        }
    }
    _suite=_suites[_name];
    if([request count]!=3||![request[@"version"] isEqual:_version]||!_suite){
        [self finish:@"error" detail:@"Expected id, an allowed suite and the installed version."];
        return;
    }
    if([_suite[@"group"] isEqual:@"cold"]&&!cold){
        [self finish:@"error" detail:@"Queue this suite before launching a fresh checks process."];
        return;
    }
    NSString *target=[self document:[NSString stringWithFormat:@"minstrel-%@.plist",_identifier]];
    if(lstat(target.fileSystemRepresentation,&s)==0||errno!=ENOENT){
        [self finish:@"error" detail:@"The request's report destination is not empty."];
        return;
    }
    // A previous readyForBackground must never trigger a new transition.
    // Only signed manifest entries select these files. The host backs up
    // earlier originals before submitting the request.
    NSString *report=_suite[@"report"];
    NSArray *sources=@[report];
    if([_suite[@"group"] isEqual:@"background"]){
        NSDictionary *progress=@{@"native-listening-result.plist":@"native-listening-progress.plist",
                                 @"native-lifecycle-result.plist":@"native-lifecycle-progress.plist",
                                 @"native-audiobook-result.plist":@"native-audiobook-progress.plist"};
        if(!progress[report]){
            [self finish:@"error" detail:@"Unknown background progress file."];
            return;
        }
        sources=@[report,progress[report]];
    }
    for(NSString *basename in sources){
        NSString *source=[self document:basename];
        BOOL absent=lstat(source.fileSystemRepresentation,&s)!=0;
        if((absent&&errno!=ENOENT)||(!absent&&(!S_ISREG(s.st_mode)||unlink(source.fileSystemRepresentation)!=0))){
            [self finish:@"error" detail:@"Could not clear the previous validation report or progress."];
            return;
        }
    }
    if(![self publish:@"running" detail:@"Validation started."]){
        _blocked=YES;_nextBeat=0;
        [self finish:@"error" detail:@"Cannot publish validation status."];
        return;
    }
    _deadline=[NSProcessInfo processInfo].systemUptime+[_suite[@"timeout"] doubleValue];
    _nextBeat=0;[self heartbeat:YES];
    if(!_run(_suite))[self endRunWithFailure:@"The validation app could not start this suite." timedOut:NO];
}

- (void)tick:(NSTimer *)timer {
    if(_stopped||timer!=_timer||[UIApplication sharedApplication].applicationState!=UIApplicationStateActive)return;
    @autoreleasepool {
        if(_recover){_recover=NO;[self recoverInterruptedRequest];}
        if(!_blocked){
            if(_suite)[self pollRun];
            else if(_idle())[self claimRequest];
        }
        if(!_stopped&&timer==_timer)[self heartbeat:_blocked||_suite!=nil||!_idle()];
    }
}
@end
#endif
