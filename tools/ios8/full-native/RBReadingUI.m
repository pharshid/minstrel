#import "RBReadingUI.h"
#import "RBTypographyUI.h"
#import "RBCSSOverlay.h"
#import "RBUserFonts.h"
#import "RBAnnotationUI.h"
#import "RBLocalization.h"
#import "RBAnnotationPresentation.h"
#import "RBReaderStyle.h"
#import <QuartzCore/QuartzCore.h>
#import <DTCoreText/DTCoreTextConstants.h>
#import <DTCoreText/DTCoreTextLayoutFrame.h>
#import <DTCoreText/DTCoreTextLayoutLine.h>
#import <math.h>

static double RBOptionNumber(NSDictionary *options,NSString *key,double fallback,double minimum,double maximum) {
    id raw=options[key];double value=[raw isKindOfClass:[NSNumber class]]?[raw doubleValue]:fallback;
    return isfinite(value)?MAX(minimum,MIN(maximum,value)):fallback;
}
NSArray *RBReadingFontFamilies(void) {return @[@"Libron",@"Georgia",@"Palatino",@"Helvetica"];}
UIFont *RBReadingFont(NSString *family,CGFloat size,UIFontDescriptorSymbolicTraits traits) {
    BOOL bold=(traits&UIFontDescriptorTraitBold)!=0,italic=(traits&UIFontDescriptorTraitItalic)!=0;
    if([family isEqual:@"Libron"]){
        NSString *face=bold?(italic?@"Libron-BoldItalic":@"Libron-Bold"):(italic?@"Libron-Italic":@"Libron-Regular");
        UIFont *font=[UIFont fontWithName:face size:size];if(font)return font;
        family=@"Georgia";
    }
#ifdef RB_IOS6
    return RBClassicFamilyFont(family,size,traits);
#else
    UIFont *font=[UIFont fontWithName:family size:size]?:[UIFont systemFontOfSize:size];
    if(!bold&&!italic)return font;
    UIFontDescriptor *descriptor=[font.fontDescriptor fontDescriptorWithSymbolicTraits:(traits&(UIFontDescriptorTraitBold|UIFontDescriptorTraitItalic))];
    return descriptor?([UIFont fontWithDescriptor:descriptor size:size]?:font):font;
#endif
}
NSDictionary *RBValidatedReadingOptions(NSDictionary *options) {
    if(![options isKindOfClass:[NSDictionary class]])options=@{};
    NSString *family=[options[@"fontFamily"] isKindOfClass:[NSString class]]&&[RBReadingFontFamilies() containsObject:options[@"fontFamily"]]?options[@"fontFamily"]:@"Libron";
    NSString *theme=[options[@"theme"] isKindOfClass:[NSString class]]&&[@[@"day",@"sepia",@"night"] containsObject:options[@"theme"]]?options[@"theme"]:@"sepia";
    NSString *brightnessMode=[options[@"brightnessMode"] isEqual:@"manual"]?@"manual":@"system";
    return @{@"fontFamily":family,@"fontSize":@(RBOptionNumber(options,@"fontSize",22,16,36)),
      @"overlayVersion":@1,@"customCSS":RBValidatedCustomCSS(options),@"importedFontID":RBValidatedFontID(options[@"importedFontID"]),
      @"lineHeightMultiple":@(RBOptionNumber(options,@"lineHeightMultiple",1.1,1,1.8)),@"theme":theme,
      @"horizontalMargin":@(RBOptionNumber(options,@"horizontalMargin",56,16,96)),
      @"verticalMargin":@(RBOptionNumber(options,@"verticalMargin",20,8,48)),
      @"brightnessMode":brightnessMode,@"brightness":@(RBOptionNumber(options,@"brightness",.5,.1,1)),
      @"rotationLocked":@(RBOptionNumber(options,@"rotationLocked",0,0,1)>=.5),
      @"fullscreen":@(RBOptionNumber(options,@"fullscreen",0,0,1)>=.5),
      @"captions":@(RBOptionNumber(options,@"captions",0,0,1)>=.5),
      @"continuousReading":@(RBOptionNumber(options,@"continuousReading",0,0,1)>=.5),
      @"scrollControlsLeft":@(RBOptionNumber(options,@"scrollControlsLeft",0,0,1)>=.5)};
}
UIColor *RBReadingBackground(NSDictionary *options) {
    NSString *theme=options[@"theme"];
    if([theme isEqual:@"night"])return [UIColor colorWithWhite:0.09 alpha:1];
    if([theme isEqual:@"day"])return [UIColor whiteColor];
    return [UIColor colorWithRed:0.98 green:0.96 blue:0.92 alpha:1];
}
UIColor *RBReadingForeground(NSDictionary *options) {
    return [options[@"theme"] isEqual:@"night"]?[UIColor colorWithWhite:0.91 alpha:1]:[UIColor colorWithWhite:0.12 alpha:1];
}
#ifdef RB_IOS6
// A rapid jump across a 1024-point CATiledLayer boundary on the classic
// iPad can leave either text tile missing even with a correct layout frame.
// Keep DT's content view for layout, links, hit testing and scrolling. In
// paged mode a single ordinary backing store draws just the visible area.
@interface RBClassicTextContent : DTAttributedTextContentView
@property(atomic,strong) UIColor *pagePaper;
@end
@implementation RBClassicTextContent
- (void)drawLayer:(CALayer *)layer inContext:(CGContextRef)context {
    // DT tile callbacks can run off the main thread. Take one retained
    // snapshot of the paper without touching the UIKit view hierarchy.
    UIColor *paper=self.pagePaper;
    if(!paper){[super drawLayer:layer inContext:context];return;}
    CGContextSetFillColorWithColor(context,paper.CGColor);
    CGContextFillRect(context,CGContextGetClipBoundingBox(context));
}
@end

@interface RBClassicPageSurface : UIView
@property(nonatomic,strong) DTCoreTextLayoutFrame *textLayout;
@property(nonatomic) DTCoreTextLayoutFrameDrawingOptions drawingOptions;
@property(nonatomic) CGPoint textOffset;
@end
@implementation RBClassicPageSurface
- (void)drawRect:(CGRect)dirty {
    CGContextRef context=UIGraphicsGetCurrentContext();
    if(!context||!self.textLayout)return;
    CGContextSaveGState(context);
    CGContextSetFillColorWithColor(context,self.backgroundColor.CGColor);
    CGContextFillRect(context,dirty);
    // DT queries the transformed clip to locate the visible lines. The
    // layout and its attachment coordinates remain in chapter space.
    CGContextTranslateCTM(context,self.textOffset.x-self.frame.origin.x,self.textOffset.y-self.frame.origin.y);
    [self.textLayout drawInContext:context options:self.drawingOptions];
    CGContextRestoreGState(context);
}
@end
#endif

