#import <UIKit/UIKit.h>
@interface RBLocalLibrary : NSObject
#ifdef RB_VALIDATION_MAILBOX
// Set before constructing a validation reader. Ignored outside Minstrel Checks.
+ (void)setUsesValidationReference:(BOOL)enabled;
#endif
+ (NSArray *)books;
+ (NSString *)legacyBookPath;
+ (BOOL)containsPath:(NSString *)path;
+ (NSString *)readingKeyForPath:(NSString *)path identity:(NSString *)identity;
@end
@interface RBSelectionController : UITableViewController
- (instancetype)initWithTitle:(NSString *)title entries:(NSArray *)entries selection:(void(^)(NSDictionary *entry))selection;
@end
