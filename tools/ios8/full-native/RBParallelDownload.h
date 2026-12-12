#import <Foundation/Foundation.h>
#import "RBTransferTask.h"

// The manager grants at most one queue job the parallel lane budget.
@interface RBOPDSTransfer (ParallelQueue)
@property(nonatomic) BOOL allowsParallelRanges;
@end

@class RBParallelDownload;
// The sink is called only on RBTransferQueue. Received progress includes the
// bounded buffers. Only contiguous data reaches the record or survives pause.
@protocol RBParallelSink <NSObject>
- (NSMutableURLRequest *)parallelRequest;
- (BOOL)parallelOpen:(NSDictionary *)metadata;
- (BOOL)parallelWrite:(NSData *)data;
- (void)parallelProgress:(uint64_t)received retrying:(BOOL)retry;
- (void)parallelComplete:(NSError *)error fallback:(BOOL)fallback;
- (void)parallelUnauthorized;
@end
@interface RBParallelDownload : NSObject
- (instancetype)initWithDetails:(NSDictionary *)details offset:(uint64_t)offset
                       metadata:(NSDictionary *)metadata sink:(id<RBParallelSink>)sink;
- (void)start;
- (void)cancel;
@end
NSDictionary *RBParallelDownloadValidation(void);