@interface RBAccessibleTextView ()
@property(nonatomic) NSRange selectedRange,initialSelection;
@property(nonatomic,strong) CAShapeLayer *selectionLayer;
@property(nonatomic,strong) UIControl *leadingHandle,*trailingHandle;
@property(nonatomic) BOOL menuOwned,draggingHandle;
@property(nonatomic) CGRect menuRect;
@end
@implementation RBAccessibleTextView
#ifdef RB_IOS6
- (Class)classForContentView {return [RBClassicTextContent class];}
- (void)clearClassicPage {
    if(!_classicPageSurface)return;
    RBClassicTextContent *content=(RBClassicTextContent *)_classicPageSurface.superview;
    [_classicPageSurface removeFromSuperview];_classicPageSurface=nil;
    content.pagePaper=nil;
    [content setNeedsDisplay];
}
- (void)displayClassicPage {
    if(self.scrollEnabled){[self clearClassicPage];return;}
    RBClassicTextContent *content=(RBClassicTextContent *)self.attributedTextContentView;
    CGRect visible=CGRectIntersection(content.bounds,[self convertRect:self.bounds toView:content]);
    if(CGRectIsEmpty(visible)||CGRectIsInfinite(visible)||!content.layoutFrame){
        [self clearClassicPage];return;
    }
    CGRect frame=CGRectIntegral(visible);
    UIColor *paper=self.backgroundColor?:[UIColor whiteColor];
    RBClassicPageSurface *surface=(RBClassicPageSurface *)_classicPageSurface;
    if(!surface||surface.superview!=content){
        [self clearClassicPage];
        surface=[[RBClassicPageSurface alloc] initWithFrame:frame];
        surface.userInteractionEnabled=NO;
        surface.isAccessibilityElement=NO;
        surface.accessibilityElementsHidden=YES;
        surface.opaque=YES;
        surface.contentMode=UIViewContentModeRedraw;
        _classicPageSurface=surface;
        // Link views stay interactive. Annotation and narration layers
        // remain above the text and the scroll view still owns the masks.
        [content insertSubview:surface atIndex:0];
    }
    DTCoreTextLayoutFrameDrawingOptions options=DTCoreTextLayoutFrameDrawingDefault;
    if(!content.shouldDrawImages)options|=DTCoreTextLayoutFrameDrawingOmitAttachments;
    if(!content.shouldDrawLinks)options|=DTCoreTextLayoutFrameDrawingOmitLinks;
    DTCoreTextLayoutFrame *layout=content.layoutFrame;
    if(surface.textLayout==layout&&CGRectEqualToRect(surface.frame,frame)&&
       CGPointEqualToPoint(surface.textOffset,content.layoutOffset)&&surface.drawingOptions==options&&
       [surface.backgroundColor isEqual:paper])return;
    content.pagePaper=paper;
    surface.backgroundColor=paper;
    surface.frame=frame;
    surface.textLayout=layout;
    surface.textOffset=content.layoutOffset;
    surface.drawingOptions=options;
    [surface setNeedsDisplay];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    if(_classicPageSurface)[self displayClassicPage];
}
#endif
- (void)setContentSize:(CGSize)size {
    size.height=MAX(size.height,MAX(self.continuationTrailingEnd,self.minimumContinuousContentHeight));
    [super setContentSize:size];
}
- (BOOL)canBecomeFirstResponder {return self.selectedRange.length>0;}
- (void)setAttributedString:(NSAttributedString *)string {
#ifdef RB_IOS6
    [self clearClassicPage];
#endif
    [self clearSelection];self.selectionText=nil;self.selectionScope=NSMakeRange(0,string.length);
    [super setAttributedString:string];
}
- (void)setSelectionScope:(NSRange)scope {
    if(!NSEqualRanges(_selectionScope,scope))[self clearSelection];
    _selectionScope=scope;
}
- (NSString *)selectedText {
    NSString *text=self.selectionText;
    NSRange range=self.selectedRange;
    if(!range.length||text.length!=self.attributedString.length||range.location>text.length||range.length>text.length-range.location)return nil;
    NSString *quote=[text substringWithRange:range];
    return RBAnnotationMatches(text,range,quote)?quote:nil;
}
- (void)clearSelection {
    _selectedRange=NSMakeRange(0,0);_initialSelection=NSMakeRange(0,0);
    [_selectionLayer removeFromSuperlayer];_selectionLayer=nil;
    [_leadingHandle removeFromSuperview];_leadingHandle=nil;
    [_trailingHandle removeFromSuperview];_trailingHandle=nil;
    _draggingHandle=NO;
    if(_menuOwned){
        UIMenuController *menu=[UIMenuController sharedMenuController];
        [menu setMenuVisible:NO animated:NO];menu.menuItems=nil;_menuOwned=NO;
    }
    if(self.isFirstResponder)[self resignFirstResponder];
}
- (void)didMoveToWindow {
    [super didMoveToWindow];if(!self.window)[self clearSelection];
}
- (void)setContentOffset:(CGPoint)offset {
    if(self.selectedRange.length&&!CGPointEqualToPoint(self.contentOffset,offset))[self clearSelection];
    [super setContentOffset:offset];
}
- (UIControl *)newHandle:(BOOL)leading {
    UIControl *handle=[[UIControl alloc] initWithFrame:CGRectMake(0,0,44,44)];
    handle.backgroundColor=[UIColor clearColor];handle.accessibilityElementsHidden=YES;
    UIView *stem=[[UIView alloc] initWithFrame:CGRectMake(21,12,2,20)];stem.backgroundColor=[UIColor colorWithRed:0.1 green:0.45 blue:0.95 alpha:1];
    stem.userInteractionEnabled=NO;[handle addSubview:stem];
    UIView *dot=[[UIView alloc] initWithFrame:CGRectMake(16,leading?3:29,12,12)];dot.backgroundColor=stem.backgroundColor;
    dot.layer.cornerRadius=6;dot.userInteractionEnabled=NO;[handle addSubview:dot];
    UIPanGestureRecognizer *pan=[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragSelectionHandle:)];
    [handle addGestureRecognizer:pan];[self addSubview:handle];return handle;
}
- (BOOL)drawSelection {
    DTAttributedTextContentView *content=self.attributedTextContentView;
    if(!content||!self.selectedText.length)return NO;
    CGRect viewport=[self convertRect:self.bounds toView:content];
    RBAnnotationLayout *layout=[[RBAnnotationLayout alloc] initWithLines:content.layoutFrame.lines];
    NSArray *rects=[layout rectanglesForRanges:@[[NSValue valueWithRange:self.selectedRange]] viewport:viewport];
    if(!rects.count)return NO;
    UIBezierPath *path=[UIBezierPath bezierPath];CGRect target=CGRectNull;
    for(NSValue *value in rects){
        CGRect rect=[content convertRect:value.CGRectValue toView:self];
        rect=CGRectIntersection(rect,self.bounds);if(CGRectIsEmpty(rect)||CGRectIsNull(rect))continue;
        [path appendPath:[UIBezierPath bezierPathWithRect:rect]];target=CGRectUnion(target,rect);
    }
    if(CGRectIsNull(target))return NO;
    if(!self.selectionLayer){
        self.selectionLayer=[CAShapeLayer layer];self.selectionLayer.zPosition=4;
        self.selectionLayer.fillColor=[UIColor colorWithRed:.1 green:.5 blue:1 alpha:.29].CGColor;
        [self.layer addSublayer:self.selectionLayer];
    }
    [CATransaction begin];[CATransaction setDisableActions:YES];
    self.selectionLayer.frame=self.bounds;
    CGAffineTransform translation=CGAffineTransformMakeTranslation(-self.bounds.origin.x,-self.bounds.origin.y);
    [path applyTransform:translation];self.selectionLayer.path=path.CGPath;[CATransaction commit];
    if(!self.leadingHandle)self.leadingHandle=[self newHandle:YES];
    if(!self.trailingHandle)self.trailingHandle=[self newHandle:NO];
    CGPoint first=CGPointZero,last=CGPointZero;BOOL foundFirst=NO,foundLast=NO;
    NSUInteger start=self.selectedRange.location,end=NSMaxRange(self.selectedRange);
    for(DTCoreTextLayoutLine *line in content.layoutFrame.lines){
        if(!foundFirst&&NSLocationInRange(start,line.stringRange)){
            first=[content convertPoint:CGPointMake(line.baselineOrigin.x+[line offsetForStringIndex:(NSInteger)start],CGRectGetMinY(line.frame)) toView:self];foundFirst=YES;
        }
        if(NSLocationInRange(end-1,line.stringRange)){
            last=[content convertPoint:CGPointMake(line.baselineOrigin.x+[line offsetForStringIndex:(NSInteger)end],CGRectGetMaxY(line.frame)) toView:self];foundLast=YES;break;
        }
    }
    self.leadingHandle.hidden=!foundFirst||!CGRectContainsPoint(CGRectInset(self.bounds,-1,-1),first);
    self.trailingHandle.hidden=!foundLast||!CGRectContainsPoint(CGRectInset(self.bounds,-1,-1),last);
    self.leadingHandle.center=CGPointMake(first.x,first.y+10);
    self.trailingHandle.center=CGPointMake(last.x,last.y-10);
    [self bringSubviewToFront:self.leadingHandle];[self bringSubviewToFront:self.trailingHandle];
    self.menuRect=target;return YES;
}
- (BOOL)setSelectionRangeChecked:(NSRange)range {
    NSString *text=self.selectionText;NSRange scope=self.selectionScope;
    if(!range.length||range.length>RBAnnotationTextLimit||text.length!=self.attributedString.length||
        range.location>text.length||range.length>text.length-range.location||
        scope.location>text.length||scope.length>text.length-scope.location||
        range.location<scope.location||NSMaxRange(range)>NSMaxRange(scope))return NO;
    if(!NSEqualRanges(range,[text rangeOfComposedCharacterSequencesForRange:range]))return NO;
    NSRange previous=self.selectedRange;self.selectedRange=range;
    if(![self drawSelection]){self.selectedRange=previous;return NO;}return YES;
}
- (BOOL)restoreSelectionAfterReflow:(NSRange)range quote:(NSString *)quote {
    if((self.canSelect&&!self.canSelect())||!self.window||!RBAnnotationMatches(self.selectionText,range,quote))return NO;
    if(![self setSelectionRangeChecked:range])return NO;
    self.initialSelection=range;
    [self showSelectionMenu];return YES;
}
- (BOOL)selectWordAtIndex:(NSUInteger)index {
    if(self.canSelect&&!self.canSelect())return NO;
    NSString *text=self.selectionText;NSRange scope=self.selectionScope;
    if(text.length!=self.attributedString.length||scope.location>text.length||scope.length>text.length-scope.location||
        index<scope.location||index>=NSMaxRange(scope))return NO;
    NSRange cluster=[text rangeOfComposedCharacterSequenceAtIndex:index];
    if([[[text substringWithRange:cluster] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length]==0)return NO;
    NSUInteger lo=MAX(scope.location,index>256?index-256:0),hi=MIN(NSMaxRange(scope),index+MIN((NSUInteger)256,text.length-index));
    NSRange window=NSIntersectionRange([text rangeOfComposedCharacterSequencesForRange:NSMakeRange(lo,hi-lo)],scope);
    __block NSRange word=cluster;
    [text enumerateSubstringsInRange:window options:NSStringEnumerationByWords|NSStringEnumerationSubstringNotRequired usingBlock:^(NSString *part,NSRange range,NSRange enclosing,BOOL *stop){
        if(NSLocationInRange(index,range)){word=range;*stop=YES;}
    }];
    [self clearSelection];
    if(![self setSelectionRangeChecked:word]){[self clearSelection];return NO;}
    self.initialSelection=word;
    if(self.selectionBegan)self.selectionBegan();return YES;
}
- (BOOL)selectWordAtPoint:(CGPoint)point {
    NSUInteger index=[self narrationTextIndexAtPoint:point];
    return index!=NSNotFound&&[self selectWordAtIndex:index];
}
- (void)extendSelectionToPoint:(CGPoint)point {
    if(!self.initialSelection.length)return;
    NSUInteger index=[self narrationTextIndexAtPoint:point];
    if(index==NSNotFound||index>=self.selectionText.length)return;
    NSRange cluster=[self.selectionText rangeOfComposedCharacterSequenceAtIndex:index];
    [self setSelectionRangeChecked:NSUnionRange(self.initialSelection,cluster)];
}
- (void)dragSelectionHandle:(UIPanGestureRecognizer *)gesture {
    if(gesture.state==UIGestureRecognizerStateBegan){
        self.draggingHandle=YES;[[UIMenuController sharedMenuController] setMenuVisible:NO animated:NO];
    }
    if(gesture.state==UIGestureRecognizerStateChanged){
        CGPoint point=[gesture locationInView:self];BOOL leading=gesture.view==self.leadingHandle;
        // The finger rests on a handle outside the selected glyph.
        point.y+=leading?12:-12;
        NSUInteger index=[self narrationTextIndexAtPoint:point];
        if(index!=NSNotFound&&index<self.selectionText.length){
            NSRange cluster=[self.selectionText rangeOfComposedCharacterSequenceAtIndex:index],current=self.selectedRange;
            if(leading&&cluster.location<NSMaxRange(current))[self setSelectionRangeChecked:NSMakeRange(cluster.location,NSMaxRange(current)-cluster.location)];
            else if(!leading&&NSMaxRange(cluster)>current.location)[self setSelectionRangeChecked:NSMakeRange(current.location,NSMaxRange(cluster)-current.location)];
        }
    }
    if(gesture.state==UIGestureRecognizerStateEnded||gesture.state==UIGestureRecognizerStateCancelled){self.draggingHandle=NO;[self showSelectionMenu];}
}
- (void)showSelectionMenu {
    if(!self.selectedText.length||!self.window||![self becomeFirstResponder])return;
    UIMenuController *menu=[UIMenuController sharedMenuController];
    // UIMenuController supplies overflow arrows on narrow pages.
    menu.menuItems=@[[[UIMenuItem alloc] initWithTitle:RBL(@"Define") action:@selector(rbDefine:)],
        [[UIMenuItem alloc] initWithTitle:RBL(@"Save word") action:@selector(rbSaveWord:)],
        [[UIMenuItem alloc] initWithTitle:RBL(@"Highlight") action:@selector(rbHighlight:)],
        [[UIMenuItem alloc] initWithTitle:RBL(@"Listen from here") action:@selector(rbListen:)],
        [[UIMenuItem alloc] initWithTitle:RBL(@"Web search") action:@selector(rbSearchWeb:)],
        [[UIMenuItem alloc] initWithTitle:RBL(@"Wikipedia") action:@selector(rbWikipedia:)],
        [[UIMenuItem alloc] initWithTitle:RBL(@"Share") action:@selector(rbShare:)]];
    [menu setTargetRect:self.menuRect inView:self];self.menuOwned=YES;
    [menu setMenuVisible:YES animated:YES];
}
- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
    if(!self.selectedText.length)return NO;
    if(action==@selector(copy:))return YES;
    if(action==@selector(rbDefine:))return self.defineText&&RBLookupTerm(self.selectionText,self.selectedRange)!=nil;
    if(action==@selector(rbShare:))return self.studyAction!=nil;
    if(action==@selector(rbSaveWord:)||action==@selector(rbSearchWeb:)||action==@selector(rbWikipedia:))
        return self.studyAction&&RBLookupTerm(self.selectionText,self.selectedRange)!=nil;
    if(action==@selector(rbHighlight:))return self.highlightText!=nil;
    if(action==@selector(rbListen:))return self.listenFromText&&self.canListenFromText&&self.canListenFromText(self.selectedRange.location);
    return NO;
}
- (BOOL)copySelectionToPasteboard:(UIPasteboard *)pasteboard {
    NSString *quote=self.selectedText;if(!quote.length||!pasteboard)return NO;pasteboard.string=quote;return YES;
}
- (void)copy:(id)sender {
    if([self copySelectionToPasteboard:[UIPasteboard generalPasteboard]])[self clearSelection];
}
- (void)rbDefine:(id)sender {
    NSString *term=RBLookupTerm(self.selectionText,self.selectedRange);
    if(term&&self.defineText){void(^action)(NSString *)=self.defineText;[self clearSelection];action(term);}
}
- (void)performStudyAction:(NSString *)action {
    NSString *quote=self.selectedText;NSRange range=self.selectedRange;
    void (^handler)(NSString *,NSRange,NSString *)=self.studyAction;
    if(quote.length&&handler){[self clearSelection];handler(action,range,quote);}
}
- (void)rbShare:(id)sender {[self performStudyAction:@"share"];}
- (void)rbSaveWord:(id)sender {[self performStudyAction:@"save"];}
- (void)rbWikipedia:(id)sender {[self performStudyAction:@"wiki"];}
- (void)rbSearchWeb:(id)sender {[self performStudyAction:@"web"];}
- (void)rbHighlight:(id)sender {
    NSString *quote=self.selectedText;NSRange range=self.selectedRange;
    if(quote&&self.highlightText){void(^action)(NSRange,NSString *)=self.highlightText;[self clearSelection];action(range,quote);}
}
- (void)rbListen:(id)sender {
    NSUInteger index=self.selectedRange.location;
    if(self.selectedText.length&&self.listenFromText&&self.canListenFromText&&self.canListenFromText(index)){
        void(^action)(NSUInteger)=self.listenFromText;[self clearSelection];action(index);
    }
}
- (NSUInteger)narrationTextIndexAtPoint:(CGPoint)point {
    if(!isfinite(point.x)||!isfinite(point.y)||!CGRectContainsPoint(self.bounds,point))return NSNotFound;
    DTAttributedTextContentView *content=self.attributedTextContentView;
    NSAttributedString *text=self.attributedString;
    if(!content||!text.length)return NSNotFound;
    CGPoint local=[content convertPoint:point fromView:self];
    DTCoreTextLayoutLine *hit=nil;
    for(DTCoreTextLayoutLine *line in content.layoutFrame.lines){
        CGRect frame=line.frame;
        if(CGRectContainsPoint(frame,local)){hit=line;break;}
    }
    if(!hit)return NSNotFound;
    // Use the glyph's source index, not the nearest insertion point: the
    // trailing half of a glyph must not start the next SMIL cue or a link.
    NSArray *indices=hit.stringIndices;NSUInteger index=NSNotFound;
    NSUInteger count=MIN(indices.count,(NSUInteger)MAX(0,hit.numberOfGlyphs));
    for(NSUInteger glyph=0;glyph<count;glyph++){
        CGRect frame=[hit frameOfGlyphAtIndex:(NSInteger)glyph];
        if(!CGRectIsEmpty(frame)&&CGRectContainsPoint(frame,local)){
            index=[indices[glyph] unsignedIntegerValue];break;
        }
    }
    if(index==NSNotFound||index>=text.length||!NSLocationInRange(index,self.selectionScope))return NSNotFound;
    unichar character=[text.string characterAtIndex:index];
    if(character==0xFFFC||[[NSCharacterSet whitespaceAndNewlineCharacterSet] characterIsMember:character])return NSNotFound;
    NSDictionary *attributes=[text attributesAtIndex:index effectiveRange:NULL];
    if(attributes[DTLinkAttribute])return NSNotFound;
#ifndef RB_IOS6
    if(attributes[NSLinkAttributeName])return NSNotFound;
#endif
    return index;
}
- (BOOL)isAccessibilityElement {return NO;}
- (NSInteger)accessibilityElementCount {return self.readingAccessibilityElements.count;}
- (id)accessibilityElementAtIndex:(NSInteger)index {return index>=0&&index<(NSInteger)self.readingAccessibilityElements.count?self.readingAccessibilityElements[index]:nil;}
- (NSInteger)indexOfAccessibilityElement:(id)element {return [self.readingAccessibilityElements indexOfObjectIdenticalTo:element];}
- (BOOL)accessibilityScroll:(UIAccessibilityScrollDirection)direction {
    if(direction==UIAccessibilityScrollDirectionLeft||direction==UIAccessibilityScrollDirectionRight||
       (self.scrollEnabled&&(direction==UIAccessibilityScrollDirectionUp||direction==UIAccessibilityScrollDirectionDown))){
        BOOL forward=direction==UIAccessibilityScrollDirectionLeft||direction==UIAccessibilityScrollDirectionDown;
        BOOL ok=self.pageTurn?self.pageTurn(forward):NO;
        if(ok)UIAccessibilityPostNotification(UIAccessibilityPageScrolledNotification,self.accessibilityValue);
        return ok;
    }
    return [super accessibilityScroll:direction];
}
@end

