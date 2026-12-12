#import <UIKit/UIKit.h>
@class RBReadingStore,RBTextAudit;
@interface RBPersonalBackup : UITableViewController
- (instancetype)initWithStore:(RBReadingStore *)store book:(NSString *)book publication:(RBTextAudit *)publication
                      options:(NSDictionary *)options worker:(dispatch_queue_t)worker position:(NSDictionary *)position;
@property(nonatomic,copy) BOOL(^apply)(NSDictionary *position,NSDictionary *rendered,BOOL listening,NSDictionary *location);
@property(nonatomic,copy) void(^appearance)(NSDictionary *options);
@end
NSDictionary *RBBackupValidation(void);
