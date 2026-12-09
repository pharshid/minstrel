#import <UIKit/UIKit.h>
// Source indexing and image reads stay on one serial queue. Published metadata
// is immutable; only an accepted displayed page should be saved.
@interface RBComicArchive : NSObject
@property(nonatomic,copy,readonly) NSString *path,*identity,*resumeKey;
@property(nonatomic,copy,readonly) NSArray *pages;
- (instancetype)initWithPath:(NSString *)path identity:(NSString *)identity error:(NSError **)error;
- (UIImage *)imageForPage:(NSUInteger)page error:(NSError **)error;
- (NSUInteger)restoredPageWithDefaults:(NSUserDefaults *)defaults;
- (BOOL)savePage:(NSUInteger)page defaults:(NSUserDefaults *)defaults;
@end
NSString *RBComicResumeKey(NSString *identity);
