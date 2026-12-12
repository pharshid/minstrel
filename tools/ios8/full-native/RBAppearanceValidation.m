#import "RBAppearanceValidation.h"
#import "RBClassicFoundation.h"
#import "RBBookAppearance.h"
#import "RBBookBackupController.h"
#import <CommonCrypto/CommonDigest.h>
#import "RBCSSOverlay.h"
#import "RBUserFonts.h"
#import "RBReaderStyle.h"
#import "RBLocalLibrary.h"
#import "RBReadingUI.h"
#import "RBReadingPositionCoordinator.h"
#import "RBPlaybackSession.h"
#import "RBPlaybackControls.h"
#import "RBPageMap.h"
#import <DTCoreText/DTAttributedTextView.h>
#import <DTCoreText/DTCoreTextLayoutFrame.h>
#import <DTCoreText/DTCoreTextLayoutLine.h>
#import <math.h>
#import <objc/runtime.h>
#import <mach/mach.h>

@interface UIViewController (RBAppearanceReader)
- (void)applyTypographyOptions:(NSDictionary *)options;
- (UIEdgeInsets)readingInsetsForWidth:(CGFloat)width;
- (void)rebuildPagesAtOffset:(NSUInteger)anchor;
- (NSUInteger)visibleTextAnchor;
- (void)recordReadingPosition;
- (BOOL)savePosition;
- (void)showTypography;
- (void)openPublication:(NSString *)path;
- (void)toggleFullscreen;
- (void)restoreBookBrightness:(NSNotification *)note;
- (void)applyBookBrightness;
@end

@interface RBBrightnessTestTarget : NSObject<RBBrightnessTarget>
@property(nonatomic) CGFloat brightness;
@end
@implementation RBBrightnessTestTarget
@end
// Simulate a screen whose getter lags writes until the next display update.
@interface RBDelayedBrightnessTarget : NSObject<RBBrightnessTarget>
@property(nonatomic) CGFloat visible,pending;
@end
@implementation RBDelayedBrightnessTarget
- (CGFloat)brightness {return self.visible;}
- (void)setBrightness:(CGFloat)value {self.pending=value;}
- (void)settle {self.visible=self.pending;}
@end

