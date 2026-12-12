#import <Foundation/Foundation.h>
@class RBTextAudit;

// Owned by one reader. Begin and cancel on the main queue. A scan only fills
// unknown lengths. It never navigates, commits a position or queues audio.
@interface RBReadingProgressIndexer : NSObject
- (instancetype)initWithPublication:(RBTextAudit *)book
                       renderWorker:(dispatch_queue_t)worker
                      catalogWorker:(dispatch_queue_t)catalog
                         canMeasure:(BOOL (^)(void))canMeasure;
- (void)startWithOptions:(NSDictionary *)options;
- (void)cancel;
@end
