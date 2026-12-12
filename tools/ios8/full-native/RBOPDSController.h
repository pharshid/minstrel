#import <UIKit/UIKit.h>
NSDictionary *RBOPDSTransferNativeValidation(void);
NSDictionary *RBOPDSCatalogUIValidation(void);
@class RBStorytellerSession,RBRemotePublication;
// Only the isolated validation bundle may directly invoke the production
// catalog or exact read-aloud transfer without the ordinary catalog UI.
id RBSTValidationTransfer(RBStorytellerSession *session,NSURL *url,BOOL catalog,NSString *title,void (^completion)(NSDictionary *,NSError *));
void RBSTCancelValidationTransfer(id transfer);
@interface RBOPDSController : UITableViewController
// Push onto the Library navigation stack. Opening a configured catalog
// starts its first request when the controller appears.
- (instancetype)initWithImportCompletion:(void (^)(NSString *path))completion;
// Optional reader-owned in-memory session. Reopen its verified catalog
// only after the user explicitly chooses Online Catalogs.
- (void)useReaderSession:(RBStorytellerSession *)session;
// Library shortcut. Configure instead of useReaderSession: before pushing.
- (void)openAllBooksWithSession:(RBStorytellerSession *)session;
// For signed-out library shortcuts. A nil origin opens address entry.
- (void)connectStorytellerAtOrigin:(NSURL *)origin;
// HTTPS EPUB selection is immediate. The reader owns opening, cancellation,
// progress and error recovery. Public catalogs pass nil for the session.
@property(nonatomic,copy) void (^readOnline)(NSURL *url,NSString *title,RBStorytellerSession *session);
- (RBRemotePublication *)takePreviewForURL:(NSURL *)url;
// Called on the main queue when the initial local receipt scan completes.
- (void)offlineCopiesChanged;
// Let a failed online open offer direct re-entry to this catalog's sign-in.
- (void)reconnectOnReturnForSession:(RBStorytellerSession *)session;
// Optional in-memory snapshot lookup. The reader opens this local path via
// readOnline when one exists. Table drawing never touches disk or the network.
@property(nonatomic,copy) NSString *(^offlinePath)(NSURL *url,RBStorytellerSession *session);
// Explicit navigation into the normal interactive sign-in controller.
// Does not export authorization codes or credentials.
- (void)signInToStorytellerOrigin:(NSURL *)origin;
@property(nonatomic,copy) void (^storytellerSessionChanged)(RBStorytellerSession *);
@end
