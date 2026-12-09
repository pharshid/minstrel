#import <Foundation/Foundation.h>
@class RBStorytellerSession;

// One explicit shared-sentence action, not an automatic sync loop. A nil
// locator selects Pull. A publish must supply the actual rendered chapter
// and original user-action timestamp. No write occurs until the stored
// acquisition record, local SHA-256, and current server edition agree.
//
// Completion is on main. "remote"/"conflict" return a validated wire
// envelope and edition proof; the reader still must render/resolve it and
// revalidate local intent before committing either anchor. "published"
// means HTTP 204, not a local position change. "writeOutcomeUnknown" means
// the POST may have reached the server; do not generate a fresh timestamp.
@interface RBStorytellerSync : NSObject
+ (instancetype)operationForSession:(RBStorytellerSession *)session
                          localPath:(NSString *)path
                            locator:(NSDictionary *)locator
                            chapter:(NSString *)chapter
                           rendered:(NSDictionary *)rendered
                          timestamp:(NSNumber *)timestamp
                         completion:(void (^)(NSDictionary *result))completion;
- (void)start;
- (void)cancel;
@end
NSDictionary *RBStorytellerSyncNativeValidation(void);
