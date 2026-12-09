#import <UIKit/UIKit.h>
NSDictionary *RBOPDSTransferNativeValidation(void);
@class RBStorytellerSession;
// Only the isolated validation bundle may directly invoke the production
// catalog or exact read-aloud transfer without the ordinary catalog UI.
id RBSTValidationTransfer(RBStorytellerSession *session,NSURL *url,BOOL catalog,NSString *title,void (^completion)(NSDictionary *,NSError *));
void RBSTCancelValidationTransfer(id transfer);
@interface RBOPDSController : UITableViewController
// Push onto the local Library navigation controller. No request is made until
// the user enters a URL or explicitly follows a displayed catalog link.
- (instancetype)initWithImportCompletion:(void (^)(NSString *path))completion;
// Optional reader-owned in-memory session. Reopen its verified catalog
// only after the user explicitly chooses Online Catalogs.
- (void)useReaderSession:(RBStorytellerSession *)session;
// Explicit navigation into the normal interactive sign-in controller.
// Does not export authorization codes or credentials.
- (void)signInToStorytellerOrigin:(NSURL *)origin;
@property(nonatomic,copy) void (^storytellerSessionChanged)(RBStorytellerSession *);
@end
