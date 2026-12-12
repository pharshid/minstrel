#import "RBCaptionsValidation.h"
#import "RBCaptionsView.h"
#import "RBReadingUI.h"
#import "RBReaderStyle.h"
#import <math.h>

static BOOL RBCaptionSelectionEnabled(UITextView *view) {
#ifdef RB_IOS6
    return view.userInteractionEnabled;
#else
    return view.selectable;
#endif
}

static NSMutableDictionary *RBCaptionMetrics(UITextView *view,UIFont *font,CGFloat maximum) {
    NSMutableDictionary *metrics=[@{@"fontPoints":@(font.pointSize),@"bounds":NSStringFromCGRect(view.bounds),
        @"maximumOffset":@(maximum),@"contentSize":NSStringFromCGSize(view.contentSize)} mutableCopy];
#ifdef RB_IOS6
    metrics[@"layoutEngine"]=@"UITextView";
    metrics[@"contentInset"]=NSStringFromUIEdgeInsets(view.contentInset);
#else
    metrics[@"layoutEngine"]=@"TextKit";
    metrics[@"usedRect"]=NSStringFromCGRect([view.layoutManager usedRectForTextContainer:view.textContainer]);
    metrics[@"textContainerSize"]=NSStringFromCGSize(view.textContainer.size);
#endif
    return metrics;
}