static BOOL RBIsRangeValue(NSValue *value) {
    if(![value isKindOfClass:[NSValue class]])return NO;
    const char *actual=value.objCType,*expected=@encode(NSRange);
    if(!actual)return NO;
    while(*actual&&*expected&&*actual==*expected){actual++;expected++;}
    return *actual==0&&*expected==0;
}
NSUInteger RBNarrationCueAtTextIndex(NSUInteger index,NSArray *cues,NSDictionary *ranges) {
    if(index==NSNotFound||![cues isKindOfClass:[NSArray class]]||![ranges isKindOfClass:[NSDictionary class]])return NSNotFound;
    NSUInteger result=NSNotFound,shortest=NSUIntegerMax;
    for(NSUInteger i=0;i<cues.count;i++){
        NSDictionary *cue=[cues[i] isKindOfClass:[NSDictionary class]]?cues[i]:nil;
        NSString *fragment=[cue[@"fragment"] isKindOfClass:[NSString class]]?cue[@"fragment"]:nil;
        NSValue *value=fragment?[ranges objectForKey:fragment]:nil;
        if(!RBIsRangeValue(value))continue;
        NSRange range=value.rangeValue;
        // Avoid NSMaxRange overflow when rejecting malformed persisted data.
        if(range.location==NSNotFound||index<range.location||index-range.location>=range.length)continue;
        if(range.length<shortest){shortest=range.length;result=i;}
    }return result;
}

