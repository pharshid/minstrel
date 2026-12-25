#import <QuartzCore/QuartzCore.h>
#import "RBPlaybackControlsValidation.h"
#import "RBPlaybackControls.h"
#import "RBReadingUI.h"
#import "RBReaderStyle.h"
#import <DTCoreText/DTCoreTextConstants.h>
#import <DTCoreText/DTCoreTextLayoutFrame.h>
#import <DTCoreText/DTCoreTextLayoutLine.h>
#import <math.h>

static BOOL RBValidationPointForIndex(RBAccessibleTextView *view,NSUInteger index,CGFloat fraction,CGPoint *point) {
    for(DTCoreTextLayoutLine *line in view.attributedTextContentView.layoutFrame.lines){
        if(!NSLocationInRange(index,line.stringRange))continue;
        CGFloat a=[line offsetForStringIndex:(NSInteger)index],b=[line offsetForStringIndex:(NSInteger)index+1];
        if(!isfinite(a)||!isfinite(b)||fabs(b-a)<0.25)return NO;
        CGPoint local=CGPointMake(line.frame.origin.x+a+(b-a)*fraction,CGRectGetMidY(line.frame));
        *point=[view.attributedTextContentView convertPoint:local toView:view];return YES;
    }return NO;
}
static NSDictionary *RBValidationRect(CGRect rect) {
    return @{@"x":@(rect.origin.x),@"y":@(rect.origin.y),@"width":@(rect.size.width),@"height":@(rect.size.height)};
}

