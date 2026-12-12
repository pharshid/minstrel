#import <UIKit/UIKit.h>
#import "RBOPDSCatalog.h"
@class RBStorytellerSession;

// Job state changes and status lookups run on the main thread.
extern NSString *const RBTransferQueueChangedNotification;
extern NSString *const RBTransferSavedNotification;
NSDictionary *RBTransferQueueValidation(void);
@interface RBTransferManager : NSObject
+ (instancetype)sharedManager;
- (void)restore;
- (NSString *)statusForURL:(NSURL *)url session:(RBStorytellerSession *)session;
// In-memory snapshot of the most recent completed import for this exact session.
- (NSString *)savedPathForURL:(NSURL *)url session:(RBStorytellerSession *)session;
- (void)forgetSession:(RBStorytellerSession *)session;
@end

@interface RBTransferController : UITableViewController
- (instancetype)initWithImportCompletion:(void (^)(NSString *path))completion;
- (void)enqueueURL:(NSURL *)url kind:(RBOPDSKind)kind title:(NSString *)title session:(RBStorytellerSession *)session;
+ (void)streamURL:(NSURL *)url title:(NSString *)title from:(UIViewController *)controller;
@end
