#import "RBTransferManager.h"
@class RBTransferRecord;
NSOperationQueue *RBTransferQueue(void);
// Negative progress totals are phases, distinct from an unknown size (-1).
enum {RBTransferVerifying=-2,RBTransferRetrying=-3,RBTransferCheckingPrefix=-4};
// The same delegate handles catalog reads, signed acquisitions and queue jobs.
@interface RBOPDSTransfer : NSObject
@property(nonatomic,strong) NSURL *URL;
@property(nonatomic,strong) RBStorytellerSession *storytellerSession;
@property(nonatomic,strong) RBTransferRecord *record;
@property(nonatomic) RBOPDSKind kind;
@property(nonatomic,copy) NSString *directory,*title;
@property(nonatomic,copy) void(^progress)(uint64_t,int64_t);
@property(nonatomic,copy) void(^completion)(NSDictionary *,NSError *);
- (void)start;
- (void)cancel;
- (void)pause;
@end
