#import <Foundation/Foundation.h>
@class RBStorytellerSession;

// One HTTPS publication and one immutable edition. Probe on a worker before
// scheduling reads. At most three requests run concurrently per client.
// cancel is terminal and can also be called from the UI.
@interface RBRangeClient : NSObject
- (instancetype)initWithURL:(NSURL *)url session:(RBStorytellerSession *)session;
@property(atomic) BOOL wifiOnly;
- (BOOL)probe:(NSError **)error;
@property(nonatomic,readonly) uint64_t size;
@property(nonatomic,readonly,copy) NSString *validator; // strong HTTP ETag, with quotes
@property(nonatomic,readonly,copy) NSString *sha256;    // optional server assertion
- (NSData *)readFrom:(uint64_t)offset length:(NSUInteger)length error:(NSError **)error;
- (void)cancel;
@end

// Offline delegate and response fixtures. Never sends a request.
NSDictionary *RBRangeClientValidation(void);
