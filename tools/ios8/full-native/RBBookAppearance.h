#import <UIKit/UIKit.h>

// Main-thread publication preference repository. The legacy global options
// are an immutable migration/default source, never overwritten by a book.
@interface RBBookAppearanceStore : NSObject
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults fallback:(NSDictionary *)fallback;
@property(nonatomic,readonly) NSDictionary *defaultOptions;
- (NSDictionary *)optionsForBook:(NSString *)book;
- (void)saveOptions:(NSDictionary *)options forBook:(NSString *)book;
@end

// Owns only a temporary foreground brightness override. The screen object
// can be replaced by a small test double with a brightness property.
@protocol RBBrightnessTarget <NSObject>
@property(nonatomic) CGFloat brightness;
@end
@interface RBBrightnessSession : NSObject
- (instancetype)initWithTarget:(id<RBBrightnessTarget>)target;
@property(nonatomic,readonly) BOOL overriding;
- (void)applyOptions:(NSDictionary *)options active:(BOOL)active;
- (void)restore;
@end

UIInterfaceOrientationMask RBReadingOrientationMask(BOOL locked,UIInterfaceOrientation orientation);
UIEdgeInsets RBReadingMargins(NSDictionary *options);
BOOL RBReadingRenderOptionsDiffer(NSDictionary *a,NSDictionary *b);
