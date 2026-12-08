#import "RBPlaybackControlsValidation.h"
#import "RBPlaybackControls.h"
#import "RBReadingUI.h"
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
    NSArray *controls=@[view.backButton,view.playButton,view.forwardButton,view.rateButton,view.sleepButton,view.readingButton,view.listeningButton,view.followButton,view.seekSlider];
    BOOL layoutOK=YES,labelsOK=YES;NSMutableArray *layoutDetails=[NSMutableArray array];
    for(NSNumber *width in @[@768,@1024,@320]){
        view.frame=CGRectMake(0,0,width.doubleValue,[RBPlaybackControls heightForWidth:width.doubleValue]);[view setNeedsLayout];[view layoutIfNeeded];
        for(NSUInteger i=0;i<controls.count;i++){
            UIView *control=controls[i];CGRect rect=control.frame;
            layoutOK=layoutOK&&rect.size.width>=44&&rect.size.height>=44&&CGRectContainsRect(view.bounds,rect);
            labelsOK=labelsOK&&control.isAccessibilityElement&&control.accessibilityLabel.length>0;
            NSMutableArray *overlaps=[NSMutableArray array];
            for(NSUInteger j=i+1;j<controls.count;j++){
                CGRect other=[controls[j] frame];CGRect overlap=CGRectIntersection(rect,other);
                layoutOK=layoutOK&&(CGRectIsNull(overlap)||CGRectIsEmpty(overlap));
                if(!CGRectIsNull(overlap)&&!CGRectIsEmpty(overlap))[overlaps addObject:@(j)];
            }
            [layoutDetails addObject:@{@"viewportWidth":width,@"index":@(i),@"class":NSStringFromClass([control class]),@"frame":RBValidationRect(rect),@"controlBounds":RBValidationRect(control.bounds),@"containerBounds":RBValidationRect(view.bounds),@"minimum44PointTarget":@(rect.size.width>=44&&rect.size.height>=44),@"insideContainer":@(CGRectContainsRect(view.bounds,rect)),@"isAccessibilityElement":@(control.isAccessibilityElement),@"label":control.accessibilityLabel?:@"",@"overlappingFollowingIndices":overlaps}];
        }
    }
    checks[@"portraitLandscapeCompactTargets"]=@(layoutOK);
    checks[@"allActionsHaveAccessibilityLabels"]=@(labelsOK);
    __block NSUInteger playCount=0,rateCount=0,sleepCount=0,readCount=0,listenCount=0,followCount=0;
    __block BOOL followValue=NO;
    NSMutableArray *skips=[NSMutableArray array];
    view.playPause=^{playCount++;};view.chooseRate=^{rateCount++;};view.chooseListeningOptions=^{sleepCount++;};view.resumeReading=^{readCount++;};view.resumeListening=^{listenCount++;};view.followChanged=^(BOOL value){followCount++;followValue=value;};view.skipBySeconds=^(double value){[skips addObject:@(value)];};
    [view updateSleepMode:RBSleepCountdown remaining:65 rewind:15 available:YES];
    for(UIButton *button in @[view.playButton,view.backButton,view.forwardButton,view.rateButton,view.sleepButton,view.readingButton,view.listeningButton,view.followButton])[button sendActionsForControlEvents:UIControlEventTouchUpInside];
    checks[@"transportAndPositionCallbacks"]=@(playCount==1&&rateCount==1&&sleepCount==1&&readCount==1&&listenCount==1&&followCount==1&&followValue&&[skips isEqual:@[@(-15),@30]]);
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
    checks[@"loadingAllowsPauseButNotSeekOrSkip"]=@(seekCount==4&&playCount==2&&!view.seekSlider.enabled&&!view.backButton.enabled&&!view.forwardButton.enabled&&!view.listeningButton.enabled&&view.playButton.enabled&&view.rateButton.enabled&&[[view.playButton titleForState:UIControlStateNormal] isEqual:@"Pause"]&&[view.playButton.accessibilityLabel isEqual:@"Pause pending narration"]);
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
        savedAnchorRestores=savedAnchorRestores&&view.playButton.enabled&&view.listeningButton.enabled&&view.followButton.enabled&&view.rateButton.enabled&&!view.backButton.enabled&&!view.forwardButton.enabled&&!view.seekSlider.enabled&&[[view.playButton titleForState:UIControlStateNormal] isEqual:@"Play"]&&playCount==beforePlay+1&&listenCount==beforeListen+1&&seekCount==beforeSeek;
    }
    checks[@"savedListeningAnchorRestoresBeforeTimelineTransport"]=@(savedAnchorRestores);
    [view updateState:RBPlaybackPaused time:0.1 duration:0.4 rate:2 following:YES readingAvailable:YES listeningAvailable:YES];
    checks[@"shortSectionKeepsExactSeekRange"]=@(fabs(view.seekSlider.maximumValue-0.4)<0.0001);
    checks[@"sourceSecondsUnaffectedByRate"]=@(fabs(view.seekSlider.value-0.1)<0.0001);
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
    return @{@"ok":@(ok),@"checks":checks,@"layoutDetails":layoutDetails,@"scope":@"Native controls and programmatic accessibility actions; no physical rotation, headphone button events, VoiceOver speech or gestures"};
}
