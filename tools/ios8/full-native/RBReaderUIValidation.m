#import "RBReaderUIValidation.h"
#import "RBValidationArguments.h"
#import "RBTextAudit.h"
#import "RBRenderedFind.h"
#import "RBPageMap.h"
#import "RBPlaybackSession.h"
#import "RBReadingPositionCoordinator.h"
#import "RBReadingStore.h"
#import "RBAnnotationUI.h"
#import "RBReadingUI.h"
#import "RBAnnotationPresentation.h"
#import "RBOPDSCatalog.h"
#import "RBStorytellerPosition.h"
#import "RBStorytellerAcquisition.h"
#import "RBStorytellerSync.h"
#import "RBStorytellerLogin.h"
#import "RBStorytellerReader.h"
#import "RBLocalLibrary.h"
#import "RBPlaybackControlsValidation.h"
#import "RBPlaybackControls.h"
#import "RBCaptionsValidation.h"
#import "RBCaptionsView.h"
#import "RBSecondaryUIValidation.h"
#import <DTCoreText/DTCoreTextLayoutFrame.h>
#import <DTCoreText/DTCoreTextLayoutLine.h>
#import <objc/runtime.h>
#import <mach/mach.h>
#import <math.h>
#import <dispatch/dispatch.h>

@interface RBReadingSettingsController (RBReaderValidationDisplayActions)
- (void)displayChanged:(UISwitch *)toggle;
@end

@interface UIViewController (RBReaderValidationEntryPoints)
- (NSUInteger)visibleTextAnchor;
- (void)rebuildPagesAtOffset:(NSUInteger)offset;
- (void)showPage:(NSUInteger)index persist:(BOOL)persist;
- (void)scrollViewDidScroll:(UIScrollView *)scrollView;
- (void)finishContinuousMovement;
- (void)refreshContinuousWindow;
- (CGFloat)continuousNaturalEnd;
- (UIEdgeInsets)readingInsetsForWidth:(CGFloat)width;
- (NSInteger)continuousAdjacentIndexForward:(BOOL)forward;
- (void)applyTypographyOptions:(NSDictionary *)options;
- (void)showTypography;
- (void)showContents;
- (void)showMore;
- (void)setCaptionsEnabled:(BOOL)enabled;
- (void)updateCaptions;
- (void)tapPassage:(UITapGestureRecognizer *)gesture;
- (void)showStorytellerSync;
- (void)replaceStorytellerSession:(RBStorytellerSession *)account;
- (void)playNarration;
- (void)pauseNarration;
- (void)showSelectableText;
- (void)nextPage;
- (void)selectPassage:(UILongPressGestureRecognizer *)gesture;
- (void)showPageResources;
- (void)openReaderLink:(NSDictionary *)link;
- (void)showReaderImage:(NSDictionary *)image;
- (void)showReaderTable:(NSDictionary *)table;
- (void)openPublication:(NSString *)path;
- (void)jumpToBookmark:(NSDictionary *)bookmark;
- (void)navigateToChapter:(NSInteger)index fragment:(NSString *)fragment;
- (void)openAnnotationRecord:(NSDictionary *)record;
- (void)beginManualReading;
- (void)setFollowPlayback:(BOOL)following;
- (void)recordListeningPosition;
- (BOOL)savePosition;
- (dispatch_queue_t)work;
@end

@interface RBTapFixtureGesture : UITapGestureRecognizer
@end
@implementation RBTapFixtureGesture
- (UIGestureRecognizerState)state {return UIGestureRecognizerStateEnded;}
@end

// Drive the same production gesture target without synthesizing system touch
// events. Physical interaction remains a separate manual gate.
@interface RBSelectionFixtureGesture : UILongPressGestureRecognizer
@property(nonatomic) UIGestureRecognizerState testState;
@property(nonatomic) CGPoint testPoint;
@end
@implementation RBSelectionFixtureGesture
- (UIGestureRecognizerState)state {return self.testState;}
- (CGPoint)locationInView:(UIView *)view {return self.testPoint;}
@end
@interface RBAccessibleTextView (RBSelectionFixtureActions)
- (void)rbDefine:(id)sender;
- (void)rbHighlight:(id)sender;
- (void)rbListen:(id)sender;
@end
#ifdef RB_IOS6
// Check the production view hierarchy without forcing a draw. The observation
// suite separately captures system screenshots of the rendered glyphs.
static NSDictionary *RBClassicSurfaceSample(RBAccessibleTextView *reader,NSUInteger page) {
    DTAttributedTextContentView *content=reader.attributedTextContentView;
    UIView *surface=reader.classicPageSurface;
    CGRect viewport=[reader convertRect:reader.bounds toView:content];
    CGRect visible=CGRectIntersection(content.bounds,viewport);
    CGRect frame=surface?surface.frame:CGRectZero;
    BOOL covers=!CGRectIsNull(visible)&&!CGRectIsEmpty(visible)&&CGRectContainsRect(frame,visible)&&
        CGRectEqualToRect(frame,CGRectIntegral(visible))&&CGRectContainsRect(CGRectInset(viewport,-1,-1),frame);
    BOOL attached=surface&&surface.superview==content&&[content.subviews firstObject]==surface&&
        surface.layer.superlayer==content.layer&&surface.layer.zPosition==0&&
        !surface.hidden&&surface.opaque&&surface.alpha==1&&!content.hidden&&content.alpha==1&&
        reader.window&&surface.window==reader.window;
    BOOL current=[surface respondsToSelector:NSSelectorFromString(@"textLayout")]&&
        [surface valueForKey:@"textLayout"]==content.layoutFrame&&content.layoutFrame!=nil;
    BOOL passive=!surface.userInteractionEnabled&&!surface.isAccessibilityElement&&surface.accessibilityElementsHidden;
    return @{@"page":@(page+1),@"frame":NSStringFromCGRect(frame),@"visible":NSStringFromCGRect(visible),
             @"covers":@(covers),@"attachedBelowLinks":@(attached),@"passive":@(passive),
             @"currentLayout":@(current),@"ok":@(!reader.scrollEnabled&&covers&&attached&&current&&passive)};
}
#endif
static BOOL RBVisibleGlyphPoint(RBAccessibleTextView *view,NSUInteger index,CGPoint *point){
    for(DTCoreTextLayoutLine *line in view.attributedTextContentView.layoutFrame.lines){
        if(!NSLocationInRange(index,line.stringRange))continue;
        CGFloat a=[line offsetForStringIndex:(NSInteger)index],b=[line offsetForStringIndex:(NSInteger)index+1];
        if(!isfinite(a)||!isfinite(b)||fabs(b-a)<1)return NO;
        CGPoint local=CGPointMake(line.baselineOrigin.x+(a+b)*.5,CGRectGetMidY(line.frame));
        *point=[view.attributedTextContentView convertPoint:local toView:view];
        return CGRectContainsPoint(view.bounds,*point);
    }return NO;
}
static NSRange RBReaderParagraphRange(NSString *text,NSRange range) {
    if(!text.length)return NSMakeRange(NSNotFound,0);
    NSUInteger location=MIN(range.location,text.length-1),start=0,end=0,contentsEnd=0;
    [text getParagraphStart:&start end:&end contentsEnd:&contentsEnd forRange:NSMakeRange(location,1)];
    return NSMakeRange(start,end-start);
}
static const char RBValidationKey;
static BOOL ImageColorMatches(UIImage *image,CGFloat x,CGFloat y,int red,int green,int blue) {
    unsigned char pixel[4]={0,0,0,0};
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGContextRef context=CGBitmapContextCreate(pixel,1,1,8,4,space,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);if(!context)return NO;
    CGFloat width=CGImageGetWidth(image.CGImage),height=CGImageGetHeight(image.CGImage);
    CGContextSetInterpolationQuality(context,kCGInterpolationNone);
    CGContextDrawImage(context,CGRectMake(-floor(x*width),-floor(y*height),width,height),image.CGImage);
    CGContextRelease(context);
    return abs((int)pixel[0]-red)<=4&&abs((int)pixel[1]-green)<=4&&abs((int)pixel[2]-blue)<=4&&pixel[3]>=250;
}
static id FindView(UIView *root,Class cls) {
    if([root isKindOfClass:cls])return root;
    for(UIView *child in root.subviews){id found=FindView(child,cls);if(found)return found;}
    return nil;
}
static void CollectLabels(UIView *root,NSMutableArray *strings) {
    if([root isKindOfClass:[UILabel class]]&&[(UILabel *)root text])[strings addObject:[(UILabel *)root text]];
    if([root isKindOfClass:[UITextView class]]&&[(UITextView *)root text])[strings addObject:[(UITextView *)root text]];
    for(UIView *child in root.subviews)CollectLabels(child,strings);
}
static void CollectLabelViews(UIView *root,NSMutableArray *labels) {
    if([root isKindOfClass:[UILabel class]])[labels addObject:root];
    for(UIView *child in root.subviews)CollectLabelViews(child,labels);
}
@interface RBStorytellerSession (RBReaderSyncUIFixture)
- (instancetype)initWithOrigin:(NSURL *)origin token:(NSString *)token identity:(NSDictionary *)identity;
@end
@interface RBStorytellerReaderController (RBReaderSyncUIFixture)
@property(nonatomic,readonly) NSArray *rows;
- (void)receiveResult:(NSDictionary *)result;
- (void)performAction:(NSString *)action;
- (void)done;
@end
static BOOL RBStorytellerRow(UIViewController *controller,NSString *action) {
    for(NSDictionary *row in [controller valueForKey:@"rows"])if([row[@"action"] isEqual:action])return YES;
    return NO;
}
static RBStorytellerReaderController *RBStorytellerTopController(UIViewController *reader) {
    UINavigationController *nav=[reader.presentedViewController isKindOfClass:[UINavigationController class]]?(UINavigationController *)reader.presentedViewController:nil;
    return [nav.topViewController isKindOfClass:[RBStorytellerReaderController class]]?(RBStorytellerReaderController *)nav.topViewController:nil;
}
static BOOL RBSelectStorytellerContentsEntry(UIViewController *reader) {
    UINavigationController *nav=[reader.presentedViewController isKindOfClass:[UINavigationController class]]?(UINavigationController *)reader.presentedViewController:nil;
    UITableViewController *list=[nav.topViewController isKindOfClass:[UITableViewController class]]?(UITableViewController *)nav.topViewController:nil;
    NSArray *rows=[list valueForKey:@"filtered"];
    for(NSUInteger i=0;i<rows.count;i++)if([rows[i][@"storyteller"] boolValue]){
        [list tableView:list.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:i inSection:0]];
        return YES;
    }
    return NO;
}
@interface RBReaderUIValidation : NSObject
@property(nonatomic,weak) UIViewController *reader;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) NSMutableDictionary *report;
@property(nonatomic,strong) NSDictionary *chapter, *options, *noteLink, *localLink, *annotation;
@property(nonatomic,strong) NSDictionary *bookmark, *bookmarkListening, *bookmarkRejectedSnapshot;
@property(nonatomic,strong) NSDictionary *syncBinding,*syncResult,*syncOriginal,*syncReadingBeforeListening;
@property(nonatomic,strong) RBStorytellerSession *syncAccount;
@property(nonatomic,copy) NSString *syncBindingFilename;
@property(nonatomic) BOOL syncPreparing;
@property(nonatomic) NSUInteger step, anchor;
@property(nonatomic) double began;
@property(nonatomic) BOOL done;
@property(nonatomic) BOOL readableLimitCheckStarted;
@property(nonatomic,copy) NSString *captionExpected;
@property(nonatomic,copy) NSDictionary *captionCrossSnapshot;
@property(nonatomic) BOOL modeChecksDone,plainWindowDone,timedWindowDone;
@property(nonatomic) NSUInteger windowPhase,windowAnchor;
@property(nonatomic) NSInteger windowChapterIndex;
@property(nonatomic) double windowClock;
@property(nonatomic,copy) NSDictionary *windowOptions,*windowSnapshot,*windowListening;
@property(nonatomic,copy) NSString *windowChapterPath;
@end
@implementation RBReaderUIValidation
- (void)start:(UIViewController *)reader {
    self.reader=reader;self.report=[NSMutableDictionary dictionary];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"RBStorytellerPullRequired-v1"];
    self.report[@"runID"]=[[NSUUID UUID] UUIDString];self.report[@"startedAt"]=[NSDate date];
    self.report[@"orientationTest"]=@"Programmatic view bounds; physical rotation not exercised";
    NSDictionary *catalog=RBOPDSNativeValidation();self.report[@"opds"]=catalog?:@{};
    if(![self check:[catalog[@"ok"] boolValue] name:@"offlineOPDSFixtures"])return;
    NSDictionary *storyteller=RBStorytellerPositionNativeValidation();self.report[@"storytellerPosition"]=storyteller;
    if(![self check:[storyteller[@"ok"] boolValue] name:@"offlineStorytellerPositionFixtures"])return;
    NSDictionary *keychain=RBStorytellerKeychainNativeValidation();self.report[@"storytellerKeychain"]=keychain;
    if(![self check:[keychain[@"ok"] boolValue] name:@"offlineStorytellerKeychainFixtures"])return;
    NSDictionary *acquisition=RBStorytellerAcquisitionNativeValidation();self.report[@"storytellerAcquisition"]=acquisition;
    if(![self check:[acquisition[@"ok"] boolValue] name:@"offlineStorytellerAcquisitionFixtures"])return;
    NSDictionary *sync=RBStorytellerSyncNativeValidation();self.report[@"storytellerSync"]=sync;
    if(![self check:[sync[@"ok"] boolValue] name:@"offlineStorytellerSyncFixtures"])return;
    NSDictionary *captions=RBValidateCaptionsView();self.report[@"captionsView"]=captions;
    if(![self check:[captions[@"ok"] boolValue] name:@"nativeCaptionsViewFixtures"])return;
    NSDictionary *secondary=RBValidateSecondaryUI();self.report[@"secondaryUI"]=secondary;
    if(![self check:[secondary[@"ok"] boolValue] name:@"nativeSecondaryUIFixtures"])return;
    self.timer=[NSTimer timerWithTimeInterval:0.15 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
    self.began=[NSProcessInfo processInfo].systemUptime;
}
- (NSString *)path {
    return [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:@"native-reader-ui-result.plist"];
}
- (void)finish:(BOOL)ok error:(NSString *)error {
    if(self.done)return;self.done=YES;[self.timer invalidate];self.timer=nil;
    self.report[@"ok"]=@(ok);self.report[@"finishedAt"]=[NSDate date];
    if(error.length)self.report[@"error"]=error;
    self.report[@"step"]=@(self.step);
    UIViewController *reader=self.reader;
    if(self.syncAccount){
        if([reader valueForKey:@"storytellerSession"]==self.syncAccount)[reader replaceStorytellerSession:nil];
        [self.syncAccount invalidate];
    }
    if(reader.presentedViewController)[reader dismissViewControllerAnimated:NO completion:nil];
    if(self.syncBindingFilename){
        NSString *binding=[RBSTBindingDirectory() stringByAppendingPathComponent:[self.syncBindingFilename stringByAppendingString:@".binding.json"]];
        [[NSFileManager defaultManager] removeItemAtPath:binding error:nil];
    }
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"RBStorytellerPullRequired-v1"];
    mach_task_basic_info_data_t info;mach_msg_type_number_t count=MACH_TASK_BASIC_INFO_COUNT;
    if(task_info(mach_task_self(),MACH_TASK_BASIC_INFO,(task_info_t)&info,&count)==KERN_SUCCESS)self.report[@"peakResidentBytes"]=@(info.resident_size_max);
    NSString *output=[self path];
