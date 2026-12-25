#import <Foundation/Foundation.h>

@class RBRemotePublication;
@interface RBTextAudit : NSObject
@property(nonatomic,strong) RBRemotePublication *online;
- (void)warmAroundChapter:(NSInteger)chapter;
@property(nonatomic,readonly) NSString *cache;
@property(nonatomic,readonly) NSString *bookPath;
@property(nonatomic,readonly) NSString *packagePath;
@property(nonatomic,readonly) NSString *bookTitle;
@property(nonatomic,readonly) NSString *author;
@property(nonatomic,readonly) NSDictionary *chapterTitles;
@property(nonatomic,readonly) NSUInteger omittedSpineCount;
@property(nonatomic,readonly) NSUInteger timedChapterCount;
// Timing entries ignored while indexing. Zero when a cached index was reused.
@property(nonatomic,readonly) NSUInteger skippedCueCount;
@property(nonatomic,readonly) NSArray *navigationEntries;
@property(nonatomic,readonly) NSSet *nonlinearChapters;
@property(nonatomic,readonly) NSString *publicationIdentity;
@property(nonatomic,readonly) BOOL structureCacheHit;
@property(nonatomic,readonly) BOOL indexCacheHit;
@property(nonatomic,readonly) BOOL audioCacheHit;
@property(nonatomic,readonly) BOOL audioPrefetchHit;
@property(nonatomic,readonly) NSUInteger audioCacheCount;
// Cold-index duration probe accounting. Warm index restoration leaves both zero.
@property(nonatomic,readonly) NSUInteger durationProbeCount;
@property(nonatomic,readonly) NSUInteger durationProbeBytes;
@property(nonatomic,readonly) NSArray *chapterPaths;
@property(nonatomic,readonly) NSDictionary *cuesByChapter;
// Set/capture on the publication's serial worker before rendering. Supported keys:
// fontFamily, fontSize, lineHeightMultiple, theme, maximumImageWidth/Height.
@property(nonatomic,copy) NSDictionary *renderOptions;
// Called on the serial publication worker. Never retain chapter text in the catalog.
@property(nonatomic,copy) void (^didMeasureText)(NSString *chapter, NSUInteger length, NSDictionary *options);
// Current published generation, for repair diagnostics only. Live readers use their leased cache.
+ (NSString *)currentCacheDirectory;
- (BOOL)prepareBookAtPath:(NSString *)path error:(NSError **)error;
- (NSDictionary *)renderChapter:(NSString *)chapter error:(NSError **)error;
// Prepare an adjacent, already verified online text chapter without fetching
// anything, decoding illustrations, or substituting search-only text.
- (NSDictionary *)renderCachedTextChapter:(NSString *)chapter;
// Idle indexing uses the same text pipeline but never renders images or touches their cache.
- (void)measureChapterIfTextOnly:(NSString *)chapter;
// Local note popup, including XHTML resources outside the linear spine.
- (NSDictionary *)footnoteForChapter:(NSString *)chapter fragment:(NSString *)fragment error:(NSError **)error;
- (NSString *)extractAudio:(NSString *)member error:(NSError **)error;
// A main-thread snapshot of backend file ownership is passed to the serial worker.
// A request that would require more than two slots fails without evicting a live file.
- (NSString *)extractAudio:(NSString *)member protecting:(NSSet *)resources error:(NSError **)error;
- (BOOL)prefetchAudio:(NSString *)member protecting:(NSString *)current error:(NSError **)error;
- (BOOL)prefetchAudio:(NSString *)member protecting:(NSString *)current retaining:(NSSet *)resources error:(NSError **)error;
- (NSDictionary *)auditAllChapters;
@end
