#import <UIKit/UIKit.h>
#import <CoreText/CoreText.h>

// Only content digests are saved in per-book settings. Never interpret
// preference values as file paths or system font names.
NSString *RBValidatedFontID(id value);

@interface RBUserFont : NSObject
@property(nonatomic,readonly) NSString *identifier;
@property(nonatomic,readonly) NSString *name;
+ (instancetype)fontForID:(NSString *)identifier;
+ (NSArray *)installedFonts;
+ (NSArray *)importCandidates;
#ifdef RB_VALIDATION_MAILBOX
+ (BOOL)validateTransientFont;
#endif
+ (instancetype)importPath:(NSString *)path error:(NSString **)message;
- (UIFont *)fontWithSize:(CGFloat)size traits:(CTFontSymbolicTraits)traits;
@end