#ifdef RB_VALIDATION_MAILBOX
    for(NSString *arg in RBValidationArguments())if([arg hasPrefix:@"--observe-reader-ui="]){
        // An early failure must reach the same endpoint as the expected capture.
        self.report[@"ok"]=@NO;
        if(!error.length)self.report[@"error"]=@"Requested view was never presented.";
        output=[[output stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"native-reader-ui-preview.plist"];
        break;
    }
#endif
    [self.report writeToFile:output atomically:YES];
    UILabel *label=[self.reader valueForKey:@"status"];label.text=ok?@"Reader feature tests passed":error;
    objc_setAssociatedObject(self.reader,&RBValidationKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (BOOL)check:(BOOL)value name:(NSString *)name {
    self.report[name]=@(value);
    if(!value)[self finish:NO error:name];
    return value;
}
- (BOOL)verifyReaderChrome {
    // The root view on iOS 6 has a nonidentity transform in landscape.
    // Its frame then belongs to the window and swaps width and height.
    // Exercise the same local coordinates used by viewDidLayoutSubviews.
    UIViewController *r=self.reader;CGRect original=r.view.bounds;
    NSMutableArray *details=[NSMutableArray array];BOOL ok=YES;
    for(NSValue *size in @[[NSValue valueWithCGSize:CGSizeMake(320,568)],[NSValue valueWithCGSize:CGSizeMake(768,1024)],[NSValue valueWithCGSize:CGSizeMake(1024,768)]]){
        CGSize viewport=size.CGSizeValue;r.view.bounds=(CGRect){original.origin,viewport};[r viewDidLayoutSubviews];
        ok=ok&&CGSizeEqualToSize(r.view.bounds.size,viewport);
        NSMutableArray *frames=[NSMutableArray array];
        for(NSString *key in @[@"libraryButton",@"contentsButton",@"typographyButton",@"moreButton",@"captionsButton",@"fullscreenButton"]){
            UIButton *button=[r valueForKey:key];if(button.hidden)continue;
            CGRect frame=button.frame;ok=ok&&frame.size.width>=44&&frame.size.height>=44&&CGRectContainsRect(r.view.bounds,frame)&&button.accessibilityLabel.length>0;
            for(NSValue *prior in frames)ok=ok&&!CGRectIntersectsRect(prior.CGRectValue,frame);
            [frames addObject:[NSValue valueWithCGRect:frame]];
        }
        UIView *text=[r valueForKey:@"reader"],*transport=[r valueForKey:@"playbackControls"];
        CGFloat pageFooterHeight=viewport.width>=600?0:44;
        CGFloat overhead=52+pageFooterHeight+(transport.hidden?0:transport.bounds.size.height+4);
        ok=ok&&fabs(text.bounds.size.height-(viewport.height-overhead))<1;
        UIButton *previousPage=[r valueForKey:@"previousPageButton"],*nextPage=[r valueForKey:@"nextPageButton"];
        UILabel *pageLabel=[r valueForKey:@"pageLabel"];
        BOOL pageNavigationOK=previousPage.frame.size.height==44&&nextPage.frame.size.height==44;
        if(viewport.width>=600){
            UIEdgeInsets inset=((UIScrollView *)text).contentInset;
            pageNavigationOK=pageNavigationOK&&fabs(previousPage.frame.origin.x-4)<.5&&fabs(CGRectGetMaxX(nextPage.frame)-(viewport.width-4))<.5&&
                CGRectGetMinY(previousPage.frame)>=CGRectGetMinY(text.frame)&&CGRectGetMaxY(previousPage.frame)<=CGRectGetMaxY(text.frame)&&
                inset.left>=56&&inset.right>=56&&[[r valueForKey:@"footerDivider"] isHidden]&&
                CGRectGetMinY(pageLabel.frame)>=0&&CGRectGetMaxY(pageLabel.frame)<=52&&
                !CGRectIntersectsRect(pageLabel.frame,[[r valueForKey:@"chapterLabel"] frame]);
        }else{
            pageNavigationOK=pageNavigationOK&&fabs(previousPage.frame.origin.y-CGRectGetMaxY(text.frame))<.5&&
                fabs(nextPage.frame.origin.y-CGRectGetMaxY(text.frame))<.5&&![[r valueForKey:@"footerDivider"] isHidden];
        }
        ok=ok&&pageNavigationOK;
        ok=ok&&[[r valueForKey:@"textButton"] isHidden]&&[[r valueForKey:@"resourcesButton"] isHidden]&&[[r valueForKey:@"previousButton"] isHidden]&&[[r valueForKey:@"nextButton"] isHidden];
        [details addObject:@{@"width":@(viewport.width),@"height":@(viewport.height),@"readingHeight":@(text.bounds.size.height),@"chromeHeight":@(overhead),@"pageFooterHeight":@(pageFooterHeight),@"pageNavigationOK":@(pageNavigationOK)}];
    }
    r.view.bounds=original;[r viewDidLayoutSubviews];
    self.report[[[r valueForKey:@"publication"] timedChapterCount]?@"timedReaderLayout":@"textReaderLayout"]=details;
    return [self check:ok name:([[r valueForKey:@"publication"] timedChapterCount]?@"timedReaderCompactChromeAnd44PointTargets":@"textReaderCompactChromeAnd44PointTargets")];
}
- (BOOL)verifyReadingModes {
    UIViewController *r=self.reader;RBAccessibleTextView *reader=[r valueForKey:@"reader"];
    UIButton *fullscreen=[r valueForKey:@"fullscreenButton"];
    NSDictionary *original=[[r valueForKey:@"typographyOptions"] copy];
    RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
    NSDictionary *snapshot=[positions.snapshot copy];
    NSUInteger anchor=[r visibleTextAnchor];
    UIImage *fullscreenOffBackground=[fullscreen backgroundImageForState:UIControlStateNormal];
    NSMutableDictionary *full=[original mutableCopy];full[@"fullscreen"]=@YES;
    [r applyTypographyOptions:full];[r.view layoutIfNeeded];
    BOOL fullAccessible=!fullscreen.hidden&&!fullscreen.accessibilityElementsHidden&&fullscreen.isAccessibilityElement&&
        fullscreen.accessibilityLabel.length>0&&[fullscreen.accessibilityLabel isEqual:@"Exit full screen"]&&
        [fullscreen.accessibilityValue isEqual:@"On"]&&fullscreen.selected&&[fullscreen backgroundImageForState:UIControlStateNormal]!=fullscreenOffBackground&&fullscreen.frame.size.width>=44&&fullscreen.frame.size.height>=44&&
        CGRectContainsRect(r.view.bounds,fullscreen.frame);
    if(![self check:fullAccessible name:@"fullscreenExitRemainsVisibleAndVoiceOverAccessible"])return NO;
    [r applyTypographyOptions:original];[r.view layoutIfNeeded];
    BOOL enterAccessible=!fullscreen.hidden&&!fullscreen.accessibilityElementsHidden&&
        [fullscreen.accessibilityLabel isEqual:@"Enter full screen"]&&[fullscreen.accessibilityValue isEqual:@"Off"]&&
        fullscreen.frame.size.width>=44&&fullscreen.frame.size.height>=44;
    if(![self check:enterAccessible&&!fullscreen.selected name:@"fullscreenEntryHasPersistentAccessibleToolbarButton"])return NO;
    RBReadingSettingsController *settings=[[RBReadingSettingsController alloc] initWithOptions:original changed:nil];(void)settings.view;
    UITableView *settingsTable=settings.tableView;
    UISwitch *fullSwitch=(UISwitch *)[settings tableView:settingsTable cellForRowAtIndexPath:[NSIndexPath indexPathForRow:3 inSection:2]].accessoryView;
    UISwitch *continuousSwitch=(UISwitch *)[settings tableView:settingsTable cellForRowAtIndexPath:[NSIndexPath indexPathForRow:4 inSection:2]].accessoryView;
    BOOL switchStyles=[fullSwitch.accessibilityLabel isEqual:@"Full screen"]&&[continuousSwitch.accessibilityLabel isEqual:@"Continuous reading"]&&
        [fullSwitch.onTintColor isEqual:settings.view.tintColor]&&[continuousSwitch.onTintColor isEqual:settings.view.tintColor]&&
        fullSwitch.tintColor!=nil&&continuousSwitch.tintColor!=nil&&fullSwitch.thumbTintColor!=nil&&continuousSwitch.thumbTintColor!=nil;
    continuousSwitch.on=YES;[settings displayChanged:continuousSwitch];
    BOOL continuousSetting=[[[settings valueForKey:@"options"] objectForKey:@"continuousReading"] boolValue];
    continuousSwitch.on=NO;[settings displayChanged:continuousSwitch];
    fullSwitch.on=YES;[settings displayChanged:fullSwitch];
    BOOL fullscreenSetting=[[[settings valueForKey:@"options"] objectForKey:@"fullscreen"] boolValue];
    fullSwitch.on=NO;[settings displayChanged:fullSwitch];
    BOOL settingActions=continuousSetting&&fullscreenSetting&&![[[settings valueForKey:@"options"] objectForKey:@"continuousReading"] boolValue]&&![[[settings valueForKey:@"options"] objectForKey:@"fullscreen"] boolValue];
    if(![self check:switchStyles name:@"displaySwitchesUseConsistentAccessibleToggleStyling"])return NO;
    if(![self check:settingActions name:@"displaySwitchesCommitContinuousAndFullscreenOptions"])return NO;
    NSMutableDictionary *continuous=[original mutableCopy];continuous[@"continuousReading"]=@YES;
#ifdef RB_IOS6
    UIView *pagedSurface=reader.classicPageSurface;
#endif
    [r applyTypographyOptions:continuous];[r.view layoutIfNeeded];
#ifdef RB_IOS6
    if(![self check:pagedSurface&&!reader.classicPageSurface&&!pagedSurface.superview
               name:@"classicPageSurfaceRemovedForContinuousReading"])return NO;
#endif
    BOOL continuousReady=reader.scrollEnabled&&reader.showsVerticalScrollIndicator&&
        NSEqualRanges(reader.selectionScope,NSMakeRange(0,reader.selectionText.length))&&
        [[r valueForKey:@"pageMask"] isHidden]&&[[r valueForKey:@"pageTopMask"] isHidden]&&
        [[r valueForKey:@"pageLabel"] accessibilityLabel]&&
        [[[r valueForKey:@"pageLabel"] accessibilityLabel] isEqual:@"Continuous reading position"];
    if(![self check:continuousReady name:@"continuousReadingEnablesWholeSectionScrolling"])return NO;
    CGFloat before=reader.contentOffset.y;
    CGFloat maximum=MAX(-reader.contentInset.top,reader.contentSize.height-reader.bounds.size.height+reader.contentInset.bottom);
    CGFloat target=MIN(maximum,before+MAX(80,reader.bounds.size.height*.45));
    [reader setContentOffset:CGPointMake(-reader.contentInset.left,target) animated:NO];
    [r scrollViewDidScroll:reader];
    NSUInteger after=[r visibleTextAnchor];
    BOOL moved=target>before+1&&after>anchor;
    if(![self check:moved name:@"continuousReadingScrollAdvancesSavedTextAnchor"])return NO;
    [r setValue:@YES forKey:@"preservesReflowAnchor"];[r setValue:@(anchor) forKey:@"reflowAnchor"];
    [r applyTypographyOptions:original];[r.view layoutIfNeeded];
    BOOL restored=!reader.scrollEnabled&& !reader.showsVerticalScrollIndicator&&
        !fullscreen.hidden&&[fullscreen.accessibilityLabel isEqual:@"Enter full screen"]&&
        [positions.snapshot isEqual:snapshot]&&fabs((double)[r visibleTextAnchor]-(double)anchor)<1;
    return [self check:restored name:@"continuousReadingToggleRestoresPagedModeAndBothPositions"];
}
- (BOOL)verifyContinuousWindow:(NSString *)prefix {
    UIViewController *r=self.reader;RBAccessibleTextView *reader=[r valueForKey:@"reader"];
    RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
    RBPlaybackSession *playback=[r valueForKey:@"playback"];
    NSString *(^name)(NSString *)=^NSString *(NSString *suffix){return [prefix stringByAppendingString:suffix];};
    if(self.windowPhase==0){
        self.windowOptions=[[r valueForKey:@"typographyOptions"] copy];self.windowSnapshot=[positions.snapshot copy];
        self.windowListening=[positions.listeningPosition copy];self.windowClock=playback.chapterTime;
        self.windowChapterPath=[r valueForKey:@"chapterPath"];self.windowChapterIndex=[[r valueForKey:@"chapterIndex"] integerValue];
        self.windowAnchor=[r visibleTextAnchor];[r beginManualReading];
        NSMutableDictionary *options=[self.windowOptions mutableCopy];options[@"continuousReading"]=@YES;options[@"scrollControlsLeft"]=@NO;
        [r applyTypographyOptions:options];[r.view layoutIfNeeded];
        UIButton *up=[r valueForKey:@"previousPageButton"],*down=[r valueForKey:@"nextPageButton"];
        BOOL right=fabs(up.frame.origin.x-down.frame.origin.x)<.5&&fabs(CGRectGetMaxX(up.frame)-(r.view.bounds.size.width-4))<.5&&
            up.frame.size.width>=44&&up.frame.size.height>=44&&down.frame.size.width>=44&&down.frame.size.height>=44&&
            !CGRectIntersectsRect(up.frame,down.frame)&&CGRectGetMaxY(down.frame)<=CGRectGetMaxY(reader.frame)&&
            [up.accessibilityLabel isEqual:@"Previous screen"]&&[down.accessibilityLabel isEqual:@"Next screen"];
        options[@"scrollControlsLeft"]=@YES;[r applyTypographyOptions:options];[r.view layoutIfNeeded];
        BOOL left=fabs(up.frame.origin.x-4)<.5&&fabs(down.frame.origin.x-4)<.5&&CGRectGetMaxX(up.frame)<=reader.contentInset.left;
        options[@"scrollControlsLeft"]=@NO;[r applyTypographyOptions:options];[r.view layoutIfNeeded];
        if(![self check:right&&left name:name(@"ThumbControlsCanMoveToEitherSide")])return NO;
        CGFloat baseTop=[r readingInsetsForWidth:r.view.bounds.size.width].top;
        CGFloat end=[r continuousNaturalEnd],height=reader.bounds.size.height;
        CGFloat target=MAX(-baseTop,end-height+reader.contentInset.bottom);
        [r setValue:@NO forKey:@"preservesReflowAnchor"];
        [reader setContentOffset:CGPointMake(-reader.contentInset.left,target) animated:NO];
        [r scrollViewDidScroll:reader];[r refreshContinuousWindow];
        self.windowPhase=1;return NO;
    }
    if(self.windowPhase==1){
        id strip=[r valueForKey:@"continuousNext"];if(!strip){[r refreshContinuousWindow];return NO;}
        UIView *preview=strip,*clip=[strip valueForKey:@"clip"];DTAttributedTextContentView *text=[strip valueForKey:@"text"];
        CGFloat origin=[[strip valueForKey:@"textOriginY"] doubleValue],baseTop=[r readingInsetsForWidth:r.view.bounds.size.width].top;
        CGFloat natural=[r continuousNaturalEnd],nextEnd=[[strip valueForKey:@"sliceEnd"] doubleValue];
        BOOL attached=preview.superview==reader&&clip.clipsToBounds&&!preview.userInteractionEnabled&&preview.accessibilityElementsHidden&&
            CGRectGetMinY(preview.frame)>=natural-.5&&text.attributedString.length>0&&text.layoutFrame.lines.count>0&&
            [[strip valueForKey:@"chapterIndex"] integerValue]==[r continuousAdjacentIndexForward:YES]&&
            [[strip valueForKey:@"attachmentOffsetDelta"] doubleValue]<.51&&reader.contentSize.height>=CGRectGetMaxY(preview.frame)-.5&&
            [[r valueForKey:@"chapterPath"] isEqual:self.windowChapterPath];
        if(![self check:attached name:name(@"NextSectionPreloadsWithoutMovingCurrentReadingLine")])return NO;
        // Put both the current tail and the following section's opening in
        // the viewport. This is the actual production adjacent strip.
        if([prefix isEqual:@"plainContinuous"]&&[RBValidationArguments() containsObject:@"--observe-reader-ui=continuous-seam"]){
            CGFloat y=MAX(-baseTop,origin-reader.bounds.size.height*.45);
            [reader setContentOffset:CGPointMake(-reader.contentInset.left,y) animated:NO];
            if([self capture:@"continuous-seam"])return NO;
        }
        CGFloat requested=origin-baseTop;
        [reader setContentOffset:CGPointMake(-reader.contentInset.left,requested) animated:NO];
        CGFloat before=reader.contentOffset.y;
        NSString *nextPath=[[strip valueForKey:@"chapterPath"] copy];
        NSInteger nextIndex=[[strip valueForKey:@"chapterIndex"] integerValue];
        [r finishContinuousMovement];
        CGFloat expected=before-origin,actual=reader.contentOffset.y;
        BOOL listening=(!self.windowListening&&!positions.listeningPosition)||[positions.listeningPosition isEqual:self.windowListening];
        BOOL promoted=[[r valueForKey:@"chapterPath"] isEqual:nextPath]&&[[r valueForKey:@"chapterIndex"] integerValue]==nextIndex&&
            [positions.readingPosition[@"chapter"] isEqual:nextPath]&&fabs(expected-actual)<1.1&&listening&&fabs(playback.chapterTime-self.windowClock)<.06;
        self.report[name(@"ForwardSeam")]=@{@"previewTextHeight":@(nextEnd),@"beforeOffset":@(before),@"previewOrigin":@(origin),@"translatedOffset":@(expected),@"actualOffset":@(actual),@"driftPoints":@(fabs(expected-actual)),@"readingChapterChanged":@([[r valueForKey:@"chapterPath"] isEqual:nextPath]),@"listeningPreserved":@(listening)};
        if(![self check:promoted name:name(@"ForwardScrollPromotesNeighborWithoutOffsetOrListeningJump")])return NO;
        self.windowPhase=2;return NO;
    }
    id strip=[r valueForKey:@"continuousPrevious"];if(!strip){[r refreshContinuousWindow];return NO;}
    CGFloat origin=[[strip valueForKey:@"textOriginY"] doubleValue],start=[[strip valueForKey:@"sliceStart"] doubleValue],end=[[strip valueForKey:@"sliceEnd"] doubleValue];
    CGFloat baseTop=[r readingInsetsForWidth:r.view.bounds.size.width].top;
    CGFloat target=origin+end-MIN((end-start)*.55,reader.bounds.size.height*.5)-baseTop;
    [reader setContentOffset:CGPointMake(-reader.contentInset.left,target) animated:NO];
    CGFloat before=reader.contentOffset.y,expected=before-origin;
    [r finishContinuousMovement];
    CGFloat actual=reader.contentOffset.y;
    BOOL listening=(!self.windowListening&&!positions.listeningPosition)||[positions.listeningPosition isEqual:self.windowListening];
    BOOL reverse=[[r valueForKey:@"chapterPath"] isEqual:self.windowChapterPath]&&[[r valueForKey:@"chapterIndex"] integerValue]==self.windowChapterIndex&&
        [positions.readingPosition[@"chapter"] isEqual:self.windowChapterPath]&&fabs(expected-actual)<1.1&&listening&&fabs(playback.chapterTime-self.windowClock)<.06;
    self.report[name(@"ReverseSeam")]=@{@"beforeOffset":@(before),@"previewOrigin":@(origin),@"translatedOffset":@(expected),@"actualOffset":@(actual),@"driftPoints":@(fabs(expected-actual)),@"listeningPreserved":@(listening)};
    if(![self check:reverse name:name(@"ReverseScrollPromotesPreviousWithoutOffsetOrListeningJump")])return NO;
    [r applyTypographyOptions:self.windowOptions];[r.view layoutIfNeeded];[r rebuildPagesAtOffset:self.windowAnchor];
    RBReadingPositionCoordinator *restored=[[RBReadingPositionCoordinator alloc] initWithSnapshot:self.windowSnapshot defaultChapter:self.windowChapterPath];
    [r setValue:restored forKey:@"positionCoordinator"];[r setValue:@YES forKey:@"preservesReflowAnchor"];[r setValue:@(self.windowAnchor) forKey:@"reflowAnchor"];[r savePosition];
    BOOL cleared=![r valueForKey:@"continuousPrevious"]&&![r valueForKey:@"continuousNext"]&&!reader.continuationTrailingEnd&&!reader.minimumContinuousContentHeight&&!reader.scrollEnabled&&[restored.snapshot isEqual:self.windowSnapshot];
    self.windowPhase=0;self.windowOptions=nil;self.windowSnapshot=nil;self.windowListening=nil;
    return [self check:cleared name:name(@"ExitClearsPreviewExtentsAndRestoresOriginalPositions")];
}
#ifdef RB_IOS6
- (BOOL)verifyClassicLastPage:(NSString *)key {
    UIViewController *r=self.reader;RBAccessibleTextView *reader=[r valueForKey:@"reader"];
    RBPageMap *map=[r valueForKey:@"pageMap"];NSDictionary *page=map.pages.lastObject;
    NSUInteger index=[[r valueForKey:@"pageIndex"] unsignedIntegerValue];
    NSDictionary *sample=RBClassicSurfaceSample(reader,index);
    DTAttributedTextContentView *content=reader.attributedTextContentView;
    UIView *mask=[r valueForKey:@"pageMask"];
    CGFloat end=content.frame.origin.y+[page[@"clipBottom"] doubleValue];
    BOOL final=page&&index+1==map.pages.count&&[page[@"end"] unsignedIntegerValue]==content.attributedString.length&&
        NSMaxRange(reader.selectionScope)==content.attributedString.length&&!mask.hidden&&
        fabs(CGRectGetMinY(mask.frame)-end)<.51&&fabs(CGRectGetMaxY(mask.frame)-CGRectGetMaxY(reader.bounds))<.51;
    self.report[[key stringByAppendingString:@"Details"]]=@{@"sample":sample,@"bottomMargin":@(mask.frame.size.height),
        @"viewportHeight":@(reader.bounds.size.height),@"endAligned":@(final)};
    return [self check:final&&[sample[@"ok"] boolValue] name:key];
}
#endif
- (BOOL)verifyPageEdges:(NSString *)name {
    UIViewController *r=self.reader;RBAccessibleTextView *reader=[r valueForKey:@"reader"];
    DTAttributedTextContentView *content=reader.attributedTextContentView;
    RBPageMap *map=[r valueForKey:@"pageMap"];NSArray *lines=content.layoutFrame.lines,*pages=map.pages;
    UIView *top=[r valueForKey:@"pageTopMask"],*bottom=[r valueForKey:@"pageMask"];
    NSUInteger priorPage=[[r valueForKey:@"pageIndex"] unsignedIntegerValue];
    NSUInteger anchor=[[r valueForKey:@"preservesReflowAnchor"] boolValue]?[[r valueForKey:@"reflowAnchor"] unsignedIntegerValue]:[r visibleTextAnchor];
    RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];NSDictionary *snapshot=[positions.snapshot copy];
    BOOL ok=map&&pages.count>0&&!reader.scrollEnabled&&!map.oversizedLine&&!map.unsafeBoundary&&UIEdgeInsetsEqualToEdgeInsets(content.edgeInsets,UIEdgeInsetsZero);
    CGFloat expectedWidth=reader.bounds.size.width-reader.contentInset.left-reader.contentInset.right;
    ok=ok&&fabs(content.frame.size.width-expectedWidth)<.51;
    NSMutableArray *samples=[NSMutableArray array],*widowOrphanBreaks=[NSMutableArray array];NSUInteger lineCount=0,textEnd=0;
#ifdef RB_IOS6
    BOOL covered=YES;NSMutableArray *surfaces=[NSMutableArray array];
#endif
    NSString *rendered=content.attributedString.string;BOOL widowOrphanSafe=YES;
    for(NSUInteger i=0;i<pages.count;i++){
        NSDictionary *page=pages[i];NSUInteger first=[page[@"firstLine"] unsignedIntegerValue],count=[page[@"lineCount"] unsignedIntegerValue];
        CGFloat clipTop=[page[@"clipTop"] doubleValue],clipBottom=[page[@"clipBottom"] doubleValue];
        if(!count||first!=lineCount||first+count>lines.count||[page[@"start"] unsignedIntegerValue]!=textEnd||clipBottom<clipTop){ok=NO;break;}
        CGFloat inkTop=CGFLOAT_MAX,inkBottom=-CGFLOAT_MAX;
        for(NSUInteger j=first;j<first+count;j++){CGRect ink=RBPageLineInkBounds(lines[j]);inkTop=MIN(inkTop,CGRectGetMinY(ink));inkBottom=MAX(inkBottom,CGRectGetMaxY(ink));}
        BOOL fits=inkTop>=clipTop-.01&&inkBottom<=clipBottom+.01;
        if(first)fits=fits&&CGRectGetMaxY(RBPageLineInkBounds(lines[first-1]))<=clipTop+.01;
        if(first+count<lines.count)fits=fits&&CGRectGetMinY(RBPageLineInkBounds(lines[first+count]))>=clipBottom-.01;
        ok=ok&&fits;
        if(i+1<pages.count){
            NSUInteger boundary=first+count;
            if(boundary<lines.count){
                NSRange before=RBReaderParagraphRange(rendered,((DTCoreTextLayoutLine *)lines[boundary-1]).stringRange);
                NSRange after=RBReaderParagraphRange(rendered,((DTCoreTextLayoutLine *)lines[boundary]).stringRange);
                if(before.location!=NSNotFound&&NSEqualRanges(before,after)){
                    NSUInteger paragraphFirst=boundary-1,paragraphEnd=boundary+1;
                    while(paragraphFirst>first&&NSEqualRanges(before,RBReaderParagraphRange(rendered,((DTCoreTextLayoutLine *)lines[paragraphFirst-1]).stringRange)))paragraphFirst--;
                    while(paragraphEnd<lines.count&&NSEqualRanges(before,RBReaderParagraphRange(rendered,((DTCoreTextLayoutLine *)lines[paragraphEnd]).stringRange)))paragraphEnd++;
                    NSUInteger nextPageEnd=[pages[i+1][@"firstLine"] unsignedIntegerValue]+[pages[i+1][@"lineCount"] unsignedIntegerValue];
                    NSUInteger onPrevious=boundary-paragraphFirst,onNext=MIN(paragraphEnd,nextPageEnd)-boundary;
                    BOOL safe=onPrevious>=2&&onNext>=2;widowOrphanSafe=widowOrphanSafe&&safe;
                    [widowOrphanBreaks addObject:@{@"line":@(boundary),@"previousParagraphLines":@(onPrevious),@"nextParagraphLines":@(onNext),@"safe":@(safe)}];
                }
            }
        }
        lineCount+=count;textEnd=[page[@"end"] unsignedIntegerValue];
        if(i==0||i==pages.count/2||i+1==pages.count){
            [r showPage:i persist:NO];[reader layoutIfNeeded];
#ifdef RB_IOS6
            NSDictionary *surface=RBClassicSurfaceSample(reader,i);
            [surfaces addObject:surface];covered=covered&&[surface[@"ok"] boolValue];
#endif
            CGRect bounds=reader.bounds;CGFloat visibleTop=CGRectGetMaxY(top.frame)-content.frame.origin.y,visibleBottom=CGRectGetMinY(bottom.frame)-content.frame.origin.y;
            CGPoint hiddenTop=CGPointMake(CGRectGetMidX(bounds),CGRectGetMinY(bounds)+1);
            CGPoint hiddenBottom=CGPointMake(CGRectGetMidX(bounds),CGRectGetMaxY(bounds)-1);
            BOOL visible=!top.hidden&&!bottom.hidden&&top.superview==reader&&bottom.superview==reader&&
                fabs(CGRectGetMinY(top.frame)-CGRectGetMinY(bounds))<.51&&fabs(CGRectGetMaxY(bottom.frame)-CGRectGetMaxY(bounds))<.51&&
                fabs(visibleTop-clipTop)<.51&&fabs(visibleBottom-clipBottom)<.51&&
                inkTop>=visibleTop-.51&&inkBottom<=visibleBottom+.51&&
                top.frame.size.height>=reader.contentInset.top-.51&&bottom.frame.size.height>=reader.contentInset.bottom-.51&&
                reader.selectionScope.location==[page[@"start"] unsignedIntegerValue]&&NSMaxRange(reader.selectionScope)==[page[@"end"] unsignedIntegerValue]&&
                [reader narrationTextIndexAtPoint:hiddenTop]==NSNotFound&&[reader narrationTextIndexAtPoint:hiddenBottom]==NSNotFound;
            ok=ok&&visible;[samples addObject:@{@"page":@(i+1),@"firstLine":@(first),@"lineCount":@(count),@"inkTop":@(inkTop),@"inkBottom":@(inkBottom),@"clipTop":@(visibleTop),@"clipBottom":@(visibleBottom),@"topMargin":@(top.frame.size.height),@"bottomMargin":@(bottom.frame.size.height),@"visible":@(visible),@"fits":@(fits)}];
        }
    }
    ok=ok&&lineCount==lines.count&&textEnd==content.attributedString.length&&widowOrphanSafe;
    [r showPage:priorPage persist:NO];
    [r setValue:@YES forKey:@"preservesReflowAnchor"];[r setValue:@(anchor) forKey:@"reflowAnchor"];
#ifdef RB_IOS6
    NSString *surfaceKey=self.step?@"classicReflowPageSurfaces":@"classicPageSurfaces";
    self.report[[surfaceKey stringByAppendingString:@"Details"]]=surfaces;
    if(ok&&![self check:covered&&surfaces.count==MIN((NSUInteger)3,pages.count) name:surfaceKey])return NO;
    // The page observations below already navigate to the requested target.
    // Also cover first -> middle -> last -> prior -> last in the full suite.
    BOOL observePage=NO;
    for(NSString *argument in RBValidationArguments())if([argument hasPrefix:@"--observe-reader-ui=page"])observePage=YES;
    if(ok&&!observePage){
        [r showPage:pages.count-1 persist:NO];
        if(![self verifyClassicLastPage:self.step?@"classicReflowRapidLastPage":@"classicRapidLastPage"])return NO;
        [r showPage:priorPage persist:NO];
        [r setValue:@YES forKey:@"preservesReflowAnchor"];[r setValue:@(anchor) forKey:@"reflowAnchor"];
    }
#endif
    ok=ok&&[positions.snapshot isEqual:snapshot];
    self.report[[name stringByAppendingString:@"Details"]]=@{@"pageCount":@(pages.count),@"lineCount":@(lineCount),@"textWidth":@(content.frame.size.width),@"expectedTextWidth":@(expectedWidth),@"samples":samples,@"widowOrphanSafe":@(widowOrphanSafe),@"widowOrphanBreaks":widowOrphanBreaks,@"unsafeBoundary":@(map.unsafeBoundary),@"oversizedLine":@(map.oversizedLine)};
    return [self check:ok name:name];
}
- (BOOL)capture:(NSString *)name {
    UIWindow *window=self.reader.view.window;if(!window)return NO;
    UIGraphicsBeginImageContextWithOptions(window.bounds.size,YES,1);
#ifdef RB_IOS6
    [window.layer renderInContext:UIGraphicsGetCurrentContext()];
#else
    [window drawViewHierarchyInRect:window.bounds afterScreenUpdates:YES];
#endif
    UIImage *image=UIGraphicsGetImageFromCurrentImageContext();UIGraphicsEndImageContext();
    NSString *folder=[[self path] stringByDeletingLastPathComponent];
    [UIImagePNGRepresentation(image) writeToFile:[folder stringByAppendingPathComponent:[NSString stringWithFormat:@"native-reader-ui-%@.png",name]] atomically:YES];
    self.report[@"snapshotScope"]=@"In-app snapshots omit CoreText tiled glyph layers on iOS 8; visual acceptance uses the system screenshot service.";
    NSString *flag=[@"--observe-reader-ui=" stringByAppendingString:name];
    if([[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"]&&[RBValidationArguments() containsObject:flag]){
        [self.timer invalidate];self.timer=nil;self.report[@"observationOnly"]=@YES;self.report[@"preview"]=name;
        [self.report writeToFile:[folder stringByAppendingPathComponent:@"native-reader-ui-preview.plist"] atomically:YES];return YES;
    }
    return NO;
}
- (void)advance {self.step++;self.began=[NSProcessInfo processInfo].systemUptime;self.report[@"step"]=@(self.step);[self.report writeToFile:[[self path] stringByReplacingOccurrencesOfString:@"-result.plist" withString:@"-progress.plist"] atomically:YES];}
- (void)dismiss {
    [self.reader dismissViewControllerAnimated:NO completion:^{[self advance];}];
}
- (BOOL)pageContains:(NSUInteger)offset {
    RBPageMap *map=[self.reader valueForKey:@"pageMap"];
    NSUInteger page=[[self.reader valueForKey:@"pageIndex"] unsignedIntegerValue];
    return [map pageForTextOffset:offset]==page;
}
- (BOOL)bookmarkLocationRetained {
    UIViewController *r=self.reader;
    RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
    RBReadingStore *store=[r valueForKey:@"readingStore"];
    NSDictionary *saved=[store positionForBook:[r valueForKey:@"readingKey"] error:nil];
    NSUInteger anchor=[self.bookmark[@"textAnchor"] unsignedIntegerValue];
    return !positions.followsPlayback&&[[r valueForKey:@"chapterPath"] isEqual:self.bookmark[@"chapter"]]&&
        [[r valueForKey:@"preservesReflowAnchor"] boolValue]&&[[r valueForKey:@"reflowAnchor"] unsignedIntegerValue]==anchor&&
        [positions.readingPosition[@"chapter"] isEqual:self.bookmark[@"chapter"]]&&[positions.readingPosition[@"textAnchor"] unsignedIntegerValue]==anchor&&
        [saved[@"chapter"] isEqual:self.bookmark[@"chapter"]]&&[saved[@"textAnchor"] unsignedIntegerValue]==anchor;
}
- (UIView *)modalView {
    UIViewController *p=self.reader.presentedViewController;
    if([p isKindOfClass:[UINavigationController class]])p=[(UINavigationController *)p topViewController];
    return p.view;
}
#ifdef RB_IOS6
- (void)afterPresentation:(UIViewController *)controller perform:(void (^)(void))action {
    if(self.done)return;
    if(controller&&(controller.isBeingPresented||!controller.view.window)){
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/10),dispatch_get_main_queue(),^{
            [self afterPresentation:controller perform:action];
        });
        return;
    }
    action();
}
#endif
- (void)verifyAnnotationIntent:(NSDictionary *)record index:(NSUInteger)index completion:(void(^)(void))completion {
    UIViewController *r=self.reader;if(self.done||!r)return;
    self.began=[NSProcessInfo processInfo].systemUptime;
    self.report[@"annotationIntentCase"]=@(index);
    RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
    NSDictionary *chapter=[r valueForKey:@"chapter"];
    NSArray *names=@[@"manualReading",@"followOff",@"followOnThenPlay",@"followChoice"];
    [r openAnnotationRecord:record];
    if(index<names.count){
        // The request is queued on the publication worker. These user intents
        // run before its main-thread callback even if rendering is very fast.
        if(index==0)[r beginManualReading];
        else if(index==1)[r setFollowPlayback:NO];
        else if(index==2){[r setFollowPlayback:YES];[r playNarration];}
        else [r setFollowPlayback:NO];
    }
    NSDictionary *expected=[positions.snapshot copy];
    NSDictionary *reading=[positions.readingPosition copy],*listening=[positions.listeningPosition copy];
    NSDictionary *options=[[r valueForKey:@"typographyOptions"] copy];
    dispatch_async([r work],^{
        // This barrier runs after rendering has enqueued the passage callback.
        dispatch_async(dispatch_get_main_queue(),^{
            if(self.done)return;
            if(index<names.count){
                BOOL rejected=!r.presentedViewController&&[r valueForKey:@"chapter"]==chapter&&[positions.snapshot isEqual:expected]&&
                    [[r valueForKey:@"typographyOptions"] isEqual:options];
                if(![self check:rejected name:[@"staleAnnotationOpenRejectedAfter_" stringByAppendingString:names[index]]])return;
                [self verifyAnnotationIntent:record index:index+1 completion:completion];return;
            }
            UINavigationController *navigation=[r.presentedViewController isKindOfClass:[UINavigationController class]]?(UINavigationController *)r.presentedViewController:nil;
            void (^verifyAndDismiss)(void)=^{
                if(self.done)return;
                RBAnnotatedTextController *passage=[navigation.topViewController isKindOfClass:[RBAnnotatedTextController class]]?(RBAnnotatedTextController *)navigation.topViewController:nil;
                BOOL opened=passage&&[passage.chapter isEqual:record[@"chapter"]]&&[r valueForKey:@"chapter"]==chapter&&
                    [positions.readingPosition isEqual:reading]&&((!listening&&!positions.listeningPosition)||[positions.listeningPosition isEqual:listening])&&
                    [[r valueForKey:@"typographyOptions"] isEqual:options];
                if(![self check:opened name:@"currentAnnotationOpenPreservesMainPositionsAndOptions"])return;
                [r dismissViewControllerAnimated:NO completion:completion];
            };
#ifdef RB_IOS6
            // iOS 6 has no transition coordinator. A single main-loop turn
            // can still be inside the presentation, where dismiss is ignored.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,3*NSEC_PER_SEC/4),dispatch_get_main_queue(),^{
                [self afterPresentation:navigation perform:verifyAndDismiss];
            });
#else
            id<UIViewControllerTransitionCoordinator> transition=navigation.transitionCoordinator?:r.transitionCoordinator;
            if(!transition||![transition animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context){verifyAndDismiss();}])
                verifyAndDismiss();
#endif
        });
    });
}
- (void)tick:(NSTimer *)timer {
    if(self.done)return;
    UIViewController *r=self.reader;if(!r){[self finish:NO error:@"Reader released during UI test"];return;}
    if([NSProcessInfo processInfo].systemUptime-self.began>35){[self finish:NO error:@"Reader feature phase timed out"];return;}
    if([[r valueForKey:@"busy"] boolValue]||[[r valueForKey:@"typographyRendering"] boolValue])return;
#ifdef RB_IOS6
    // Wait until UIKit has presented the modal before inspecting its
    // contents or attempting a dismissal on the classic iPad.
    if(r.presentedViewController&&(r.presentedViewController.isBeingPresented||
       r.presentedViewController.isBeingDismissed||[NSProcessInfo processInfo].systemUptime-self.began<.65))return;
#endif
    RBPlaybackSession *playback=[r valueForKey:@"playback"];
    switch(self.step){
    case 0:{
        if([NSProcessInfo processInfo].systemUptime-self.began<0.8)return;
        if(!self.modeChecksDone){if(![self verifyReaderChrome]||![self verifyReadingModes])return;self.modeChecksDone=YES;}
        if(!self.plainWindowDone){if(![self verifyContinuousWindow:@"plainContinuous"])return;self.plainWindowDone=YES;}
        if(![self verifyPageEdges:@"defaultPagesKeepWholeGlyphsAndBlankMargins"])return;
        NSArray *previewArgs=RBValidationArguments();
        RBPageMap *previewMap=[r valueForKey:@"pageMap"];
        if([previewArgs containsObject:@"--observe-reader-ui=page-middle"]){[r showPage:previewMap.pages.count/2 persist:NO];if([self capture:@"page-middle"])return;}
        if([previewArgs containsObject:@"--observe-reader-ui=page-last"]){
            [r showPage:previewMap.pages.count-1 persist:NO];
#ifdef RB_IOS6
            if(![self verifyClassicLastPage:@"classicRapidLastPage"])return;
#endif
            if([self capture:@"page-last"])return;
        }
        if([self capture:@"page"])return;
        self.chapter=[r valueForKey:@"chapter"];self.options=[[r valueForKey:@"typographyOptions"] copy];
        NSArray *images=self.chapter[@"images"],*tables=self.chapter[@"tables"],*links=self.chapter[@"links"];
        BOOL imageMetadata=images.count==2;
        for(NSDictionary *image in images)imageMetadata=imageMetadata&&[image[@"alt"] length]>0&&[image[@"supported"] boolValue];
        for(NSDictionary *link in links){if([link[@"footnote"] boolValue])self.noteLink=link;else if([link[@"fragment"] isEqual:@"after-note"])self.localLink=link;}
        if(![self check:imageMetadata name:@"rasterAndSVGMetadata"])return;
        if(![self check:tables.count==1&&[tables[0][@"rows"] count]>=2 name:@"tableRowsAndHeaders"])return;
        NSString *inlineTable=RBAnnotationText(self.chapter);
        for(NSString *run in @[@"comparisonSetting",@"SettingSmall",@"screenLarge",@"textLine",@"lengthShort",@"ShortShorter",@"ShorterSpacing",@"SpacingComfortable",@"ComfortableAdjustable"])
            if([inlineTable containsString:run]){[self check:NO name:@"inlineTableCellBoundaries"];return;}
        if(![self check:[inlineTable containsString:@"Reading comparison"]&&[inlineTable containsString:@"Adjustable"] name:@"inlineTableCellBoundaries"])return;
        if(![self check:self.noteLink&&self.localLink name:@"footnoteAndLocalLinks"])return;
        if(![self check:[self.chapter[@"text"] length]>10000&&self.chapter[@"ranges"][@"paragraph-25"] name:@"longTextAndFragmentIndex"])return;
        [r rebuildPagesAtOffset:[self.chapter[@"ranges"][@"paragraph-25"] rangeValue].location];
        self.anchor=[r visibleTextAnchor];self.report[@"anchorBefore"]=@(self.anchor);
        id textView=[r valueForKey:@"reader"];
        NSArray *elements=[textView valueForKey:@"readingAccessibilityElements"];
        BOOL accessible=elements.count>0;
        for(id element in elements)accessible=accessible&&[element accessibilityLabel].length>0;
        if(![self check:accessible name:@"visibleParagraphAccessibility"])return;
        RBReadingStore *store=[r valueForKey:@"readingStore"];
        NSString *book=[r valueForKey:@"readingKey"],*chapterPath=[r valueForKey:@"chapterPath"],*selectable=RBAnnotationText(self.chapter);
        NSRange selected=[selectable rangeOfComposedCharacterSequencesForRange:NSMakeRange(self.anchor,MIN((NSUInteger)80,selectable.length-self.anchor))];
        RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
        NSDictionary *before=[positions.snapshot copy];NSArray *narrationLayers=[[r valueForKey:@"highlightLayers"] copy];
        BOOL added=[store addAnnotationForBook:book chapter:chapterPath text:selectable range:selected quote:[selectable substringWithRange:selected] note:@"Reader UI annotation 😀" error:nil];
        self.annotation=[[store annotationsForBook:book error:nil] firstObject];
        NSUInteger layers=[[r valueForKey:@"annotationLayers"] count];
        if(![self check:added&&self.annotation&&layers>0&&layers<=RBAnnotationLayerLimit name:@"persistentHighlightAppearsOnReadingSurface"])return;
        if(![self check:[positions.snapshot isEqual:before]&&[[r valueForKey:@"highlightLayers"] isEqual:narrationLayers] name:@"annotationAddKeepsReadingListeningAndNarration"])return;
        NSMutableDictionary *options=[self.options mutableCopy];options[@"fontSize"]=@30;options[@"fontFamily"]=@"Helvetica";options[@"lineHeightMultiple"]=@1.6;
        [r applyTypographyOptions:options];[self advance];break;
    }
    case 1:{
        NSDictionary *updated=[r valueForKey:@"chapter"];
        NSAttributedString *text=updated[@"text"];
        __block BOOL largeFont=NO;
        [text enumerateAttribute:NSFontAttributeName inRange:NSMakeRange(0,text.length) options:0 usingBlock:^(id value,NSRange range,BOOL *stop){
            if([value isKindOfClass:[UIFont class]]&&[(UIFont *)value pointSize]>=29&&[[(UIFont *)value familyName] rangeOfString:@"Helvetica"].location!=NSNotFound){largeFont=YES;*stop=YES;}
        }];
        if(![self check:largeFont name:@"fontFamilyAndSizeApplied"])return;
        if(![self check:[self pageContains:self.anchor] name:@"typographyPreservesReadingAnchor"])return;
        self.report[@"anchorAfterTypography"]=@([r visibleTextAnchor]);
        NSString *old=[self.chapter[@"text"] string],*new=[updated[@"text"] string];
        if(![self check:[old isEqual:new] name:@"typographyPreservesText"])return;
        CGRect savedBounds=r.view.bounds;
        // The first glyph of a reflowed page is not necessarily the saved
        // text anchor. Check the original anchor and the visible page at
        // each size; do not allow accumulating page-start drift.
        NSUInteger before=self.anchor;
        if(![self check:[[r valueForKey:@"preservesReflowAnchor"] boolValue]&&[[r valueForKey:@"reflowAnchor"] unsignedIntegerValue]==before name:@"exactReflowAnchorRetained"])return;
        r.view.bounds=(CGRect){savedBounds.origin,CGSizeMake(768,1024)};[r viewDidLayoutSubviews];
        NSUInteger portraitPages=[[[r valueForKey:@"pageMap"] pages] count];
        BOOL portrait=[self pageContains:before]&&[[r valueForKey:@"reflowAnchor"] unsignedIntegerValue]==before;
        r.view.bounds=(CGRect){savedBounds.origin,CGSizeMake(1024,768)};[r viewDidLayoutSubviews];
        NSUInteger landscapePages=[[[r valueForKey:@"pageMap"] pages] count];
        BOOL landscape=[self pageContains:before]&&[[r valueForKey:@"reflowAnchor"] unsignedIntegerValue]==before;
        r.view.bounds=savedBounds;[r viewDidLayoutSubviews];
        BOOL restored=[self pageContains:before]&&[[r valueForKey:@"reflowAnchor"] unsignedIntegerValue]==before;
        self.report[@"portraitPageCount"]=@(portraitPages);self.report[@"landscapePageCount"]=@(landscapePages);
        if(![self check:landscape&&portrait&&restored&&landscapePages>0&&portraitPages>0 name:@"viewportReflowPreservesAnchor"])return;
        if(![self verifyPageEdges:@"largeTypeReflowKeepsWholeGlyphsAndBlankMargins"])return;
        if(![self check:[[r valueForKey:@"annotationLayers"] count]>0&&[[r valueForKey:@"annotationLayers"] count]<=RBAnnotationLayerLimit name:@"persistentHighlightSurvivesAppearanceAndRotation"])return;
        [r showSelectableText];[self advance];break;
    }
    case 2:{
        RBAccessibleTextView *text=[r valueForKey:@"reader"];
        NSString *logical=RBAnnotationText([r valueForKey:@"chapter"]);
        if(![self check:!r.presentedViewController&&text.selectedRange.length&&text.selectedText.length&&[text.selectionText isEqual:logical] name:@"nativeSelectableText"])return;
        if(![self check:[text.selectedText isEqual:[logical substringWithRange:text.selectedRange]]&&
            [text canPerformAction:@selector(copy:) withSender:nil]&&[text canPerformAction:@selector(rbDefine:) withSender:nil]&&
            [text canPerformAction:@selector(rbHighlight:) withSender:nil] name:@"nativeTextSelectionRange"])return;
        if(![self check:[text valueForKey:@"selectionLayer"]&&[text valueForKey:@"leadingHandle"]&&[text valueForKey:@"trailingHandle"]&&text.isFirstResponder name:@"inlineSelectionHandlesAndEditingMenu"])return;
        if([self capture:@"selection"])return;[text clearSelection];
        NSDictionary *controls=RBValidatePlaybackControls();
        self.report[@"nativeTapGeometry"]=controls[@"checks"];
        if(controls[@"followTitleDetails"])self.report[@"followTitleDetails"]=controls[@"followTitleDetails"];
        if(![self check:[controls[@"ok"] boolValue] name:@"safeGlyphHitTestingRegression"])return;
        CGPoint first=CGPointZero,last=CGPointZero;NSUInteger firstIndex=NSNotFound,lastIndex=NSNotFound;
        NSRange scope=text.selectionScope;
        NSCharacterSet *letters=[NSCharacterSet letterCharacterSet];
        for(NSUInteger i=scope.location;i<NSMaxRange(scope)&&i-scope.location<360;i++){
            if(![letters characterIsMember:[logical characterAtIndex:i]])continue;
            CGPoint point;
            if(!RBVisibleGlyphPoint(text,i,&point))continue;
            NSUInteger hit=[text narrationTextIndexAtPoint:point];
            if(hit==NSNotFound||hit>=logical.length||![letters characterIsMember:[logical characterAtIndex:hit]])continue;
            if(firstIndex==NSNotFound){firstIndex=hit;first=point;}
            else if(hit>firstIndex+12){lastIndex=hit;last=point;break;}
        }
        if(![self check:firstIndex!=NSNotFound&&lastIndex!=NSNotFound name:@"inlineRealPublicationGlyphHit"])return;
        RBSelectionFixtureGesture *gesture=[RBSelectionFixtureGesture new];gesture.testPoint=first;gesture.testState=UIGestureRecognizerStateBegan;
        [r selectPassage:gesture];
        NSRange word=text.selectedRange;
        if(![self check:word.length&&NSLocationInRange(firstIndex,word)&&!r.presentedViewController name:@"inlineLongPressSelectsOnRenderedPage"])return;
        gesture.testPoint=last;gesture.testState=UIGestureRecognizerStateChanged;[r selectPassage:gesture];
        gesture.testState=UIGestureRecognizerStateEnded;[r selectPassage:gesture];
        if(![self check:text.selectedRange.length>word.length&&NSLocationInRange(lastIndex,text.selectedRange)&&!r.presentedViewController name:@"inlineDragExtendsSelection"])return;
        UIPasteboard *test=[UIPasteboard pasteboardWithName:@"local.dev.minstreltext.validation.selection" create:YES];
        BOOL copied=[text copySelectionToPasteboard:test]&&[test.string isEqual:text.selectedText];
        [UIPasteboard removePasteboardWithName:@"local.dev.minstreltext.validation.selection"];
        if(![self check:copied name:@"inlineCopyExactText"])return;
        [text clearSelection];[text selectWordAtPoint:first];
        __block NSString *defined=nil;void(^original)(NSString *)=text.defineText;text.defineText=^(NSString *term){defined=term;};
        NSString *expected=RBLookupTerm(logical,text.selectedRange);[text rbDefine:nil];text.defineText=original;
        if(![self check:expected.length&&[defined isEqual:expected]&&!text.selectedRange.length&&!r.presentedViewController name:@"inlineDefineDispatchesSelectedTerm"])return;
        [text selectWordAtPoint:first];NSRange highlight=text.selectedRange;NSString *quote=text.selectedText;
        RBReadingStore *store=[r valueForKey:@"readingStore"];NSString *key=[r valueForKey:@"readingKey"];
        NSArray *before=[store annotationsForBook:key error:nil];
        [text rbHighlight:nil];
        NSArray *after=[store annotationsForBook:key error:nil];
        NSDictionary *added=nil;for(NSDictionary *record in after)if(![before containsObject:record]&&
            [record[@"quote"] isEqual:quote]&&NSEqualRanges(RBStoredAnnotationRange(record),highlight)){added=record;break;}
        BOOL highlighted=added&&after.count==before.count+1&&[[r valueForKey:@"annotationLayers"] count]>0;
        if(added)[store changeAnnotation:added[@"id"] book:key note:nil error:nil];
        if(![self check:highlighted&&!r.presentedViewController name:@"inlineHighlightPersistsWithoutPopup"])return;
        [text selectWordAtPoint:first];NSRange originalRange=text.selectedRange;NSString *originalQuote=text.selectedText;
        [r rebuildPagesAtOffset:[r visibleTextAnchor]];
        if(![self check:originalRange.length&&NSEqualRanges(originalRange,text.selectedRange)&&
             [originalQuote isEqual:text.selectedText]&&[text valueForKey:@"selectionLayer"] name:@"verifiedSelectionSurvivesReflow"])return;
        [text clearSelection];
        BOOL altered=[text restoreSelectionAfterReflow:originalRange quote:[originalQuote stringByAppendingString:@"!"]];
        if(![self check:!altered&&!text.selectedRange.length&&![text valueForKey:@"selectionLayer"] name:@"changedSelectionClearedOnReflow"])return;
        self.report[@"selectionImplementation"]=@"CoreText page, in-place range and handles; no duplicated reader";
        [self advance];break;
    }
    case 3:{
        RBReadingStore *store=[r valueForKey:@"readingStore"];
        RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
        NSDictionary *before=[positions.snapshot copy];
        BOOL deleted=[store changeAnnotation:self.annotation[@"id"] book:[r valueForKey:@"readingKey"] note:nil error:nil];
        if(![self check:deleted&&[[r valueForKey:@"annotationLayers"] count]==0&&[positions.snapshot isEqual:before] name:@"annotationDeleteRefreshesWithoutMovingPositions"])return;
        self.anchor=[r visibleTextAnchor];[r openReaderLink:self.noteLink];[self advance];break;
    }
    case 4:{
        if(!r.presentedViewController)return;
        UITextView *text=FindView([self modalView],[UITextView class]);
        if(!text)return;
        if(![self check:[text.text rangeOfString:@"without losing the reading position"].location!=NSNotFound name:@"nativeFootnoteText"])return;
        if(![self check:[r visibleTextAnchor]==self.anchor name:@"footnoteKeepsReadingPosition"])return;
        if([self capture:@"footnote"])return;[self dismiss];break;
    }
    case 5:
        [r showReaderImage:self.chapter[@"images"][1]];[self advance];break;
    case 6:{
        if(!r.presentedViewController)return;
        UIImageView *image=FindView([self modalView],[UIImageView class]);
        if(![self check:image.image&&image.image.size.width>0&&image.image.size.height>0 name:@"nativeSVGImageDetail"])return;
        self.report[@"imagePixels"]=@[@(image.image.size.width),@(image.image.size.height)];
        BOOL pixels=fabs(image.image.size.width/image.image.size.height-2.5)<0.02&&ImageColorMatches(image.image,110.0/600,0.5,239,143,36)&&ImageColorMatches(image.image,320.0/600,0.5,36,111,179)&&ImageColorMatches(image.image,10.0/600,10.0/240,255,255,255);
        if(![self check:pixels name:@"SVGGeometryAndColorPixels"])return;
        if([self capture:@"image"])return;[self dismiss];break;
    }
    case 7:
        [r showReaderTable:self.chapter[@"tables"][0]];[self advance];break;
    case 8:{
        if(!r.presentedViewController)return;
        UIView *modal=[self modalView];NSMutableArray *labels=[NSMutableArray array];CollectLabels(modal,labels);
        NSString *text=[labels componentsJoinedByString:@" "];
        if(![self check:[text rangeOfString:@"Shorter"].location!=NSNotFound&&[text rangeOfString:@"Spacing"].location!=NSNotFound name:@"nativeTableContent"])return;
        UINavigationController *nav=[r.presentedViewController isKindOfClass:[UINavigationController class]]?(UINavigationController *)r.presentedViewController:nil;
        RBReaderTableController *tableController=[nav.topViewController isKindOfClass:[RBReaderTableController class]]?(RBReaderTableController *)nav.topViewController:nil;
        UITableView *table=FindView(modal,[UITableView class]);[table layoutIfNeeded];
        Class cardClass=NSClassFromString(@"RBTableFieldCard");BOOL cards=tableController&&table&&[table numberOfRowsInSection:0]==2&&cardClass!=Nil;
        NSMutableArray *rowDetails=[NSMutableArray array];
        for(NSUInteger rowIndex=0;rowIndex<2&&cards;rowIndex++){
            NSIndexPath *index=[NSIndexPath indexPathForRow:(NSInteger)rowIndex inSection:0];
            CGFloat height=[tableController tableView:table heightForRowAtIndexPath:index];
            UITableViewCell *cell=[tableController tableView:table cellForRowAtIndexPath:index];
            cell.frame=CGRectMake(20,0,MAX(1,table.bounds.size.width-40),height);
            [cell setNeedsLayout];[cell layoutIfNeeded];
            NSMutableArray *fieldCards=[NSMutableArray array];
            for(UIView *view in cell.contentView.subviews)if([view isKindOfClass:cardClass])[fieldCards addObject:view];
            BOOL row=fieldCards.count==3&&cell.accessibilityLabel.length>0&&cell.bounds.size.height>=100;
            for(NSUInteger i=0;i<fieldCards.count;i++){
                UIView *card=fieldCards[i];
                row=row&&CGRectContainsRect(cell.contentView.bounds,card.frame)&&card.frame.size.width>=80&&card.frame.size.height>=44;
                for(NSUInteger j=i+1;j<fieldCards.count;j++)row=row&&!CGRectIntersectsRect(card.frame,[fieldCards[j] frame]);
                NSMutableArray *cardLabels=[NSMutableArray array];CollectLabelViews(card,cardLabels);
                for(UILabel *label in cardLabels){
                    CGSize measured=[label sizeThatFits:CGSizeMake(label.bounds.size.width,CGFLOAT_MAX)];
                    row=row&&label.bounds.size.width>0&&measured.height<=label.bounds.size.height+1;
                }
            }
            NSString *expected=rowIndex==0?@"Setting: Line length":@"Setting: Spacing";
            NSString *expectedValue=rowIndex==0?@"Large text: Shorter":@"Large text: Adjustable";
            row=row&&[cell.accessibilityLabel rangeOfString:expected].location!=NSNotFound&&
                [cell.accessibilityLabel rangeOfString:expectedValue].location!=NSNotFound;
            cards=cards&&row;[rowDetails addObject:@{@"label":cell.accessibilityLabel?:@"",@"cardCount":@(fieldCards.count),@"height":@(cell.bounds.size.height),@"fits":@(row)}];
        }
        self.report[@"nativeTableCardRows"]=rowDetails;
        if(![self check:cards name:@"nativeTableCardsWrapAndExposeAccessibleColumnValues"])return;
        if([self capture:@"table"])return;[self dismiss];break;
    }
    case 9:
        [r showTypography];[self advance];break;
    case 10:{
        if(!r.presentedViewController)return;
        UIView *view=[self modalView];
        BOOL controls=FindView(view,[UISlider class])||FindView(view,[UIStepper class])||FindView(view,[UITableView class]);
        if(![self check:controls name:@"typographyControlsAvailable"])return;
        if([self capture:@"appearance"])return;[self dismiss];break;
    }
    case 11:
        [r openReaderLink:self.localLink];[self advance];break;
    case 12:{
        if(self.readableLimitCheckStarted)return;
        if(![[r valueForKey:@"chapterPath"] isEqual:@"Book/notes.xhtml"])return;
        NSDictionary *chapter=[r valueForKey:@"chapter"];
        NSValue *range=chapter[@"ranges"][@"after-note"];
        if(![self check:range&&[self pageContains:range.rangeValue.location] name:@"crossChapterFragmentNavigation"])return;
        RBTextAudit *publication=[r valueForKey:@"publication"];
        dispatch_queue_t work=[r work];
        if(![self check:publication!=nil&&work!=nil name:@"readableLimitWorkerAvailable"])return;
        self.readableLimitCheckStarted=YES;self.began=[NSProcessInfo processInfo].systemUptime;
        // Exercise the public publication operations on their owning serial
        // worker. The visible reader section is not replaced by this render.
        dispatch_async(work,^{
            @autoreleasepool {
                NSError *largeError=nil,*ordinaryError=nil,*tableError=nil;
                NSDictionary *large=[publication footnoteForChapter:@"Book/notes.xhtml" fragment:@"overflow-note" error:&largeError];
                NSDictionary *ordinary=[publication footnoteForChapter:@"Book/notes.xhtml" fragment:@"normal-note" error:&ordinaryError];
                NSDictionary *limits=[publication renderChapter:@"Book/limits.xhtml" error:&tableError];
                NSArray *tables=limits[@"tables"];
                BOOL rejected=large==nil&&largeError!=nil&&[largeError.localizedDescription rangeOfString:@"too long"].location!=NSNotFound;
                NSString *ordinaryText=ordinary[@"text"];
                BOOL complete=ordinary!=nil&&ordinaryError==nil&&ordinaryText.length>0&&
                    [ordinaryText rangeOfString:@"VISIBLE PREFIX"].location!=NSNotFound&&
                    [ordinaryText rangeOfString:@"REQUIRED NOTE TAIL"].location!=NSNotFound;
                BOOL cell=limits!=nil&&tableError==nil&&tables.count==2&&[tables[0][@"truncated"] boolValue];
                BOOL caption=limits!=nil&&tableError==nil&&tables.count==2&&[tables[1][@"truncated"] boolValue];
                NSArray *rows=tables.count==2?tables[0][@"rows"]:@[];
                NSArray *first=rows.count?rows[0]:@[];
                BOOL normalCell=first.count==2&&[first[0] isEqual:@"Normal row"]&&[first[1] isEqual:@"Preserved value"];
                NSString *annotationText=RBAnnotationText(limits);
                NSRange annotationRange=annotationText.length?[annotationText rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,MIN((NSUInteger)24,annotationText.length))]:NSMakeRange(0,0);
                NSDictionary *annotationRecord=annotationText.length?@{@"chapter":@"Book/limits.xhtml",@"start":@(annotationRange.location),@"span":@(annotationRange.length),@"quote":[annotationText substringWithRange:annotationRange],@"fingerprint":RBAnnotationFingerprint(annotationText)}:nil;
                NSString *rendered=[limits[@"text"] string];
                NSArray *hits=RBFindMatches(rendered,@"cafe needle",100,nil);
                BOOL exact=hits.count==2 && RBVerifyFindHit(rendered,hits[1]) &&
                    [hits[1][@"range"] rangeValue].location>=NSMaxRange([hits[0][@"range"] rangeValue]) &&
                    [[[rendered substringWithRange:[hits[1][@"range"] rangeValue]] precomposedStringWithCanonicalMapping] isEqual:@"Café needle"] &&
                    !RBVerifyFindHit([rendered stringByAppendingString:@"!"],hits[1]);
                NSOperation *cancelled=[NSOperation new];[cancelled cancel];
                NSDictionary *checks=@{@"renderedFindExactRepeatedRange":@(exact),
                    @"renderedFindRowLimit":@(RBFindMatches(rendered,@"cafe needle",1,nil).count==1),
                    @"renderedFindCancellation":@(RBFindMatches(rendered,@"cafe needle",100,cancelled).count==0),
                    @"whitespaceHeavyFootnoteRejected":@(rejected),
                    @"ordinaryFootnoteTailRetained":@(complete),@"oversizedTableCellMarked":@(cell),
                    @"oversizedTableCaptionMarked":@(caption),@"ordinaryTableRowRetained":@(normalCell),
                    @"largeFootnoteError":largeError.localizedDescription?:@"",
                    @"tableError":tableError.localizedDescription?:@"",
                    @"ordinaryNoteCharacters":@(ordinaryText.length),@"tableCount":@(tables.count)};
                dispatch_async(dispatch_get_main_queue(),^{
                    if(self.done)return;
                    if(![self check:[r valueForKey:@"publication"]==publication name:@"readableLimitPublicationUnchanged"])return;
                    self.report[@"readableLimitDetails"]=checks;
                    for(NSString *name in @[@"renderedFindExactRepeatedRange",@"renderedFindRowLimit",@"renderedFindCancellation",
                        @"whitespaceHeavyFootnoteRejected",@"ordinaryFootnoteTailRetained",
                        @"oversizedTableCellMarked",@"oversizedTableCaptionMarked",@"ordinaryTableRowRetained"])
                        if(![self check:[checks[name] boolValue] name:name])return;
                    if(![self check:annotationRecord!=nil name:@"annotationIntentFixtureAvailable"])return;
                    [self verifyAnnotationIntent:annotationRecord index:0 completion:^{
                        NSString *documents=[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject];
                        [r openPublication:[documents stringByAppendingPathComponent:@"Minstrel-timed-plain-fixture.epub"]];
                        [self advance];
                    }];
                });
            }
        });
        break;
    }
    case 13:{
        if(playback.state!=RBPlaybackPaused)return;
        NSDictionary *chapter=[r valueForKey:@"chapter"];
        if(!self.timedWindowDone){if(![self verifyContinuousWindow:@"timedContinuous"])return;self.timedWindowDone=YES;chapter=[r valueForKey:@"chapter"];}
        if(![self check:[chapter[@"cues"] count]==1 name:@"timedToTextFixtureReady"])return;
        if(![self verifyReaderChrome])return;
        RBReadingPositionCoordinator *captionPositions=[r valueForKey:@"positionCoordinator"];
        NSDictionary *captionBefore=[captionPositions.snapshot copy];double captionTime=playback.chapterTime;
        NSUInteger readingAnchor=[r visibleTextAnchor];NSString *readingChapter=[r valueForKey:@"chapterPath"];
        [r tapPassage:[RBTapFixtureGesture new]];
        if(![self check:playback.state==RBPlaybackPaused&&fabs(playback.chapterTime-captionTime)<.05&&[captionPositions.snapshot isEqual:captionBefore]&&!r.presentedViewController name:@"ordinaryTapDoesNotSeekPlayOrOpenPopup"])return;
        RBPlaybackControls *dock=[r valueForKey:@"playbackControls"];
        UIView *pageView=[r valueForKey:@"reader"];
        [r.view layoutIfNeeded];[dock layoutIfNeeded];
        NSUInteger dockAnchor=[[r valueForKey:@"preservesReflowAnchor"] boolValue]?[[r valueForKey:@"reflowAnchor"] unsignedIntegerValue]:[r visibleTextAnchor];
        CGFloat pageHeight=pageView.bounds.size.height;
        NSArray *arguments=RBValidationArguments();
        BOOL nightPreview=[arguments containsObject:@"--observe-reader-ui=night-dock"]||[arguments containsObject:@"--observe-reader-ui=night-dock-compact"]||[arguments containsObject:@"--observe-reader-ui=night-dock-expanded"];
        if(nightPreview){
            NSMutableDictionary *night=[[r valueForKey:@"typographyOptions"] mutableCopy];night[@"theme"]=@"night";
            if(![[[r valueForKey:@"typographyOptions"] objectForKey:@"theme"] isEqual:@"night"]){[r applyTypographyOptions:night];return;}
            [r.view layoutIfNeeded];[dock layoutIfNeeded];if([self capture:@"night-dock"])return;
        }
        if(([arguments containsObject:@"--observe-reader-ui=dock"]||[arguments containsObject:@"--observe-reader-ui=dock-compact"]||[arguments containsObject:@"--observe-reader-ui=dock-expanded"])&&[self capture:@"dock"])return;
        BOOL fixedLayout=fabs(dock.bounds.size.height-[RBPlaybackControls heightForWidth:r.view.bounds.size.width])<.5&&
            !dock.sleepButton.hidden&&!dock.followButton.hidden&&dock.sleepButton.bounds.size.width>=44&&dock.followButton.bounds.size.width>=44&&
            dock.accessibilityElements.count==7&&dock.followButton.selected==captionPositions.followsPlayback;
        BOOL noLegacyActions=YES;
        for(id element in dock.accessibilityElements){NSString *label=[element accessibilityLabel]?:@"";if([label isEqual:@"Reading place"]||[label isEqual:@"Resume audio"]||[label rangeOfString:@"more playback controls" options:NSCaseInsensitiveSearch].location!=NSNotFound)noLegacyActions=NO;}
        BOOL stable=[self pageContains:dockAnchor]&&fabs(pageHeight-pageView.bounds.size.height)<.5&&[captionPositions.snapshot isEqual:captionBefore]&&playback.state==RBPlaybackPaused&&fabs(playback.chapterTime-captionTime)<.05;
        self.report[@"dockSimplification"] = @{@"height":@(dock.bounds.size.height),@"expectedHeight":@([RBPlaybackControls heightForWidth:r.view.bounds.size.width]),@"pageHeight":@(pageHeight),@"semanticAnchor":@(dockAnchor),@"fixedLayoutOK":@(fixedLayout),@"noLegacyActions":@(noLegacyActions),@"stableReaderAndPositions":@(stable)};
        if(![self check:fixedLayout&&noLegacyActions name:@"simplifiedDockKeepsSleepAndFollowVisibleWithoutDrawer"])return;
        if(![self check:stable name:@"simplifiedDockPreservesPausedReaderAndListeningAnchors"])return;
        readingAnchor=[r visibleTextAnchor];
        [r setCaptionsEnabled:YES];[r.view layoutIfNeeded];[r updateCaptions];
        RBCaptionsView *captions=[r valueForKey:@"captionsView"];self.captionExpected=chapter[@"logicalTextByFragment"][@"spoken"];
        if(![self check:self.captionExpected.length&&[captions.captionText isEqual:self.captionExpected]&&!captions.hidden&&[[r valueForKey:@"reader"] isHidden]&&[[r valueForKey:@"highlightLayers"] count]==0 name:@"captionsShowVerifiedNarrationWithoutPageHighlight"])return;
        if(![self check:[captionPositions.snapshot isEqual:captionBefore]&&playback.state==RBPlaybackPaused&&fabs(playback.chapterTime-captionTime)<.05&&[r visibleTextAnchor]==readingAnchor name:@"captionsToggleDoesNotSeekPlayOrWritePositions"])return;
        if([self capture:@"captions"])return;
        [r setCaptionsEnabled:NO];[r.view layoutIfNeeded];
        if(![self check:captions.hidden&&![[r valueForKey:@"reader"] isHidden]&&[[r valueForKey:@"chapterPath"] isEqual:readingChapter]&&[r visibleTextAnchor]==readingAnchor&&[captionPositions.snapshot isEqual:captionBefore] name:@"captionsExitRestoresUnchangedBookPage"])return;
        NSString *text=[chapter[@"text"] string];
        NSRange spoken=[chapter[@"ranges"][@"spoken"] rangeValue];
        if(![self check:spoken.length>10 name:@"bookmarkTimedFixtureRange"])return;
        NSUInteger anchor=spoken.location+10;
        NSString *chapterPath=[r valueForKey:@"chapterPath"];
        NSDictionary *locator=RBSTLocatorForReading(chapterPath,chapter,anchor);
        NSDictionary *preview=RBSTResolveLocator(locator,chapterPath,chapter);
        if(![self check:[preview[@"fragment"] isEqual:@"spoken"]&&[preview[@"textAnchor"] unsignedIntegerValue]==spoken.location&&[preview[@"cue"] isEqual:@0] name:@"storytellerActualRenderedSentenceLocator"])return;
        RBAccessibleTextView *selectableView=[r valueForKey:@"reader"];
        NSRange listenWord=[text rangeOfString:@"timed" options:0 range:spoken];
        BOOL selected=listenWord.location!=NSNotFound&&[selectableView selectWordAtIndex:listenWord.location]&&[selectableView.selectedText isEqual:@"timed"];
        if(![self check:selected name:@"explicitListenHasVerifiedSelectedWord"])return;
        NSUInteger selectedStart=selectableView.selectedRange.location;
        __block NSUInteger listened=NSNotFound;void(^listenAction)(NSUInteger)=selectableView.listenFromText;
        selectableView.listenFromText=^(NSUInteger index){listened=index;};
        BOOL offered=[selectableView canPerformAction:@selector(rbListen:) withSender:nil];[selectableView rbListen:nil];selectableView.listenFromText=listenAction;

        if(![self check:offered&&listened==selectedStart&&!selectableView.selectedRange.length&&playback.state==RBPlaybackPaused&&!r.presentedViewController name:@"explicitListenMenuDispatchesSelectedVerifiedPassage"])return;

        NSRange excerpt=[text rangeOfComposedCharacterSequencesForRange:NSMakeRange(anchor,MIN((NSUInteger)80,text.length-anchor))];
        self.bookmark=@{@"chapter":[r valueForKey:@"chapterPath"],@"textAnchor":@(anchor),@"excerpt":[text substringWithRange:excerpt]};
        RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
        NSUInteger annotationIntent=[[r valueForKey:@"annotationRequestGeneration"] unsignedIntegerValue];
        [r recordListeningPosition];
        if(![self check:[[r valueForKey:@"annotationRequestGeneration"] unsignedIntegerValue]==annotationIntent name:@"listeningPositionRecordingKeepsAnnotationIntent"])return;
        [r savePosition];self.bookmarkListening=[positions.listeningPosition copy];
        positions.followsPlayback=YES;
        [r jumpToBookmark:self.bookmark];
        if(![self check:[self bookmarkLocationRetained] name:@"sameChapterBookmarkPersistsExactAnchor"])return;
        if(![self check:[positions.listeningPosition isEqual:self.bookmarkListening]&&playback.state==RBPlaybackPaused name:@"sameChapterBookmarkPreservesListening"])return;
        [r nextPage];[self advance];break;
    }
    case 14:{
        if([[r valueForKey:@"chapterIndex"] integerValue]!=1)return;
        if(![self check:[[r valueForKey:@"previousPageButton"] isEnabled] name:@"pageArrowsNavigateAcrossSectionBoundaries"])return;
        RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
        if(!self.captionCrossSnapshot){
            self.captionCrossSnapshot=[positions.snapshot copy];
            [r setValue:nil forKey:@"captionsChapterPath"];[r setValue:nil forKey:@"captionsTexts"];
            [r setCaptionsEnabled:YES];return;
        }
        RBCaptionsView *captions=[r valueForKey:@"captionsView"];
        if(captions.displayingMessage)return;
        if(![self check:[captions.captionText isEqual:self.captionExpected]&&[[r valueForKey:@"chapterIndex"] integerValue]==1&&[positions.snapshot isEqual:self.captionCrossSnapshot]&&playback.state==RBPlaybackPaused name:@"captionsRenderListeningChapterWithoutReplacingReadingChapter"])return;
        [r setCaptionsEnabled:NO];self.captionCrossSnapshot=nil;
        // Force paused follow mode without revealing the listening section.
        // A bookmark must disable that mode before it applies cue highlighting.
        positions.followsPlayback=YES;
        [r jumpToBookmark:self.bookmark];[self advance];break;
    }
    case 15:{
        if([[r valueForKey:@"chapterIndex"] integerValue]!=0)return;
        RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
        if(![self check:[self bookmarkLocationRetained] name:@"crossChapterBookmarkRetainsExactAnchor"])return;
        if(![self check:[positions.listeningPosition isEqual:self.bookmarkListening]&&playback.state==RBPlaybackPaused name:@"crossChapterBookmarkPreservesListening"])return;
        positions.followsPlayback=YES;[r savePosition];self.bookmarkRejectedSnapshot=[positions.snapshot copy];
        [r jumpToBookmark:@{@"chapter":@"Book/notes.xhtml",@"textAnchor":@0,@"excerpt":@"This excerpt is deliberately absent from the fixture."}];
        [self advance];break;
    }
    case 16:{
        RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
        BOOL unchanged=[positions.snapshot isEqual:self.bookmarkRejectedSnapshot]&&
            [[r valueForKey:@"chapterPath"] isEqual:self.bookmark[@"chapter"]]&&
            [[r valueForKey:@"preservesReflowAnchor"] boolValue]&&
            [[r valueForKey:@"reflowAnchor"] unsignedIntegerValue]==[self.bookmark[@"textAnchor"] unsignedIntegerValue];
        if(![self check:unchanged name:@"rejectedBookmarkPreservesReadingAndFollow"])return;
        if(![self check:[positions.listeningPosition isEqual:self.bookmarkListening]&&playback.state==RBPlaybackPaused name:@"rejectedBookmarkPreservesListening"])return;
        [playback play];[self advance];break;
    }
    case 17:{
        if(self.syncPreparing||[[r valueForKey:@"chapterIndex"] integerValue]!=1)return;
        RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
        BOOL ok=playback.state==RBPlaybackIdle&&[[[r valueForKey:@"chapter"] objectForKey:@"cues"] count]==0;
        ok=ok&&!positions.followsPlayback&&[positions.resumeMode isEqual:@"reading"]&&[positions.readingPosition[@"chapter"] isEqual:[r valueForKey:@"chapterPath"]];
        if(![self check:positions.listeningPosition!=nil name:@"timedToUntimedRetainsListeningResume"])return;
        if(![self check:ok name:@"naturalTimedToUntimedTransition"])return;
        RBTextAudit *publication=[r valueForKey:@"publication"];
        NSString *path=publication.bookPath;
        NSDictionary *binding=@{@"origin":@"https://sync-reader-fixture.invalid",
            @"userID":@"11111111-1111-4111-8111-111111111111",@"bookUUID":@"22222222-2222-4222-8222-222222222222",
            @"formatUUID":@"33333333-3333-4333-8333-333333333333",@"format":@"readaloud",
            @"fingerprint":@"f:15479:1796817600",@"etag":@"\"0123456789abcdef0123456789abcdef\"",
            @"sha256":@"bd91e78b36f5bd81bbcb11ec6e6f716b52899a83bf1f9b157d4f25a5e97b1eb0"};
        self.syncBinding=binding;self.syncBindingFilename=path.lastPathComponent;
        if(![self check:RBSTSaveAcquiredBinding(RBSTBindingDirectory(),self.syncBindingFilename,binding) name:@"syncReaderSyntheticEditionBinding"])return;
        self.syncOriginal=positions.snapshot;
        NSDictionary *options=[[r valueForKey:@"typographyOptions"] copy];
        self.syncPreparing=YES;self.began=[NSProcessInfo processInfo].systemUptime;
        dispatch_async([r work],^{@autoreleasepool{
            publication.renderOptions=options;
            RBStorytellerEdition *proof=[RBStorytellerEdition verifyLocalPath:path metadata:binding cancelled:nil];
            NSError *error=nil;NSDictionary *rendered=[publication renderChapter:@"Book/reader.xhtml" error:&error];
            NSValue *range=rendered[@"ranges"][@"spoken"];
            NSDictionary *locator=range?RBSTLocatorForReading(@"Book/reader.xhtml",rendered,range.rangeValue.location):nil;
            NSDictionary *remote=locator?@{@"userId":binding[@"userID"],@"bookUuid":binding[@"bookUUID"],
                @"timestamp":@1796817600123LL,@"locator":locator}:nil;
            NSDictionary *result=proof&&remote?@{@"status":@"remote",@"remote":remote,@"edition":proof,@"metadata":binding}:nil;
            dispatch_async(dispatch_get_main_queue(),^{
                if(self.done)return;
                self.syncPreparing=NO;
                if(![self check:result!=nil name:@"syncReaderVerifiedSyntheticRemoteSentence"])return;
                self.syncResult=result;
                [r showMore];[self advance];
            });
        }});
        break;
    }
    case 18:{
        UINavigationController *nav=[r.presentedViewController isKindOfClass:[UINavigationController class]]?(UINavigationController *)r.presentedViewController:nil;
        if(!nav||nav.isBeingPresented)return;
        NSArray *entries=[nav.topViewController valueForKey:@"filtered"];
        BOOL visible=NO;for(NSDictionary *entry in entries)if([entry[@"storyteller"] boolValue])visible=YES;
        if(![self check:visible name:@"syncReaderMoreExposesBoundEdition"])return;
        if(![self check:RBSelectStorytellerContentsEntry(r) name:@"syncReaderMoreSelectionOpensController"])return;
        [self advance];break;
    }
    case 19:{
        RBStorytellerReaderController *sync=RBStorytellerTopController(r);
        if(!sync||sync.navigationController.isBeingPresented)return;
        if(![self check:RBStorytellerRow(sync,@"login")&&!RBStorytellerRow(sync,@"pull")&&!RBStorytellerRow(sync,@"reading") name:@"syncReaderRequiresVerifiedAccount"])return;
        [sync done];[self advance];break;
    }
    case 20:{
        if(r.presentedViewController)return;
        NSURL *origin=RBStorytellerOrigin(self.syncBinding[@"origin"]);
        self.syncAccount=[[RBStorytellerSession alloc] initWithOrigin:origin token:@"offline-reader-fixture-token"
            identity:@{@"id":self.syncBinding[@"userID"],@"username":@"Fixture"}];
        if(![self check:self.syncAccount.isValid name:@"syncReaderSyntheticAccountFixture"])return;
        [r replaceStorytellerSession:self.syncAccount];[r showMore];[self advance];break;
    }
    case 21:{
        UINavigationController *nav=[r.presentedViewController isKindOfClass:[UINavigationController class]]?(UINavigationController *)r.presentedViewController:nil;
        if(!nav||nav.isBeingPresented)return;
        if(![self check:RBSelectStorytellerContentsEntry(r) name:@"syncReaderAuthenticatedMoreSelection"])return;
        [self advance];break;
    }
    case 22:{
        RBStorytellerReaderController *sync=RBStorytellerTopController(r);
        if(!sync||sync.navigationController.isBeingPresented)return;
        BOOL actions=RBStorytellerRow(sync,@"pull")&&RBStorytellerRow(sync,@"reading")&&
            RBStorytellerRow(sync,@"listening")&&RBStorytellerRow(sync,@"logout");
        if(![self check:actions name:@"syncReaderAuthenticatedActionsAvailable"])return;
        [sync receiveResult:@{@"status":@"writeOutcomeUnknown",@"message":@"Fixture uncertain write."}];
        NSString *pullKey=[[NSArray arrayWithObjects:self.syncBinding[@"origin"],self.syncBinding[@"userID"],
            self.syncBinding[@"bookUUID"],nil] componentsJoinedByString:@"|"];
        NSArray *saved=[[NSUserDefaults standardUserDefaults] arrayForKey:@"RBStorytellerPullRequired-v1"];
        BOOL persisted=[saved containsObject:pullKey];
        if(![self check:persisted&&RBStorytellerRow(sync,@"pull")&&!RBStorytellerRow(sync,@"reading")&&!RBStorytellerRow(sync,@"listening") name:@"syncReaderUnknownWritePersistsPullGate"])return;
        [sync done];[self advance];break;
    }
    case 23:{
        if(r.presentedViewController)return;
        [r setValue:nil forKey:@"storytellerPullRequired"];[r showStorytellerSync];[self advance];break;
    }
    case 24:{
        RBStorytellerReaderController *sync=RBStorytellerTopController(r);
        if(!sync||sync.navigationController.isBeingPresented)return;
        if(![self check:RBStorytellerRow(sync,@"pull")&&!RBStorytellerRow(sync,@"reading")&&!RBStorytellerRow(sync,@"listening") name:@"syncReaderPullGateSurvivesReopening"])return;
        [sync receiveResult:self.syncResult];[self advance];break;
    }
    case 25:{
        RBStorytellerReaderController *sync=RBStorytellerTopController(r);
        if(!sync||!RBStorytellerRow(sync,@"applyReading"))return;
        RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
        if(![self check:[positions.snapshot isEqual:self.syncOriginal]&&RBStorytellerRow(sync,@"applyListening") name:@"syncReaderPreviewDoesNotMoveLocalAnchors"])return;
        // A later manual intent invalidates the prepared preview. It must not
        // commit a remote anchor after the user has resumed reading.
        [r beginManualReading];NSDictionary *afterIntent=positions.snapshot;
        [sync performAction:@"applyReading"];
        if(![self check:[positions.snapshot isEqual:afterIntent]&&RBStorytellerRow(sync,@"pull")&&
            !RBStorytellerRow(sync,@"applyReading")&&!RBStorytellerRow(sync,@"reading") name:@"syncReaderStalePreviewCannotCommit"])return;
        [sync done];[self advance];break;
    }
    case 26:{
        if(r.presentedViewController)return;
        [r showStorytellerSync];[self advance];break;
    }
    case 27:{
        RBStorytellerReaderController *sync=RBStorytellerTopController(r);
        if(!sync||sync.navigationController.isBeingPresented)return;
        [sync receiveResult:self.syncResult];[self advance];break;
    }
    case 28:{
        RBStorytellerReaderController *sync=RBStorytellerTopController(r);
        if(!sync||!RBStorytellerRow(sync,@"applyReading"))return;
        self.syncOriginal=[(RBReadingPositionCoordinator *)[r valueForKey:@"positionCoordinator"] snapshot];
        [sync performAction:@"applyReading"];[self advance];break;
    }
    case 29:{
        if(r.presentedViewController)return;
        RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
        RBReadingStore *store=[r valueForKey:@"readingStore"];
        NSDictionary *saved=[store positionForBook:[r valueForKey:@"readingKey"] error:nil];
        RBReadingPositionCoordinator *prior=[[RBReadingPositionCoordinator alloc] initWithSnapshot:self.syncOriginal defaultChapter:nil];
        NSDictionary *displayedChapter=[r valueForKey:@"chapter"];
        NSRange spoken=[displayedChapter[@"ranges"][@"spoken"] rangeValue];
        BOOL reading=[[r valueForKey:@"chapterPath"] isEqual:@"Book/reader.xhtml"]&&
            [positions.readingPosition[@"chapter"] isEqual:@"Book/reader.xhtml"]&&
            [positions.readingPosition[@"textAnchor"] unsignedIntegerValue]==spoken.location&&
            [positions.listeningPosition isEqual:prior.listeningPosition]&&[saved isEqual:positions.snapshot]&&
            !positions.followsPlayback&&playback.state==RBPlaybackIdle;
        if(![self check:reading name:@"syncReaderAppliesAndPersistsOnlyReadingAnchor"])return;
        self.syncReadingBeforeListening=[positions.readingPosition copy];
        [r showStorytellerSync];[self advance];break;
    }
    case 30:{
        RBStorytellerReaderController *sync=RBStorytellerTopController(r);
        if(!sync||sync.navigationController.isBeingPresented)return;
        [sync receiveResult:self.syncResult];[self advance];break;
    }
    case 31:{
        RBStorytellerReaderController *sync=RBStorytellerTopController(r);
        if(!sync||!RBStorytellerRow(sync,@"applyListening"))return;
        self.syncOriginal=[(RBReadingPositionCoordinator *)[r valueForKey:@"positionCoordinator"] snapshot];
        [sync performAction:@"applyListening"];[self advance];break;
    }
    case 32:{
        if(r.presentedViewController)return;
        RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
        RBReadingStore *store=[r valueForKey:@"readingStore"];
        NSDictionary *saved=[store positionForBook:[r valueForKey:@"readingKey"] error:nil];
        NSArray *cues=[r valueForKey:@"publication"]?[[r valueForKey:@"publication"] cuesByChapter][@"Book/reader.xhtml"]:@[];
        NSDictionary *cue=cues.count?cues[0]:@{};
        BOOL listening=playback.state==RBPlaybackIdle&&[positions.readingPosition isEqual:self.syncReadingBeforeListening]&&
            [positions.listeningPosition[@"chapter"] isEqual:@"Book/reader.xhtml"]&&
            [positions.listeningPosition[@"fragment"] isEqual:@"spoken"]&&
            [positions.listeningPosition[@"resource"] isEqual:cue[@"audio"]]&&
            [positions.listeningPosition[@"cue"] isEqual:@0]&&[positions.listeningPosition[@"offset"] isEqual:@0]&&
            [saved isEqual:positions.snapshot]&&!positions.followsPlayback;
        if(![self check:listening name:@"syncReaderAppliesAndPersistsOnlyListeningAnchorWithoutAutoplay"])return;
        [r playNarration];[self advance];break;
    }
    case 33:{
        if(playback.state!=RBPlaybackPlaying)return;
        RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
        BOOL playing=playback.cueIndex==0&&[[r valueForKey:@"listeningChapterPath"] isEqual:@"Book/reader.xhtml"]&&
            [positions.readingPosition isEqual:self.syncReadingBeforeListening]&&!positions.followsPlayback;
        if(![self check:playing name:@"syncReaderExplicitPlayUsesAppliedListeningCueWithoutFollowing"])return;
        [r pauseNarration];[r showStorytellerSync];[self advance];break;
    }
    case 34:{
        RBStorytellerReaderController *sync=RBStorytellerTopController(r);
        if(!sync||sync.navigationController.isBeingPresented)return;
        self.syncOriginal=[(RBReadingPositionCoordinator *)[r valueForKey:@"positionCoordinator"] snapshot];
        [sync performAction:@"reading"];[self advance];break;
    }
    case 35:{
        RBStorytellerReaderController *sync=RBStorytellerTopController(r);
        if(!sync||!RBStorytellerRow(sync,@"confirmPublish"))return;
        RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
        if(![self check:[positions.snapshot isEqual:self.syncOriginal] name:@"syncReaderPublishRequiresExplicitConfirmation"])return;
        [sync performAction:@"discard"];[sync performAction:@"listening"];[self advance];break;
    }
    case 36:{
        RBStorytellerReaderController *sync=RBStorytellerTopController(r);
        if(!sync||!RBStorytellerRow(sync,@"confirmPublish"))return;
        RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
        if(![self check:[positions.snapshot isEqual:self.syncOriginal] name:@"syncReaderListeningPublishRequiresExplicitConfirmation"])return;
        [sync performAction:@"discard"];
        [sync receiveResult:@{@"status":@"writeOutcomeUnknown",@"message":@"Fixture uncertain write."}];
        if(![self check:RBStorytellerRow(sync,@"pull")&&!RBStorytellerRow(sync,@"reading")&&!RBStorytellerRow(sync,@"listening") name:@"syncReaderUncertainPublishRequiresPull"])return;
        [sync done];[self advance];break;
    }
    case 37:{
        if(r.presentedViewController)return;
        [r setValue:nil forKey:@"storytellerPullRequired"];[r showStorytellerSync];[self advance];break;
    }
    case 38:{
        RBStorytellerReaderController *sync=RBStorytellerTopController(r);
        if(!sync||sync.navigationController.isBeingPresented)return;
        if(![self check:RBStorytellerRow(sync,@"pull")&&!RBStorytellerRow(sync,@"reading")&&!RBStorytellerRow(sync,@"listening")&&RBStorytellerRow(sync,@"logout") name:@"syncReaderPullGatePersistsAfterReopen"])return;
        [sync performAction:@"logout"];
        if(![self check:!self.syncAccount.isValid&&![r valueForKey:@"storytellerSession"]&&RBStorytellerRow(sync,@"login") name:@"syncReaderSignOutClearsSharedSession"])return;
        [self finish:YES error:nil];break;
    }
    }
}
@end

void RBRunReaderUIValidation(UIViewController *reader) {
    if(objc_getAssociatedObject(reader,&RBValidationKey))return;
    RBReaderUIValidation *validation=[RBReaderUIValidation new];
    objc_setAssociatedObject(reader,&RBValidationKey,validation,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [validation start:reader];
}
