#import <Foundation/Foundation.h>

@interface RBTextAudit : NSObject
@property(nonatomic,readonly) NSString *cache;
@property(nonatomic,readonly) NSString *bookPath;
@property(nonatomic,readonly) NSString *bookTitle;
@property(nonatomic,readonly) NSString *author;
@property(nonatomic,readonly) NSDictionary *chapterTitles;
@property(nonatomic,readonly) NSUInteger omittedSpineCount;
@property(nonatomic,readonly) NSUInteger timedChapterCount;
@property(nonatomic,readonly) NSArray *navigationEntries;
@property(nonatomic,readonly) NSSet *nonlinearChapters;
@property(nonatomic,readonly) NSString *publicationIdentity;
@property(nonatomic,readonly) BOOL structureCacheHit;
@property(nonatomic,readonly) BOOL indexCacheHit;
@property(nonatomic,readonly) BOOL audioCacheHit;
@property(nonatomic,readonly) BOOL audioPrefetchHit;
@property(nonatomic,readonly) NSUInteger audioCacheCount;
@property(nonatomic,readonly) NSArray *chapterPaths;
@property(nonatomic,readonly) NSDictionary *cuesByChapter;
- (BOOL)prepareBookAtPath:(NSString *)path error:(NSError **)error;
- (NSDictionary *)renderChapter:(NSString *)chapter error:(NSError **)error;
- (NSString *)extractAudio:(NSString *)member error:(NSError **)error;
- (BOOL)prefetchAudio:(NSString *)member protecting:(NSString *)current error:(NSError **)error;
- (NSDictionary *)auditAllChapters;
@end
