#import <Foundation/Foundation.h>

@interface RBTextAudit : NSObject
@property(nonatomic,readonly) NSString *cache;
@property(nonatomic,readonly) NSString *bookPath;
@property(nonatomic,readonly) NSArray *chapterPaths;
@property(nonatomic,readonly) NSDictionary *cuesByChapter;
- (BOOL)prepare:(NSError **)error;
- (NSDictionary *)renderChapter:(NSString *)chapter error:(NSError **)error;
- (NSString *)extractAudio:(NSString *)member error:(NSError **)error;
- (NSDictionary *)auditAllChapters;
@end
