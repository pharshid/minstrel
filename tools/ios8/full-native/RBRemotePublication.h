#import <Foundation/Foundation.h>
@class RBStorytellerSession,RBTextAudit;

// An online edition has a private cache and reading identity. It never counts as
// an offline acquisition and cannot authorize a Storyteller position update.
@interface RBRemotePublication : NSObject
@property(nonatomic,readonly,copy) NSString *structurePath,*readingKey;
@property(nonatomic,readonly,strong) NSURL *fileURL;
@property(nonatomic,readonly,strong) RBStorytellerSession *account;
@property(nonatomic,copy) void (^warmArtwork)(NSString *chapter);
@property(nonatomic,readonly,copy) NSArray *members;
@property(atomic,readonly) BOOL cancelled;
- (instancetype)initWithURL:(NSURL *)url session:(RBStorytellerSession *)session;
- (void)beginPreview;
- (RBTextAudit *)openForReading:(NSError **)error;
- (BOOL)prepare:(NSError **)error;
// Hand off the local reading position only when the acquisition receipt
// names the same user, source, full SHA-256, ETag and edition size.
+ (NSString *)readingKeyForBinding:(NSDictionary *)binding;
- (void)cancel;
// Only use these blocking calls from publication workers.
- (BOOL)materialize:(NSString *)member inFolder:(NSString *)folder error:(NSError **)error;
- (NSString *)audioArchive:(NSString *)member error:(NSError **)error;
// Coalesced, generation-aware background warmup.
- (void)warmChapters:(NSArray *)paths audio:(NSArray *)sounds inFolder:(NSString *)folder lease:(id)lease;
@end
NSDictionary *RBRemotePublicationValidation(void);