NSDictionary *RBValidateCaptionsView(void) {
    NSCAssert([NSThread isMainThread],@"Caption view validation requires the main thread");
    NSMutableDictionary *checks=[NSMutableDictionary new];
    NSMutableArray *layouts=[NSMutableArray new];
    RBCaptionsView *view=[[RBCaptionsView alloc] initWithFrame:CGRectMake(0,0,768,600)];
    NSString *exact=@"“Café”—e\u0301, co\u00ADoperate, 👩🏽‍🚀. متن فارسی؛ العربية.\nA second line.";
    BOOL shown=[view showText:exact cueIdentifier:@"book-a/chapter-1/cue-1" chapterTitle:@"Chapter One"];
    [view layoutIfNeeded];
    checks[@"exactUnicodeCaption"]=@(shown&&[view.captionText isEqualToString:exact]&&[view.textView.attributedText.string isEqualToString:exact]);
    checks[@"cueAndChapterIdentity"]=@([view.cueIdentifier isEqualToString:@"book-a/chapter-1/cue-1"]&&[view.chapterTitle isEqualToString:@"Chapter One"]&&!view.displayingMessage);
#ifdef RB_IOS6
    checks[@"classicCaptionAccessibilityOrder"]=@([view accessibilityElementCount]==2&&
        [[view accessibilityElementAtIndex:0] isKindOfClass:[UILabel class]]&&
        [view accessibilityElementAtIndex:1]==view.textView&&[view indexOfAccessibilityElement:view.textView]==1&&
        [view accessibilityElementAtIndex:-1]==nil&&[view accessibilityElementAtIndex:2]==nil);
#endif
    checks[@"nativeSelectionWithoutEditing"]=@(RBCaptionSelectionEnabled(view.textView)&&!view.textView.editable&&view.textView.dataDetectorTypes==UIDataDetectorTypeNone);
    checks[@"naturalDirection"]=@([[view.textView.attributedText attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL] alignment]==NSTextAlignmentNatural);
    checks[@"noWordHighlight"]=@([view.textView.attributedText attribute:NSBackgroundColorAttributeName atIndex:0 effectiveRange:NULL]==nil);
    NSRange selected=[exact rangeOfString:@"Café"];
    view.textView.selectedRange=selected;
    BOOL unchanged=[view showText:exact cueIdentifier:@"book-a/chapter-1/cue-1" chapterTitle:@"Chapter One"];
    checks[@"sameCuePreservesSelection"]=@(!unchanged&&NSEqualRanges(view.textView.selectedRange,selected));
    BOOL chapterChanged=[view showText:exact cueIdentifier:@"book-a/chapter-1/cue-1" chapterTitle:@"Chapter One: Revised Title"];
    checks[@"contextChangePreservesSelection"]=@(chapterChanged&&NSEqualRanges(view.textView.selectedRange,selected));
    [view showText:exact cueIdentifier:@"book-a/chapter-1/cue-2" chapterTitle:@"Chapter One"];
    checks[@"newCueClearsSelection"]=@(view.textView.selectedRange.length==0&&view.textView.selectedRange.location==0);
    [view showText:@"A different verified fragment." cueIdentifier:@"book-a/chapter-1/cue-2" chapterTitle:@"Chapter One"];
    checks[@"changedTextUpdatesWithinCue"]=@([view.captionText isEqualToString:@"A different verified fragment."]&&[view.textView.text isEqualToString:view.captionText]);

    NSMutableString *longText=[NSMutableString new];
    for(NSUInteger i=0;i<80;i++)[longText appendFormat:@"Paragraph %lu. This is a long verified narration fragment, retained in full with native scrolling and text selection.\n\n",(unsigned long)i+1];
    [view showText:longText cueIdentifier:@"book-a/chapter-2/paragraph" chapterTitle:@"A long chapter title that stays separate from the narrated text"];
    [view setNeedsLayout];[view layoutIfNeeded];
#ifndef RB_IOS6
    [view.textView.layoutManager ensureLayoutForTextContainer:view.textView.textContainer];
#endif
    [view.textView layoutIfNeeded];
#ifdef RB_IOS6
    CGFloat naturalHeight=view.textView.contentSize.height;
#else
    CGFloat naturalHeight=[view.textView sizeThatFits:CGSizeMake(view.textView.bounds.size.width,CGFLOAT_MAX)].height;
#endif
    checks[@"longFragmentRetainedAndScrollable"]=@([view.textView.text isEqualToString:longText]&&view.textView.scrollEnabled&&naturalHeight>view.textView.bounds.size.height);
    view.textView.selectedRange=NSMakeRange(4,5);
    [view.textView setContentOffset:CGPointMake(0,80) animated:NO];
    CGPoint offset=view.textView.contentOffset;
    NSRange longSelection=view.textView.selectedRange;
    [view showText:longText cueIdentifier:@"book-a/chapter-2/paragraph" chapterTitle:view.chapterTitle];
    checks[@"sameCuePreservesScrolledText"]=@(offset.y>0&&CGPointEqualToPoint(view.textView.contentOffset,offset)&&NSEqualRanges(view.textView.selectedRange,longSelection));
    for(NSNumber *number in @[@320,@768,@1024]){
        CGFloat width=number.doubleValue;
        view.frame=CGRectMake(0,0,width,width==1024?400:600);
        [view setNeedsLayout];[view layoutIfNeeded];
        CGRect frame=view.textView.frame;
        BOOL inside=isfinite(frame.origin.x)&&isfinite(frame.origin.y)&&frame.size.width>0&&frame.size.height>0&&CGRectContainsRect(view.bounds,frame);
        BOOL readable=inside&&frame.size.width<=700&&frame.size.width>=MIN(280,width-40)&&frame.origin.x>=20;
        checks[[NSString stringWithFormat:@"readableBounds%@",number]]=@(readable);
        [layouts addObject:@{@"width":number,@"textFrame":NSStringFromCGRect(frame),@"inside":@(inside),@"scrollable":@(view.textView.scrollEnabled)}];
    }
    BOOL themes=YES;
    for(NSString *theme in @[@"day",@"sepia",@"night"]){
        NSDictionary *options=RBValidatedReadingOptions(@{@"theme":theme,@"fontFamily":@"Palatino",@"fontSize":@32,@"lineHeightMultiple":@1.4});
        [view applyReadingOptions:options];
        UIFont *font=[view.textView.attributedText attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
        UIColor *foreground=[view.textView.attributedText attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL];
        themes=themes&&[view.backgroundColor isEqual:RBReadingBackground(options)]&&[foreground isEqual:RBReadingForeground(options)]&&[view.textView.tintColor isEqual:RBReaderAccent(options)]&&font.pointSize>=32;
        checks[[NSString stringWithFormat:@"themePreservesCaption_%@",theme]]=@([view.captionText isEqualToString:longText]&&NSEqualRanges(view.textView.selectedRange,longSelection));
    }
    checks[@"allThemeStylesApplied"]=@(themes);
    UIFont *beforeFont=[view.textView.attributedText attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
    [[NSNotificationCenter defaultCenter] postNotificationName:UIContentSizeCategoryDidChangeNotification object:nil];
    UIFont *afterFont=[view.textView.attributedText attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
    checks[@"dynamicTypeRefreshRetainsText"]=@([view.textView.text isEqualToString:longText]&&afterFont.pointSize>=32&&fabs(afterFont.pointSize-beforeFont.pointSize)<.01);
    [view applyReadingOptions:@{@"fontSize":@36}];[view layoutIfNeeded];
    UIFont *largeFont=[view.textView.attributedText attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
    CGFloat oldBottom=MAX(0,view.textView.contentSize.height+view.textView.contentInset.bottom-view.textView.bounds.size.height);
    NSDictionary *largeLayout=RBCaptionMetrics(view.textView,largeFont,oldBottom);
    [view.textView setContentOffset:CGPointMake(0,oldBottom) animated:NO];
    CGFloat actualLargeOffset=view.textView.contentOffset.y;
    [view applyReadingOptions:@{@"fontSize":@16}];[view layoutIfNeeded];
    UIFont *smallFont=[view.textView.attributedText attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
    CGFloat newBottom=MAX(0,view.textView.contentSize.height+view.textView.contentInset.bottom-view.textView.bounds.size.height);
    NSMutableDictionary *smallLayout=RBCaptionMetrics(view.textView,smallFont,newBottom);
    smallLayout[@"actualOffset"]=@(view.textView.contentOffset.y);
    NSMutableDictionary *fontReflow=[@{@"before":largeLayout,@"after":smallLayout,@"requestedLargeOffset":@(oldBottom),
        @"actualLargeOffset":@(actualLargeOffset),@"attachedToWindow":@(view.window!=nil)} mutableCopy];
#ifndef RB_IOS6
    fontReflow[@"contiguousLayout"]=@(!view.textView.layoutManager.allowsNonContiguousLayout);
#endif
    checks[@"fontReductionKeepsScrollableContentVisible"]=@(largeFont.pointSize>smallFont.pointSize&&oldBottom>newBottom&&newBottom>0&&actualLargeOffset>0&&view.textView.contentOffset.y<=newBottom+.1&&[view.textView.text isEqual:longText]);
    [view showText:@" \n\t" cueIdentifier:@"not-verified" chapterTitle:@"Chapter Three"];
    checks[@"emptyTextUsesUnavailableState"]=@(view.displayingMessage&&!view.captionText.length&&!view.cueIdentifier.length&&view.textView.text.length&&!RBCaptionSelectionEnabled(view.textView));
    [view showMessage:@"Loading read-along text…" chapterTitle:@"Chapter Three"];
    checks[@"loadingMessageDistinctFromCaption"]=@(view.displayingMessage&&[view.textView.text isEqualToString:@"Loading read-along text…"]&&!view.captionText.length);
    BOOL repeatedMessage=[view showMessage:@"Loading read-along text…" chapterTitle:@"Chapter Three"];
    checks[@"sameMessageIdempotent"]=@(!repeatedMessage);
    [view showText:exact cueIdentifier:@"book-b/chapter-1/cue-1" chapterTitle:@"Another Book"];
    checks[@"captionRestoresNativeSelection"]=@(!view.displayingMessage&&RBCaptionSelectionEnabled(view.textView)&&[view.captionText isEqualToString:exact]);
    view.textView.selectedRange=[exact rangeOfString:@"Café"];
    view.hidden=YES;
    checks[@"hiddenViewClearsNativeSelection"]=@(view.textView.selectedRange.length==0&&!view.textView.isFirstResponder&&[view.captionText isEqual:exact]);
    view.hidden=NO;
    [view clear];
    checks[@"clearRemovesStalePublicationText"]=@(!view.captionText.length&&!view.cueIdentifier.length&&!view.chapterTitle.length&&!view.textView.text.length&&view.textView.selectedRange.length==0);
    BOOL ok=YES;for(NSNumber *value in checks.allValues)ok=ok&&value.boolValue;
    return @{@"ok":@(ok),@"checks":checks,@"layoutDetails":layouts,@"fontReflowDetails":fontReflow,@"scope":@"Native captions view content, selection preservation, theme and layout checks. Does not verify controller position invariants, physical gestures, dictionary availability, VoiceOver speech or changed system accessibility settings."};
}
