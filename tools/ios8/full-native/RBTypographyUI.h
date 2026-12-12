#import <UIKit/UIKit.h>

@interface RBUserFontsController : UITableViewController
- (instancetype)initWithOptions:(NSDictionary *)options selected:(void (^)(NSString *identifier))selected;
@end
@interface RBCSSEditorController : UIViewController
- (instancetype)initWithOptions:(NSDictionary *)options saved:(void (^)(NSString *source))saved;
@end