static const char RBAppearanceTestKey=0;
static NSString *RBAppearanceReport(NSString *name){
    return [[[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"plist"];
}
static BOOL RBNear(double a,double b){return fabs(a-b)<.016;}
static NSData *RBAppearanceFixtureDigest(NSString *path) {
    if([[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil].fileSize>4*1024*1024)return nil;
    NSData *book=[NSData dataWithContentsOfFile:path];
    if(!book.length)return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(book.bytes,(CC_LONG)book.length,digest);
    return [NSData dataWithBytes:digest length:sizeof(digest)];
}
static UIView *RBFindControl(UIView *root,Class cls,NSString *label){
    if([root isKindOfClass:cls]&&[root.accessibilityLabel isEqual:label])return root;
    for(UIView *child in root.subviews){UIView *found=RBFindControl(child,cls,label);if(found)return found;}
    return nil;
}
@interface RBAppearanceValidation : NSObject
@property(nonatomic,weak) UIViewController *reader;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) NSMutableDictionary *report,*checks;
@property(nonatomic,strong) NSDictionary *defaults,*changed,*savedReading,*savedListening,*bookAOptions;
@property(nonatomic,copy) NSString *bookAPath,*bookBPath,*bookAKey,*bookBKey,*originalText;
@property(nonatomic) NSUInteger step,anchor;
@property(nonatomic,copy) NSData *fixtureDigest;
@property(nonatomic) CGFloat originalWidth,originalHeight,initialBrightness;
@property(nonatomic) double began,brightnessBegan;
@property(nonatomic) NSUInteger brightnessPhase;
@property(nonatomic) CGFloat brightnessImmediate;
@property(nonatomic) BOOL done;
@end
@implementation RBAppearanceValidation
- (void)start:(UIViewController *)reader {
    self.reader=reader;self.checks=[NSMutableDictionary dictionary];
    self.report=[@{@"runID":[NSUUID UUID].UUIDString,@"mode":@"appearance",@"startedAt":[NSDate date],@"checks":self.checks,@"orientationScope":@"Public masks and programmatic layout; no physical rotation"} mutableCopy];
    self.timer=[NSTimer timerWithTimeInterval:.2 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];self.began=[NSProcessInfo processInfo].systemUptime;
}
- (void)finish:(BOOL)ok reason:(NSString *)reason {
    if(self.done)return;self.done=YES;[self.timer invalidate];self.timer=nil;
    [self.reader restoreBookBrightness:nil];
    // A failed probe must not reapply a manual override on the next activation.
    if(!ok&&self.report[@"screenBrightnessBefore"]){
        NSMutableDictionary *safe=[[self.reader valueForKey:@"typographyOptions"] mutableCopy];
        if([safe[@"brightnessMode"] isEqual:@"manual"]||[safe[@"rotationLocked"] boolValue]){
            safe[@"brightnessMode"]=@"system";safe[@"rotationLocked"]=@NO;
            [self.reader applyTypographyOptions:safe];
        }
    }
    self.report[@"ok"]=@(ok);self.report[@"step"]=@(self.step);self.report[@"finishedAt"]=[NSDate date];
    if(reason)self.report[@"error"]=reason;
    mach_task_basic_info_data_t info;mach_msg_type_number_t count=MACH_TASK_BASIC_INFO_COUNT;
    if(task_info(mach_task_self(),MACH_TASK_BASIC_INFO,(task_info_t)&info,&count)==KERN_SUCCESS)self.report[@"peakResidentBytes"]=@(info.resident_size_max);
    [self.report writeToFile:RBAppearanceReport(@"native-appearance-result") atomically:YES];
    [[self.reader valueForKey:@"status"] setText:ok?@"Appearance tests passed":reason];
    objc_setAssociatedObject(self.reader,&RBAppearanceTestKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (BOOL)check:(BOOL)value name:(NSString *)name {
    self.checks[name]=@(value);if(!value)[self finish:NO reason:name];return value;
}
- (void)beginBrightnessObservation {
    self.brightnessImmediate=[UIScreen mainScreen].brightness;
    self.brightnessBegan=[NSProcessInfo processInfo].systemUptime;
}
- (BOOL)checkBrightness:(CGFloat)expected condition:(BOOL)condition name:(NSString *)name {
    CGFloat actual=[UIScreen mainScreen].brightness;
    double elapsed=[NSProcessInfo processInfo].systemUptime-self.brightnessBegan;
    self.report[name]=@{@"requested":@(expected),@"immediate":@(self.brightnessImmediate),
                        @"observed":@(actual),@"seconds":@(elapsed),@"stateOK":@(condition)};
    // Poll on the existing main-run-loop timer. Never rewrite brightness to
    // force a pass, and time out with the real settled or last observed value.
    if(condition&&!RBNear(actual,expected)&&elapsed<2)return NO;
    return [self check:condition&&RBNear(actual,expected) name:name];
}
- (void)advance {self.step++;self.began=[NSProcessInfo processInfo].systemUptime;self.report[@"step"]=@(self.step);[self.report writeToFile:RBAppearanceReport(@"native-appearance-progress") atomically:YES];}
- (BOOL)pageContains:(NSUInteger)anchor {
    RBPageMap *map=[self.reader valueForKey:@"pageMap"];return map&&[map pageForTextOffset:anchor]==[[self.reader valueForKey:@"pageIndex"] unsignedIntegerValue];
}
- (BOOL)controlsHidden {
    for(NSString *key in @[@"libraryButton",@"contentsButton",@"header",@"typographyButton",@"textButton",@"resourcesButton",@"status",@"playbackControls",@"previousButton",@"nextButton"]){
        UIView *v=[self.reader valueForKey:key];if(!v.hidden||!v.accessibilityElementsHidden)return NO;
    }return YES;
}
- (void)tick:(NSTimer *)timer {
    if(self.done)return;
    UIViewController *r=self.reader;if(!r){[self finish:NO reason:@"Reader released"];return;}
    if([NSProcessInfo processInfo].systemUptime-self.began>45){[self finish:NO reason:@"Appearance phase timed out"];return;}
    if([[r valueForKey:@"busy"] boolValue]||[[r valueForKey:@"typographyRendering"] boolValue]||[UIApplication sharedApplication].applicationState!=UIApplicationStateActive)return;
    NSDictionary *options=[r valueForKey:@"typographyOptions"];
    RBAccessibleTextView *text=[r valueForKey:@"reader"];
    RBReadingPositionCoordinator *positions=[r valueForKey:@"positionCoordinator"];
    RBPlaybackSession *playback=[r valueForKey:@"playback"];
    RBBookAppearanceStore *store=[r valueForKey:@"appearanceStore"];
    switch(self.step){
    case 0:{
        NSDictionary *defaultTypography=RBValidatedReadingOptions(nil);
        if(![self check:[defaultTypography[@"fontFamily"] isEqual:@"Libron"]&&[defaultTypography[@"fontSize"] doubleValue]==22&&RBNear([defaultTypography[@"lineHeightMultiple"] doubleValue],1.1)&&[defaultTypography[@"horizontalMargin"] doubleValue]==56&&[defaultTypography[@"verticalMargin"] doubleValue]==20 name:@"libronDefaultDeviceProfile"])return;
        NSArray *faces=@[@"Libron-Regular",@"Libron-Bold",@"Libron-Italic",@"Libron-BoldItalic"];
        NSArray *traits=@[@0,@(UIFontDescriptorTraitBold),@(UIFontDescriptorTraitItalic),@(UIFontDescriptorTraitBold|UIFontDescriptorTraitItalic)];
        BOOL allFaces=YES;for(NSUInteger i=0;i<faces.count;i++){UIFont *font=RBReadingFont(@"Libron",22,[traits[i] unsignedIntegerValue]);allFaces=allFaces&&[font.fontName isEqual:faces[i]]&&RBNear(font.pointSize,22);}
        if(![self check:allFaces name:@"libronFourRegisteredFaces"])return;
#ifdef RB_IOS6
        BOOL preserved=YES;
        for(NSString *family in RBReadingFontFamilies())for(NSNumber *mask in traits){
            UIFont *face=RBReadingFont(family,22,mask.unsignedIntegerValue);
            NSUInteger actual=RBClassicFontTraits(face)&(UIFontDescriptorTraitBold|UIFontDescriptorTraitItalic);
            preserved=preserved&&actual==mask.unsignedIntegerValue&&RBNear(face.pointSize,22);
        }
        if(![self check:preserved name:@"classicReadingFontTraits"])return;
        if(![self check:RBNear([UIFont preferredFontForTextStyle:UIFontTextStyleBody].pointSize,17)&&
            RBNear([UIFont preferredFontForTextStyle:UIFontTextStyleFootnote].pointSize,13)&&
            RBNear([UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline].pointSize,15)&&
            (RBClassicFontTraits([UIFont preferredFontForTextStyle:UIFontTextStyleHeadline])&UIFontDescriptorTraitBold)
            name:@"classicInterfaceFonts"])return;
#endif
        NSAttributedString *sample=[text attributedString];__block BOOL regular=NO,italic=NO,bold=NO;
        [sample enumerateAttribute:NSFontAttributeName inRange:NSMakeRange(0,sample.length) options:0 usingBlock:^(UIFont *font,NSRange range,BOOL *stop){if(![font isKindOfClass:[UIFont class]])return;regular|=[font.fontName isEqual:@"Libron-Regular"];italic|=[font.fontName isEqual:@"Libron-Italic"];bold|=[font.fontName isEqual:@"Libron-Bold"];}];
        if(![self check:regular&&italic&&bold name:@"libronRenderedTextUsesRealFaces"])return;
        NSDictionary *legacy=@{@"fontFamily":@"Georgia",@"fontSize":@23,@"lineHeightMultiple":@1,@"horizontalMargin":@36,@"verticalMargin":@16,@"theme":@"night"};
        RBBookAppearanceStore *upgrade=[[RBBookAppearanceStore alloc] initWithDefaults:nil fallback:legacy];
        if(![self check:[upgrade.defaultOptions[@"fontFamily"] isEqual:@"Libron"]&&[upgrade.defaultOptions[@"theme"] isEqual:@"night"]&&[upgrade.defaultOptions[@"fontSize"] doubleValue]==22 name:@"legacyDefaultTypographyMigratesPreservingTheme"])return;
        NSMutableDictionary *custom=[legacy mutableCopy];custom[@"fontSize"]=@25;
        RBBookAppearanceStore *preserve=[[RBBookAppearanceStore alloc] initWithDefaults:nil fallback:custom];
        if(![self check:[preserve.defaultOptions[@"fontFamily"] isEqual:@"Georgia"]&&[preserve.defaultOptions[@"fontSize"] doubleValue]==25 name:@"customTypographyPreserved"])return;
        self.report[@"libronProfile"]=defaultTypography;self.report[@"registeredFaces"]=faces;
        NSMutableDictionary *draft=[defaultTypography mutableCopy];
        draft[@"customCSS"]=@"p { margin-bottom: 17pt; } .lead { font-size: 31pt; }";
        RBCSSOverlay *overlay=[[RBCSSOverlay alloc] initWithOptions:draft];
        NSAttributedString *preview=overlay.preview;
        NSRange lead=[preview.string rangeOfString:@"Some years"];
        UIFont *leadFont=lead.length?[preview attribute:NSFontAttributeName atIndex:lead.location effectiveRange:NULL]:nil;
        if(![self check:!overlay.diagnostic&&RBNear(leadFont.pointSize,31)&&RBReadingRenderOptionsDiffer(defaultTypography,draft) name:@"customCSSClassPreviewAndReflow"])return;
        NSUserDefaults *scratch=RBDefaultsForTests(@"local.dev.minstreltext.css-test");
        RBBookAppearanceStore *styles=[[RBBookAppearanceStore alloc] initWithDefaults:scratch fallback:defaultTypography];
        NSString *firstCSS=draft[@"customCSS"];
        [styles saveOptions:draft forBook:@"overlay-probe"];
        draft[@"customCSS"]=@"p { color:#123; }";
        [styles saveOptions:draft forBook:@"overlay-probe"];
        NSString *key=@"RBBookAppearance.v1.overlay-probe";
        NSMutableDictionary *damaged=[[scratch objectForKey:key] mutableCopy];
        damaged[@"customCSS"]=@"p {\n display:none; }";
        [scratch setObject:damaged forKey:key];
        RBCSSOverlay *bad=[[RBCSSOverlay alloc] initWithOptions:damaged];
        BOOL recover=[[styles optionsForBook:@"overlay-probe"][@"customCSS"] isEqual:firstCSS];
        [scratch removeObjectForKey:key];
        if(![self check:bad.diagnostic.length&&recover&&!RBValidatedCustomCSS(damaged).length name:@"invalidCSSRejectedAndPreviousOverlayRecovered"])return;
        draft[@"importedFontID"]=[@"" stringByPaddingToLength:64 withString:@"0" startingAtIndex:0];
        draft[@"customCSS"]=@"";
        RBCSSOverlay *missing=[[RBCSSOverlay alloc] initWithOptions:draft];
        if(![self check:[missing applyToText:sample]==sample&&!RBValidatedFontID(@"../a.ttf").length name:@"unavailableFontFallsBackToReaderFace"])return;
#ifdef RB_VALIDATION_MAILBOX
        if(![self check:[RBUserFont validateTransientFont] name:@"temporaryUserFontRegistersDeduplicatesAndCleansUp"])return;
#endif
        self.defaults=options;self.bookAPath=[[r valueForKey:@"publication"] valueForKey:@"bookPath"];
        self.bookAKey=[r valueForKey:@"readingKey"];
        self.bookBPath=[RBLocalLibrary legacyBookPath];
        if(![self check:self.bookAKey.length&&[[NSFileManager defaultManager] fileExistsAtPath:self.bookBPath] name:@"fixtureBooksAvailable"])return;
        self.fixtureDigest=RBAppearanceFixtureDigest(self.bookAPath);
        if(![self check:self.fixtureDigest.length&&RBValidateBookBackup(self.bookAPath) name:@"bookBackupChecksumRoundTripCollisionAndCorruption"])return;
        NSDictionary *clamped=RBValidatedReadingOptions(@{@"horizontalMargin":@1000,@"verticalMargin":@-1,@"brightness":@0,@"brightnessMode":@"manual",@"fontSize":@100,@"rotationLocked":@7,@"fullscreen":@"bad"});
        if(![self check:[clamped[@"horizontalMargin"] doubleValue]==96&&[clamped[@"verticalMargin"] doubleValue]==8&&[clamped[@"brightness"] doubleValue]==.1&&[clamped[@"fontSize"] doubleValue]==36&&[clamped[@"rotationLocked"] boolValue]&&![clamped[@"fullscreen"] boolValue] name:@"boundedOptions"])return;
        RBBrightnessTestTarget *target=[RBBrightnessTestTarget new];target.brightness=.64;
        RBBrightnessSession *session=[[RBBrightnessSession alloc] initWithTarget:target];
        NSDictionary *manual=RBValidatedReadingOptions(@{@"brightnessMode":@"manual",@"brightness":@.3});
        [session applyOptions:manual active:YES];BOOL acquired=session.overriding&&RBNear(target.brightness,.3);
        [session applyOptions:manual active:NO];BOOL released=!session.overriding&&RBNear(target.brightness,.64);
        [session applyOptions:manual active:YES];target.brightness=.8;[session restore];
        if(![self check:acquired&&released&&!session.overriding&&RBNear(target.brightness,.8) name:@"brightnessOwnershipAndExternalChange"])return;
        RBDelayedBrightnessTarget *delayed=[RBDelayedBrightnessTarget new];delayed.visible=.64;
        RBBrightnessSession *probe=[[RBBrightnessSession alloc] initWithTarget:delayed];
        [probe applyOptions:manual active:YES];[delayed settle];
        BOOL applied=probe.overriding&&RBNear(delayed.brightness,.3);
        [probe restore];[delayed settle];
        BOOL restored=!probe.overriding&&RBNear(delayed.brightness,.64);
        [probe applyOptions:manual active:YES];[probe restore];[delayed settle];
        BOOL early=!probe.overriding&&RBNear(delayed.brightness,.64);
        [probe applyOptions:manual active:YES];[delayed settle];delayed.visible=.8;[probe restore];
        if(![self check:applied&&restored&&early&&!probe.overriding&&RBNear(delayed.brightness,.8)&&RBNear(delayed.pending,.3) name:@"brightnessDelayedReadbackAndEarlyRestore"])return;
        if(![self check:RBReadingOrientationMask(NO,UIInterfaceOrientationPortrait)==UIInterfaceOrientationMaskAll&&RBReadingOrientationMask(YES,UIInterfaceOrientationLandscapeLeft)==UIInterfaceOrientationMaskLandscapeLeft&&RBReadingOrientationMask(YES,UIInterfaceOrientationPortraitUpsideDown)==UIInterfaceOrientationMaskPortraitUpsideDown name:@"publicOrientationMaskPolicy"])return;
        NSDictionary *chapter=[r valueForKey:@"chapter"];NSValue *range=chapter[@"ranges"][@"paragraph-25"];
        if(![self check:range!=nil&&[chapter[@"text"] length]>10000 name:@"longTextFixture"])return;
        positions.followsPlayback=NO;[r rebuildPagesAtOffset:range.rangeValue.location];[r recordReadingPosition];[r savePosition];
        self.anchor=[r visibleTextAnchor];self.savedReading=positions.readingPosition;self.savedListening=positions.listeningPosition;
        self.originalText=[chapter[@"text"] string];self.originalWidth=text.attributedTextContentView.frame.size.width;self.originalHeight=text.bounds.size.height;
        UIEdgeInsets portrait=[r readingInsetsForWidth:768];
        if(![self check:portrait.left==56&&portrait.right==56 name:@"defaultPortraitSideMargins"])return;
        NSMutableDictionary *changed=[options mutableCopy];changed[@"fontSize"]=@28;changed[@"fontFamily"]=@"Palatino";changed[@"theme"]=@"night";changed[@"lineHeightMultiple"]=@1.4;changed[@"horizontalMargin"]=@80;changed[@"verticalMargin"]=@32;
        changed[@"customCSS"]=@"p { margin-bottom: 17pt; }";
        self.changed=RBValidatedReadingOptions(changed);[r applyTypographyOptions:self.changed];[self advance];break;
    }
    case 1:{
        NSRange marker=[text.attributedString.string rangeOfString:@"Paragraph 25."];
        NSParagraphStyle *style=marker.length?[text.attributedString attribute:NSParagraphStyleAttributeName atIndex:marker.location effectiveRange:NULL]:nil;
        if(![self check:RBNear(style.paragraphSpacing,17) name:@"customCSSMappedToNativeChapter"])return;
        UIEdgeInsets margins=text.contentInset;
        // A 760-point reading column on a 1024-point iPad leaves 132 points
        // per side with either preference. Check the real frame independently
        // and exercise the uncapped portrait layout on every run.
        CGFloat width=text.bounds.size.width,actual=text.attributedTextContentView.frame.size.width;
        CGFloat original=MIN(760,MAX(180,width-2*56)),expected=MIN(760,MAX(180,width-2*80));
        CGFloat side=(width-expected)/2;
        UIEdgeInsets portrait=[r readingInsetsForWidth:768],landscape=[r readingInsetsForWidth:1024];
        self.report[@"originalTextWidth"]=@(self.originalWidth);self.report[@"newTextWidth"]=@(actual);
        self.report[@"marginGeometry"]=@{@"viewport":@(width),@"expectedTextWidth":@(expected),@"expectedSide":@(side),
            @"left":@(margins.left),@"right":@(margins.right),@"top":@(margins.top),@"bottom":@(margins.bottom),
            @"optionsMatch":@([options isEqual:self.changed])};
        if(![self check:[options isEqual:self.changed]&&[options[@"horizontalMargin"] doubleValue]==80&&
            RBNear(margins.left,side)&&RBNear(margins.right,side)&&margins.top==32&&margins.bottom==32 name:@"appliedBookAppearanceAndMargins"])return;
        if(![self check:portrait.left==80&&portrait.right==80&&landscape.left==132&&landscape.right==132 name:@"portraitMarginsAndLandscapeColumnCap"])return;
        if(![self check:RBNear(self.originalWidth,original)&&RBNear(actual,expected)&&
            RBNear(self.originalWidth-actual,original-expected) name:@"nativeContentWidthChanged"])return;
        if(![self check:[self pageContains:self.anchor]&&[self.originalText isEqual:[text.attributedString string]] name:@"marginReflowPreservesTextAnchor"])return;
        if(![self check:[positions.readingPosition isEqual:self.savedReading]&&((!self.savedListening&&!positions.listeningPosition)||[positions.listeningPosition isEqual:self.savedListening]) name:@"appearanceDoesNotChangeStoredPositions"])return;
        [r toggleFullscreen];[self advance];break;
    }
    case 2:{
        UIButton *exit=[r valueForKey:@"fullscreenButton"];
        if(![self check:[[r valueForKey:@"fullscreen"] boolValue]&&[self controlsHidden]&&text.bounds.size.height>=self.originalHeight+44 name:@"fullscreenHidesChromeAndExpandsPage"])return;
        if(![self check:!exit.hidden&&exit.enabled&&[exit.accessibilityLabel isEqual:@"Exit full screen"]&&exit.bounds.size.height>=44&&[self pageContains:self.anchor] name:@"fullscreenExitAndAnchor"])return;
        self.report[@"normalHeight"]=@(self.originalHeight);self.report[@"fullscreenHeight"]=@(text.bounds.size.height);
        [r toggleFullscreen];[self advance];break;
    }
    case 3:{
        if(![self check:![[r valueForKey:@"fullscreen"] boolValue]&&![[r valueForKey:@"libraryButton"] isHidden]&&RBNear(text.bounds.size.height,self.originalHeight)&&[self pageContains:self.anchor] name:@"fullscreenExitRestoresLayout"])return;
        NSMutableDictionary *next=[options mutableCopy];next[@"rotationLocked"]=@YES;next[@"brightnessMode"]=@"manual";
        // Capture at acquisition, after reflow and full-screen transitions.
        self.initialBrightness=[UIScreen mainScreen].brightness;
        self.report[@"screenBrightnessBefore"]=@(self.initialBrightness);
        CGFloat original=self.initialBrightness;
        next[@"brightness"]=@(original>.5?original-.08:MAX(.1,original+.08));
        [r applyTypographyOptions:next];[self beginBrightnessObservation];[self advance];break;
    }
    case 4:{
        UIInterfaceOrientation orientation=[UIApplication sharedApplication].statusBarOrientation;
        if(![self check:!r.shouldAutorotate&&r.supportedInterfaceOrientations==RBReadingOrientationMask(YES,orientation) name:@"readerUsesLockedOrientationMask"])return;
        RBBrightnessSession *session=[r valueForKey:@"brightnessSession"];
        CGFloat requested=[options[@"brightness"] doubleValue];
        if(self.brightnessPhase==0){
            if(![self checkBrightness:requested condition:session.overriding name:@"physicalScreenBrightnessApplied"])return;
            [r restoreBookBrightness:nil];self.brightnessPhase=1;[self beginBrightnessObservation];return;
        }
        if(self.brightnessPhase==1){
            if(![self checkBrightness:self.initialBrightness condition:!session.overriding name:@"physicalScreenBrightnessRestored"])return;
            [r applyBookBrightness];self.brightnessPhase=2;[self beginBrightnessObservation];return;
        }
        if(![self checkBrightness:requested condition:session.overriding name:@"foregroundBrightnessReapplied"])return;
        NSMutableDictionary *next=[options mutableCopy];next[@"rotationLocked"]=@NO;next[@"brightnessMode"]=@"system";
        [r applyTypographyOptions:next];[self beginBrightnessObservation];[self advance];break;
    }
    case 5:{
        RBBrightnessSession *session=[r valueForKey:@"brightnessSession"];
        BOOL system=!session.overriding&&r.shouldAutorotate&&r.supportedInterfaceOrientations==UIInterfaceOrientationMaskAll;
        if(![self checkBrightness:self.initialBrightness condition:system name:@"unlockAndSystemBrightness"])return;
        [r showTypography];[self advance];break;
    }
    case 6:{
        UINavigationController *nav=(UINavigationController *)r.presentedViewController;
        if(![nav isKindOfClass:[UINavigationController class]])return;
        // iOS 6 exposes the presented controller before the transition ends.
        // Tapping Cancel during presentation can leave the modal on screen.
        if(nav.isBeingPresented||!nav.view.window||[NSProcessInfo processInfo].systemUptime-self.began<.8)return;
        UITableViewController *settings=(UITableViewController *)nav.topViewController;
        UITableView *table=settings.tableView;
        if(![self check:[settings isKindOfClass:[RBReadingSettingsController class]]&&[settings numberOfSectionsInTableView:table]==4 name:@"nativeSettingsSections"])return;
        UITableViewCell *margin=[settings tableView:table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:1]];
        UITableViewCell *brightness=[settings tableView:table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:1 inSection:2]];
        UITableViewCell *lock=[settings tableView:table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:2 inSection:2]];
        UITableViewCell *full=[settings tableView:table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:3 inSection:2]];
        if(![self check:RBFindControl(margin.accessoryView,[UIButton class],@"Decrease side margins")&&RBFindControl(brightness.accessoryView,[UISlider class],@"Book brightness")&&RBFindControl(lock.accessoryView,[UISwitch class],@"Lock current orientation")&&RBFindControl(full.accessoryView,[UISwitch class],@"Full screen") name:@"nativeDisplayControlsAvailable"])return;
        UITableViewCell *family=[settings tableView:table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
        UISegmentedControl *selector=(UISegmentedControl *)family.accessoryView;
        if(![self check:[selector isKindOfClass:[UISegmentedControl class]]&&selector.numberOfSegments==4&&[[selector titleForSegmentAtIndex:0] isEqual:@"Libron"]&&selector.bounds.size.height>=44&&selector.bounds.size.width/4>=44 name:@"libronTypefacePickerFourChoices"])return;
        selector.selectedSegmentIndex=0;[selector sendActionsForControlEvents:UIControlEventValueChanged];
        UITableViewCell *preview=[settings tableView:table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:3]];
        if(![self check:[[[settings valueForKey:@"options"] objectForKey:@"fontFamily"] isEqual:@"Libron"]&&[preview.textLabel.font.fontName isEqual:@"Libron-Regular"] name:@"libronPickerAppliesRealPreview"])return;
        // Edit the modal draft; cancellation must not commit.
        UIButton *step=RBFindControl(margin.accessoryView,[UIButton class],@"Decrease side margins");
        if(![self check:step.bounds.size.width>=44&&step.bounds.size.height>=44 name:@"readingAppearance44PointAdjusters"])return;
        if(![self check:[[step titleColorForState:UIControlStateNormal] isEqual:RBReaderAccent(options)]&&[[step titleColorForState:UIControlStateHighlighted] isEqual:RBReadingForeground(options)] name:@"readingAdjusterContrastStates"])return;
        for(NSUInteger i=0;i<7;i++)[step sendActionsForControlEvents:UIControlEventTouchUpInside];
        if(![self check:[[[settings valueForKey:@"options"] objectForKey:@"horizontalMargin"] doubleValue]==24 name:@"settingsDraftChanged"])return;
        self.bookAOptions=[options copy];
        UIBarButtonItem *cancel=settings.navigationItem.leftBarButtonItem;
        BOOL dispatched=[[UIApplication sharedApplication] sendAction:cancel.action to:cancel.target from:cancel forEvent:nil];
        if(![self check:dispatched name:@"cancelActionDelivered"])return;
        [self advance];break;
    }
    case 7:{
        if(r.presentedViewController)return;
        if(![self check:[options isEqual:self.bookAOptions]&&[[store optionsForBook:self.bookAKey] isEqual:self.bookAOptions] name:@"cancelLeavesSavedBookAppearance"])return;
        [r openPublication:self.bookBPath];[self advance];break;
    }
    case 8:{
        if(![[[r valueForKey:@"publication"] valueForKey:@"bookPath"] isEqual:self.bookBPath]||playback.state!=RBPlaybackPaused)return;
        self.bookBKey=[r valueForKey:@"readingKey"];
        if(![self check:[options isEqual:self.defaults]&&![self.bookAKey isEqual:self.bookBKey] name:@"secondBookUsesLegacyDefaults"])return;
        // Change only display settings during real (muted) playback; do
        // not seek or recreate the audio decoder.
        [playback play];[self advance];break;
    }
    case 9:{
        if(playback.state!=RBPlaybackPlaying)return;
        RBPlaybackControls *dock=[r valueForKey:@"playbackControls"];
        [r.view layoutIfNeeded];[dock layoutIfNeeded];
        CGFloat pageHeight=text.bounds.size.height;
        NSDictionary *snapshot=[positions.snapshot copy];
        NSUInteger dockAnchor=[[r valueForKey:@"preservesReflowAnchor"] boolValue]?[[r valueForKey:@"reflowAnchor"] unsignedIntegerValue]:[r visibleTextAnchor];
        double before=playback.chapterTime,wall=[NSProcessInfo processInfo].systemUptime;
        BOOL fixedLayout=fabs(dock.bounds.size.height-[RBPlaybackControls heightForWidth:r.view.bounds.size.width])<.5&&
            !dock.sleepButton.hidden&&!dock.followButton.hidden&&dock.sleepButton.bounds.size.width>=44&&dock.followButton.bounds.size.width>=44&&
            dock.accessibilityElements.count==7&&dock.followButton.selected==positions.followsPlayback;
        BOOL noLegacyActions=YES;
        for(id element in dock.accessibilityElements){NSString *label=[element accessibilityLabel]?:@"";if([label isEqual:@"Reading place"]||[label isEqual:@"Resume audio"]||[label rangeOfString:@"more playback controls" options:NSCaseInsensitiveSearch].location!=NSNotFound)noLegacyActions=NO;}
        [r.view layoutIfNeeded];[dock layoutIfNeeded];
        double after=playback.chapterTime,elapsed=[NSProcessInfo processInfo].systemUptime-wall;
        BOOL stable=[self pageContains:dockAnchor]&&fabs(pageHeight-text.bounds.size.height)<.5&&[positions.snapshot isEqual:snapshot]&&playback.state==RBPlaybackPlaying;
        BOOL uninterrupted=playback.chapterTime>=before-.05&&playback.chapterTime-before<=elapsed*playback.playbackRate+.35;
        self.report[@"dockSimplification"] = @{@"height":@(dock.bounds.size.height),@"expectedHeight":@([RBPlaybackControls heightForWidth:r.view.bounds.size.width]),@"pageHeight":@(pageHeight),@"semanticAnchor":@(dockAnchor),@"before":@(before),@"after":@(after),@"wallSeconds":@(elapsed),@"fixedLayoutOK":@(fixedLayout),@"noLegacyActions":@(noLegacyActions),@"stableReaderAndPositions":@(stable),@"clockContinuous":@(uninterrupted)};
        if(![self check:fixedLayout&&noLegacyActions&&stable name:@"simplifiedDockKeepsSleepAndFollowVisibleWithoutDrawer"])return;
        if(![self check:uninterrupted name:@"simplifiedDockDoesNotSeekOrReplacePlayingDecoder"])return;
        self.report[@"audioBeforeDisplayChange"]=@(playback.chapterTime);
        NSMutableDictionary *next=[options mutableCopy];next[@"horizontalMargin"]=@24;next[@"verticalMargin"]=@12;next[@"theme"]=@"day";next[@"fullscreen"]=@YES;
        [r applyTypographyOptions:next];[self advance];break;
    }
    case 10:{
        if(playback.state==RBPlaybackPlaying&&playback.chapterTime<[self.report[@"audioBeforeDisplayChange"] doubleValue]+0.3)return;
        self.report[@"audioAfterDisplayChange"]=@(playback.chapterTime);
        if(![self check:playback.state==RBPlaybackPlaying&&playback.chapterTime>[self.report[@"audioBeforeDisplayChange"] doubleValue]+0.25&&[[r valueForKey:@"fullscreen"] boolValue] name:@"appearanceWhileNarrationContinues"])return;
        [playback pause];[r toggleFullscreen];
        if(![self check:![[r valueForKey:@"fullscreen"] boolValue]&&[[store optionsForBook:self.bookBKey][@"horizontalMargin"] doubleValue]==24 name:@"secondBookOwnAppearance"])return;
        [r openPublication:self.bookAPath];[self advance];break;
    }
    case 11:{
        if(![[[r valueForKey:@"publication"] valueForKey:@"bookPath"] isEqual:self.bookAPath])return;
        if(![self check:[options isEqual:self.bookAOptions]&&[positions.readingPosition isEqual:self.savedReading]&&[self pageContains:self.anchor] name:@"reopenedBookAppearanceAndAnchor"])return;
        if(![self check:[[store optionsForBook:self.bookBKey][@"horizontalMargin"] doubleValue]==24&&[[store optionsForBook:self.bookAKey][@"horizontalMargin"] doubleValue]==80 name:@"perBookIsolation"])return;
        // A fresh defaults object must see the same saved per-book settings.
        NSUserDefaults *preferences=RBDefaultsForTests(@"local.dev.minstreltext.appearance-test");
        [preferences synchronize];
        RBBookAppearanceStore *reopened=[[RBBookAppearanceStore alloc] initWithDefaults:preferences fallback:self.defaults];
        if(![self check:[[reopened optionsForBook:self.bookAKey] isEqual:self.bookAOptions]&&[[reopened optionsForBook:self.bookBKey][@"horizontalMargin"] doubleValue]==24 name:@"persistentAppearanceRepository"])return;
        [r applyTypographyOptions:self.defaults];[self advance];break;
    }
    case 12:{
        self.report[@"resetExpectedAnchor"]=@(self.anchor);self.report[@"resetVisibleAnchor"]=@([r visibleTextAnchor]);self.report[@"resetPageContainsAnchor"]=@([self pageContains:self.anchor]);self.report[@"resetOptionsMatch"]=@([options isEqual:self.defaults]);self.report[@"resetBrightness"]=@([UIScreen mainScreen].brightness);
        if(![self check:[options isEqual:self.defaults]&&[self pageContains:self.anchor]&&RBNear([UIScreen mainScreen].brightness,self.initialBrightness) name:@"resetDefaultsPreservesAnchor"])return;
        if(![self check:[self.fixtureDigest isEqual:RBAppearanceFixtureDigest(self.bookAPath)] name:@"bookDigestUnchangedByBackupAndReflow"])return;
        self.report[@"bookAOptions"]=self.bookAOptions;self.report[@"screenBrightnessBefore"]=@(self.initialBrightness);self.report[@"screenBrightnessAfter"]=@([UIScreen mainScreen].brightness);
        [self finish:YES reason:nil];break;
    }
    }
}
@end

void RBRunAppearanceValidation(UIViewController *reader) {
    if(objc_getAssociatedObject(reader,&RBAppearanceTestKey))return;
    RBAppearanceValidation *validation=[RBAppearanceValidation new];
    objc_setAssociatedObject(reader,&RBAppearanceTestKey,validation,OBJC_ASSOCIATION_RETAIN_NONATOMIC);[validation start:reader];
}
