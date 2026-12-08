#import <UIKit/UIKit.h>
#import <DTCoreText/DTAttributedTextView.h>

// Shared, validated reading preferences. Unknown fields are discarded.
NSDictionary *RBValidatedReadingOptions(NSDictionary *options);
UIColor *RBReadingBackground(NSDictionary *options);
UIColor *RBReadingForeground(NSDictionary *options);

@interface RBAccessibleTextView : DTAttributedTextView
@property(nonatomic,copy) BOOL (^pageTurn)(BOOL forward);
@property(nonatomic,copy) NSArray *readingAccessibilityElements;
@end

@interface RBReadingSettingsController : UITableViewController
- (instancetype)initWithOptions:(NSDictionary *)options changed:(void(^)(NSDictionary *options))changed;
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
