#import <UIKit/UIKit.h>
#import <DTCoreText/DTAttributedTextView.h>

// Shared, validated reading preferences. Unknown fields are discarded.
NSDictionary *RBValidatedReadingOptions(NSDictionary *options);
NSArray *RBReadingFontFamilies(void);
// Explicit face names avoid legacy UIKit family-name lookup differences.
UIFont *RBReadingFont(NSString *family,CGFloat size,UIFontDescriptorSymbolicTraits traits);
UIColor *RBReadingBackground(NSDictionary *options);
UIColor *RBReadingForeground(NSDictionary *options);

@interface RBAccessibleTextView : DTAttributedTextView
#ifdef RB_IOS6
// Paint the visible page in one pass. Continuous mode uses DT's scrolling tiles.
@property(nonatomic,strong,readonly) UIView *classicPageSurface;
- (void)displayClassicPage;
- (void)clearClassicPage;
#endif
@property(nonatomic,copy) BOOL (^pageTurn)(BOOL forward);
@property(nonatomic,copy) NSArray *readingAccessibilityElements;
// DT resets its natural contentSize on relayout. The reader can extend the
// trailing edge with a bounded neighboring-section preview.
@property(nonatomic) CGFloat continuationTrailingEnd,minimumContinuousContentHeight;
// Hit testing is restricted to visible text lines; margins, attachments and
// links never become narration targets. Point uses this scroll view's coordinates.
- (NSUInteger)narrationTextIndexAtPoint:(CGPoint)point;
// Selection offsets refer to the unchanged rendered UTF-16 string. The
// controller supplies its corresponding selectable spelling and page bounds.
@property(nonatomic,copy) NSString *selectionText;
@property(nonatomic) NSRange selectionScope;
@property(nonatomic,readonly) NSRange selectedRange;
@property(nonatomic,readonly) NSString *selectedText;
@property(nonatomic,copy) BOOL (^canSelect)(void);
@property(nonatomic,copy) void (^selectionBegan)(void);
@property(nonatomic,copy) void (^defineText)(NSString *term);
@property(nonatomic,copy) void (^studyAction)(NSString *action, NSRange range, NSString *quote);
@property(nonatomic,copy) void (^highlightText)(NSRange range,NSString *quote);
@property(nonatomic,copy) BOOL (^canListenFromText)(NSUInteger index);
@property(nonatomic,copy) void (^listenFromText)(NSUInteger index);
- (BOOL)selectWordAtIndex:(NSUInteger)index;
- (BOOL)selectWordAtPoint:(CGPoint)point;
- (void)extendSelectionToPoint:(CGPoint)point;
- (void)showSelectionMenu;
// Reapply only exact, complete characters still in the page's visible scope.
- (BOOL)restoreSelectionAfterReflow:(NSRange)range quote:(NSString *)quote;
- (void)clearSelection;
- (BOOL)copySelectionToPasteboard:(UIPasteboard *)pasteboard;
@end

// Select the narrowest timed text range containing the index. Repeated cues
// for the same range start at its first cue; untimed text returns NSNotFound.
NSUInteger RBNarrationCueAtTextIndex(NSUInteger index,NSArray *cues,NSDictionary *ranges);

@interface RBReadingParagraphElement : UIAccessibilityElement
@property(nonatomic,copy) BOOL (^playFromHere)(void);
#ifndef RB_IOS6
- (UIAccessibilityCustomAction *)narrationAction;
#endif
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

@interface RBReaderTableController : UITableViewController
- (instancetype)initWithTable:(NSDictionary *)table options:(NSDictionary *)options;
@end

@interface RBReaderImageController : UIViewController<UIScrollViewDelegate>
- (instancetype)initWithImage:(UIImage *)image description:(NSString *)description options:(NSDictionary *)options;
@end

NSString *RBReadableTable(NSDictionary *table);