NSDictionary *RBValidatePlaybackControls(void) {
    NSCAssert([NSThread isMainThread],@"UIKit validation requires the main thread");
    NSMutableDictionary *checks=[NSMutableDictionary dictionary];
    RBPlaybackControls *view=[[RBPlaybackControls alloc] initWithFrame:CGRectMake(0,0,768,88)];
    void (^update)(RBPlaybackState,double,BOOL)=^(RBPlaybackState state,double time,BOOL following){[view updateState:state time:time duration:240 rate:1.5 following:following listeningAvailable:YES];};
    update(RBPlaybackPlaying,60,NO);
    NSArray *controls=@[view.playButton,view.backButton,view.forwardButton,view.rateButton,view.sleepButton,view.followButton,view.seekSlider];
    BOOL layoutOK=YES,labelsOK=YES,accessibilityOrderOK=YES,allVisible=YES;
    NSMutableArray *layoutDetails=[NSMutableArray array];
    for(NSNumber *width in @[@320,@375,@699,@700,@768,@1024]){
        BOOL wide=width.doubleValue>=700;CGFloat height=[RBPlaybackControls heightForWidth:width.doubleValue];
        view.frame=CGRectMake(0,0,width.doubleValue,height);[view setNeedsLayout];[view layoutIfNeeded];
        NSMutableArray *visible=[NSMutableArray array];
        for(UIView *control in controls){
            allVisible=allVisible&&!control.hidden&&!control.accessibilityElementsHidden;
            [visible addObject:control];CGRect rect=control.frame;
            layoutOK=layoutOK&&rect.size.width>=44&&rect.size.height>=44&&CGRectContainsRect(view.bounds,rect);
            labelsOK=labelsOK&&control.isAccessibilityElement&&control.accessibilityLabel.length>0;
        }
        for(NSUInteger i=0;i<visible.count;i++){
            UIView *control=visible[i];CGRect rect=control.frame;NSMutableArray *overlaps=[NSMutableArray array];
            for(NSUInteger j=i+1;j<visible.count;j++){
                CGRect overlap=CGRectIntersection(rect,[visible[j] frame]);
                layoutOK=layoutOK&&(CGRectIsNull(overlap)||CGRectIsEmpty(overlap));
                if(!CGRectIsNull(overlap)&&!CGRectIsEmpty(overlap))[overlaps addObject:@(j)];
            }
            [layoutDetails addObject:@{@"viewportWidth":width,@"index":@(i),@"class":NSStringFromClass([control class]),@"frame":RBValidationRect(rect),@"containerBounds":RBValidationRect(view.bounds),@"minimum44PointTarget":@(rect.size.width>=44&&rect.size.height>=44),@"insideContainer":@(CGRectContainsRect(view.bounds,rect)),@"label":control.accessibilityLabel?:@"",@"overlappingFollowingIndices":overlaps}];
        }
        NSArray *expected=wide?@[view.playButton,view.backButton,view.seekSlider,view.forwardButton,view.rateButton,view.sleepButton,view.followButton]:@[view.seekSlider,view.sleepButton,view.backButton,view.playButton,view.forwardButton,view.rateButton,view.followButton];
        accessibilityOrderOK=accessibilityOrderOK&&[view.accessibilityElements isEqual:expected];
        if(wide){
            layoutOK=layoutOK&&fabs(height-48)<.5&&fabs(view.sleepButton.frame.origin.y-2)<.5&&fabs(view.followButton.frame.origin.y-2)<.5;
        }else{
            layoutOK=layoutOK&&fabs(height-88)<.5&&fabs(view.followButton.frame.origin.y-44)<.5&&fabs(view.sleepButton.frame.origin.y)<.5&&fabs(view.followButton.frame.size.width-44)<.5;
        }
    }
    checks[@"allDockTargetsAtLeast44PointsAndNonOverlapping"]=@(layoutOK);
    checks[@"allDockActionsHaveAccessibilityLabels"]=@(labelsOK);
    checks[@"sleepAndFollowAlwaysVisible"]=@(allVisible);
    checks[@"dockAccessibilityOrderMatchesLayout"]=@(accessibilityOrderOK);
    checks[@"dockUses48PointWideAnd88PointNarrowLayouts"]=@([RBPlaybackControls heightForWidth:768]==48&&[RBPlaybackControls heightForWidth:700]==48&&[RBPlaybackControls heightForWidth:699]==88&&[RBPlaybackControls heightForWidth:320]==88);
    checks[@"obsoleteDrawerActionsRemoved"]=@(![view respondsToSelector:@selector(readingButton)]&&![view respondsToSelector:@selector(listeningButton)]&&![view respondsToSelector:@selector(moreButton)]&&view.accessibilityElements.count==7);
    checks[@"followAndSleepArePrimaryControls"]=@(view.sleepButton.bounds.size.width==44&&view.sleepButton.bounds.size.height==44&&view.followButton.bounds.size.width==44&&view.followButton.bounds.size.height==44);
    BOOL followIconVisible=YES;
    for(NSString *theme in @[@"day",@"sepia",@"night"]){
        [view applyReadingOptions:@{@"theme":theme}];
        for(NSNumber *width in @[@320,@768,@1024]){
            view.frame=CGRectMake(0,0,width.doubleValue,[RBPlaybackControls heightForWidth:width.doubleValue]);[view setNeedsLayout];[view layoutIfNeeded];
            for(NSNumber *following in @[@NO,@YES]){
                update(RBPlaybackPlaying,60,following.boolValue);
                UIButton *button=view.followButton;[button setNeedsLayout];[button layoutIfNeeded];
                UIImage *icon=[button imageForState:UIControlStateNormal];
                BOOL visible=!button.currentTitle.length&&icon.size.width==24&&icon==RBReaderIconForOptions(following.boolValue?@"follow":@"follow-off",24,@{@"theme":theme})&&
                    !button.hidden&&button.alpha>0&&!button.imageView.hidden&&CGRectContainsRect(button.bounds,button.imageView.frame);
                followIconVisible=followIconVisible&&visible;
            }
        }
    }
    checks[@"followOnOffIconsRemainVisibleInEveryThemeAndWidth"]=@(followIconVisible);
#ifdef RB_IOS6
    // The last update above left the dock playing on night paper.
    NSData *nightPause=UIImagePNGRepresentation([view.playButton imageForState:UIControlStateNormal]);
    NSData *nightSkip=UIImagePNGRepresentation([view.forwardButton imageForState:UIControlStateNormal]);
    update(RBPlaybackPaused,60,NO);
    NSData *nightPlay=UIImagePNGRepresentation([view.playButton imageForState:UIControlStateNormal]);
    [view applyReadingOptions:@{@"theme":@"day"}];
    NSData *dayPlay=UIImagePNGRepresentation([view.playButton imageForState:UIControlStateNormal]);
    NSData *daySkip=UIImagePNGRepresentation([view.forwardButton imageForState:UIControlStateNormal]);
    update(RBPlaybackPlaying,60,NO);
    NSData *dayPause=UIImagePNGRepresentation([view.playButton imageForState:UIControlStateNormal]);
    checks[@"classicPlaybackGlyphsFollowThemeAndState"]=@(nightPause.length&&nightSkip.length&&nightPlay.length&&
        dayPlay.length&&daySkip.length&&dayPause.length&&![nightPlay isEqual:dayPlay]&&![nightSkip isEqual:daySkip]&&
        ![nightPause isEqual:dayPause]&&![nightPlay isEqual:nightPause]&&![dayPlay isEqual:dayPause]);
#endif
    [view applyReadingOptions:@{@"theme":@"day"}];
    update(RBPlaybackPlaying,60,NO);UIImage *offBackground=[view.followButton backgroundImageForState:UIControlStateNormal];
    BOOL followOff=!view.followButton.selected&&!(view.followButton.accessibilityTraits&UIAccessibilityTraitSelected)&&[view.followButton.accessibilityValue hasPrefix:@"Off."];
    update(RBPlaybackPlaying,60,YES);
    BOOL followOn=view.followButton.selected&&(view.followButton.accessibilityTraits&UIAccessibilityTraitSelected)&&[view.followButton.accessibilityValue hasPrefix:@"On."]&&[view.followButton backgroundImageForState:UIControlStateNormal]!=offBackground;
    checks[@"followToggleHasDistinctOnOffStylesAndSelectedTrait"]=@(followOff&&followOn);
    // The difference must not depend on color alone.
    checks[@"followStatesUseDifferentShapes"]=@(![UIImagePNGRepresentation(RBReaderIcon(@"follow",24)) isEqual:UIImagePNGRepresentation(RBReaderIcon(@"follow-off",24))]);
    BOOL iconsReady=!RBReaderIcon(@"unknown-icon",24);
    for(NSString *name in [@"library contents appearance help more back forward scroll-up scroll-down play pause skip-back skip-forward sleep sleep-on follow follow-off bookmark search check close headphones caption expand collapse settings download note highlight vocabulary parallel backup select media continuous swap finish guide sync catalog" componentsSeparatedByString:@" "])
        iconsReady=iconsReady&&RBReaderIcon(name,24).size.width==24&&![UIImagePNGRepresentation(RBReaderIcon(name,24)) isEqual:UIImagePNGRepresentation(RBReaderIconForOptions(name,24,@{@"theme":@"night"}))];
    checks[@"everyIconRendersInDayAndNight"]=@(iconsReady);
    // The longest countdown must fit beside its icon in both layouts.
    BOOL timerFits=YES;
    for(NSNumber *width in @[@320,@768]){
        view.frame=CGRectMake(0,0,width.doubleValue,[RBPlaybackControls heightForWidth:width.doubleValue]);
        [view updateSleepMode:RBSleepCountdown remaining:7200 rewind:0 available:YES];[view setNeedsLayout];[view layoutIfNeeded];
        UIButton *button=view.sleepButton;[button layoutIfNeeded];CGSize needed=[button.titleLabel sizeThatFits:CGSizeMake(200,44)];
        timerFits=timerFits&&[button.currentTitle isEqual:@"120m"]&&button.selected&&CGRectContainsRect(button.bounds,button.titleLabel.frame)&&
            button.titleLabel.frame.size.width+.5>=needed.width&&CGRectGetMaxX(button.imageView.frame)<=CGRectGetMinX(button.titleLabel.frame)+.5&&
            !CGRectIntersectsRect(button.frame,view.followButton.frame)&&!CGRectIntersectsRect(button.frame,view.seekSlider.frame);
    }
    checks[@"longestSleepTimerFitsBesideIcon"]=@(timerFits);
    [view updateSleepMode:RBSleepCountdown remaining:65 rewind:15 available:YES];
    BOOL countdown=[[view.sleepButton titleForState:UIControlStateNormal] isEqual:@"2m"]&&[view.sleepButton.accessibilityValue containsString:@"2 minutes remaining"]&&[view.sleepButton.accessibilityValue containsString:@"15 seconds"]&&!view.sleepButton.hidden;
    [view updateSleepMode:RBSleepSectionEnd remaining:0 rewind:0 available:YES];
    BOOL sectionEnd=[[view.sleepButton titleForState:UIControlStateNormal] isEqual:@"End"]&&[view.sleepButton.accessibilityValue containsString:@"End of listening section"];
    [view updateSleepMode:RBSleepOff remaining:0 rewind:0 available:YES];
    checks[@"sleepTimerStatusRemainsVisibleAndAccessible"]=@(countdown&&sectionEnd&&![view.sleepButton titleForState:UIControlStateNormal].length&&!view.sleepButton.selected&&view.sleepButton.accessibilityLabel.length&&[view.sleepButton.accessibilityValue containsString:@"Automatic rewind: Off"]);
    BOOL clearance=YES;
    for(UIButton *button in @[view.playButton,view.rateButton,view.sleepButton,view.followButton]){
        [button layoutIfNeeded];unsigned char edge[4]={0};CGColorSpaceRef rgb=CGColorSpaceCreateDeviceRGB();
        CGContextRef c=CGBitmapContextCreate(edge,1,1,8,4,rgb,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);CGColorSpaceRelease(rgb);
        CGContextSetRGBFillColor(c,.09,.09,.09,1);CGContextFillRect(c,CGRectMake(0,0,1,1));
        CGContextTranslateCTM(c,-CGRectGetMidX(button.bounds),-1);[button.layer renderInContext:c];CGContextRelease(c);
        clearance=clearance&&edge[0]<32&&edge[1]<32&&edge[2]<32&&button.bounds.size.height>=44&&button.layer.borderWidth==0;
    }
    checks[@"visibleButtonPlatesLeaveClearanceInsideFullTouchFrames"]=@(clearance);
    checks[@"seekThumbUsesSmallThemeImageAndFullHeight"]=@(view.seekSlider.bounds.size.height>=44&&CGSizeEqualToSize([view.seekSlider thumbImageForState:UIControlStateNormal].size,CGSizeMake(24,24)));
    UIColor *nightHighlight=RBReaderNarrationHighlight(@{@"theme":@"night"}),*dayHighlight=RBReaderNarrationHighlight(@{@"theme":@"day"});
    checks[@"narrationHighlightUsesReducedThemeSpecificOpacity"]=@(CGColorGetAlpha(nightHighlight.CGColor)<.20&&CGColorGetAlpha(dayHighlight.CGColor)<.25&&![nightHighlight isEqual:dayHighlight]);
    [view applyReadingOptions:@{}];update(RBPlaybackPlaying,60,NO);
    __block NSUInteger playCount=0,rateCount=0,sleepCount=0,followCount=0;__block BOOL followValue=NO;
    NSMutableArray *skips=[NSMutableArray array];
    view.playPause=^{playCount++;};view.chooseRate=^{rateCount++;};view.chooseListeningOptions=^{sleepCount++;};view.followChanged=^(BOOL value){followCount++;followValue=value;};view.skipBySeconds=^(double value){[skips addObject:@(value)];};
    for(UIButton *button in @[view.playButton,view.backButton,view.forwardButton,view.rateButton,view.sleepButton,view.followButton])[button sendActionsForControlEvents:UIControlEventTouchUpInside];
    checks[@"primaryTransportSleepAndFollowCallbacks"]=@(playCount==1&&rateCount==1&&sleepCount==1&&followCount==1&&followValue&&[skips isEqual:@[@(-15),@30]]);
    __block NSUInteger seekCount=0;__block double requested=-1;
    view.seekToChapterTime=^(double value){seekCount++;requested=value;};
    [view.seekSlider sendActionsForControlEvents:UIControlEventTouchDown];view.seekSlider.value=90;[view.seekSlider sendActionsForControlEvents:UIControlEventValueChanged];
    update(RBPlaybackPlaying,66,NO);
    checks[@"scrubDoesNotSeekOrFollowClock"]=@(view.scrubbing&&seekCount==0&&fabs(view.seekSlider.value-90)<0.001);
    [view.seekSlider sendActionsForControlEvents:UIControlEventTouchUpInside];[view.seekSlider sendActionsForControlEvents:UIControlEventTouchUpOutside];
    checks[@"scrubCommitsOnceInSourceSeconds"]=@(!view.scrubbing&&seekCount==1&&fabs(requested-90)<0.001);
    [view.seekSlider sendActionsForControlEvents:UIControlEventTouchDown];view.seekSlider.value=140;[view.seekSlider sendActionsForControlEvents:UIControlEventValueChanged];update(RBPlaybackPlaying,100,NO);
    [view.seekSlider sendActionsForControlEvents:UIControlEventTouchCancel];
    checks[@"scrubCancelRestoresLatestClock"]=@(!view.scrubbing&&seekCount==1&&fabs(view.seekSlider.value-100)<0.001);
    [view.seekSlider accessibilityIncrement];BOOL increment=seekCount==2&&fabs(requested-115)<0.001;
    [view.seekSlider accessibilityDecrement];BOOL decrement=seekCount==3&&fabs(requested-100)<0.001;
    view.seekSlider.value=235;[view.seekSlider accessibilityIncrement];
    checks[@"accessibilitySeekAdjustsAndClamps"]=@(increment&&decrement&&seekCount==4&&fabs(requested-240)<0.001&&view.seekSlider.accessibilityValue.length>0);
    update(RBPlaybackLoading,120,NO);[view.seekSlider accessibilityIncrement];[view.playButton sendActionsForControlEvents:UIControlEventTouchUpInside];
    checks[@"loadingAllowsPauseButNotSeekOrSkip"]=@(seekCount==4&&playCount==2&&!view.seekSlider.enabled&&!view.backButton.enabled&&!view.forwardButton.enabled&&view.playButton.enabled&&view.rateButton.enabled&&[view.playButton.accessibilityValue isEqual:@"Loading"]&&[view.playButton.accessibilityLabel isEqual:@"Pause pending narration"]);
    [view updateState:RBPlaybackFailed time:0 duration:0 rate:1 following:NO listeningAvailable:NO];
    checks[@"failedWithoutListeningPositionDisablesPlay"]=@(!view.playButton.enabled&&!view.followButton.enabled);
    [view updateState:RBPlaybackFailed time:120 duration:240 rate:1.5 following:NO listeningAvailable:YES];
    checks[@"savedListeningPositionRestoresPlayWithoutExtraResumeButton"]=@(view.playButton.enabled&&view.followButton.enabled&&!view.seekSlider.enabled&&!view.backButton.enabled&&!view.forwardButton.enabled&&view.accessibilityElements.count==7);
    [view updateState:RBPlaybackPaused time:.1 duration:.4 rate:2 following:YES listeningAvailable:YES];
    checks[@"shortSectionKeepsExactSeekRange"]=@(fabs(view.seekSlider.maximumValue-.4)<.0001);
    checks[@"sourceSecondsUnaffectedByRate"]=@(fabs(view.seekSlider.value-.1)<.0001);
    __block double chosenRate=1;
    RBPlaybackRateController *rateEditor=[[RBPlaybackRateController alloc] initWithRate:1 changed:^(double value){chosenRate=value;}];(void)rateEditor.view;
    NSIndexPath *adjustmentPath=[NSIndexPath indexPathForRow:0 inSection:0];
    UITableViewCell *adjustmentCell=[rateEditor tableView:rateEditor.tableView cellForRowAtIndexPath:adjustmentPath];NSArray *adjustments=adjustmentCell.accessoryView.subviews;
    BOOL rateTargets=adjustments.count==2;
    for(UIView *adjustment in adjustments)rateTargets=rateTargets&&[adjustment isKindOfClass:[UIButton class]]&&adjustment.bounds.size.width>=44&&adjustment.bounds.size.height>=44&&adjustment.accessibilityLabel.length>0;
    checks[@"speedAdjustmentsUse44PointTargets"]=@(rateTargets);
    if(rateTargets){
        [(UIButton *)adjustments[0] sendActionsForControlEvents:UIControlEventTouchUpInside];BOOL decreased=fabs(chosenRate-.95)<.001;
        [(UIButton *)adjustments[1] sendActionsForControlEvents:UIControlEventTouchUpInside];BOOL increased=fabs(chosenRate-1)<.001;
        [rateEditor tableView:rateEditor.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:1]];
        adjustmentCell=[rateEditor tableView:rateEditor.tableView cellForRowAtIndexPath:adjustmentPath];BOOL minimum=fabs(chosenRate-.5)<.001&&![(UIButton *)adjustmentCell.accessoryView.subviews[0] isEnabled];
        [rateEditor tableView:rateEditor.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:6 inSection:1]];
        adjustmentCell=[rateEditor tableView:rateEditor.tableView cellForRowAtIndexPath:adjustmentPath];BOOL maximum=fabs(chosenRate-2)<.001&&![(UIButton *)adjustmentCell.accessoryView.subviews[1] isEnabled];
        checks[@"speedAdjustmentsClampAndPreset"]=@(decreased&&increased&&minimum&&maximum);
    }else checks[@"speedAdjustmentsClampAndPreset"]=@NO;
    NSDictionary *ranges=@{@"outer":[NSValue valueWithRange:NSMakeRange(0,100)],@"inner":[NSValue valueWithRange:NSMakeRange(20,10)],@"later":[NSValue valueWithRange:NSMakeRange(120,10)]};
    NSArray *cues=@[@{@"fragment":@"outer"},@{@"fragment":@"inner"},@{@"fragment":@"inner"},@{@"fragment":@"later"}];
    checks[@"tapMapsNarrowestTimedRange"]=@(RBNarrationCueAtTextIndex(25,cues,ranges)==1&&RBNarrationCueAtTextIndex(10,cues,ranges)==0&&RBNarrationCueAtTextIndex(125,cues,ranges)==3);
    checks[@"tapRejectsUntimedAndMissingText"]=@(RBNarrationCueAtTextIndex(110,cues,ranges)==NSNotFound&&RBNarrationCueAtTextIndex(NSNotFound,cues,ranges)==NSNotFound&&RBNarrationCueAtTextIndex(10,@[@{@"fragment":@"missing"}],ranges)==NSNotFound);
    RBAccessibleTextView *textView=[[RBAccessibleTextView alloc] initWithFrame:CGRectMake(0,0,320,160)];
    textView.contentInset=UIEdgeInsetsMake(16,16,16,16);textView.scrollEnabled=NO;
    NSMutableAttributedString *sample=[[NSMutableAttributedString alloc] initWithString:@"Alpha beta. Link words.\nGamma delta." attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:20],NSForegroundColorAttributeName:[UIColor blackColor]}];
    NSRange linked=[sample.string rangeOfString:@"Link words"];
    [sample addAttribute:DTLinkAttribute value:[NSURL URLWithString:@"https://example.invalid/note"] range:linked];
    textView.attributedString=sample;[textView layoutIfNeeded];[textView.attributedTextContentView layoutIfNeeded];
    CGPoint glyphPoint=CGPointZero,linkPoint=CGPointZero;
    BOOL glyphFound=RBValidationPointForIndex(textView,2,0.25,&glyphPoint),linkFound=RBValidationPointForIndex(textView,linked.location+2,0.25,&linkPoint);
    NSUInteger hit=glyphFound?[textView narrationTextIndexAtPoint:glyphPoint]:NSNotFound;
    checks[@"tapHitsNativeVisibleGlyph"]=@(glyphFound&&hit<5);
    checks[@"tapRejectsNativeLink"]=@(linkFound&&[textView narrationTextIndexAtPoint:linkPoint]==NSNotFound);
    CGPoint boundaryPoint=CGPointZero,spacePoint=CGPointZero;
    BOOL boundaryFound=RBValidationPointForIndex(textView,4,0.8,&boundaryPoint),spaceFound=RBValidationPointForIndex(textView,5,0.8,&spacePoint);
    checks[@"tapTrailingGlyphStaysInCue"]=@(boundaryFound&&[textView narrationTextIndexAtPoint:boundaryPoint]==4);
    checks[@"tapRejectsWhitespace"]=@(spaceFound&&[textView narrationTextIndexAtPoint:spacePoint]==NSNotFound);
    CGPoint margin=CGPointMake(CGRectGetMinX(textView.bounds)+1,glyphPoint.y);
    checks[@"tapRejectsMarginAndOffscreen"]=@(glyphFound&&[textView narrationTextIndexAtPoint:margin]==NSNotFound&&[textView narrationTextIndexAtPoint:CGPointMake(-100,-100)]==NSNotFound);
    BOOL ok=YES;for(NSNumber *result in checks.allValues)ok=ok&&result.boolValue;
    return @{@"ok":@(ok),@"checks":checks,@"layoutDetails":layoutDetails,@"followTitleDetails":@[],@"scope":@"Native controls and programmatic accessibility actions; no physical rotation, headphone button events, VoiceOver speech or gestures"};
}
