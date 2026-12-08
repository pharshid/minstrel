#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
#import <DTCoreText/DTAttributedTextView.h>
#import <DTCoreText/DTCoreTextLayoutFrame.h>
#import <DTCoreText/DTCoreTextLayoutLine.h>
#import "RBTextAudit.h"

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
@property(nonatomic,strong) AVAudioPlayer *audio;
@property(nonatomic,strong) NSMutableArray *highlightLayers;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) NSString *chapterPath;
@property(nonatomic,strong) NSString *soundPath;
@property(nonatomic,strong) NSString *currentID;
@property(nonatomic) NSInteger chapterIndex;
@property(nonatomic) NSInteger cueIndex;
@property(nonatomic) BOOL busy;
@property(nonatomic) BOOL testing;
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
    self.testing=[[[NSProcessInfo processInfo] arguments] containsObject:@"--verify-native-text"];
    self.work=dispatch_queue_create("minstrel.text.prototype",DISPATCH_QUEUE_SERIAL);
    self.publication=[RBTextAudit new];self.highlightLayers=[NSMutableArray array];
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
            [self loadChapter:index];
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
    BOOL available=!self.busy&&!self.auditRunning&&self.chapter!=nil;
    self.playButton.enabled=available&&self.audio!=nil;
    self.previousButton.enabled=available&&self.chapterIndex>0;
    self.nextButton.enabled=available&&self.chapterIndex+1<(NSInteger)self.publication.chapterPaths.count;
}
- (void)failure:(NSString *)message {
    self.busy=NO;self.status.text=message;self.testReport[@"ok"]=@NO;self.testReport[@"error"]=message;
    [self.testReport writeToFile:RBReportPath(@"native-text-playback.plist") atomically:YES];[self controls];
}
- (void)loadChapter:(NSInteger)index {
    if(index<0||index>=(NSInteger)self.publication.chapterPaths.count)return;
    [self.audio stop];self.audio=nil;[self.timer invalidate];self.timer=nil;
    self.busy=YES;[self controls];self.status.text=@"Preparing native text…";
    self.chapterIndex=index;self.chapterPath=self.publication.chapterPaths[index];
    NSString *path=self.chapterPath;
    double start=[NSProcessInfo processInfo].systemUptime;
    dispatch_async(self.work,^{@autoreleasepool{
        NSError *error=nil;
        NSDictionary *r=[self.publication renderChapter:path error:&error];
        NSString *audioMember=[r[@"cues"] firstObject][@"audio"];
        NSString *local=(r&&audioMember.length)?[self.publication extractAudio:audioMember error:&error]:nil;
        dispatch_async(dispatch_get_main_queue(),^{
            if(!r||!local){[self failure:error.localizedDescription?:@"Could not render chapter"];return;}
            self.testReport[@"chapterRenderAndAudioSeconds"]=@([NSProcessInfo processInfo].systemUptime-start);
            self.chapter=r;self.soundPath=audioMember;
            self.reader.attributedString=r[@"text"];
            [self.reader layoutIfNeeded];[self.reader.attributedTextContentView layoutIfNeeded];
            // Force real Core Text glyph layout before recording readiness.
            DTCoreTextLayoutFrame *frame=self.reader.attributedTextContentView.layoutFrame;
            NSArray *lines=frame.lines;
            self.testReport[@"layoutLines"]=@(lines.count);
            self.testReport[@"renderedCharacters"]=@([r[@"text"] length]);
            self.testReport[@"chapter"]=path;
            self.testReport[@"chapterCues"]=r[@"total"];
            self.testReport[@"chapterMatches"]=r[@"matched"];
            self.testReport[@"chapterIssues"]=r[@"issues"];
            NSError *audioError=nil;
            self.audio=[[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:local] error:&audioError];
            if(!self.audio){[self failure:audioError.localizedDescription?:@"Audio setup failed"];return;}
            [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
            [self.audio prepareToPlay];
            self.cueIndex=0;
            NSDictionary *cue=[r[@"cues"] firstObject];self.audio.currentTime=[cue[@"begin"] doubleValue];
            self.currentID=nil;[self highlight:cue[@"fragment"] scroll:YES];
            self.header.text=[NSString stringWithFormat:@"Moby-Dick  •  %@",path.lastPathComponent.stringByDeletingPathExtension];
            self.busy=NO;[self controls];
            self.status.text=[NSString stringWithFormat:@"%@/%@ timed text matches • chapter %ld of %lu",r[@"matched"],r[@"total"],(long)index+1,(unsigned long)self.publication.chapterPaths.count];
            self.testReport[@"readySeconds"]=@([NSProcessInfo processInfo].systemUptime-self.beginUptime);
            self.timer=[NSTimer scheduledTimerWithTimeInterval:0.1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
            if(self.testing&&!self.testStarted){
                self.testStarted=YES;self.audio.volume=0;
                self.beforeTime=self.audio.currentTime;self.beforeID=self.currentID;self.beforeRects=self.geometryCount;
                if(![self.audio play]){[self failure:@"Muted AVAudioPlayer test failed to start"];return;}
                self.playButton.enabled=NO;
            }
        });
    }});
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
    if(!self.audio.isPlaying)return;
    double time=self.audio.currentTime;
    NSArray *cues=self.chapter[@"cues"];
    NSInteger selected=-1;
    for(NSUInteger i=0;i<cues.count;i++){
        NSDictionary *cue=cues[i];
        if([cue[@"audio"] isEqual:self.soundPath]&&time>=[cue[@"begin"] doubleValue]&&time<[cue[@"end"] doubleValue]){selected=(NSInteger)i;break;}
    }
    if(selected>=0&&selected!=self.cueIndex){
        self.cueIndex=selected;[self highlight:cues[selected][@"fragment"] scroll:YES];
    }
    if(self.testing&&self.testStarted&&!self.testDone&&++self.testSamples>=45){
        [self.audio pause];self.audio.volume=1;self.testDone=YES;
        BOOL moved=time>self.beforeTime+2.5;
        BOOL changed=self.beforeID.length&&self.currentID.length&&![self.beforeID isEqual:self.currentID];
        BOOL visible=self.beforeRects>0&&self.geometryCount>0;
        [self.testReport addEntriesFromDictionary:@{@"ok":@(moved&&changed&&visible),@"audioAdvanced":@(moved),@"cueChanged":@(changed),@"nativeGlyphHighlight":@(visible),@"beforeSeconds":@(self.beforeTime),@"afterSeconds":@(time),@"beforeFragment":self.beforeID?:@"",@"afterFragment":self.currentID?:@"",@"beforeHighlightRects":@(self.beforeRects),@"afterHighlightRects":@(self.geometryCount),@"muted":@YES,@"memory":RBMemory()}];
        [self.testReport writeToFile:RBReportPath(@"native-text-playback.plist") atomically:YES];
        [self auditAll];
    }
}
- (void)auditAll {
    self.auditRunning=YES;[self controls];self.status.text=@"Verifying every SMIL fragment against native rendered text…";
    dispatch_async(self.work,^{@autoreleasepool{
        NSMutableDictionary *result=[[self.publication auditAllChapters] mutableCopy];
        result[@"memory"]=RBMemory();
        [result writeToFile:RBReportPath(@"native-text-coverage.plist") atomically:YES];
        dispatch_async(dispatch_get_main_queue(),^{
            self.auditRunning=NO;[self controls];self.status.text=[NSString stringWithFormat:@"Native text audit: %@ / %@ matched • %@",result[@"exactNormalizedTextMatches"],result[@"cues"],[result[@"ok"] boolValue]?@"PASS":@"review needed"];
        });
    }});
}
- (void)toggle {
    if(!self.audio||self.busy||self.auditRunning)return;
    if(self.audio.isPlaying){[self.audio pause];[self.playButton setTitle:@"Play" forState:UIControlStateNormal];}
    else if([self.audio play]){[self.playButton setTitle:@"Pause" forState:UIControlStateNormal];}
}
- (void)previous {if(!self.busy&&!self.auditRunning)[self loadChapter:self.chapterIndex-1];}
- (void)next {if(!self.busy&&!self.auditRunning)[self loadChapter:self.chapterIndex+1];}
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