@implementation RBReadingParagraphElement
#ifndef RB_IOS6
- (UIAccessibilityCustomAction *)narrationAction {
    return [[UIAccessibilityCustomAction alloc] initWithName:@"Play narration from here" target:self selector:@selector(playNarration:)];
}
- (BOOL)playNarration:(UIAccessibilityCustomAction *)action {return self.playFromHere?self.playFromHere():NO;}
#endif
@end

@interface RBReadingSettingsController ()
@property(nonatomic,strong) NSMutableDictionary *options;
@property(nonatomic,copy) NSDictionary *defaults;
@property(nonatomic,copy) void (^changed)(NSDictionary *);
@end
@implementation RBReadingSettingsController
- (instancetype)initWithOptions:(NSDictionary *)options changed:(void(^)(NSDictionary *))changed {
    return [self initWithOptions:options defaults:nil changed:changed];
}
- (instancetype)initWithOptions:(NSDictionary *)options defaults:(NSDictionary *)defaults changed:(void(^)(NSDictionary *))changed {
    if((self=[super initWithStyle:UITableViewStyleGrouped])){
        _options=[RBValidatedReadingOptions(options) mutableCopy];_defaults=RBValidatedReadingOptions(defaults);_changed=[changed copy];self.title=@"Reading appearance";
    }return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    RBStyleTableView(self.tableView);self.tableView.backgroundColor=RBReadingBackground(self.options);self.view.tintColor=RBReaderAccent(self.options);
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(preferredTextSizeChanged:) name:UIContentSizeCategoryDidChangeNotification object:nil];
}
- (void)preferredTextSizeChanged:(NSNotification *)note {[self.tableView reloadData];}
- (void)dealloc {[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (void)cancel {[self dismissViewControllerAnimated:YES completion:nil];}
- (void)done {
    NSDictionary *options=[self.options copy];void (^changed)(NSDictionary *)=self.changed;
    [self dismissViewControllerAnimated:YES completion:^{if(changed)changed(options);}];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {return 4;}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section==0?6:section==1?2:section==2?5:2;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return @[@"Typography",@"Margins",@"Display",@"Preview"][section];
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if(section==0)return @"Appearance is saved for this book.";
    if(section==2)return @"Book brightness is used only while this reader is active. Orientation lock holds the current orientation. Full screen hides the library and audio toolbars. Continuous reading scrolls through adjacent sections instead of turning fixed pages. Move both scroll buttons to either side in More.";
    if(section==3)return @"Reset restores the original reading defaults. Done saves; Cancel leaves the book unchanged.";
    return @"Your place stays saved when the text reflows.";
}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    // Match the native row's actual font and accessory, allowing wrapped
    // labels and a large-type preview rather than truncating to two lines.
    UITableViewCell *cell=[self tableView:tableView cellForRowAtIndexPath:indexPath];
    CGFloat width=MAX(40,tableView.bounds.size.width-72-(cell.accessoryView?cell.accessoryView.bounds.size.width+12:0));
    CGSize measured=[cell.textLabel sizeThatFits:CGSizeMake(width,CGFLOAT_MAX)];
    return MAX(indexPath.section==3&&indexPath.row==0?128:60,MAX(ceil(measured.height)+24,cell.accessoryView.bounds.size.height+16));
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle=UITableViewCellSelectionStyleNone;
    cell.backgroundColor=RBReadingBackground(self.options);cell.textLabel.textColor=RBReadingForeground(self.options);
    cell.textLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];cell.textLabel.numberOfLines=0;
    if(indexPath.section==3){
        if(indexPath.row==0){
            cell.textLabel.numberOfLines=0;cell.textLabel.font=RBReadingFont(self.options[@"fontFamily"],[self.options[@"fontSize"] doubleValue],0);
            cell.textLabel.attributedText=[[[RBCSSOverlay alloc] initWithOptions:self.options] preview];
            cell.accessibilityLabel=[@"Reading preview. " stringByAppendingString:cell.textLabel.text];
        }else{cell.textLabel.text=@"Reset this book to defaults";cell.selectionStyle=UITableViewCellSelectionStyleDefault;}
        return cell;
    }
    NSInteger section=indexPath.section,row=indexPath.row;
    if(section==0&&(row==4||row==5)){
        if(row==4){
            NSString *identifier=self.options[@"importedFontID"];
            NSString *name=identifier.length?([RBUserFont fontForID:identifier].name?:RBL(@"Unavailable, using built-in typeface")):nil;
            cell.textLabel.text=name?[NSString stringWithFormat:@"%@ · %@",RBL(@"Fonts"),name]:RBL(@"Fonts");
        }else cell.textLabel.text=[self.options[@"customCSS"] length]?RBL(@"Custom CSS · Edited"):RBL(@"Custom CSS");
        cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
        cell.selectionStyle=UITableViewCellSelectionStyleDefault;
        cell.accessibilityTraits|=UIAccessibilityTraitButton;
        return cell;
    }
    if(section==0&&(row==0||row==3)){
        BOOL family=row==0;
        cell.textLabel.text=family?@"Typeface":@"Page";
        NSArray *labels=family?@[@"Libron",@"Georgia",@"Palatino",@"Sans"]:@[@"White",@"Sepia",@"Night"];
        NSArray *values=family?RBReadingFontFamilies():@[@"day",@"sepia",@"night"];
        UISegmentedControl *control=[[UISegmentedControl alloc] initWithItems:labels];
        control.frame=CGRectMake(0,0,MIN(family?320:270,MAX(family?176:168,tableView.bounds.size.width-140)),44);control.tag=row;
        control.selectedSegmentIndex=family&&[self.options[@"importedFontID"] length]?UISegmentedControlNoSegment:(NSInteger)[values indexOfObject:self.options[family?@"fontFamily":@"theme"]];
        control.accessibilityLabel=family?@"Typeface":@"Page appearance";
        [control addTarget:self action:@selector(segmentChanged:) forControlEvents:UIControlEventValueChanged];cell.accessoryView=control;return cell;
    }
    if(section==2){
        if(row==1){
            BOOL enabled=[self.options[@"brightnessMode"] isEqual:@"manual"];
            cell.textLabel.text=[NSString stringWithFormat:@"Brightness: %.0f%%",100*[self.options[@"brightness"] doubleValue]];
            UISlider *slider=[[UISlider alloc] initWithFrame:CGRectMake(0,0,MIN(220,MAX(120,tableView.bounds.size.width-190)),44)];
            slider.minimumValue=.1;slider.maximumValue=1;slider.value=[self.options[@"brightness"] doubleValue];slider.enabled=enabled;slider.continuous=NO;
            slider.accessibilityLabel=@"Book brightness";slider.accessibilityValue=[NSString stringWithFormat:@"%.0f percent",100*slider.value];
            [slider addTarget:self action:@selector(brightnessChanged:) forControlEvents:UIControlEventValueChanged];cell.accessoryView=slider;
            return cell;
        }
        NSArray *names=@[@"Book brightness",@"Brightness",@"Lock current orientation",@"Full screen",@"Continuous reading"];
        cell.textLabel.text=names[row];
        UISwitch *toggle=[UISwitch new];toggle.tag=row;
        toggle.on=row==0?[self.options[@"brightnessMode"] isEqual:@"manual"]:row==2?[self.options[@"rotationLocked"] boolValue]:row==3?[self.options[@"fullscreen"] boolValue]:[self.options[@"continuousReading"] boolValue];
        toggle.accessibilityLabel=names[row];RBStyleToggleSwitch(toggle,self.options);[toggle addTarget:self action:@selector(displayChanged:) forControlEvents:UIControlEventValueChanged];cell.accessoryView=toggle;cell.selectionStyle=UITableViewCellSelectionStyleDefault;
        return cell;
    }
    NSInteger tag=section==1?10+row:row;
    NSString *key=tag==1?@"fontSize":tag==2?@"lineHeightMultiple":tag==10?@"horizontalMargin":@"verticalMargin";
    NSString *label=tag==1?@"Text size":tag==2?@"Line spacing":tag==10?@"Side margins":@"Top/bottom margins";
    double value=[self.options[key] doubleValue];
    cell.textLabel.text=tag==2?[NSString stringWithFormat:@"%@: %.1f×",label,value]:[NSString stringWithFormat:@"%@: %.0f pt",label,value];
    double minimum=tag==1?16:tag==2?1:tag==10?16:8;
    double maximum=tag==1?36:tag==2?1.8:tag==10?96:48;
    UIView *adjuster=[[UIView alloc] initWithFrame:CGRectMake(0,0,96,44)];
    for(NSNumber *direction in @[@0,@1]){
        BOOL increase=direction.boolValue;UIButton *button=[UIButton buttonWithType:UIButtonTypeCustom];
        button.frame=CGRectMake(increase?52:0,0,44,44);button.tag=tag*2+(increase?1:0);
        [button setTitle:increase?@"+":@"−" forState:UIControlStateNormal];button.titleLabel.font=[UIFont systemFontOfSize:24];
        button.layer.cornerRadius=10;button.layer.borderWidth=1/[UIScreen mainScreen].scale;button.layer.borderColor=RBReaderSeparator(self.options).CGColor;
        // iOS 6 custom buttons default to white text and ignore inherited tint.
        [button setTitleColor:RBReaderAccent(self.options) forState:UIControlStateNormal];
        [button setTitleColor:RBReadingForeground(self.options) forState:UIControlStateHighlighted];
        [button setTitleColor:RBReaderSecondary(self.options) forState:UIControlStateDisabled];
        button.enabled=increase?value<maximum-.0001:value>minimum+.0001;
        if(button.enabled)button.backgroundColor=[RBReaderAccent(self.options) colorWithAlphaComponent:.09];
        button.accessibilityLabel=[NSString stringWithFormat:@"%@ %@",increase?@"Increase":@"Decrease",label.lowercaseString];button.accessibilityValue=cell.textLabel.text;
        [button addTarget:self action:@selector(adjustReadingValue:) forControlEvents:UIControlEventTouchUpInside];[adjuster addSubview:button];
    }
    cell.accessoryView=adjuster;
    return cell;
}
- (void)segmentChanged:(UISegmentedControl *)control {
    NSArray *values=control.tag==0?RBReadingFontFamilies():@[@"day",@"sepia",@"night"];
    if(control.selectedSegmentIndex<0||(NSUInteger)control.selectedSegmentIndex>=values.count)return;
    if(control.tag==0)self.options[@"importedFontID"]=@"";
    self.options[control.tag==0?@"fontFamily":@"theme"]=values[control.selectedSegmentIndex];
    self.tableView.backgroundColor=RBReadingBackground(self.options);self.view.tintColor=RBReaderAccent(self.options);[self.tableView reloadData];
}
- (void)adjustReadingValue:(UIButton *)button {
    NSInteger tag=button.tag/2;BOOL increase=button.tag%2;
    NSString *key=tag==1?@"fontSize":tag==2?@"lineHeightMultiple":tag==10?@"horizontalMargin":@"verticalMargin";
    double delta=tag==1?1:tag==2?.1:tag==10?8:4;
    double minimum=tag==1?16:tag==2?1:tag==10?16:8,maximum=tag==1?36:tag==2?1.8:tag==10?96:48;
    self.options[key]=@(MAX(minimum,MIN(maximum,[self.options[key] doubleValue]+(increase?delta:-delta))));
    [self.tableView reloadData];
}
- (void)displayChanged:(UISwitch *)toggle {
    if(toggle.tag==0){
        if(toggle.on&&![self.options[@"brightnessMode"] isEqual:@"manual"])self.options[@"brightness"]=@([UIScreen mainScreen].brightness);
        self.options[@"brightnessMode"]=toggle.on?@"manual":@"system";
    }else if(toggle.tag==2)self.options[@"rotationLocked"]=@(toggle.on);
    else if(toggle.tag==3)self.options[@"fullscreen"]=@(toggle.on);
    else self.options[@"continuousReading"]=@(toggle.on);
    [self.tableView reloadData];
}
- (void)brightnessChanged:(UISlider *)slider {self.options[@"brightness"]=@(slider.value);[self.tableView reloadData];}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if(indexPath.section==0&&(indexPath.row==4||indexPath.row==5)){
        __weak RBReadingSettingsController *owner=self;
        UIViewController *controller;
        if(indexPath.row==4){
            controller=[[RBUserFontsController alloc] initWithOptions:self.options selected:^(NSString *identifier){
                owner.options[@"importedFontID"]=identifier;
                [owner.tableView reloadData];
            }];
        }else{
            controller=[[RBCSSEditorController alloc] initWithOptions:self.options saved:^(NSString *css){
                owner.options[@"customCSS"]=css;
                [owner.tableView reloadData];
            }];
        }
        [self.navigationController pushViewController:controller animated:YES];
        return;
    }
    if(indexPath.section==2&&indexPath.row!=1){
        UISwitch *toggle=(UISwitch *)[self tableView:tableView cellForRowAtIndexPath:indexPath].accessoryView;
        toggle.on=!toggle.on;[self displayChanged:toggle];return;
    }
    if(indexPath.section==3&&indexPath.row==1){self.options=[self.defaults mutableCopy];self.tableView.backgroundColor=RBReadingBackground(self.options);self.view.tintColor=RBReaderAccent(self.options);[self.tableView reloadData];}
}
@end

