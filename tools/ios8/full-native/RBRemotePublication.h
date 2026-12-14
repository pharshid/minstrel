#import <Foundation/Foundation.h>
@class RBStorytellerSession,RBTextAudit;

// An online edition has a private cache and reading identity. It never counts as
// an offline acquisition and cannot authorize a Storyteller position update.
@interface RBRemotePublication : NSObject
@property(nonatomic,readonly,copy) NSString *structurePath,*readingKey;
// Last bounded structure/chapter read batch. Rates are decimal Mbps; a small
// request intentionally stays on one lane and reports sampled=NO.
@property(atomic,readonly,copy) NSDictionary *rangeSummary;
// Playback resources remain leased while a decoder may still be reading them.
@property(atomic,copy) NSSet *activeAudioMembers;
@property(nonatomic,readonly,strong) NSURL *fileURL;
@property(nonatomic,readonly,strong) RBStorytellerSession *account;
@property(nonatomic,copy) void (^warmArtwork)(NSString *chapter);
@property(nonatomic,readonly,copy) NSArray *members;
@property(atomic,readonly) BOOL cancelled;
// A verified Storyteller download can supply future reads without replacing
// the open publication. The snapshot itself never permits a position upload.
@property(atomic,readonly,copy) NSString *offlinePath;
// Called on the transfer worker immediately after publishing a verified file.
// The reader adopts only a matching in-process receipt, also on a worker.
+ (void)registerVerifiedOfflinePath:(NSString *)path metadata:(NSDictionary *)metadata;
- (BOOL)adoptVerifiedOfflinePath:(NSString *)path;
// Immutable entry sizes, no disk or network access.
- (BOOL)chapter:(NSString *)member expandedBytes:(uint64_t *)size recordBytes:(uint64_t *)record;
- (instancetype)initWithURL:(NSURL *)url session:(RBStorytellerSession *)session;
// Worker-only. A missing or corrupt cached chapter never triggers a fetch.
- (BOOL)hasCachedChapter:(NSString *)member inFolder:(NSString *)folder;
- (void)setVisibleChapter:(NSString *)member;
- (BOOL)trimMaterializedInFolder:(NSString *)folder keeping:(NSString *)member maximumBytes:(uint64_t)maximumBytes maximumFiles:(NSUInteger)maximumFiles;
- (void)beginPreview;
- (RBTextAudit *)openForReading:(NSError **)error;
- (BOOL)prepare:(NSError **)error;
// Opaque lookup keys for signed readaloud sources, independent of edition.
// A matching source alone cannot authorize an offline handoff.
+ (NSString *)catalogKeyForURL:(NSURL *)url session:(RBStorytellerSession *)session;
+ (NSString *)catalogKeyForBinding:(NSDictionary *)binding;
// Hand off the local reading position only when the acquisition receipt
// names the same user, source, full SHA-256, ETag and edition size.
+ (NSString *)readingKeyForBinding:(NSDictionary *)binding;
- (void)cancel;
// Only use these blocking calls from publication workers.
- (BOOL)materialize:(NSString *)member inFolder:(NSString *)folder error:(NSError **)error;
- (NSString *)audioArchive:(NSString *)member error:(NSError **)error;
// Keep the cached archive leased while checking the member CRC. Repair a bad
// cached archive once, under the same byte budget as the original request.
- (NSArray *)extractAudio:(NSString *)member inFolder:(NSString *)folder maximumBytes:(NSUInteger)limit error:(NSError **)error;
// Invalidate queued neighbor/audio warmup after memory pressure. An active
// bounded resource may finish; no subsequent warmup item will be started.
- (void)cancelWarmup;
// Coalesced, generation-aware background warmup.
- (void)warmChapters:(NSArray *)paths audio:(NSArray *)sounds inFolder:(NSString *)folder lease:(id)lease;
@end
NSDictionary *RBRemotePublicationValidation(void);
