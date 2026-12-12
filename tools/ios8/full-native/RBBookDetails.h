#import <UIKit/UIKit.h>
NSDictionary *RBAssetIndexValidation(void);
@interface RBBookDetails : UITableViewController
- (instancetype)initWithRow:(NSDictionary *)book warning:(NSString *)warning open:(void(^)(NSDictionary *target))open;
@end
