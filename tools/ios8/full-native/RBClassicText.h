#ifndef RB_CLASSIC_TEXT_H
#define RB_CLASSIC_TEXT_H

#import <UIKit/UIKit.h>

#ifdef RB_IOS6
#import <CoreText/CoreText.h>

// UIKit descriptors use the Core Text bold and italic bits. UIFont itself is
// not toll-free bridged to CTFont on iOS 6, so query a face by PostScript name.
#define UIFontDescriptorSymbolicTraits CTFontSymbolicTraits
#define UIFontDescriptorTraitBold kCTFontBoldTrait
#define UIFontDescriptorTraitItalic kCTFontItalicTrait
CTFontSymbolicTraits RBClassicFontTraits(UIFont *font);
UIFont *RBClassicFamilyFont(NSString *family, CGFloat size, CTFontSymbolicTraits traits);

// These are application-local style tokens. The iOS 6 UI uses the default
// reading sizes. The book and captions keep their own text size controls.
@interface UIFont (RBClassicText)
+ (UIFont *)rb_preferredFontForTextStyle:(NSString *)style;
@end
#define preferredFontForTextStyle rb_preferredFontForTextStyle
#define UIFontTextStyleBody @"RBClassicBody"
#define UIFontTextStyleFootnote @"RBClassicFootnote"
#define UIFontTextStyleHeadline @"RBClassicHeadline"
#define UIFontTextStyleSubheadline @"RBClassicSubheadline"

// Never register a nil notification name. On systems without Dynamic Type
// or Bold Text only an explicit application refresh sends these notifications.
#define UIContentSizeCategoryDidChangeNotification @"RBClassicTextSizeDidChange"
#define UIAccessibilityBoldTextStatusDidChangeNotification @"RBClassicBoldTextDidChange"
#define UIAccessibilityIsBoldTextEnabled() NO

// Match DTCoreText's pre-iOS 7 attachment key.
#define NSAttachmentAttributeName @"NSAttachmentAttributeName"

// Only these groups opt in to an explicit traversal order. The three
// UIAccessibilityContainer methods are available on iOS 6.
@interface RBOrderedAccessibilityView : UIView
@property(nonatomic,copy) NSArray *accessibilityElements;
@end

CGRect RBClassicScreenFrame(CGRect frame, UIView *view);
#define UIAccessibilityConvertFrameToScreenCoordinates RBClassicScreenFrame

#else
#define RBOrderedAccessibilityView UIView
#endif
#endif
