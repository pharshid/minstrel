#import <UIKit/UIKit.h>
#import "RBOPDSCatalog.h"
@class RBStorytellerSession;

@interface RBTransferManager : NSObject
+ (instancetype)sharedManager;
- (void)restore;
- (void)forgetSession:(RBStorytellerSession *)session;
@end

@interface RBTransferController : UITableViewController
- (instancetype)initWithImportCompletion:(void (^)(NSString *path))completion;
- (void)enqueueURL:(NSURL *)url kind:(RBOPDSKind)kind title:(NSString *)title session:(RBStorytellerSession *)session;
+ (void)streamURL:(NSURL *)url title:(NSString *)title from:(UIViewController *)controller;
@end