@interface RBReaderTextController ()
@property(nonatomic,readwrite,strong) UITextView *textView;
@property(nonatomic,copy) NSString *readingText;
@property(nonatomic,strong) NSDictionary *options;
@property(nonatomic) NSUInteger anchor;
@end
@implementation RBReaderTextController
- (instancetype)initWithTitle:(NSString *)title text:(NSString *)text anchor:(NSUInteger)anchor options:(NSDictionary *)options {
    if((self=[super init])){self.title=title;_readingText=[text copy]?:@"";_anchor=MIN(anchor,_readingText.length);_options=RBValidatedReadingOptions(options);}return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    self.view.backgroundColor=RBReadingBackground(self.options);
    self.textView=[[UITextView alloc] initWithFrame:self.view.bounds];
    self.textView.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    self.textView.editable=NO;self.textView.dataDetectorTypes=UIDataDetectorTypeNone;
    self.textView.backgroundColor=self.view.backgroundColor;self.textView.textColor=RBReadingForeground(self.options);
#ifdef RB_IOS6
    // Read-only text views already support selection before TextKit.
    self.textView.frame=UIEdgeInsetsInsetRect(self.view.bounds,UIEdgeInsetsMake(12,16,16,16));
#else
    self.textView.selectable=YES;
    self.textView.textContainerInset=UIEdgeInsetsMake(20,24,24,24);
#endif
    NSMutableParagraphStyle *paragraph=[NSMutableParagraphStyle new];paragraph.lineHeightMultiple=[self.options[@"lineHeightMultiple"] doubleValue];paragraph.paragraphSpacing=12;
    UIFont *font=RBReadingFont(self.options[@"fontFamily"],[self.options[@"fontSize"] doubleValue],0);
    self.textView.attributedText=[[NSAttributedString alloc] initWithString:self.readingText attributes:@{NSFontAttributeName:font,NSForegroundColorAttributeName:RBReadingForeground(self.options),NSParagraphStyleAttributeName:paragraph}];
    self.textView.accessibilityLabel=self.title;self.textView.accessibilityHint=@"Touch and hold to select and copy text.";
    [self.view addSubview:self.textView];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self.textView scrollRangeToVisible:NSMakeRange(self.anchor,MIN((NSUInteger)1,self.readingText.length-self.anchor))];
    UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification,self.textView);
}
- (void)done {[self dismissViewControllerAnimated:YES completion:nil];}
@end

