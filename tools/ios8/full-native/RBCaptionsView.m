#import "RBCaptionsView.h"
#import "RBReadingUI.h"
#import "RBReaderStyle.h"
#import <math.h>

#ifdef RB_IOS6
// Pre-TextKit UITextView accepts one alignment per caption. Ask Core Text
// about its first letter, skipping any leading numbers or punctuation. Keep
// the underlying text untouched so UIKit can lay out mixed-direction runs.
static NSTextAlignment RBCaptionAlignment(NSString *text) {
    NSRange first=[text rangeOfCharacterFromSet:[NSCharacterSet letterCharacterSet]];
    if(first.location==NSNotFound)return NSTextAlignmentLeft;
    NSString *letter=[text substringWithRange:[text rangeOfComposedCharacterSequenceAtIndex:first.location]];
    NSAttributedString *sample=[[NSAttributedString alloc] initWithString:letter];
    CTLineRef line=CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)sample);
    if(!line)return NSTextAlignmentLeft;
    CFArrayRef runs=CTLineGetGlyphRuns(line);
    BOOL rtl=CFArrayGetCount(runs)>0&&(CTRunGetStatus(CFArrayGetValueAtIndex(runs,0))&kCTRunStatusRightToLeft);
    CFRelease(line);
    return rtl?NSTextAlignmentRight:NSTextAlignmentLeft;
}
#endif

@interface RBCaptionsView ()
@property(nonatomic,readwrite,strong) UITextView *textView;
@property(nonatomic,readwrite,copy) NSString *captionText;
@property(nonatomic,readwrite,copy) NSString *cueIdentifier;
@property(nonatomic,readwrite,copy) NSString *chapterTitle;
@property(nonatomic,readwrite) BOOL displayingMessage;
@property(nonatomic,strong) UILabel *chapterLabel;
@property(nonatomic,copy) NSDictionary *readingOptions;
@property(nonatomic,copy) NSString *message;
@end

