#import <UIKit/UIKit.h>
@interface RBLocalLibrary : NSObject
+ (NSArray *)books;
+ (NSString *)legacyBookPath;
+ (BOOL)containsPath:(NSString *)path;
+ (NSString *)readingKeyForPath:(NSString *)path identity:(NSString *)identity;
@end
@interface RBSelectionController : UITableViewController
- (instancetype)initWithTitle:(NSString *)title entries:(NSArray *)entries selection:(void(^)(NSDictionary *entry))selection;
@end
