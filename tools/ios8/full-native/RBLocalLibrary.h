#import <UIKit/UIKit.h>
@interface RBLocalLibrary : NSObject
#ifdef RB_VALIDATION_MAILBOX
// Set before constructing a validation reader. Ignored outside Minstrel Checks.
+ (void)setUsesValidationReference:(BOOL)enabled;
#endif
+ (NSArray *)books;
+ (NSString *)legacyBookPath;
+ (BOOL)containsPath:(NSString *)path;
// Resolve a saved path. An app update moves Documents to a new container, so
// an old container path is matched by file name. Nil when no book remains.
+ (NSString *)currentPathForSavedPath:(NSString *)path;
+ (NSString *)readingKeyForPath:(NSString *)path identity:(NSString *)identity;
// A file identity can be associated with an older, fully verified download
// without changing that file's local reading or study key.
+ (NSString *)verifiedOnlineKeyForPath:(NSString *)path identity:(NSString *)identity;
+ (BOOL)verifyHistoricalPath:(NSString *)path identity:(NSString *)identity binding:(NSDictionary *)binding
                 cancelled:(BOOL(^)(void))cancelled;
// At publication only. Reuse the online study/reading identity for a newly
// verified Storyteller file. No existing local rows are rewritten.
+ (BOOL)linkPublishedFile:(NSString *)path identity:(NSString *)identity toReadingKey:(NSString *)key;
@end
@interface RBSelectionController : UITableViewController
- (instancetype)initWithTitle:(NSString *)title entries:(NSArray *)entries selection:(void(^)(NSDictionary *entry))selection;
@end
