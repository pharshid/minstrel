#import <Foundation/Foundation.h>

@class RBTextAudit;

// One edition and one complete style snapshot. All rendering, file checks
// and reuse happen on the existing serial publication worker. The main
// thread can invalidate pending preparation without waiting for a render.
@interface RBOnlineReadingWindow : NSObject
- (instancetype)initWithReader:(RBTextAudit *)reader options:(NSDictionary *)options;
- (BOOL)matchesReader:(RBTextAudit *)reader options:(NSDictionary *)options;
- (NSDictionary *)displayChapter:(NSString *)path error:(NSError **)error;
- (BOOL)prepareIfCached:(NSString *)path;
@property(nonatomic,readonly) NSUInteger reusedChapterCount;
- (void)invalidate;
@end
