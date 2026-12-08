#import <UIKit/UIKit.h>
@interface RBLocalLibrary : NSObject
+ (NSArray *)books;
+ (NSString *)legacyBookPath;
+ (BOOL)containsPath:(NSString *)path;
@end
@interface RBSelectionController : UITableViewController
- (instancetype)initWithTitle:(NSString *)title entries:(NSArray *)entries selection:(void(^)(NSDictionary *entry))selection;
@end
