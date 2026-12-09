#import <UIKit/UIKit.h>
NSDictionary *RBOPDSTransferNativeValidation(void);
@interface RBOPDSController : UITableViewController
// Push onto the local Library navigation controller. No request is made until
// the user enters a URL or explicitly follows a displayed catalog link.
- (instancetype)initWithImportCompletion:(void (^)(NSString *path))completion;
@end