// Classic UILabel may supply an opaque white background of its own.
static UILabel *RBTablePanelLabel(void) {
    UILabel *label=[UILabel new];label.opaque=NO;label.backgroundColor=[UIColor clearColor];
    label.numberOfLines=0;label.lineBreakMode=NSLineBreakByWordWrapping;
    return label;
}
static UIFont *RBPanelCaptionFont(NSDictionary *options) {
    UIFont *preferred=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    CGFloat size=MIN(22,MAX(17,[options[@"fontSize"] doubleValue]-3));
    return preferred.pointSize>=size?preferred:[UIFont systemFontOfSize:size];
}
static UIFont *RBTableHeadingFont(NSDictionary *options) {
    return [UIFont boldSystemFontOfSize:MIN(20,MAX(16,[options[@"fontSize"] doubleValue]-5))];
}
static UIFont *RBTableRowFont(NSDictionary *options) {
    return [UIFont boldSystemFontOfSize:MIN(18,MAX(15,[options[@"fontSize"] doubleValue]-7))];
}
static CGFloat RBTableLabelHeight(NSString *text,UIFont *font,CGFloat width) {
    if(!text.length)return font.lineHeight;
    CGRect rect=[text boundingRectWithSize:CGSizeMake(MAX(1,width),CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingUsesFontLeading
        attributes:@{NSFontAttributeName:font} context:nil];
    return MAX(font.lineHeight,ceil(rect.size.height));
}
static UIFont *RBTableValueFont(NSDictionary *options) {
    NSString *family=options[@"fontFamily"];
    CGFloat size=MIN(26,MAX(16,[options[@"fontSize"] doubleValue]));
    return RBReadingFont(family,size,0);
}
static CGFloat RBTableFieldsHeight(NSArray *fields,CGFloat width,NSDictionary *options) {
    if(!fields.count)return 64;
    NSUInteger columns=width>=560?2:1,groups=(fields.count+columns-1)/columns;
    CGFloat gap=10,cardGap=8,cardWidth=(width-gap*(columns-1))/columns;
    UIFont *heading=RBTableHeadingFont(options),*value=RBTableValueFont(options);
    CGFloat total=10+ceil(RBTableRowFont(options).lineHeight)+8;
    for(NSUInteger group=0;group<groups;group++){
        CGFloat groupHeight=64;
        for(NSUInteger column=0;column<columns;column++){
            NSUInteger index=group*columns+column;if(index>=fields.count)continue;
            NSDictionary *field=fields[index];CGFloat labelWidth=MAX(1,cardWidth-20);
            CGFloat h=10+RBTableLabelHeight(field[@"heading"],heading,labelWidth)+4+
                RBTableLabelHeight(field[@"value"],value,labelWidth)+10;
            groupHeight=MAX(groupHeight,h);
        }
        total+=groupHeight;if(group+1<groups)total+=cardGap;
    }
    return ceil(total+10);
}

@interface RBTableFieldCard : UIView
@property(nonatomic,strong) UILabel *headingLabel,*valueLabel;
@property(nonatomic,strong) NSDictionary *options;
- (void)configure:(NSDictionary *)field options:(NSDictionary *)options;
@end
@implementation RBTableFieldCard
- (instancetype)initWithFrame:(CGRect)frame {
    if((self=[super initWithFrame:frame])){
        _headingLabel=RBTablePanelLabel();_valueLabel=RBTablePanelLabel();
        [self addSubview:_headingLabel];[self addSubview:_valueLabel];
        self.layer.cornerRadius=9;self.layer.borderWidth=1/[UIScreen mainScreen].scale;
    }return self;
}
- (void)configure:(NSDictionary *)field options:(NSDictionary *)options {
    self.options=options;
    self.headingLabel.text=field[@"heading"];self.valueLabel.text=field[@"value"];
    self.headingLabel.font=RBTableHeadingFont(options);
    self.headingLabel.textColor=RBReaderSecondary(options);
    self.valueLabel.font=RBTableValueFont(options);
    self.valueLabel.textColor=RBReadingForeground(options);
    self.backgroundColor=[RBReadingBackground(options) colorWithAlphaComponent:.82];
    self.layer.borderColor=RBReaderSeparator(options).CGColor;
    self.accessibilityElementsHidden=YES;
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width=MAX(1,self.bounds.size.width-20),y=9;
    CGFloat heading=RBTableLabelHeight(self.headingLabel.text,self.headingLabel.font,width);
    CGFloat value=RBTableLabelHeight(self.valueLabel.text,self.valueLabel.font,width);
    self.headingLabel.frame=CGRectMake(10,y,width,heading);
    self.valueLabel.frame=CGRectMake(10,y+heading+4,width,value);
}
@end

@interface RBTableRowCell : UITableViewCell
@property(nonatomic,strong) NSArray *fields;
@property(nonatomic,strong) NSDictionary *options;
@property(nonatomic,strong) UILabel *rowLabel;
@property(nonatomic,strong) NSMutableArray *cards;
@property(nonatomic) NSUInteger rowNumber;
- (void)configureFields:(NSArray *)fields row:(NSUInteger)row options:(NSDictionary *)options;
+ (CGFloat)heightForFields:(NSArray *)fields width:(CGFloat)width options:(NSDictionary *)options;
@end
@implementation RBTableRowCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if((self=[super initWithStyle:style reuseIdentifier:reuseIdentifier])){
        self.selectionStyle=UITableViewCellSelectionStyleNone;
        self.rowLabel=RBTablePanelLabel();self.rowLabel.numberOfLines=1;
#ifdef RB_IOS6
        self.backgroundView=[UIView new];
#endif
        [self.contentView addSubview:self.rowLabel];self.cards=[NSMutableArray array];
    }return self;
}
+ (CGFloat)heightForFields:(NSArray *)fields width:(CGFloat)width options:(NSDictionary *)options {
    return RBTableFieldsHeight(fields,width,options);
}
- (void)configureFields:(NSArray *)fields row:(NSUInteger)row options:(NSDictionary *)options {
    self.fields=fields;self.rowNumber=row;self.options=options;
    for(UIView *card in self.cards)[card removeFromSuperview];
    [self.cards removeAllObjects];
    for(NSDictionary *field in fields){
        RBTableFieldCard *card=[[RBTableFieldCard alloc] initWithFrame:CGRectZero];
        [card configure:field options:options];[self.contentView addSubview:card];[self.cards addObject:card];
    }
    self.backgroundColor=RBReadingBackground(options);self.contentView.backgroundColor=self.backgroundColor;
    self.rowLabel.text=[NSString stringWithFormat:@"ROW %lu",(unsigned long)row];
    self.rowLabel.font=RBTableRowFont(options);self.rowLabel.textColor=RBReaderSecondary(options);
    NSMutableArray *spoken=[NSMutableArray array];
    for(NSDictionary *field in fields)[spoken addObject:[NSString stringWithFormat:@"%@: %@",field[@"heading"],field[@"value"]]];
    self.isAccessibilityElement=YES;self.accessibilityLabel=[spoken componentsJoinedByString:@". "];
    self.accessibilityValue=[NSString stringWithFormat:@"Row %lu",(unsigned long)row];
    self.accessibilityTraits=UIAccessibilityTraitStaticText;
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width=MAX(1,self.contentView.bounds.size.width-24),gap=10,verticalGap=8;
    NSUInteger columns=width>=560?2:1,groups=(self.cards.count+columns-1)/columns;
    CGFloat cardWidth=(width-gap*(columns-1))/columns,y=10;
    CGFloat rowHeight=ceil(self.rowLabel.font.lineHeight);
    self.rowLabel.frame=CGRectMake(12,y,width,rowHeight);y+=rowHeight+8;
    UIFont *heading=RBTableHeadingFont(self.options),*value=RBTableValueFont(self.options);
    for(NSUInteger group=0;group<groups;group++){
        CGFloat groupHeight=64;
        for(NSUInteger column=0;column<columns;column++){
            NSUInteger index=group*columns+column;if(index>=self.cards.count)continue;
            RBTableFieldCard *card=self.cards[index];NSDictionary *field=self.fields[index];
            CGFloat labelWidth=MAX(1,cardWidth-20);
            CGFloat h=10+RBTableLabelHeight(field[@"heading"],heading,labelWidth)+4+
                RBTableLabelHeight(field[@"value"],value,labelWidth)+10;
            groupHeight=MAX(groupHeight,h);
        }
        for(NSUInteger column=0;column<columns;column++){
            NSUInteger index=group*columns+column;if(index>=self.cards.count)continue;
            [(UIView *)self.cards[index] setFrame:CGRectMake(12+column*(cardWidth+gap),y,cardWidth,groupHeight)];
        }
        y+=groupHeight;if(group+1<groups)y+=verticalGap;
    }
}
@end

