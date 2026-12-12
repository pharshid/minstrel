#import "RBTransferManager.h"
NSString *RBTransferHeader(NSHTTPURLResponse *response,NSString *name);
NSString *RBTransferIdentity(NSString *text);
BOOL RBTransferPublicURL(NSURL *url);

// RBTransferQueue owns mutations. Resume hashing reads immutable inputs on
// a worker and applies results only while its original task still owns them.
@interface RBTransferRecord : NSObject
@property(nonatomic,readonly,copy) NSURL *source;
@property(nonatomic,readonly,copy) NSString *title,*partial;
@property(nonatomic,readonly) RBOPDSKind kind;
@property(nonatomic,readonly) uint64_t bytes,total;
@property(nonatomic,readonly,copy) NSString *etag;
@property(nonatomic,readonly) BOOL persistent;
+ (NSArray *)restoreRecords;
- (instancetype)initWithURL:(NSURL *)url kind:(RBOPDSKind)kind title:(NSString *)title sessionOnly:(BOOL)sessionOnly;
- (BOOL)prepareWithCancellation:(BOOL (^)(void))cancel;
- (void)prepareForTransfer:(BOOL (^)(void))cancel completion:(void (^)(BOOL))completion;
// Only a fully checkpointed, matching Storyteller stream can retry the
// verification phase. It must still be checked against the server and disk.
@property(nonatomic,readonly) BOOL canResumeVerification;
- (void)invalidateVerification;
- (void)applyRange:(NSMutableURLRequest *)request;
- (BOOL)acceptsPartial:(NSHTTPURLResponse *)response;
- (int)openForResponse:(NSHTTPURLResponse *)response;
// Only signed jobs bind a server edition, always in memory. A resumed range
// may only append after re-hashing the prefix and matching this same edition.
@property(nonatomic,copy) NSDictionary *boundMetadata;
- (int)openForSegments:(NSDictionary *)metadata total:(uint64_t)total;
- (BOOL)matchesStreamDigest:(NSString *)sha256;
- (void)append:(const void *)bytes length:(NSUInteger)length;
- (BOOL)checkpoint:(int)fd;
- (BOOL)verifyWithCancellation:(BOOL (^)(void))cancel;
// Hash a closed ordinary download on a worker. Completion returns to the
// transfer queue after checking that its name still refers to the same file.
- (void)verifyForTransfer:(BOOL (^)(void))cancel completion:(void (^)(BOOL))completion;
- (BOOL)willPublish:(NSString *)name;
- (void)discard;
@end
NSDictionary *RBTransferRecordValidation(void);
