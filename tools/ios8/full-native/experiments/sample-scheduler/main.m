#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <mach/mach.h>
#import <math.h>

#define RATE 44100
#define CAPACITY (RATE*8)
typedef struct {
    float frames[CAPACITY];
    NSUInteger count;
    NSUInteger callbacks;
    AVAudioFramePosition lastEnd;
    NSUInteger timestampDiscontinuities;
    BOOL hasTimestamp;
    BOOL formatOK;
} Capture;

// Single render-thread writer; inspect only after the engine is stopped
// and its tap removed. Fixed capacity; no allocation or I/O in the tap.
static Capture captures[2];
static NSError *Problem(NSString *reason) {
    return [NSError errorWithDomain:@"Minstrel.SampleScheduler" code:1 userInfo:@{NSLocalizedDescriptionKey:reason?:@"Scheduler failure"}];
}
@interface SchedulerController : UIViewController
@property(nonatomic,strong) UILabel *label;
@property(nonatomic,strong) AVAudioEngine *engine;
@property(nonatomic,strong) AVAudioPlayerNode *node;
@property(nonatomic,strong) NSArray *files;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) NSMutableDictionary *report;
@property(nonatomic) NSUInteger phase;
@property(nonatomic) NSUInteger firstLength;
@property(nonatomic) NSUInteger secondLength;
@property(nonatomic) double sampleRate;
@property(nonatomic) double began;
@property(nonatomic) BOOL tapped;
@end

