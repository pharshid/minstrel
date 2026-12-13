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

// Inspect the UIKit properties used for display on each system. Never use
// the controller's copy as evidence that the full string survived layout.
static UIFont *RBCaptionDisplayedFont(UITextView *view) {
#ifdef RB_IOS6
    return view.font;
#else
    return [view.attributedText attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
#endif
}

static NSDictionary *RBCaptionTextDetails(UITextView *view, NSString *expected) {
    NSString *actual=view.text;
    NSUInteger i=0;
    while(i<MIN(actual.length,expected.length)&&[actual characterAtIndex:i]==[expected characterAtIndex:i])i++;
    return @{@"expectedLength":@(expected.length),@"actualLength":@(actual.length),@"matchingPrefix":@(i),
             @"expectedUnit":i<expected.length?@([expected characterAtIndex:i]):@(-1),
             @"actualUnit":i<actual.length?@([actual characterAtIndex:i]):@(-1),
             @"attributedTextMatches":@([view.attributedText.string isEqualToString:expected])};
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

#ifdef RB_IOS6
// Inspect the positions produced by the actual pre-TextKit UITextView.
// A text round-trip alone cannot detect an invisible control drawn as tofu.
static NSDictionary *RBCaptionControlGeometry(UITextView *view,NSUInteger boundary,BOOL hasControl) {
    [view setNeedsLayout];[view layoutIfNeeded];
    UITextPosition *begin=view.beginningOfDocument;
    UITextPosition *before=[view positionFromPosition:begin offset:(NSInteger)boundary];
    UITextPosition *after=[view positionFromPosition:begin offset:(NSInteger)(boundary+(hasControl?1:0))];
    UITextPosition *end=view.endOfDocument;
    CGRect start=begin?[view caretRectForPosition:begin]:CGRectNull;
    CGRect left=before?[view caretRectForPosition:before]:CGRectNull;
    CGRect right=after?[view caretRectForPosition:after]:CGRectNull;
    CGRect finish=end?[view caretRectForPosition:end]:CGRectNull;
    BOOL valid=isfinite(start.origin.x)&&isfinite(start.origin.y)&&start.size.height>0&&
        isfinite(left.origin.x)&&isfinite(left.origin.y)&&left.size.height>0&&
        isfinite(right.origin.x)&&isfinite(right.origin.y)&&right.size.height>0&&
        isfinite(finish.origin.x)&&isfinite(finish.origin.y)&&finish.size.height>0&&
        fabs(finish.origin.y-start.origin.y)<.25&&finish.origin.x-start.origin.x>50;
    return @{@"valid":@(valid),@"font":view.font.fontName?:@"",@"before":NSStringFromCGRect(left),
        @"after":NSStringFromCGRect(right),@"end":NSStringFromCGRect(finish),
        @"advance":@(valid?right.origin.x-left.origin.x:0),@"lineAdvance":@(valid?right.origin.y-left.origin.y:0),
        @"endX":@(valid?finish.origin.x:0),@"endY":@(valid?finish.origin.y:0)};
}

static NSDictionary *RBCaptionValidateWordJoiner(NSMutableDictionary *checks) {
    NSString *source=@"meantime\u2060—to see what";
    NSString *display=@"meantime\uFEFF—to see what";
    NSString *without=@"meantime—to see what";
    NSMutableArray *fonts=[NSMutableArray new];
    BOOL allFonts=YES;
    for(NSString *family in RBReadingFontFamilies()){
        RBCaptionsView *mapped=[[RBCaptionsView alloc] initWithFrame:CGRectMake(0,0,768,200)];
        RBCaptionsView *plain=[[RBCaptionsView alloc] initWithFrame:mapped.bounds];
        RBCaptionsView *raw=[[RBCaptionsView alloc] initWithFrame:mapped.bounds];
        NSDictionary *options=@{@"fontFamily":family,@"fontSize":@32,@"theme":@"night"};
        for(RBCaptionsView *probe in @[mapped,plain,raw])[probe applyReadingOptions:options];
        [mapped showText:source cueIdentifier:@"joiner" chapterTitle:@""];
        [plain showText:without cueIdentifier:@"plain" chapterTitle:@""];
        [raw showText:without cueIdentifier:@"raw" chapterTitle:@""];
        // Bypass the compatibility presentation only in this diagnostic view.
        raw.textView.text=source;
        for(RBCaptionsView *probe in @[mapped,plain,raw]){[probe setNeedsLayout];[probe layoutIfNeeded];}
        NSDictionary *mappedGeometry=RBCaptionControlGeometry(mapped.textView,8,YES);
        NSDictionary *plainGeometry=RBCaptionControlGeometry(plain.textView,8,NO);
        NSDictionary *rawGeometry=RBCaptionControlGeometry(raw.textView,8,YES);
        BOOL valid=[mappedGeometry[@"valid"] boolValue]&&[plainGeometry[@"valid"] boolValue];
        BOOL invisible=valid&&fabs([mappedGeometry[@"advance"] doubleValue])<.25&&fabs([mappedGeometry[@"lineAdvance"] doubleValue])<.25&&
            fabs([mappedGeometry[@"endX"] doubleValue]-[plainGeometry[@"endX"] doubleValue])<.25&&
            fabs([mappedGeometry[@"endY"] doubleValue]-[plainGeometry[@"endY"] doubleValue])<.25;
        BOOL exact=[mapped.captionText isEqual:source]&&[mapped.textView.text isEqual:display]&&[plain.textView.text isEqual:without]&&[raw.textView.text isEqual:source];
        checks[[NSString stringWithFormat:@"classicWordJoinerInvisible_%@",family]]=@(invisible&&exact);
        allFonts=allFonts&&invisible&&exact;
        [fonts addObject:@{@"family":family,@"mapped":mappedGeometry,@"withoutControl":plainGeometry,@"rawWordJoiner":rawGeometry,@"invisible":@(invisible),@"exactStrings":@(exact)}];
    }
    NSString *mixed=@"meantime\u2060—to see what\n\nمتن فارسی می\u200Cماند. 👩🏽\u200D🚀. e\u0301, co\u00ADoperate.\nTail.";
    NSString *mixedDisplay=@"meantime\uFEFF—to see what\n\nمتن فارسی می\u200Cماند. 👩🏽\u200D🚀. e\u0301, co\u00ADoperate.\nTail.";
    RBCaptionsView *probe=[[RBCaptionsView alloc] initWithFrame:CGRectMake(0,0,768,400)];
    [probe showText:mixed cueIdentifier:@"book/chapter/cue" chapterTitle:@"Chapter Three"];
    [probe layoutIfNeeded];
    checks[@"classicWordJoinerPreservesSourceAndOffsets"]=@([probe.captionText isEqual:mixed]&&[probe.textView.text isEqual:mixedDisplay]&&probe.captionText.length==probe.textView.text.length&&[probe.cueIdentifier isEqual:@"book/chapter/cue"]);
    checks[@"classicWordJoinerPreservesOtherUnicode"]=@([probe.textView.text isEqual:mixedDisplay]&&[[probe.textView.text componentsSeparatedByString:@"\n"] count]==4);
    NSRange selection=[mixed rangeOfString:@"to see what"];
    probe.textView.selectedRange=selection;
    [probe applyReadingOptions:@{@"fontFamily":@"Georgia",@"fontSize":@32,@"theme":@"night"}];[probe layoutIfNeeded];
    BOOL sameCue=![probe showText:mixed cueIdentifier:@"book/chapter/cue" chapterTitle:@"Chapter Three"];
    checks[@"classicWordJoinerPreservesSelectionOnAppearanceChange"]=@(sameCue&&NSEqualRanges(probe.textView.selectedRange,selection)&&[probe.captionText isEqual:mixed]&&[probe.textView.text isEqual:mixedDisplay]);
    return @{@"allFontsInvisible":@(allFonts),@"fonts":fonts,@"sourceUnit":@0x2060,@"presentationUnit":@0xFEFF,@"measurement":@"Native UITextView caret advance and full-line geometry; raw WORD JOINER is diagnostic only."};
}
#endif

NSDictionary *RBValidateCaptionsView(void) {
    NSCAssert([NSThread isMainThread],@"Caption view validation requires the main thread");
    NSMutableDictionary *checks=[NSMutableDictionary new];
    NSMutableArray *layouts=[NSMutableArray new];
    RBCaptionsView *view=[[RBCaptionsView alloc] initWithFrame:CGRectMake(0,0,768,600)];
    NSString *exact=@"“Café”—e\u0301, co\u00ADoperate, 👩🏽‍🚀. متن فارسی؛ العربية.\nA second line.";
    BOOL shown=[view showText:exact cueIdentifier:@"book-a/chapter-1/cue-1" chapterTitle:@"Chapter One"];
    [view layoutIfNeeded];
    NSMutableDictionary *details=[NSMutableDictionary dictionary];
#ifdef RB_IOS6
    details[@"wordJoiner"]=RBCaptionValidateWordJoiner(checks);
#endif
    details[@"unicode"]=RBCaptionTextDetails(view.textView,exact);
    BOOL nativeExact=[view.textView.text isEqualToString:exact]&&[view.textView.attributedText.string isEqualToString:exact];
    checks[@"exactUnicodeCaption"]=@(shown&&[view.captionText isEqualToString:exact]&&nativeExact);
    checks[@"cueAndChapterIdentity"]=@([view.cueIdentifier isEqualToString:@"book-a/chapter-1/cue-1"]&&[view.chapterTitle isEqualToString:@"Chapter One"]&&!view.displayingMessage);
#ifdef RB_IOS6
    checks[@"classicCaptionAccessibilityOrder"]=@([view accessibilityElementCount]==2&&
        [[view accessibilityElementAtIndex:0] isKindOfClass:[UILabel class]]&&
        [view accessibilityElementAtIndex:1]==view.textView&&[view indexOfAccessibilityElement:view.textView]==1&&
        [view accessibilityElementAtIndex:-1]==nil&&[view accessibilityElementAtIndex:2]==nil);
#endif
    checks[@"nativeSelectionWithoutEditing"]=@(RBCaptionSelectionEnabled(view.textView)&&!view.textView.editable&&view.textView.dataDetectorTypes==UIDataDetectorTypeNone);
#ifdef RB_IOS6
    // Exercise both directions on the same UIKit view, including the switch
    // back to Latin text. The plain-text API exposes a resolved alignment.
    RBCaptionsView *probe=[[RBCaptionsView alloc] initWithFrame:view.bounds];
    NSString *rtl=@"12. فارسی و English";
    [probe showText:rtl cueIdentifier:@"rtl" chapterTitle:rtl];[probe layoutIfNeeded];
    UILabel *title=[probe accessibilityElementAtIndex:0];
    NSTextAlignment right=probe.textView.textAlignment;
    BOOL rtlOK=right==NSTextAlignmentRight&&title.textAlignment==NSTextAlignmentRight&&[probe.textView.text isEqualToString:rtl];
    [probe showText:exact cueIdentifier:@"ltr" chapterTitle:@"Chapter One"];[probe layoutIfNeeded];
    NSTextAlignment left=probe.textView.textAlignment;
    BOOL ltrOK=left==NSTextAlignmentLeft&&title.textAlignment==NSTextAlignmentLeft&&[probe.textView.text isEqualToString:exact];
    details[@"direction"]=@{@"rightToLeft":@(right),@"leftToRight":@(left),@"rightOK":@(rtlOK),@"leftOK":@(ltrOK)};
    checks[@"naturalDirection"]=@(rtlOK&&ltrOK&&view.textView.textAlignment==NSTextAlignmentLeft);
#else
    checks[@"naturalDirection"]=@([[view.textView.attributedText attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL] alignment]==NSTextAlignmentNatural);
#endif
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
    details[@"longText"]=RBCaptionTextDetails(view.textView,longText);
    details[@"naturalHeight"]=@(naturalHeight);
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
        UIFont *font=RBCaptionDisplayedFont(view.textView);
#ifdef RB_IOS6
        UIColor *foreground=view.textView.textColor;
#else
        UIColor *foreground=[view.textView.attributedText attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL];
#endif
        details[theme]=@{@"font":font.fontName?:@"",@"points":@(font.pointSize),
                         @"background":view.backgroundColor.description?:@"",
                         @"foreground":foreground.description?:@"",@"tint":view.textView.tintColor.description?:@""};
        themes=themes&&[view.backgroundColor isEqual:RBReadingBackground(options)]&&[foreground isEqual:RBReadingForeground(options)]&&[view.textView.tintColor isEqual:RBReaderAccent(options)]&&font.pointSize>=32;
        checks[[NSString stringWithFormat:@"themePreservesCaption_%@",theme]]=@([view.captionText isEqualToString:longText]&&NSEqualRanges(view.textView.selectedRange,longSelection));
    }
    checks[@"allThemeStylesApplied"]=@(themes);
    UIFont *beforeFont=RBCaptionDisplayedFont(view.textView);
    [[NSNotificationCenter defaultCenter] postNotificationName:UIContentSizeCategoryDidChangeNotification object:nil];
    UIFont *afterFont=RBCaptionDisplayedFont(view.textView);
    details[@"afterRefresh"]=RBCaptionTextDetails(view.textView,longText);
    checks[@"dynamicTypeRefreshRetainsText"]=@([view.textView.text isEqualToString:longText]&&afterFont.pointSize>=32&&fabs(afterFont.pointSize-beforeFont.pointSize)<.01);
    [view applyReadingOptions:@{@"fontSize":@36}];[view layoutIfNeeded];
    UIFont *largeFont=RBCaptionDisplayedFont(view.textView);
    CGFloat oldBottom=MAX(0,view.textView.contentSize.height+view.textView.contentInset.bottom-view.textView.bounds.size.height);
    NSDictionary *largeLayout=RBCaptionMetrics(view.textView,largeFont,oldBottom);
    [view.textView setContentOffset:CGPointMake(0,oldBottom) animated:NO];
    CGFloat actualLargeOffset=view.textView.contentOffset.y;
    [view applyReadingOptions:@{@"fontSize":@16}];[view layoutIfNeeded];
    UIFont *smallFont=RBCaptionDisplayedFont(view.textView);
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
    return @{@"ok":@(ok),@"checks":checks,@"layoutDetails":layouts,@"fontReflowDetails":fontReflow,@"textDetails":details,@"scope":@"Native captions view content, selection preservation, theme and layout checks. Does not verify controller position invariants, physical gestures, dictionary availability, VoiceOver speech or changed system accessibility settings."};
}