@interface RBReaderTableController ()
@property(nonatomic,copy) NSDictionary *tableData,*options;
@property(nonatomic,copy) NSArray *rows,*headers;
@property(nonatomic,strong) UILabel *noticeLabel;
@end
@implementation RBReaderTableController
- (instancetype)initWithTable:(NSDictionary *)table options:(NSDictionary *)options {
    if((self=[super initWithStyle:UITableViewStyleGrouped])){
        _tableData=[table copy]?:@{};_options=[RBValidatedReadingOptions(options) copy];
        _headers=[table[@"headers"] isKindOfClass:[NSArray class]]?table[@"headers"]:@[];
        _rows=[table[@"rows"] isKindOfClass:[NSArray class]]?table[@"rows"]:@[];
        self.title=[table[@"title"] length]?table[@"title"]:@"Table";
    }return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    RBStyleTableView(self.tableView);
    self.tableView.backgroundColor=RBReadingBackground(self.options);
    self.tableView.separatorStyle=UITableViewCellSeparatorStyleNone;
#ifndef RB_IOS6
    self.tableView.rowHeight=UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight=104;self.tableView.tintColor=RBReaderAccent(self.options);
#endif
    NSMutableArray *notices=[NSMutableArray array];
    if([self.tableData[@"complex"] boolValue])[notices addObject:@"Merged cells are repeated under each affected column."];
    if([self.tableData[@"truncated"] boolValue])[notices addObject:@"This table exceeds the native detail limit; only the first portion is shown."];
    if(notices.count){
        UILabel *label=RBTablePanelLabel();label.font=RBPanelCaptionFont(self.options);
        label.textColor=RBReaderSecondary(self.options);label.text=[notices componentsJoinedByString:@"\n"];
        UIView *header=[[UIView alloc] initWithFrame:CGRectMake(0,0,self.tableView.bounds.size.width,60)];
        self.noticeLabel=label;[header addSubview:label];
        self.tableView.tableHeaderView=header;
        [self layoutNoticeHeader];
    }
    if(!self.rows.count){
        UILabel *empty=RBTablePanelLabel();empty.textAlignment=NSTextAlignmentCenter;
        empty.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];empty.textColor=RBReaderSecondary(self.options);
        empty.text=@"This table contains no readable rows.";self.tableView.backgroundView=empty;
    }
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {return self.rows.count;}
- (NSArray *)fieldsForRow:(NSUInteger)index {
    NSArray *values=[self.rows[index] isKindOfClass:[NSArray class]]?self.rows[index]:@[[self.rows[index] description]];
    NSMutableArray *fields=[NSMutableArray arrayWithCapacity:values.count];
    for(NSUInteger i=0;i<values.count;i++){
        NSString *heading=i<self.headers.count?[self.headers[i] description]:[NSString stringWithFormat:@"Column %lu",(unsigned long)i+1];
        NSString *value=[values[i] isKindOfClass:[NSString class]]?values[i]:[values[i] description];
        [fields addObject:@{@"heading":heading.length?heading:[NSString stringWithFormat:@"Column %lu",(unsigned long)i+1],@"value":value?:@""}];
    }return fields;
}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [RBTableRowCell heightForFields:[self fieldsForRow:(NSUInteger)indexPath.row]
        width:MAX(120,tableView.bounds.size.width-64) options:self.options];
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    RBTableRowCell *cell=(RBTableRowCell *)[tableView dequeueReusableCellWithIdentifier:@"table-row"];
    if(!cell)cell=[[RBTableRowCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"table-row"];
    [cell configureFields:[self fieldsForRow:(NSUInteger)indexPath.row] row:(NSUInteger)indexPath.row+1 options:self.options];
    return cell;
}
- (void)layoutNoticeHeader {
    UIView *header=self.tableView.tableHeaderView;UILabel *label=self.noticeLabel;
    if(!header||!label)return;
    CGFloat width=MAX(1,self.tableView.bounds.size.width),textWidth=MAX(1,width-40);
    CGSize measured=[label sizeThatFits:CGSizeMake(textWidth,CGFLOAT_MAX)];
    CGFloat height=MAX(48,ceil(measured.height)+24);
    BOOL changed=fabs(header.frame.size.width-width)>.5||fabs(header.frame.size.height-height)>.5;
    label.frame=CGRectMake(20,12,textWidth,ceil(measured.height));
    if(changed){
        header.frame=CGRectMake(0,0,width,height);
        self.tableView.tableHeaderView=header;
    }
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutNoticeHeader];
}
- (void)done {[self dismissViewControllerAnimated:YES completion:nil];}
@end