@implementation RBCaptionsView
- (instancetype)initWithFrame:(CGRect)frame {
    if((self=[super initWithFrame:frame])){
        self.clipsToBounds=YES;
        self.isAccessibilityElement=NO;
        _captionText=@"";_cueIdentifier=@"";_chapterTitle=@"";_message=@"";
        _readingOptions=RBValidatedReadingOptions(@{});
        _chapterLabel=[UILabel new];
        _chapterLabel.backgroundColor=[UIColor clearColor];_chapterLabel.opaque=NO;
        _chapterLabel.numberOfLines=2;
#ifndef RB_IOS6
        // UILabel on 6.1 raises an exception for NSTextAlignmentNatural.
        _chapterLabel.textAlignment=NSTextAlignmentNatural;
#endif
        _chapterLabel.lineBreakMode=NSLineBreakByTruncatingTail;
        _chapterLabel.accessibilityTraits=UIAccessibilityTraitHeader;
        [self addSubview:_chapterLabel];
        _textView=[[UITextView alloc] initWithFrame:CGRectZero];
        _textView.editable=NO;
        _textView.scrollEnabled=YES;_textView.alwaysBounceVertical=NO;
        _textView.dataDetectorTypes=UIDataDetectorTypeNone;
#ifdef RB_IOS6
        _textView.contentInset=UIEdgeInsetsMake(0,0,16,0);
#else
        _textView.selectable=YES;
        _textView.textContainer.lineFragmentPadding=0;
        // A caption is one bounded fragment. Contiguous TextKit layout avoids
        // iOS 8 estimating its scroll height from a distant visible range.
        _textView.layoutManager.allowsNonContiguousLayout=NO;
        _textView.textContainerInset=UIEdgeInsetsMake(0,0,16,0);
#endif
        _textView.accessibilityLabel=@"Read-along text";
        _textView.accessibilityHint=@"Pause narration to select, copy or define text.";
        [self addSubview:_textView];
        self.accessibilityElements=@[_chapterLabel,_textView];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(contentSizeChanged:) name:UIContentSizeCategoryDidChangeNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(contentSizeChanged:) name:UIAccessibilityBoldTextStatusDidChangeNotification object:nil];
        [self updateAppearance];
    }
    return self;
}
- (void)dealloc {[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (void)setHidden:(BOOL)hidden {
    if(hidden&&!self.hidden){
        [self.textView resignFirstResponder];
        self.textView.selectedRange=NSMakeRange(0,0);
    }
    [super setHidden:hidden];
}
- (void)contentSizeChanged:(NSNotification *)notification {
    [self updateAppearance];
    [self setNeedsLayout];
}
- (UIFont *)captionFont {
    // Keep the book's family and size choice, with a larger minimum for this
    // focused view. On iOS 8, Dynamic Type requires observing its notification.
    CGFloat preferred=[UIFont preferredFontForTextStyle:UIFontTextStyleBody].pointSize;
    CGFloat pointSize=MAX(26,[self.readingOptions[@"fontSize"] doubleValue])+MAX(0,preferred-17);
    return RBReadingFont(self.readingOptions[@"fontFamily"],pointSize,UIAccessibilityIsBoldTextEnabled()?UIFontDescriptorTraitBold:0);
}
- (void)updateAppearance {
    self.backgroundColor=RBReadingBackground(self.readingOptions);
    self.textView.backgroundColor=self.backgroundColor;
    self.textView.tintColor=RBReaderAccent(self.readingOptions);
    self.textView.indicatorStyle=[self.readingOptions[@"theme"] isEqual:@"night"]?UIScrollViewIndicatorStyleWhite:UIScrollViewIndicatorStyleBlack;
    self.chapterLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    self.chapterLabel.textColor=RBReaderSecondary(self.readingOptions);
    NSString *displayText=self.displayingMessage?self.message:self.captionText;
#ifdef RB_IOS6
    // Pre-TextKit captions can draw WORD JOINER as a missing-glyph box.
    // Use its legacy zero-width no-break equivalent only for presentation.
    // Keep the verified source and all UTF-16 offsets; Persian and emoji
    // joiners, soft hyphens and other format characters are left intact.
    if(!self.displayingMessage)displayText=[displayText stringByReplacingOccurrencesOfString:@"\u2060" withString:@"\uFEFF"];
#endif
    UIFont *font=self.displayingMessage?[UIFont preferredFontForTextStyle:UIFontTextStyleBody]:[self captionFont];
    NSRange selected=self.textView.selectedRange;
    CGPoint offset=self.textView.contentOffset;
    self.textView.textColor=self.displayingMessage?RBReaderSecondary(self.readingOptions):RBReadingForeground(self.readingOptions);
#ifdef RB_IOS6
    // The pre-TextKit attributed string bridge rewrites paragraph breaks.
    // Use the native plain-text path for a uniformly styled caption. Reflow
    // in place during appearance changes so selection offsets stay valid.
    self.textView.font=font;
    if(![self.textView.text isEqualToString:displayText]){
        self.textView.textAlignment=RBCaptionAlignment(displayText?:@"");
        self.textView.text=displayText?:@"";
    }
#else
    NSMutableParagraphStyle *paragraph=[NSMutableParagraphStyle new];
    paragraph.alignment=NSTextAlignmentNatural;
    paragraph.baseWritingDirection=NSWritingDirectionNatural;
    paragraph.lineHeightMultiple=MAX(1.15,[self.readingOptions[@"lineHeightMultiple"] doubleValue]);
    paragraph.paragraphSpacing=font.pointSize*.55;
    self.textView.attributedText=[[NSAttributedString alloc] initWithString:displayText?:@"" attributes:@{NSFontAttributeName:font,NSForegroundColorAttributeName:self.textView.textColor,NSParagraphStyleAttributeName:paragraph}];
#endif
    if(selected.location<=displayText.length&&selected.length<=displayText.length-selected.location)self.textView.selectedRange=selected;
    self.textView.contentOffset=offset;
}
- (void)applyReadingOptions:(NSDictionary *)options {
    NSDictionary *validated=RBValidatedReadingOptions(options);
    if([self.readingOptions isEqualToDictionary:validated])return;
    self.readingOptions=validated;
    [self updateAppearance];
    [self setNeedsLayout];
}
- (BOOL)updateChapterTitle:(NSString *)title {
    NSString *safeTitle=[title isKindOfClass:[NSString class]]?title:@"";
    if([self.chapterTitle isEqualToString:safeTitle])return NO;
    self.chapterTitle=safeTitle;
#ifdef RB_IOS6
    self.chapterLabel.textAlignment=RBCaptionAlignment(safeTitle);
#endif
    self.chapterLabel.text=safeTitle;
    self.chapterLabel.accessibilityLabel=safeTitle;
    self.chapterLabel.hidden=!safeTitle.length;
    [self setNeedsLayout];
    return YES;
}
- (BOOL)showText:(NSString *)text cueIdentifier:(NSString *)identifier chapterTitle:(NSString *)title {
    if(![text isKindOfClass:[NSString class]]||[text rangeOfCharacterFromSet:[[NSCharacterSet whitespaceAndNewlineCharacterSet] invertedSet]].location==NSNotFound)
        return [self showMessage:@"Read-along text is unavailable for this passage." chapterTitle:title];
    BOOL titleChanged=[self updateChapterTitle:title];
    NSString *safeIdentifier=[identifier isKindOfClass:[NSString class]]?identifier:@"";
    if(!self.displayingMessage&&[self.cueIdentifier isEqualToString:safeIdentifier]&&[self.captionText isEqualToString:text])return titleChanged;
    [self.textView resignFirstResponder];
    self.captionText=text;self.cueIdentifier=safeIdentifier;self.message=@"";self.displayingMessage=NO;
#ifdef RB_IOS6
    // Native read-only text is selectable when interaction is enabled.
    self.textView.userInteractionEnabled=YES;
#else
    self.textView.selectable=YES;
#endif
    self.textView.accessibilityLabel=@"Read-along text";
    self.textView.accessibilityHint=@"Pause narration to select, copy or define text.";
    self.textView.selectedRange=NSMakeRange(0,0);
    [self updateAppearance];
    [self.textView setContentOffset:CGPointZero animated:NO];
    [self setNeedsLayout];
    // No VoiceOver announcement or animation: prerecorded narration already
    // occupies the audio channel. Users can inspect the native text themselves.
    return YES;
}
- (BOOL)showMessage:(NSString *)message chapterTitle:(NSString *)title {
    BOOL titleChanged=[self updateChapterTitle:title];
    NSString *safeMessage=[message isKindOfClass:[NSString class]]?message:@"Read-along text is unavailable for this passage.";
    if(self.displayingMessage&&[self.message isEqualToString:safeMessage])return titleChanged;
    [self.textView resignFirstResponder];
    self.captionText=@"";self.cueIdentifier=@"";self.message=safeMessage;self.displayingMessage=YES;
#ifdef RB_IOS6
    self.textView.userInteractionEnabled=NO;
#else
    self.textView.selectable=NO;
#endif
    self.textView.accessibilityLabel=@"Read-along status";
    self.textView.accessibilityHint=nil;
    self.textView.selectedRange=NSMakeRange(0,0);
    [self updateAppearance];
    [self.textView setContentOffset:CGPointZero animated:NO];
    [self setNeedsLayout];
    return YES;
}
- (void)clear {
    [self.textView resignFirstResponder];
    self.captionText=@"";self.cueIdentifier=@"";self.message=@"";self.displayingMessage=NO;
    self.textView.text=@"";
    self.textView.selectedRange=NSMakeRange(0,0);
    self.textView.contentOffset=CGPointZero;
    [self updateChapterTitle:@""];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width=MAX(0,self.bounds.size.width),height=MAX(0,self.bounds.size.height);
    CGFloat inset=width<500?20:36;
    CGFloat textWidth=MAX(0,MIN(700,width-2*inset));
    CGFloat x=floor((width-textWidth)/2);
    CGFloat top=height<240?8:20;
    CGSize titleSize=[self.chapterLabel sizeThatFits:CGSizeMake(textWidth,CGFLOAT_MAX)];
    CGFloat titleHeight=self.chapterTitle.length?MIN(ceil(titleSize.height),ceil(self.chapterLabel.font.lineHeight*2)):0;
    self.chapterLabel.frame=CGRectMake(x,top,textWidth,MIN(titleHeight,MAX(0,height-top)));
    CGFloat textY=MIN(height,top+titleHeight+(titleHeight?16:0));
    self.textView.frame=CGRectMake(x,textY,textWidth,MAX(0,height-textY));
    // A smaller font or wider viewport can make the old offset exceed the
    // new content height. Keep the end reachable instead of leaving a blank
    // overscrolled view; native drags/deceleration retain their own behavior.
    [self.textView layoutIfNeeded];
    if(textWidth>0){
#ifndef RB_IOS6
        // layoutIfNeeded alone does not force pending text layout on iOS 8.
        // Resolve glyph/line geometry before reading the native scroll size.
        [self.textView.layoutManager ensureLayoutForTextContainer:self.textView.textContainer];
#endif
        [self.textView setNeedsLayout];[self.textView layoutIfNeeded];
    }
    if(!self.textView.dragging&&!self.textView.decelerating){
        CGPoint offset=self.textView.contentOffset;
        CGFloat minimum=-self.textView.contentInset.top;
        CGFloat maximum=MAX(minimum,self.textView.contentSize.height+self.textView.contentInset.bottom-self.textView.bounds.size.height);
        CGFloat y=MAX(minimum,MIN(maximum,offset.y));
        if(fabs(y-offset.y)>.01)[self.textView setContentOffset:CGPointMake(offset.x,y) animated:NO];
    }
}
@end
