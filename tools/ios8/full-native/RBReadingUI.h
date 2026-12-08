#import <UIKit/UIKit.h>
#import <DTCoreText/DTAttributedTextView.h>

// Shared, validated reading preferences. Unknown fields are discarded.
NSDictionary *RBValidatedReadingOptions(NSDictionary *options);
UIColor *RBReadingBackground(NSDictionary *options);
UIColor *RBReadingForeground(NSDictionary *options);

@interface RBAccessibleTextView : DTAttributedTextView
@property(nonatomic,copy) BOOL (^pageTurn)(BOOL forward);
@property(nonatomic,copy) NSArray *readingAccessibilityElements;
// Hit testing is restricted to visible text lines; margins, attachments and
// links never become narration targets. Point uses this scroll view's coordinates.
- (NSUInteger)narrationTextIndexAtPoint:(CGPoint)point;
@end

// Select the narrowest timed text range containing the index. Repeated cues
// for the same range start at its first cue; untimed text returns NSNotFound.
NSUInteger RBNarrationCueAtTextIndex(NSUInteger index,NSArray *cues,NSDictionary *ranges);

@interface RBReadingParagraphElement : UIAccessibilityElement
@property(nonatomic,copy) BOOL (^playFromHere)(void);
- (UIAccessibilityCustomAction *)narrationAction;
@end

@interface RBReadingSettingsController : UITableViewController
- (instancetype)initWithOptions:(NSDictionary *)options changed:(void(^)(NSDictionary *options))changed;
- (instancetype)initWithOptions:(NSDictionary *)options defaults:(NSDictionary *)defaults changed:(void(^)(NSDictionary *options))changed;
@end

// Read-only UIKit text supports selection, Copy, and VoiceOver text navigation.
@interface RBReaderTextController : UIViewController
@property(nonatomic,readonly) UITextView *textView;
- (instancetype)initWithTitle:(NSString *)title text:(NSString *)text anchor:(NSUInteger)anchor options:(NSDictionary *)options;
@end

@interface RBReaderImageController : UIViewController<UIScrollViewDelegate>
- (instancetype)initWithImage:(UIImage *)image description:(NSString *)description options:(NSDictionary *)options;
@end

NSString *RBReadableTable(NSDictionary *table);
