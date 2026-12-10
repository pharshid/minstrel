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
    void (^update)(RBPlaybackState,double)=^(RBPlaybackState state,double time){[view updateState:state time:time duration:240 rate:1.5 following:NO readingAvailable:YES listeningAvailable:YES];};
    update(RBPlaybackPlaying,60);
    NSArray *controls=@[view.backButton,view.playButton,view.forwardButton,view.rateButton,view.sleepButton,view.readingButton,view.listeningButton,view.followButton,view.seekSlider,view.moreButton];
    BOOL layoutOK=YES,labelsOK=YES,accessibilityOrderOK=YES,compactVisibilityOK=YES,expandedVisibilityOK=YES;
    NSMutableArray *layoutDetails=[NSMutableArray array];
    for(NSNumber *width in @[@320,@375,@699,@700,@768,@1024]){
        NSArray *states=width.doubleValue>=700?@[@NO,@YES]:@[@NO];
        for(NSNumber *expanded in states){
            BOOL wide=width.doubleValue>=700,showSecondary=!wide||expanded.boolValue;
            CGFloat height=[RBPlaybackControls heightForWidth:width.doubleValue expanded:expanded.boolValue];
            view.expanded=expanded.boolValue;view.frame=CGRectMake(0,0,width.doubleValue,height);[view setNeedsLayout];[view layoutIfNeeded];
            NSMutableArray *visible=[NSMutableArray array];
            for(UIView *control in controls){
                if(control.hidden){
                    if(control==view.moreButton)compactVisibilityOK=compactVisibilityOK&&(!wide&&control.accessibilityElementsHidden);
                    else compactVisibilityOK=compactVisibilityOK&&wide&&!showSecondary&&control.accessibilityElementsHidden;
                    continue;
                }
                if(control==view.moreButton)compactVisibilityOK=compactVisibilityOK&&wide&&!control.accessibilityElementsHidden;
                else if(control==view.sleepButton||control==view.readingButton||control==view.listeningButton||control==view.followButton)
                    compactVisibilityOK=compactVisibilityOK&&showSecondary&&!control.accessibilityElementsHidden;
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
                [layoutDetails addObject:@{@"viewportWidth":width,@"expanded":expanded,@"index":@(i),@"class":NSStringFromClass([control class]),@"frame":RBValidationRect(rect),@"containerBounds":RBValidationRect(view.bounds),@"minimum44PointTarget":@(rect.size.width>=44&&rect.size.height>=44),@"insideContainer":@(CGRectContainsRect(view.bounds,rect)),@"label":control.accessibilityLabel?:@"",@"overlappingFollowingIndices":overlaps}];
            }
            NSArray *expected=wide?(expanded.boolValue?@[view.playButton,view.backButton,view.seekSlider,view.forwardButton,view.rateButton,view.moreButton,view.sleepButton,view.readingButton,view.listeningButton,view.followButton]:@[view.playButton,view.backButton,view.seekSlider,view.forwardButton,view.rateButton,view.moreButton]):@[view.seekSlider,view.backButton,view.playButton,view.forwardButton,view.rateButton,view.sleepButton,view.readingButton,view.listeningButton,view.followButton];
            accessibilityOrderOK=accessibilityOrderOK&&[view.accessibilityElements isEqual:expected];
            if(wide&&!expanded.boolValue)compactVisibilityOK=compactVisibilityOK&&view.sleepButton.hidden&&view.readingButton.hidden&&view.listeningButton.hidden&&view.followButton.hidden&&view.moreButton.hidden==NO;
            if(wide&&expanded.boolValue)expandedVisibilityOK=expandedVisibilityOK&&!view.sleepButton.hidden&&!view.readingButton.hidden&&!view.listeningButton.hidden&&!view.followButton.hidden&&view.moreButton.hidden==NO;
            if(!wide)compactVisibilityOK=compactVisibilityOK&&view.moreButton.hidden&&!view.sleepButton.hidden&&!view.readingButton.hidden&&!view.listeningButton.hidden&&!view.followButton.hidden;
        }
    }
    checks[@"portraitLandscapeCompactTargets"]=@(layoutOK);
    checks[@"allActionsHaveAccessibilityLabels"]=@(labelsOK);
    checks[@"compactDockHidesSecondaryActionsAccessibly"]=@(compactVisibilityOK);
    checks[@"expandedDockRestoresSecondaryActions"]=@(expandedVisibilityOK);
    checks[@"compactDockReclaimsVerticalSpace"]=@([RBPlaybackControls heightForWidth:768 expanded:NO]==48&&[RBPlaybackControls heightForWidth:768 expanded:YES]==96&&[RBPlaybackControls heightForWidth:699 expanded:NO]==132);
    checks[@"transportSymbolsAndSeparatePositionActions"]=@([view.backButton imageForState:UIControlStateNormal]!=nil&&[view.forwardButton imageForState:UIControlStateNormal]!=nil&&[view.playButton imageForState:UIControlStateNormal]!=nil&&[view.moreButton imageForState:UIControlStateNormal]!=nil&&[[view.readingButton titleForState:UIControlStateNormal] isEqual:@"Reading place"]&&[[view.listeningButton titleForState:UIControlStateNormal] isEqual:@"Resume audio"]);
    checks[@"voiceOverFollowsVisualControlOrder"]=@(accessibilityOrderOK);
    BOOL followTitleVisible=YES;NSMutableArray *followTitleDetails=[NSMutableArray array];
    for(NSString *theme in @[@"day",@"sepia",@"night"]){
        [view applyReadingOptions:@{@"theme":theme}];
        for(NSNumber *width in @[@320,@768,@1024]){
            view.expanded=width.doubleValue>=700;
            view.frame=CGRectMake(0,0,width.doubleValue,[RBPlaybackControls heightForWidth:width.doubleValue expanded:view.expanded]);
            for(NSNumber *following in @[@NO,@YES]){
                [view updateState:RBPlaybackPlaying time:60 duration:240 rate:1.5 following:following.boolValue readingAvailable:YES listeningAvailable:YES];
                [view setNeedsLayout];[view layoutIfNeeded];
                UIButton *button=view.followButton;NSString *enabledTitle=button.currentTitle?:@"";
                button.enabled=NO;[button setNeedsLayout];[button layoutIfNeeded];
                UILabel *label=button.titleLabel;
                NSString *expectedTitle=following.boolValue?@"Follow: On":@"Follow: Off";
                BOOL visible=[enabledTitle isEqual:expectedTitle]&&[button.currentTitle isEqual:expectedTitle]&&[label.text isEqual:expectedTitle]&&label.numberOfLines==1&&!button.hidden&&button.alpha>0&&!label.hidden&&label.alpha>0&&label.bounds.size.width>0&&label.bounds.size.height>0&&CGRectContainsRect(button.bounds,label.frame)&&label.textColor&&CGColorGetAlpha(label.textColor.CGColor)>0;
                followTitleVisible=followTitleVisible&&visible;
                [followTitleDetails addObject:@{@"theme":theme,@"viewportWidth":width,@"following":following,@"visible":@(visible),@"buttonClass":NSStringFromClass([button class]),@"state":@(button.state),@"enabledTitle":enabledTitle,@"currentTitle":button.currentTitle?:@"",@"normalTitle":[button titleForState:UIControlStateNormal]?:@"",@"disabledTitle":[button titleForState:UIControlStateDisabled]?:@"",@"labelText":label.text?:@"",@"labelAttributedText":label.attributedText.string?:@"",@"buttonBounds":RBValidationRect(button.bounds),@"labelFrame":RBValidationRect(label.frame),@"labelBounds":RBValidationRect(label.bounds),@"buttonHidden":@(button.hidden),@"buttonAlpha":@(button.alpha),@"labelHidden":@(label.hidden),@"labelAlpha":@(label.alpha),@"labelLines":@(label.numberOfLines),@"labelColor":label.textColor.description?:@"",@"currentTitleColor":button.currentTitleColor.description?:@""}];
            }
        }
    }
    checks[@"disabledFollowKeepsVisibleTitle"]=@(followTitleVisible);
    [view applyReadingOptions:@{@"theme":@"day"}];
    [view updateState:RBPlaybackPlaying time:60 duration:240 rate:1.5 following:NO readingAvailable:YES listeningAvailable:YES];
    UIImage *followOffBackground=[view.followButton backgroundImageForState:UIControlStateNormal];
    BOOL followOff=!view.followButton.selected&&!(view.followButton.accessibilityTraits&UIAccessibilityTraitSelected);
    [view updateState:RBPlaybackPlaying time:60 duration:240 rate:1.5 following:YES readingAvailable:YES listeningAvailable:YES];
    BOOL followOn=view.followButton.selected&&(view.followButton.accessibilityTraits&UIAccessibilityTraitSelected)&&
        [view.followButton backgroundImageForState:UIControlStateNormal]!=followOffBackground;
    checks[@"followToggleHasDistinctOnOffStylesAndSelectedTrait"]=@(followOff&&followOn);
    view.expanded=NO;UIImage *moreOffBackground=[view.moreButton backgroundImageForState:UIControlStateNormal];
    view.expanded=YES;
    checks[@"moreToggleHasDistinctExpandedAndCollapsedStyles"]=@(view.moreButton.selected&&
        [view.moreButton backgroundImageForState:UIControlStateNormal]!=moreOffBackground);
    [view applyReadingOptions:@{@"theme":@"night"}];view.expanded=YES;
    view.frame=CGRectMake(0,0,768,[RBPlaybackControls heightForWidth:768 expanded:YES]);[view layoutIfNeeded];
    // Render the actual selected control over the night background. The
    // previously reported iOS system-button white fill must not appear.
    unsigned char pixel[4]={0};CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGContextRef context=CGBitmapContextCreate(pixel,1,1,8,4,space,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    CGContextSetRGBFillColor(context,.09,.09,.09,1);CGContextFillRect(context,CGRectMake(0,0,1,1));
    CGContextTranslateCTM(context,-8,-22);[view.moreButton.layer renderInContext:context];CGContextRelease(context);
    checks[@"nightExpandedToggleRendersSubtleNotSolidAccent"]=@(view.moreButton.buttonType==UIButtonTypeCustom&&pixel[0]<100&&pixel[1]<110&&pixel[2]<130);
    // Actual rendered edge pixels must remain the theme background, rather
    // than a border painted at the edge of a 44pt target.
    BOOL clearance=YES;
    for(UIButton *button in @[view.playButton,view.rateButton,view.moreButton,view.sleepButton,view.readingButton,view.listeningButton,view.followButton]){
        [button layoutIfNeeded];
        unsigned char edge[4]={0};CGColorSpaceRef rgb=CGColorSpaceCreateDeviceRGB();
        CGContextRef c=CGBitmapContextCreate(edge,1,1,8,4,rgb,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);CGColorSpaceRelease(rgb);
        CGContextSetRGBFillColor(c,.09,.09,.09,1);CGContextFillRect(c,CGRectMake(0,0,1,1));
        CGContextTranslateCTM(c,-CGRectGetMidX(button.bounds),-1);[button.layer renderInContext:c];CGContextRelease(c);
        clearance=clearance&&edge[0]<32&&edge[1]<32&&edge[2]<32&&button.bounds.size.height>=44&&button.layer.borderWidth==0;
    }
    checks[@"visibleButtonPlatesLeaveClearanceInsideFullTouchFrames"]=@(clearance);
    checks[@"seekThumbUsesSmallThemeImageAndFullHeight"]=@(view.seekSlider.bounds.size.height>=44&&CGSizeEqualToSize([view.seekSlider thumbImageForState:UIControlStateNormal].size,CGSizeMake(24,24)));
    UIColor *nightHighlight=RBReaderNarrationHighlight(@{@"theme":@"night"}),*dayHighlight=RBReaderNarrationHighlight(@{@"theme":@"day"});
    checks[@"narrationHighlightUsesReducedThemeSpecificOpacity"]=@(CGColorGetAlpha(nightHighlight.CGColor)<.20&&CGColorGetAlpha(dayHighlight.CGColor)<.25&&![nightHighlight isEqual:dayHighlight]);
    checks[@"secondaryRowUsesCompactChipsAndRetainsTargets"]=@(view.followButton.bounds.size.width==112&&view.followButton.bounds.size.height==44&&view.sleepButton.bounds.size.width==76);
    view.canAutoCollapse=^BOOL{return YES;};[view setValue:@([NSProcessInfo processInfo].systemUptime-11) forKey:@"lastInteraction"];
    [view collapseIfIdle];
    checks[@"idleCollapseRespectsVoiceOverAndReclaimsSpace"]=@(UIAccessibilityIsVoiceOverRunning()?view.expanded:!view.expanded);
    view.canAutoCollapse=nil;
    [view applyReadingOptions:@{}];update(RBPlaybackPlaying,60);
    // Establish the starting state before counting user callbacks. The idle
    // collapse check above deliberately leaves this dock collapsed unless
    // VoiceOver is running.
    view.expanded=YES;
    __block NSUInteger playCount=0,rateCount=0,sleepCount=0,readCount=0,listenCount=0,followCount=0,expansionCount=0;
    __block BOOL followValue=NO,expansionValue=NO;
    NSMutableArray *skips=[NSMutableArray array];
    view.playPause=^{playCount++;};view.chooseRate=^{rateCount++;};view.chooseListeningOptions=^{sleepCount++;};view.resumeReading=^{readCount++;};view.resumeListening=^{listenCount++;};view.followChanged=^(BOOL value){followCount++;followValue=value;};view.expansionChanged=^(BOOL value){expansionCount++;expansionValue=value;};view.skipBySeconds=^(double value){[skips addObject:@(value)];};
    view.frame=CGRectMake(0,0,768,[RBPlaybackControls heightForWidth:768 expanded:YES]);[view layoutIfNeeded];
    [view updateSleepMode:RBSleepCountdown remaining:65 rewind:15 available:YES];
    for(UIButton *button in @[view.playButton,view.backButton,view.forwardButton,view.rateButton,view.sleepButton,view.readingButton,view.listeningButton,view.followButton])[button sendActionsForControlEvents:UIControlEventTouchUpInside];
    [view.moreButton sendActionsForControlEvents:UIControlEventTouchUpInside];[view layoutIfNeeded];
    BOOL sleepBadgeVisible=NO;for(UIView *subview in view.moreButton.subviews)if([subview.accessibilityIdentifier isEqual:@"reader.playback.sleep-indicator"])sleepBadgeVisible=!subview.hidden&&!subview.userInteractionEnabled&&CGRectContainsRect(view.moreButton.bounds,subview.frame)&&subview.bounds.size.width>=6&&subview.bounds.size.width<=8;
    BOOL collapsed=expansionCount==1&&!expansionValue&&view.moreButton.hidden==NO&&view.sleepButton.hidden&&sleepBadgeVisible&&[view.moreButton.accessibilityValue containsString:@"Sleep timer: 2 minutes remaining"];
    [view.moreButton sendActionsForControlEvents:UIControlEventTouchUpInside];[view layoutIfNeeded];BOOL expanded=expansionCount==2&&expansionValue&&!view.sleepButton.hidden&&[view.moreButton.accessibilityValue containsString:@"Expanded"];
    checks[@"transportAndPositionCallbacks"]=@(playCount==1&&rateCount==1&&sleepCount==1&&readCount==1&&listenCount==1&&followCount==1&&followValue&&[skips isEqual:@[@(-15),@30]]);
    checks[@"expandControlTogglesSecondaryActions"]=@(collapsed&&expanded&&[[view.moreButton accessibilityLabel] isEqual:@"Hide more playback controls"]);
    checks[@"sleepCountdownAndRewindLabel"]=@([[view.sleepButton titleForState:UIControlStateNormal] isEqual:@"2m"]&&[view.sleepButton.accessibilityValue containsString:@"15 seconds"]);
    [view updateSleepMode:RBSleepSectionEnd remaining:0 rewind:0 available:YES];
    checks[@"sleepSectionModeLabel"]=@([[view.sleepButton titleForState:UIControlStateNormal] isEqual:@"End"]&&[view.sleepButton.accessibilityValue containsString:@"End of listening section"]);
    __block NSUInteger seekCount=0;__block double requested=-1;
    view.seekToChapterTime=^(double value){seekCount++;requested=value;};
    [view.seekSlider sendActionsForControlEvents:UIControlEventTouchDown];
    view.seekSlider.value=90;[view.seekSlider sendActionsForControlEvents:UIControlEventValueChanged];
    update(RBPlaybackPlaying,66);
    checks[@"scrubDoesNotSeekOrFollowClock"]=@(view.scrubbing&&seekCount==0&&fabs(view.seekSlider.value-90)<0.001);
    [view.seekSlider sendActionsForControlEvents:UIControlEventTouchUpInside];
    [view.seekSlider sendActionsForControlEvents:UIControlEventTouchUpOutside];
    checks[@"scrubCommitsOnceInSourceSeconds"]=@(!view.scrubbing&&seekCount==1&&fabs(requested-90)<0.001);
    [view.seekSlider sendActionsForControlEvents:UIControlEventTouchDown];
    view.seekSlider.value=140;[view.seekSlider sendActionsForControlEvents:UIControlEventValueChanged];
    update(RBPlaybackPlaying,100);
    [view.seekSlider sendActionsForControlEvents:UIControlEventTouchCancel];
    checks[@"scrubCancelRestoresLatestClock"]=@(!view.scrubbing&&seekCount==1&&fabs(view.seekSlider.value-100)<0.001);
    [view.seekSlider accessibilityIncrement];BOOL increment=seekCount==2&&fabs(requested-115)<0.001;
    [view.seekSlider accessibilityDecrement];BOOL decrement=seekCount==3&&fabs(requested-100)<0.001;
    view.seekSlider.value=235;[view.seekSlider accessibilityIncrement];
    checks[@"accessibilitySeekAdjustsAndClamps"]=@(increment&&decrement&&seekCount==4&&fabs(requested-240)<0.001&&view.seekSlider.accessibilityValue.length>0);
    update(RBPlaybackLoading,120);[view.seekSlider accessibilityIncrement];
    [view.playButton sendActionsForControlEvents:UIControlEventTouchUpInside];
    checks[@"loadingAllowsPauseButNotSeekOrSkip"]=@(seekCount==4&&playCount==2&&!view.seekSlider.enabled&&!view.backButton.enabled&&!view.forwardButton.enabled&&!view.listeningButton.enabled&&view.playButton.enabled&&view.rateButton.enabled&&[view.playButton imageForState:UIControlStateNormal]!=nil&&[view.playButton.accessibilityValue isEqual:@"Loading"]&&[view.playButton.accessibilityLabel isEqual:@"Pause pending narration"]);
    [view updateState:RBPlaybackFailed time:0 duration:0 rate:1 following:NO readingAvailable:YES listeningAvailable:NO];
    checks[@"failedWithoutListeningPositionDisablesPlay"]=@(!view.playButton.enabled);
    BOOL savedAnchorRestores=YES;
    for(NSNumber *stateValue in @[@(RBPlaybackIdle),@(RBPlaybackFailed)]){
        RBPlaybackState state=stateValue.integerValue;
        // Failed retains a nonzero old timeline here, proving the state gate
        // matters independently of the zero-duration Idle case.
        [view updateState:state time:state==RBPlaybackIdle?0:120 duration:state==RBPlaybackIdle?0:240 rate:1.5 following:NO readingAvailable:YES listeningAvailable:YES];
        NSUInteger beforePlay=playCount,beforeListen=listenCount,beforeSeek=seekCount;
        [view.playButton sendActionsForControlEvents:UIControlEventTouchUpInside];
        [view.listeningButton sendActionsForControlEvents:UIControlEventTouchUpInside];
        [view.seekSlider accessibilityIncrement];
        savedAnchorRestores=savedAnchorRestores&&view.playButton.enabled&&view.listeningButton.enabled&&view.followButton.enabled&&view.rateButton.enabled&&!view.backButton.enabled&&!view.forwardButton.enabled&&!view.seekSlider.enabled&&[view.playButton imageForState:UIControlStateNormal]!=nil&&[view.playButton.accessibilityLabel isEqual:@"Play narration"]&&playCount==beforePlay+1&&listenCount==beforeListen+1&&seekCount==beforeSeek;
    }
    checks[@"savedListeningAnchorRestoresBeforeTimelineTransport"]=@(savedAnchorRestores);
    [view updateState:RBPlaybackPaused time:0.1 duration:0.4 rate:2 following:YES readingAvailable:YES listeningAvailable:YES];
    checks[@"shortSectionKeepsExactSeekRange"]=@(fabs(view.seekSlider.maximumValue-0.4)<0.0001);
    checks[@"sourceSecondsUnaffectedByRate"]=@(fabs(view.seekSlider.value-0.1)<0.0001);
    __block double chosenRate=1;
    RBPlaybackRateController *rateEditor=[[RBPlaybackRateController alloc] initWithRate:1 changed:^(double value){chosenRate=value;}];
    (void)rateEditor.view;
    NSIndexPath *adjustmentPath=[NSIndexPath indexPathForRow:0 inSection:0];
    UITableViewCell *adjustmentCell=[rateEditor tableView:rateEditor.tableView cellForRowAtIndexPath:adjustmentPath];
    NSArray *adjustments=adjustmentCell.accessoryView.subviews;
    BOOL rateTargets=adjustments.count==2;
    for(UIView *adjustment in adjustments)rateTargets=rateTargets&&[adjustment isKindOfClass:[UIButton class]]&&adjustment.bounds.size.width>=44&&adjustment.bounds.size.height>=44&&adjustment.accessibilityLabel.length>0;
    checks[@"speedAdjustmentsUse44PointTargets"]=@(rateTargets);
    if(rateTargets){
        [(UIButton *)adjustments[0] sendActionsForControlEvents:UIControlEventTouchUpInside];BOOL decreased=fabs(chosenRate-0.95)<0.001;
        [(UIButton *)adjustments[1] sendActionsForControlEvents:UIControlEventTouchUpInside];BOOL increased=fabs(chosenRate-1)<0.001;
        [rateEditor tableView:rateEditor.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:1]];
        adjustmentCell=[rateEditor tableView:rateEditor.tableView cellForRowAtIndexPath:adjustmentPath];
        BOOL minimum=fabs(chosenRate-0.5)<0.001&&![(UIButton *)adjustmentCell.accessoryView.subviews[0] isEnabled];
        [rateEditor tableView:rateEditor.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:6 inSection:1]];
        adjustmentCell=[rateEditor tableView:rateEditor.tableView cellForRowAtIndexPath:adjustmentPath];
        BOOL maximum=fabs(chosenRate-2)<0.001&&![(UIButton *)adjustmentCell.accessoryView.subviews[1] isEnabled];
        checks[@"speedAdjustmentsAndBounds"]=@(decreased&&increased&&minimum&&maximum);
    }else checks[@"speedAdjustmentsAndBounds"]=@NO;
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
    return @{@"ok":@(ok),@"checks":checks,@"layoutDetails":layoutDetails,@"followTitleDetails":followTitleDetails,@"scope":@"Native controls and programmatic accessibility actions; no physical rotation, headphone button events, VoiceOver speech or gestures"};
}