@interface RBReaderImageController ()
@property(nonatomic,strong) UIImage *image;
@property(nonatomic,copy) NSString *imageDescription;
@property(nonatomic,strong) NSDictionary *options;
@property(nonatomic,strong) UIScrollView *scrollView;
@property(nonatomic,strong) UIImageView *imageView;
@property(nonatomic,strong) UITextView *caption;
@property(nonatomic) CGSize lastViewport;
@end
@implementation RBReaderImageController
- (instancetype)initWithImage:(UIImage *)image description:(NSString *)description options:(NSDictionary *)options {
    if((self=[super init])){_image=image;_imageDescription=[description copy]?:@"Image";_options=RBValidatedReadingOptions(options);self.title=@"Image";}return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    self.view.backgroundColor=RBReadingBackground(self.options);
    self.scrollView=[[UIScrollView alloc] initWithFrame:CGRectZero];self.scrollView.delegate=self;self.scrollView.minimumZoomScale=1;self.scrollView.maximumZoomScale=4;self.scrollView.bouncesZoom=YES;
    self.imageView=[[UIImageView alloc] initWithImage:self.image];self.imageView.contentMode=UIViewContentModeScaleAspectFit;
    self.imageView.isAccessibilityElement=YES;self.imageView.accessibilityLabel=self.imageDescription;self.imageView.accessibilityTraits=UIAccessibilityTraitImage;self.imageView.accessibilityHint=@"Pinch to enlarge the image.";
    [self.scrollView addSubview:self.imageView];[self.view addSubview:self.scrollView];
    // A read-only text view can scroll long alt text independently of image zoom.
    self.caption=[[UITextView alloc] initWithFrame:CGRectZero];self.caption.editable=NO;
    self.caption.dataDetectorTypes=UIDataDetectorTypeNone;
    self.caption.opaque=NO;self.caption.backgroundColor=[UIColor clearColor];
    self.caption.font=RBPanelCaptionFont(self.options);self.caption.textColor=RBReadingForeground(self.options);
    self.caption.textAlignment=NSTextAlignmentCenter;self.caption.text=self.imageDescription;
    [self.view addSubview:self.caption];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat top=0;
#ifndef RB_IOS6
    top=self.topLayoutGuide.length;
#endif
    CGFloat width=self.view.bounds.size.width,available=self.view.bounds.size.height-top;
    if(width<=0||available<=0)return;
    CGFloat captionWidth=MAX(1,width-24);
    CGFloat textHeight=RBTableLabelHeight(self.imageDescription,self.caption.font,captionWidth-24);
    CGFloat captionHeight=self.imageDescription.length?MIN(ceil(textHeight)+24,floor(available*.28)):0;
    CGFloat height=available-captionHeight;
    self.caption.frame=CGRectMake(12,top+height,captionWidth,captionHeight);
    self.scrollView.frame=CGRectMake(0,top,width,height);
    if(!CGSizeEqualToSize(self.lastViewport,self.scrollView.bounds.size)){
        self.lastViewport=self.scrollView.bounds.size;self.scrollView.zoomScale=1;
        self.imageView.frame=CGRectMake(8,8,MAX(1,width-16),MAX(1,height-16));
        self.scrollView.contentSize=CGSizeMake(width,height);
    }
}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView {return self.imageView;}
- (void)done {[self dismissViewControllerAnimated:YES completion:nil];}
@end

NSString *RBReadableTable(NSDictionary *table) {
    NSMutableString *text=[NSMutableString stringWithFormat:@"%@\n\n",table[@"title"]?:@"Table"];
    if([table[@"complex"] boolValue])[text appendString:@"Merged cells are repeated under each affected column.\n\n"];
    if([table[@"truncated"] boolValue])[text appendString:@"This table exceeds the native detail limit; only the first portion is shown.\n\n"];
    NSArray *rows=[table[@"rows"] isKindOfClass:[NSArray class]]?table[@"rows"]:@[];
    NSArray *headers=[table[@"headers"] isKindOfClass:[NSArray class]]?table[@"headers"]:@[];
    for(NSUInteger i=0;i<rows.count;i++){
        NSArray *cells=[rows[i] isKindOfClass:[NSArray class]]?rows[i]:@[[rows[i] description]];
        [text appendFormat:@"Row %lu\n",(unsigned long)i+1];
        for(NSUInteger j=0;j<cells.count;j++){
            NSString *header=j<headers.count?[headers[j] description]:[NSString stringWithFormat:@"Column %lu",(unsigned long)j+1];
            if(!header.length)header=[NSString stringWithFormat:@"Column %lu",(unsigned long)j+1];
            [text appendFormat:@"%@: %@\n",header,[cells[j] description]];
        }
        [text appendString:@"\n"];
    }return text;
}
