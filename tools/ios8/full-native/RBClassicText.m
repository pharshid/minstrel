#import "RBClassicText.h"

#ifdef RB_IOS6
CTFontSymbolicTraits RBClassicFontTraits(UIFont *font) {
    if(!font.fontName.length)return 0;
    CTFontRef face=CTFontCreateWithName((__bridge CFStringRef)font.fontName,font.pointSize,NULL);
    if(!face)return 0;
    CTFontSymbolicTraits traits=CTFontGetSymbolicTraits(face);
    CFRelease(face);
    return traits;
}

UIFont *RBClassicFamilyFont(NSString *family, CGFloat size, CTFontSymbolicTraits traits) {
    BOOL bold=(traits & kCTFontBoldTrait)!=0, italic=(traits & kCTFontItalicTrait)!=0;
    NSString *name=family;
    if([family isEqual:@"Helvetica"])
        name=bold?(italic?@"Helvetica-BoldOblique":@"Helvetica-Bold"):(italic?@"Helvetica-Oblique":@"Helvetica");
    else if([family isEqual:@"Palatino"])
        name=bold?(italic?@"Palatino-BoldItalic":@"Palatino-Bold"):(italic?@"Palatino-Italic":@"Palatino-Roman");
    else if([family isEqual:@"Georgia"])
        name=bold?(italic?@"Georgia-BoldItalic":@"Georgia-Bold"):(italic?@"Georgia-Italic":@"Georgia");
    UIFont *font=[UIFont fontWithName:name size:size];
    if(font)return font;
    if(bold)return [UIFont boldSystemFontOfSize:size];
    return italic?[UIFont italicSystemFontOfSize:size]:[UIFont systemFontOfSize:size];
}

@implementation UIFont (RBClassicText)
+ (UIFont *)rb_preferredFontForTextStyle:(NSString *)style {
    if([style isEqual:UIFontTextStyleFootnote])return [UIFont systemFontOfSize:13];
    if([style isEqual:UIFontTextStyleHeadline])return [UIFont boldSystemFontOfSize:17];
    if([style isEqual:UIFontTextStyleSubheadline])return [UIFont systemFontOfSize:15];
    return [UIFont systemFontOfSize:17];
}
@end

@implementation RBOrderedAccessibilityView
@synthesize accessibilityElements=_accessibilityElements;
- (BOOL)isAccessibilityElement {return NO;}
- (NSInteger)accessibilityElementCount {return _accessibilityElements.count;}
- (id)accessibilityElementAtIndex:(NSInteger)index {
    return index>=0&&(NSUInteger)index<_accessibilityElements.count?_accessibilityElements[index]:nil;
}
- (NSInteger)indexOfAccessibilityElement:(id)element {
    return _accessibilityElements?[_accessibilityElements indexOfObjectIdenticalTo:element]:NSNotFound;
}
@end

CGRect RBClassicScreenFrame(CGRect frame, UIView *view) {
    UIWindow *window=view.window;
    if(!window)return CGRectZero;
    return [window convertRect:[view convertRect:frame toView:window] toWindow:nil];
}
#endif
