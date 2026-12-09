#import <Foundation/Foundation.h>

dispatch_queue_t RBABZWorker(void);
BOOL RBABZPreparedTrackIsCurrent(NSDictionary *track);
// All instance methods are confined to RBABZWorker. A prepared track is a file
// lease; release it only after AVAudioPlayer and metadata loading have ended.
@interface RBABZArchive : NSObject
@property(nonatomic,readonly) NSArray *tracks;
@property(nonatomic,readonly) NSString *summary;
@property(nonatomic,readonly) NSString *sourceIdentity;
@property(nonatomic,readonly) NSString *stableIdentity;
- (instancetype)initWithPath:(NSString *)path cacheRoot:(NSString *)cacheRoot;
- (BOOL)open:(NSError **)error;
- (NSDictionary *)prepareMember:(NSString *)member cancellation:(NSOperation *)token error:(NSError **)error;
- (void)releaseTrack:(NSDictionary *)track;
@end
