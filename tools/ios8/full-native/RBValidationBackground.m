#import "RBValidationBackground.h"

#ifdef RB_VALIDATION_MAILBOX
#import <UIKit/UIKit.h>
#import <math.h>
#import <unistd.h>

// This helper requests exactly one real app switch. Only the running validator
// observes playback and decides whether its background assertions succeeded.
static RBValidationBackground *current;
static NSTimeInterval RBUptime(void){return [NSProcessInfo processInfo].systemUptime;}

@implementation RBValidationBackground {
    NSString *_name,*_progressPath,*_resultPath,*_previousID,*_runID,*_failure;
    NSTimer *_timer;
    NSTimeInterval _started,_readyDeadline,_switchDeadline;
    NSUInteger _seconds;
    BOOL _enteredBackground;
}

+ (void)observeSuite:(NSDictionary *)suite {
    [self stop];
    if(![suite[@"group"] isEqual:@"background"]||
       ![[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"])return;
    current=[self new];
    [current begin:suite];
}

+ (NSString *)failure {return current?current->_failure:nil;}

+ (void)stop {
    if(!current)return;
    [[NSNotificationCenter defaultCenter] removeObserver:current];
    [current->_timer invalidate];
    current=nil;
}

- (void)fail:(NSString *)message {
    if(!_failure)_failure=[message copy];
    [_timer invalidate];
}

- (NSDictionary *)progress {
    // All three validators atomically replace a small dictionary in Documents.
    NSDictionary *attrs=[[NSFileManager defaultManager] attributesOfItemAtPath:_progressPath error:nil];
    if(![attrs[NSFileType] isEqual:NSFileTypeRegular]||attrs.fileSize>1024*1024)return nil;
    return [NSDictionary dictionaryWithContentsOfFile:_progressPath];
}

- (void)begin:(NSDictionary *)suite {
    _name=suite[@"name"];
    NSString *base=nil;
    // The sleep check needs at least seven seconds away. The playback
    // measurements need 60 or 180 seconds, plus time to sample the endpoint.
    if([_name isEqual:@"listening-background"]){
        base=@"native-listening";_seconds=8;
    }else if([_name isEqual:@"lifecycle"]||[_name isEqual:@"endurance"]){
        base=@"native-lifecycle";_seconds=[_name isEqual:@"endurance"]?185:65;
    }else if([@[@"audiobook-mp3-background",@"audiobook-m4b-background",
                @"audiobook-abz-background",@"audiobook-handoff-background"] containsObject:_name]){
        base=@"native-audiobook";_seconds=65;
    }
    if(!base||![suite[@"report"] isEqual:[base stringByAppendingString:@"-result.plist"]]){
        [self fail:@"Unsupported background suite or report. Rebuild Minstrel Checks with the matching suite list."];
        return;
    }
    NSString *documents=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    _resultPath=[documents stringByAppendingPathComponent:suite[@"report"]];
    _progressPath=[documents stringByAppendingPathComponent:[base stringByAppendingString:@"-progress.plist"]];
    _previousID=[self progress][@"runID"];
    // XML property lists store whole seconds. A new run UUID is required too.
    _started=floor([NSDate timeIntervalSinceReferenceDate]);
    _readyDeadline=RBUptime()+[suite[@"timeout"] doubleValue]-_seconds-20;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(enteredBackground:)
        name:UIApplicationDidEnterBackgroundNotification object:nil];
    _timer=[NSTimer timerWithTimeInterval:.25 target:self selector:@selector(poll:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)enteredBackground:(NSNotification *)note {
    if(!_switchDeadline){
        [self fail:@"Minstrel Checks left the foreground before the companion request. Restart and leave it open until the automatic switch."];
        return;
    }
    _enteredBackground=YES;
    [_timer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (BOOL)matchesReadyPhase:(NSDictionary *)p {
    if([_name isEqual:@"listening-background"])
        return [p[@"mode"] isEqual:@"listening-policy"]&&[p[@"phase"] isEqual:@12]&&
               [p[@"backgroundRequested"] isEqual:@YES];
    if([_name hasPrefix:@"audiobook-"]){
        BOOL handoff=[_name isEqual:@"audiobook-handoff-background"];
        NSString *format=handoff?@"mp3":[_name componentsSeparatedByString:@"-"][1];
        return [p[@"mode"] isEqual:@"native-standalone-audiobook"]&&[p[@"format"] isEqual:format]&&
               [p[@"processID"] isEqual:@(getpid())]&&[p[@"handoffRequested"] isEqual:@(handoff)]&&
               [p[@"backgroundRequested"] isEqual:@YES]&&[p[@"playing"] isEqual:@YES]&&
               [p[@"minimumBackgroundSeconds"] isEqual:@60]&&[p[@"phaseNumber"] isEqual:@17]&&
               [p[@"phase"] isEqual:@"ready-for-settings-background"];
    }
    return [p[@"phaseIndex"] isEqual:@14]&&[p[@"phase"] isEqual:@"waiting-for-background"]&&
           [p[@"requiredBackgroundSeconds"] isEqual:@(_seconds-5)];
}

- (void)poll:(NSTimer *)timer {
    if(current!=self||_failure||_enteredBackground)return;
    if([[NSFileManager defaultManager] fileExistsAtPath:_resultPath]){[timer invalidate];return;}
    if(_switchDeadline){
        if(RBUptime()>=_switchDeadline)
            [self fail:@"The companion URL opened but iOS did not background Minstrel Checks. Verify the companion installation and restart Checks."];
        return;
    }
    if(RBUptime()>=_readyDeadline){
        [self fail:[NSString stringWithFormat:@"No fresh readyForBackground in %@ before the deadline. Check the fixtures and restart Minstrel Checks.",_progressPath.lastPathComponent]];
        return;
    }
    UIApplication *app=[UIApplication sharedApplication];
    if(app.applicationState!=UIApplicationStateActive)return;
    NSDictionary *p=[self progress];
    NSString *run=p[@"runID"];
    NSDate *started=p[@"startedAt"];
    if(![run isKindOfClass:[NSString class]]||[run isEqual:_previousID]||
       ![started isKindOfClass:[NSDate class]]||started.timeIntervalSinceReferenceDate<_started||
       started.timeIntervalSinceNow>1||![[NSUUID alloc] initWithUUIDString:run])return;
    if(!_runID)_runID=[run copy];
    if(![_runID isEqual:run]){
        [self fail:@"The background run ID changed. Restart Minstrel Checks and run a single suite."];
        return;
    }
    if(![p[@"readyForBackground"] isEqual:@YES]||p[@"finishedAt"]||p[@"ok"])return;
    if([p[@"backgroundObserved"] isEqual:@YES]||![self matchesReadyPhase:p]){
        [self fail:@"Background readiness does not match the requested test. Verify the installed build and restart Minstrel Checks."];
        return;
    }
    NSURL *url=[NSURL URLWithString:[NSString stringWithFormat:@"minstrel371-away://test/%lu",(unsigned long)_seconds]];
    _switchDeadline=RBUptime()+10;
    if(![app canOpenURL:url]||![app openURL:url])
        [self fail:@"Cannot open minstrel371-away. Install the matching Minstrel test companion on this iPad and restart Minstrel Checks."];
}
@end
#endif
