#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
#import <DTCoreText/DTAttributedTextView.h>
#import <DTCoreText/DTCoreTextLayoutFrame.h>
#import <DTCoreText/DTCoreTextLayoutLine.h>
#import "RBTextAudit.h"
#import "RBPlaybackSession.h"

static NSString *RBReportPath(NSString *file) {
    return [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:file];
}
static NSDictionary *RBMemory(void) {
    mach_task_basic_info_data_t info;mach_msg_type_number_t count=MACH_TASK_BASIC_INFO_COUNT;
    if(task_info(mach_task_self(),MACH_TASK_BASIC_INFO,(task_info_t)&info,&count)!=KERN_SUCCESS)return @{};
    return @{@"residentBytes":@(info.resident_size),@"peakResidentBytes":@(info.resident_size_max)};
}
@interface RBReader : UIViewController
@property(nonatomic,strong) DTAttributedTextView *reader;
@property(nonatomic,strong) UILabel *header;
@property(nonatomic,strong) UILabel *status;
@property(nonatomic,strong) UIButton *playButton;
@property(nonatomic,strong) UIButton *previousButton;
@property(nonatomic,strong) UIButton *nextButton;
@property(nonatomic,strong) RBTextAudit *publication;
@property(nonatomic,strong) NSDictionary *chapter;
@property(nonatomic,strong) RBPlaybackSession *playback;
@property(nonatomic,strong) NSMutableArray *highlightLayers;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) NSString *chapterPath;

@property(nonatomic,strong) NSString *currentID;
@property(nonatomic) NSInteger chapterIndex;

@property(nonatomic) BOOL busy;
@property(nonatomic) BOOL testing;
@property(nonatomic) BOOL transitionTesting;
@property(nonatomic) NSUInteger testPhase;
@property(nonatomic) NSInteger initialChapter;
@property(nonatomic) double phaseStart;
@property(nonatomic) double pauseTime;
@property(nonatomic,strong) NSString *initialResource;
@property(nonatomic,strong) NSArray *boundaryCases;
@property(nonatomic,strong) NSMutableArray *boundaryResults;
@property(nonatomic) NSUInteger boundaryIndex;
@property(nonatomic) NSUInteger expectedCue;
@property(nonatomic,strong) NSString *expectedResource;
@property(nonatomic) double expectedBegin;
@property(nonatomic) double seekRequested;
@property(nonatomic,strong) NSMutableDictionary *transitionReport;
@property(nonatomic) BOOL testStarted;
@property(nonatomic) BOOL testDone;
@property(nonatomic) BOOL auditRunning;
@property(nonatomic) NSUInteger testSamples;
@property(nonatomic) NSUInteger geometryCount;
@property(nonatomic) double beforeTime;
@property(nonatomic,strong) NSString *beforeID;
@property(nonatomic) NSUInteger beforeRects;
@property(nonatomic) double beginUptime;
@property(nonatomic,strong) NSMutableDictionary *testReport;
@property(nonatomic,strong) dispatch_queue_t work;
@end

