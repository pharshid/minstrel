#import <Foundation/Foundation.h>
#import "RBStorytellerCore.h"

// In-memory proof of exact bytes. The caller must supply authenticated
// readaloud metadata (origin, userID, bookUUID, formatUUID, format,
// fingerprint, etag, sha256). EPUB admission/rendering is a separate gate.
// Hashing is bounded to 2 GiB and must run on a worker for real books.
@interface RBStorytellerEdition : NSObject
@property(nonatomic,copy,readonly) NSDictionary *metadata;
@property(nonatomic,copy,readonly) NSString *localPath;
+ (instancetype)verifyLocalPath:(NSString *)path metadata:(NSDictionary *)metadata cancelled:(BOOL(^)(void))cancelled;
- (BOOL)matchesLocalFileAndMetadata:(NSDictionary *)currentMetadata;
@end

// chapter and rendered are the actual prepared publication member and the
// output of RBTextAudit renderChapter for that member. Only unique SMIL
// fragments with verified logical text/ranges are supported.
NSDictionary *RBSTLocatorForReading(NSString *chapter,NSDictionary *rendered,NSUInteger anchor);
NSDictionary *RBSTLocatorForListening(NSString *chapter,NSDictionary *rendered,NSDictionary *listening);
NSDictionary *RBSTResolveLocator(NSDictionary *locator,NSString *chapter,NSDictionary *rendered);
// Keep proposal timestamps unchanged across retries; no automatic overwrite.
NSDictionary *RBSTPositionProposal(NSDictionary *locator,NSString *chapter,NSDictionary *rendered,NSNumber *timestamp);
// Validate account, book, edition and timestamp before exposing a preview.
NSDictionary *RBSTPreviewRemote(NSDictionary *response,RBStorytellerEdition *edition,NSDictionary *currentMetadata,NSString *chapter,NSDictionary *rendered);
// Returns a new snapshot without mutating the caller or starting audio.
// Host must revalidate current user intent, binding and prepared chapter at
// commit. A shared listening sentence resumes at its clip start, paused.
NSDictionary *RBSTSnapshotWithSharedSentence(NSDictionary *snapshot,NSDictionary *locator,NSString *chapter,NSDictionary *rendered,BOOL listening);
NSDictionary *RBStorytellerPositionNativeValidation(void);
