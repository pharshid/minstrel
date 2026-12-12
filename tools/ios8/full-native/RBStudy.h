#import <UIKit/UIKit.h>
@class RBTextAudit, RBReadingStore;

// The action is one of save, web, wiki, share. The range is relative to
// unchanged rendered chapter text. Recheck it before any prompt or export.
void RBStudySelection(UIViewController *owner,NSString *action,NSString *book,NSString *title,
                      NSString *chapter,NSString *text,NSRange range,NSString *quote);
void RBStudyShare(UIViewController *owner,id item);

// Snapshot reads the main-thread store. The import preview checks the
// publication on its serial worker and writes only on explicit approval.
NSDictionary *RBStudySnapshot(RBReadingStore *store,NSString *book,NSString *title,NSError **error);
// Call only for user-requested deletes. Missing rows never imply a deletion.
BOOL RBStudyDeleteMark(RBReadingStore *store,NSString *book,NSDictionary *legacyRecord,NSError **error);
NSArray *RBStudyDeleted(NSString *book,NSDictionary *study);
UIViewController *RBStudyImportPreview(NSDictionary *snapshot,RBReadingStore *store,NSString *book,
                                      RBTextAudit *publication,NSDictionary *options,dispatch_queue_t worker);
NSDictionary *RBStudyValidation(void);

@interface RBStudyController : UITableViewController <UISearchBarDelegate>
- (instancetype)initWithStore:(RBReadingStore *)store book:(NSString *)book publication:(RBTextAudit *)publication
                      options:(NSDictionary *)options worker:(dispatch_queue_t)worker;
@end