@implementation RBReader
- (UIButton *)button:(NSString *)title action:(SEL)action {
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];[b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font=[UIFont systemFontOfSize:20];[b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];return b;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor=[UIColor colorWithRed:0.98 green:0.96 blue:0.92 alpha:1];
    NSArray *args=[[NSProcessInfo processInfo] arguments];
    self.testing=[args containsObject:@"--verify-native-text"];
    self.transitionTesting=[args containsObject:@"--verify-native-playback"];
    self.work=dispatch_queue_create("minstrel.text.prototype",DISPATCH_QUEUE_SERIAL);
    self.publication=[RBTextAudit new];self.highlightLayers=[NSMutableArray array];
    self.playback=[RBPlaybackSession new];
    self.playback.muted=self.testing||self.transitionTesting;
    self.transitionReport=[NSMutableDictionary dictionary];
    __weak RBReader *weakSelf=self;
    self.playback.assetLoader=^(NSString *member,RBAssetCompletion completion){
        RBReader *reader=weakSelf;
        if(!reader)return;
        dispatch_async(reader.work,^{@autoreleasepool{
            NSError *error=nil;
            NSString *path=[reader.publication extractAudio:member error:&error];
            dispatch_async(dispatch_get_main_queue(),^{completion(path,error);});
        }});
    };
    self.playback.cueChanged=^(NSUInteger index,NSDictionary *cue){
        [weakSelf highlight:cue[@"fragment"] scroll:YES];
    };
    self.playback.stateChanged=^(RBPlaybackState state){[weakSelf playbackState:state];};
    self.playback.failed=^(NSError *error){[weakSelf failure:error.localizedDescription];};
    self.playback.chapterFinished=^{
        RBReader *reader=weakSelf;
        if(reader&&reader.chapterIndex+1<(NSInteger)reader.publication.chapterPaths.count)
            [reader loadChapter:reader.chapterIndex+1 autoplay:YES];
    };
    self.header=[UILabel new];self.header.font=[UIFont boldSystemFontOfSize:20];self.header.text=@"Minstrel Text  •  Native experiment";self.header.textAlignment=NSTextAlignmentCenter;
    self.status=[UILabel new];self.status.font=[UIFont systemFontOfSize:13];self.status.textAlignment=NSTextAlignmentCenter;self.status.numberOfLines=2;self.status.text=@"Indexing shared EPUB…";
    self.reader=[[DTAttributedTextView alloc] initWithFrame:CGRectZero];self.reader.backgroundColor=self.view.backgroundColor;
    self.reader.contentInset=UIEdgeInsetsMake(20,36,24,36);self.reader.shouldDrawLinks=YES;self.reader.shouldDrawImages=YES;
    self.playButton=[self button:@"Play" action:@selector(toggle)];self.previousButton=[self button:@"Previous" action:@selector(previous)];self.nextButton=[self button:@"Next" action:@selector(next)];
    for(UIView *v in @[self.header,self.status,self.reader,self.playButton,self.previousButton,self.nextButton])[self.view addSubview:v];
    self.beginUptime=[NSProcessInfo processInfo].systemUptime;
    self.testReport=[NSMutableDictionary dictionary];
    self.busy=YES;[self controls];
    dispatch_async(self.work,^{@autoreleasepool{
        NSError *error=nil;
        BOOL ok=[self.publication prepare:&error];
        NSArray *chapters=self.publication.chapterPaths;
        NSInteger index=0;
        for(NSUInteger i=0;i<chapters.count;i++)if([[chapters[i] lastPathComponent] isEqual:@"chapter-1.xhtml"]){index=(NSInteger)i;break;}
        dispatch_async(dispatch_get_main_queue(),^{
            self.testReport[@"indexSeconds"]=@([NSProcessInfo processInfo].systemUptime-self.beginUptime);
            if(!ok||!chapters.count){[self failure:error.localizedDescription?:@"No synchronized chapters found"];return;}
            self.initialChapter=index;
            [self loadChapter:index autoplay:NO];
        });
    }});
}
- (BOOL)prefersStatusBarHidden {return YES;}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w=self.view.bounds.size.width,h=self.view.bounds.size.height;
    self.header.frame=CGRectMake(10,4,w-20,42);
    self.reader.frame=CGRectMake(0,49,w,h-122);
    self.status.frame=CGRectMake(6,h-71,w-12,31);
    self.previousButton.frame=CGRectMake(10,h-40,w/3-14,38);
    self.playButton.frame=CGRectMake(w/3,h-40,w/3,38);
    self.nextButton.frame=CGRectMake(2*w/3,h-40,w/3-10,38);
    if(self.currentID)[self highlight:self.currentID scroll:NO];
}
- (void)controls {
    BOOL available=!self.busy&&!self.auditRunning&&self.chapter!=nil&&!(self.transitionTesting&&!self.testDone)&&!(self.testing&&!self.testDone);
    RBPlaybackState state=self.playback.state;
    self.playButton.enabled=available&&(state==RBPlaybackPaused||state==RBPlaybackPlaying||state==RBPlaybackFinished);
    self.previousButton.enabled=available&&self.chapterIndex>0;
    self.nextButton.enabled=available&&self.chapterIndex+1<(NSInteger)self.publication.chapterPaths.count;
    [self.playButton setTitle:state==RBPlaybackPlaying?@"Pause":@"Play" forState:UIControlStateNormal];
}
- (void)failure:(NSString *)message {
    self.busy=NO;self.status.text=message;self.testDone=YES;
    self.testReport[@"ok"]=@NO;self.testReport[@"error"]=message?:@"Unknown error";
    [self.testReport writeToFile:RBReportPath(@"native-text-playback.plist") atomically:YES];
    if(self.transitionTesting){
        self.transitionReport[@"ok"]=@NO;self.transitionReport[@"error"]=message?:@"Unknown error";
        self.transitionReport[@"phase"]=@(self.testPhase);
        self.transitionReport[@"resourceBoundaries"]=self.boundaryResults?:@[];
        self.transitionReport[@"chapterAtFailure"]=self.chapterPath?:@"";
        [self.transitionReport writeToFile:RBReportPath(@"native-playback-transitions.plist") atomically:YES];
    }
    [self.timer invalidate];self.timer=nil;[self controls];
}
- (void)loadChapter:(NSInteger)index autoplay:(BOOL)autoplay {
    if(index<0||index>=(NSInteger)self.publication.chapterPaths.count)return;
    self.busy=YES;[self.playback stop];[self controls];
    self.status.text=@"Preparing native text…";
    self.chapterIndex=index;self.chapterPath=self.publication.chapterPaths[index];
    NSString *path=self.chapterPath;
    double start=[NSProcessInfo processInfo].systemUptime;
    dispatch_async(self.work,^{@autoreleasepool{
        NSError *error=nil;
        NSDictionary *r=[self.publication renderChapter:path error:&error];
        dispatch_async(dispatch_get_main_queue(),^{
            if(!r){[self failure:error.localizedDescription?:@"Could not render chapter"];return;}
            if(!self.testStarted)self.testReport[@"chapterRenderSeconds"]=@([NSProcessInfo processInfo].systemUptime-start);
            self.chapter=r;
            self.currentID=nil;self.reader.attributedString=r[@"text"];
            [self.reader layoutIfNeeded];[self.reader.attributedTextContentView layoutIfNeeded];
            NSArray *lines=self.reader.attributedTextContentView.layoutFrame.lines;
            if(!self.testStarted){
                self.testReport[@"layoutLines"]=@(lines.count);
                self.testReport[@"renderedCharacters"]=@([r[@"text"] length]);
                self.testReport[@"chapter"]=path;
                self.testReport[@"chapterCues"]=r[@"total"];
                self.testReport[@"chapterMatches"]=r[@"matched"];
                self.testReport[@"chapterIssues"]=r[@"issues"];
            }
            self.header.text=[NSString stringWithFormat:@"Moby-Dick  •  %@",path.lastPathComponent.stringByDeletingPathExtension];
            [self.playback openCues:r[@"cues"] start:0 autoplay:autoplay];
        });
    }});
}
- (void)playbackState:(RBPlaybackState)state {
    if(state==RBPlaybackLoading)self.status.text=@"Preparing audio resource…";
    if(state==RBPlaybackPaused||state==RBPlaybackPlaying){
        self.busy=NO;
        self.status.text=[NSString stringWithFormat:@"%@/%@ logical text matches • chapter %ld of %lu",self.chapter[@"matched"],self.chapter[@"total"],(long)self.chapterIndex+1,(unsigned long)self.publication.chapterPaths.count];
        if(!self.testStarted&&(self.testing||self.transitionTesting)){
            self.testStarted=YES;
            self.testReport[@"readySeconds"]=@([NSProcessInfo processInfo].systemUptime-self.beginUptime);
            self.beforeTime=self.playback.time;self.beforeID=self.currentID;self.beforeRects=self.geometryCount;
            self.phaseStart=[NSProcessInfo processInfo].systemUptime;
            self.testPhase=1;
            self.timer=[NSTimer timerWithTimeInterval:0.1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
            [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
            [self.playback play];
        }
    }
    [self controls];
}
- (void)highlight:(NSString *)identifier scroll:(BOOL)scroll {
    for(CALayer *layer in self.highlightLayers)[layer removeFromSuperlayer];[self.highlightLayers removeAllObjects];
    self.currentID=identifier;
    NSValue *rangeValue=self.chapter[@"ranges"][identifier];
    self.geometryCount=0;
    if(!rangeValue)return;
    NSRange range=rangeValue.rangeValue;
    DTAttributedTextContentView *view=self.reader.attributedTextContentView;
    CGRect unionRect=CGRectNull;
    for(DTCoreTextLayoutLine *line in view.layoutFrame.lines){
        NSRange intersection=NSIntersectionRange(range,line.stringRange);
        if(!intersection.length)continue;
        CGFloat first=[line offsetForStringIndex:(NSInteger)intersection.location];
        CGFloat last=[line offsetForStringIndex:(NSInteger)NSMaxRange(intersection)];
        CGRect frame=line.frame;
        CGRect rect=CGRectMake(frame.origin.x+MIN(first,last),frame.origin.y,MAX(1,fabs(last-first)),frame.size.height);
        if(!isfinite(rect.origin.x)||!isfinite(rect.origin.y)||CGRectIsEmpty(rect))continue;
        CALayer *layer=[CALayer layer];layer.frame=rect;layer.cornerRadius=2;
        layer.backgroundColor=[UIColor colorWithRed:1 green:0.83 blue:0.1 alpha:0.32].CGColor;
        [view.layer addSublayer:layer];[self.highlightLayers addObject:layer];unionRect=CGRectUnion(unionRect,rect);
    }
    self.geometryCount=self.highlightLayers.count;
    if(scroll&&!CGRectIsNull(unionRect)){
        CGRect target=[view convertRect:CGRectInset(unionRect,-4,-38) toView:self.reader];
        [self.reader scrollRectToVisible:target animated:NO];
    }
}
- (void)tick:(NSTimer *)timer {
    if(self.testDone)return;
    double now=[NSProcessInfo processInfo].systemUptime,elapsed=now-self.phaseStart;
    if(elapsed>35){[self.playback pause];[self failure:@"Native playback test phase timed out"];return;}
    if(self.testPhase==1&&elapsed>=4.5){
        double time=self.playback.time;
        BOOL moved=time>self.beforeTime+2.5;
        BOOL changed=self.beforeID.length&&self.currentID.length&&![self.beforeID isEqual:self.currentID];
        BOOL visible=self.beforeRects>0&&self.geometryCount>0;
        BOOL ok=moved&&changed&&visible;
        [self.testReport addEntriesFromDictionary:@{@"ok":@(ok),@"audioAdvanced":@(moved),@"cueChanged":@(changed),@"nativeGlyphHighlight":@(visible),@"beforeSeconds":@(self.beforeTime),@"afterSeconds":@(time),@"beforeFragment":self.beforeID?:@"",@"afterFragment":self.currentID?:@"",@"beforeHighlightRects":@(self.beforeRects),@"afterHighlightRects":@(self.geometryCount),@"muted":@YES,@"memory":RBMemory()}];
        [self.testReport writeToFile:RBReportPath(@"native-text-playback.plist") atomically:YES];
        if(!ok){[self.playback pause];[self failure:@"Initial playback assertion failed"];return;}
        if(!self.transitionTesting){
            [self.playback pause];self.playback.muted=NO;self.testDone=YES;
            [self.timer invalidate];self.timer=nil;
            [self auditAll];return;
        }
        self.transitionReport[@"initialPlayback"]=@YES;
        self.testPhase=2;self.phaseStart=now;
        NSArray *cues=self.chapter[@"cues"];NSDictionary *last=cues.lastObject;
        [self.playback seekToCue:cues.count-1 offset:MAX(0,[last[@"end"] doubleValue]-[last[@"begin"] doubleValue]-0.6) autoplay:YES];
    }else if(self.testPhase==2&&self.chapterIndex==self.initialChapter+1&&self.playback.state==RBPlaybackPlaying&&self.geometryCount>0){
        self.transitionReport[@"chapterHandoff"]=@YES;
        self.transitionReport[@"nextChapter"]=self.chapterPath;
        [self.playback pause];
        NSMutableArray *cases=[NSMutableArray array];
        for(NSUInteger i=0;i<self.publication.chapterPaths.count;i++){
            NSString *chapter=self.publication.chapterPaths[i];
            NSArray *cues=self.publication.cuesByChapter[chapter];
            for(NSUInteger j=1;j<cues.count;j++){
                if(![cues[j-1][@"audio"] isEqual:cues[j][@"audio"]]){
                    [cases addObject:@{@"chapter":chapter,@"chapterIndex":@(i),@"cue":@(j-1)}];
                }
            }
        }
        self.boundaryCases=cases;
        self.boundaryResults=[NSMutableArray array];
        self.boundaryIndex=0;
        self.transitionReport[@"resourceBoundaryCount"]=@(cases.count);
        if(cases.count!=5){[self failure:@"Expected five resource transitions in the Moby-Dick fixture"];return;}
        [self beginBoundaryCase];
    }else if(self.testPhase==3&&self.playback.state==RBPlaybackPaused&&!self.busy){
        NSArray *cues=self.chapter[@"cues"];
        NSUInteger index=[self.boundaryCases[self.boundaryIndex][@"cue"] unsignedIntegerValue];
        NSDictionary *cue=cues[index];
        self.initialResource=cue[@"audio"];
        self.expectedCue=index+1;
        self.expectedResource=cues[index+1][@"audio"];
        self.expectedBegin=[cues[index+1][@"begin"] doubleValue];
        self.testPhase=4;self.phaseStart=now;self.seekRequested=now;
        [self.playback seekToCue:index offset:MAX(0,[cue[@"end"] doubleValue]-[cue[@"begin"] doubleValue]-0.45) autoplay:YES];
    }else if(self.testPhase==4&&self.playback.state==RBPlaybackPlaying&&self.playback.cueIndex==self.expectedCue&&[self.playback.resource isEqual:self.expectedResource]&&self.geometryCount>0&&self.playback.time>=self.expectedBegin+0.12){
        [self.boundaryResults addObject:@{@"chapter":self.chapterPath,@"from":self.initialResource,@"to":self.playback.resource,@"cue":@(self.playback.cueIndex),@"clockAdvanced":@YES,@"glyphRects":@(self.geometryCount),@"seekToHandoffSeconds":@(now-self.seekRequested)}];
        [self.playback pause];
        if(++self.boundaryIndex<self.boundaryCases.count){
            [self beginBoundaryCase];
        }else{
            self.transitionReport[@"resourceHandoff"]=@YES;
            self.transitionReport[@"resourceBoundaries"]=self.boundaryResults;
            self.transitionReport[@"resourceBoundariesPassed"]=@(self.boundaryResults.count);
            self.pauseTime=self.playback.time;
            self.testPhase=5;self.phaseStart=now;
        }
    }else if(self.testPhase==5&&elapsed>=1){
        BOOL stable=fabs(self.pauseTime-self.playback.time)<0.1;
        self.transitionReport[@"pauseStable"]=@(stable);
        self.testPhase=6;self.phaseStart=now;
        [self.playback play];
    }else if(self.testPhase==6&&elapsed>=1.5){
        BOOL resumed=self.playback.time>self.pauseTime+0.8;
        self.transitionReport[@"resumeAdvanced"]=@(resumed);
        BOOL ok=[self.transitionReport[@"initialPlayback"] boolValue]&&[self.transitionReport[@"chapterHandoff"] boolValue]&&[self.transitionReport[@"resourceHandoff"] boolValue]&&[self.transitionReport[@"pauseStable"] boolValue]&&resumed;
        self.transitionReport[@"ok"]=@(ok);self.transitionReport[@"memory"]=RBMemory();
        [self.playback pause];self.playback.muted=NO;self.testDone=YES;
        [self.timer invalidate];self.timer=nil;
        [self.transitionReport writeToFile:RBReportPath(@"native-playback-transitions.plist") atomically:YES];
        self.status.text=ok?@"Native playback transition tests passed":@"Native playback transition test failed";
        [self controls];
    }
}
- (void)beginBoundaryCase {
    self.testPhase=3;self.phaseStart=[NSProcessInfo processInfo].systemUptime;
    NSInteger index=[self.boundaryCases[self.boundaryIndex][@"chapterIndex"] integerValue];
    [self loadChapter:index autoplay:NO];
}
- (void)auditAll {
    self.auditRunning=YES;[self controls];self.status.text=@"Verifying every SMIL fragment against native rendered text…";
    dispatch_async(self.work,^{@autoreleasepool{
        NSMutableDictionary *result=[[self.publication auditAllChapters] mutableCopy];
        result[@"memory"]=RBMemory();
        [result writeToFile:RBReportPath(@"native-text-coverage.plist") atomically:YES];
        dispatch_async(dispatch_get_main_queue(),^{
            self.auditRunning=NO;[self controls];self.status.text=[NSString stringWithFormat:@"Native text audit: %@ / %@ matched • %@",result[@"verifiedLogicalMatches"],result[@"cues"],[result[@"ok"] boolValue]?@"PASS":@"review needed"];
        });
    }});
}
- (void)toggle {
    if(self.busy||self.auditRunning)return;
    if(self.playback.state==RBPlaybackPlaying)[self.playback pause];
    else [self.playback play];
    [self controls];
}
- (void)previous {if(!self.busy&&!self.auditRunning)[self loadChapter:self.chapterIndex-1 autoplay:NO];}
- (void)next {if(!self.busy&&!self.auditRunning)[self loadChapter:self.chapterIndex+1 autoplay:NO];}

@end

@interface RBApp : UIResponder<UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation RBApp
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window=[[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.rootViewController=[RBReader new];[self.window makeKeyAndVisible];
    return YES;
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass([RBApp class]));}}
