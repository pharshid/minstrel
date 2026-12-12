#import <UIKit/UIKit.h>

typedef void (^RBLibraryLoadCompletion)(NSArray *rows,NSDictionary *statistics,NSError *error);
typedef void (^RBLibraryLoader)(RBLibraryLoadCompletion completion);

@interface RBLibraryController : UITableViewController
- (instancetype)initWithLoader:(RBLibraryLoader)loader selection:(void(^)(NSDictionary *row))selection;
@property(nonatomic,readonly) NSArray *visibleRows;
@property(nonatomic,copy) NSString *sortMode;
@property(nonatomic,copy) void(^sortModeChanged)(NSString *mode);
@property(nonatomic,copy) void(^sourcesRequested)(UIBarButtonItem *sender);
@property(nonatomic,copy) void(^storytellerRequested)(void);
- (void)refreshCatalog;
@end