@implementation SchedulerController
- (void)viewDidLoad {
    [super viewDidLoad];self.view.backgroundColor=[UIColor whiteColor];
    self.label=[[UILabel alloc] initWithFrame:CGRectInset(self.view.bounds,30,30)];
    self.label.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    self.label.numberOfLines=0;self.label.textAlignment=NSTextAlignmentCenter;
    self.label.text=@"Testing scheduled native audio (muted)";
    [self.view addSubview:self.label];self.report=[NSMutableDictionary dictionary];
    dispatch_async(dispatch_get_main_queue(),^{[self runPhase:0];});
}
- (NSString *)reportPath {
    return [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:@"native-scheduler-result.plist"];
}
- (void)shutdown {
    [self.timer invalidate];self.timer=nil;
    [self.node stop];[self.engine stop];
    if(self.tapped){[self.node removeTapOnBus:0];self.tapped=NO;}
    self.engine=nil;self.node=nil;self.files=nil;
}
- (void)finish:(BOOL)ok error:(NSString *)error {
    [self shutdown];self.report[@"ok"]=@(ok);
    if(error.length)self.report[@"error"]=error;
    self.report[@"muted"]=@YES;
    mach_task_basic_info_data_t info;mach_msg_type_number_t count=MACH_TASK_BASIC_INFO_COUNT;
    if(task_info(mach_task_self(),MACH_TASK_BASIC_INFO,(task_info_t)&info,&count)==KERN_SUCCESS)
        self.report[@"peakResidentBytes"]=@(info.resident_size_max);
    [self.report writeToFile:[self reportPath] atomically:YES];
    self.label.text=ok?@"Sample scheduling tests passed":error;
    [[AVAudioSession sharedInstance] setActive:NO error:nil];
}
- (void)runPhase:(NSUInteger)phase {
    @try {
        self.phase=phase;
        NSError *error=nil;
        AVAudioSession *session=[AVAudioSession sharedInstance];
        if(![session setCategory:AVAudioSessionCategoryPlayback error:&error]||![session setActive:YES error:&error]){
            [self finish:NO error:error.localizedDescription];return;
        }
        NSArray *names=phase?@[@"compressed-a",@"compressed-b"]:@[@"marker-a",@"marker-b"];
        NSString *ext=phase?@"m4a":@"wav";
        NSMutableArray *files=[NSMutableArray array];
        for(NSString *name in names){
            NSURL *url=[[NSBundle mainBundle] URLForResource:name withExtension:ext];
            AVAudioFile *file=url?[[AVAudioFile alloc] initForReading:url error:&error]:nil;
            if(!file){[self finish:NO error:error.localizedDescription?:@"Cannot read test audio"];return;}
            [files addObject:file];
        }
        AVAudioFile *a=files[0],*b=files[1];
        AVAudioFormat *format=a.processingFormat;
        if(![format isEqual:b.processingFormat]||format.commonFormat!=AVAudioPCMFormatFloat32||(format.channelCount!=1&&format.channelCount!=2)||format.sampleRate!=RATE){
            [self finish:NO error:[NSString stringWithFormat:@"Unsupported test formats: %@ / %@",format,b.processingFormat]];return;
        }
        self.sampleRate=format.sampleRate;
        // Test a segment of each real file, not just buffers. The first
        // synthetic clip starts 100 ms into file A, and the second 200 ms
        // into file B, exercising nonzero frame offsets.
        AVAudioFramePosition offsetA=RATE/10,offsetB=RATE/5;
        AVAudioFrameCount lengthA=RATE/2,lengthB=RATE/2;
        if(a.length<offsetA+lengthA||b.length<offsetB+lengthB){
            [self finish:NO error:@"Test clips are too short"];return;
        }
        self.firstLength=lengthA;self.secondLength=lengthB;self.files=files;
        self.engine=[AVAudioEngine new];self.node=[AVAudioPlayerNode new];
        [self.engine attachNode:self.node];
        [self.engine connect:self.node to:self.engine.mainMixerNode format:format];
        // Inspect the player output before the muted main mixer.
        self.engine.mainMixerNode.outputVolume=0;
        Capture *capture=&captures[phase];
        capture->formatOK=YES;
        [self.node installTapOnBus:0 bufferSize:1024 format:format block:^(AVAudioPCMBuffer *buffer,AVAudioTime *time){
            capture->callbacks++;
            const float *samples=buffer.floatChannelData?buffer.floatChannelData[0]:NULL;
            if(!samples){capture->formatOK=NO;return;}
            if(time.isSampleTimeValid){
                if(capture->hasTimestamp&&time.sampleTime!=capture->lastEnd)capture->timestampDiscontinuities++;
                capture->hasTimestamp=YES;capture->lastEnd=time.sampleTime+buffer.frameLength;
            }
            NSUInteger available=CAPACITY-capture->count;
            NSUInteger take=MIN(available,(NSUInteger)buffer.frameLength);
            NSUInteger stride=buffer.stride;
            for(NSUInteger i=0;i<take;i++)capture->frames[capture->count+i]=samples[i*stride];
            capture->count+=take;
        }];
        self.tapped=YES;
        // Nil time queues each segment immediately after the previous one.
        // No timer, completion callback or main-thread handoff schedules B.
        [self.node scheduleSegment:a startingFrame:offsetA frameCount:lengthA atTime:nil completionHandler:nil];
        [self.node scheduleSegment:b startingFrame:offsetB frameCount:lengthB atTime:nil completionHandler:nil];
        [self.engine prepare];
        if(![self.engine startAndReturnError:&error]){[self finish:NO error:error.localizedDescription];return;}
        self.began=[NSProcessInfo processInfo].systemUptime;
        [self.node play];
        self.timer=[NSTimer scheduledTimerWithTimeInterval:3.0 target:self selector:@selector(inspect:) userInfo:nil repeats:NO];
    }@catch(NSException *exception){[self finish:NO error:exception.reason];}
}
- (void)inspect:(NSTimer *)timer {
    AVAudioTime *last=self.node.lastRenderTime;
    AVAudioTime *playerTime=last?[self.node playerTimeForNodeTime:last]:nil;
    AVAudioFramePosition rendered=playerTime&&playerTime.isSampleTimeValid?playerTime.sampleTime:0;
    [self shutdown];
    Capture *c=&captures[self.phase];
    NSMutableDictionary *result=[@{@"sampleRate":@(self.sampleRate),@"scheduledFrames":@(self.firstLength+self.secondLength),@"capturedFrames":@(c->count),@"renderCallbacks":@(c->callbacks),@"timestampDiscontinuities":@(c->timestampDiscontinuities),@"nodeClockFrames":@(rendered),@"elapsedSeconds":@([NSProcessInfo processInfo].systemUptime-self.began)} mutableCopy];
    if(self.phase==0){
        NSUInteger positives=0,negatives=0,between=0;
        NSUInteger first=NSNotFound,lastPositive=NSNotFound,firstNegative=NSNotFound;
        BOOL ordered=YES;
        for(NSUInteger i=0;i<c->count;i++){
            float v=c->frames[i];
            if(fabsf(v-0.125f)<0.001f){
                if(firstNegative!=NSNotFound)ordered=NO;
                if(first==NSNotFound)first=i;
                positives++;lastPositive=i;
            }else if(fabsf(v+0.125f)<0.001f){
                if(first==NSNotFound)ordered=NO;
                if(firstNegative==NSNotFound)firstNegative=i;
                negatives++;
            }
        }
        if(firstNegative!=NSNotFound&&lastPositive!=NSNotFound&&firstNegative>lastPositive)
            between=firstNegative-lastPositive-1;
        BOOL ok=c->formatOK&&ordered&&positives==self.firstLength&&negatives==self.secondLength&&between==0&&lastPositive!=NSNotFound&&firstNegative!=NSNotFound&&firstNegative==lastPositive+1;
        result[@"positiveFrames"]=@(positives);result[@"negativeFrames"]=@(negatives);
        result[@"interSegmentGapFrames"]=@(between);
        result[@"firstPositiveFrame"]=@(first==NSNotFound?0:first);
        result[@"firstNegativeFrame"]=@(firstNegative==NSNotFound?0:firstNegative);
        result[@"ok"]=@(ok);self.report[@"pcm"]=result;
        if(!ok){[self finish:NO error:@"Rendered PCM segments did not join exactly"];return;}
        [self runPhase:1];
    }else{
        // Independently decode the source segments with AVAudioFile and
        // compare the captured player output to their concatenation.
        NSError *error=nil;
        AVAudioPCMBuffer *expected=nil;
        AVAudioFrameCount length=(AVAudioFrameCount)(self.firstLength+self.secondLength);
        float *reference=calloc(length,sizeof(float));
        BOOL ok=reference!=NULL;
        NSUInteger cursor=0;
        for(NSUInteger i=0;i<2&&ok;i++){
            NSURL *url=[[NSBundle mainBundle] URLForResource:i?@"compressed-b":@"compressed-a" withExtension:@"m4a"];
            AVAudioFile *file=[[AVAudioFile alloc] initForReading:url error:&error];
            AVAudioFrameCount n=(AVAudioFrameCount)(i?self.secondLength:self.firstLength);
            expected=[[AVAudioPCMBuffer alloc] initWithPCMFormat:file.processingFormat frameCapacity:n];
            file.framePosition=i?RATE/5:RATE/10;
            if(!file||!expected||![file readIntoBuffer:expected frameCount:n error:&error]||expected.frameLength!=n||!expected.floatChannelData){ok=NO;break;}
            for(NSUInteger j=0;j<n;j++)reference[cursor+j]=expected.floatChannelData[0][j*expected.stride];
            cursor+=n;
        }
        // Find an energetic reference window, then search the bounded
        // captured stream for its best alignment. Report actual error, not
        // merely the fact that the decoder emitted some samples.
        NSUInteger probe=0;
        double energy=0;
        if(ok)for(NSUInteger i=0;i+128<=self.firstLength;i+=64){
            double e=0;for(NSUInteger j=0;j<128;j++)e+=reference[i+j]*reference[i+j];
            if(e>energy){energy=e;probe=i;}
        }
        double best=1e30;NSUInteger bestStart=0;
        if(ok&&energy>1e-5&&c->count>=length){
            for(NSUInteger start=0;start+length<=c->count;start++){
                double err=0;for(NSUInteger j=0;j<128;j++){double d=c->frames[start+probe+j]-reference[probe+j];err+=d*d;}
                if(err<best){best=err;bestStart=start;}
                if(best<1e-12)break;
            }
        }else ok=NO;
        double rms=0,signal=0,boundaryError=0;
        if(ok){
            for(NSUInteger i=0;i<length;i++){
                double d=c->frames[bestStart+i]-reference[i];rms+=d*d;signal+=reference[i]*reference[i];
                if(i>=self.firstLength-256&&i<self.firstLength+256)boundaryError+=d*d;
            }
            rms=sqrt(rms/length);signal=sqrt(signal/length);boundaryError=sqrt(boundaryError/512);
            ok=c->formatOK&&signal>0.0001&&rms/signal<0.015&&boundaryError<0.003;
        }
        result[@"referenceAligned"]=@(ok);
        result[@"referenceAlignmentFrame"]=@(bestStart);
        result[@"referenceRMS"]=@(signal);result[@"errorRMS"]=@(rms);result[@"boundaryErrorRMS"]=@(boundaryError);
        result[@"ok"]=@(ok);self.report[@"aac"]=result;
        free(reference);
        [self finish:ok error:ok?nil:(error.localizedDescription?:@"AAC scheduled output did not match decoded reference")];
    }
}
@end

@interface SchedulerApp : UIResponder<UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation SchedulerApp
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window=[[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.rootViewController=[SchedulerController new];[self.window makeKeyAndVisible];return YES;
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass([SchedulerApp class]));}}
