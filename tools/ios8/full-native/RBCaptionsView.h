#import <UIKit/UIKit.h>
#import "RBClassicText.h"

// A presentation of already-verified Media Overlay text. This view never
// discovers text, estimates word timing, controls audio or writes positions.
// Calls are main-thread only. Use a publication/chapter/cue identity so the
// same timer tick cannot reset native text selection or the scroll position.
@interface RBCaptionsView : RBOrderedAccessibilityView
@property(nonatomic,readonly,strong) UITextView *textView;
@property(nonatomic,readonly,copy) NSString *captionText;
@property(nonatomic,readonly,copy) NSString *cueIdentifier;
@property(nonatomic,readonly,copy) NSString *chapterTitle;
@property(nonatomic,readonly) BOOL displayingMessage;
- (BOOL)showText:(NSString *)text cueIdentifier:(NSString *)identifier chapterTitle:(NSString *)title;
- (BOOL)showMessage:(NSString *)message chapterTitle:(NSString *)title;
- (void)applyReadingOptions:(NSDictionary *)options;
- (void)clear;
@end
