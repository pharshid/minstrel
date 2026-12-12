#import "RBStudy.h"

enum { RBStudyEntryLimit=3000, RBStudyByteLimit=8*1024*1024 };
NSString *RBStudyID(NSDictionary *record);
NSArray *RBStudyParse(NSDictionary *snapshot,NSError **error);
NSString *RBStudyParagraph(NSDictionary *item);
NSString *RBStudyText(NSDictionary *snapshot);
NSDictionary *RBStudyWord(NSString *term,NSString *language,NSString *chapter,NSString *text,NSRange range);
BOOL RBStudyLocated(NSDictionary *record,NSDictionary *chapter);
NSURL *RBStudyQuery(NSString *term,BOOL wikipedia,NSString *language);

UIViewController *RBStudyCheckPreview(NSDictionary *snapshot,RBReadingStore *store,NSString *book,
                                     RBTextAudit *publication,NSDictionary *options,dispatch_queue_t worker);

@interface RBStudyStore : NSObject
+ (instancetype)open;
- (instancetype)initWithPath:(NSString *)path;
- (BOOL)put:(NSDictionary *)record kind:(NSString *)kind book:(NSString *)book;
- (BOOL)deleteWord:(NSString *)identifier book:(NSString *)book;
- (NSArray *)deletedForBook:(NSString *)book snapshot:(NSDictionary *)study;
- (BOOL)deleteMark:(NSDictionary *)legacy store:(RBReadingStore *)store book:(NSString *)book error:(NSError **)error;
- (NSDictionary *)snapshot:(RBReadingStore *)store book:(NSString *)book title:(NSString *)title error:(NSError **)error;
- (BOOL)insertVerified:(NSDictionary *)record rendered:(NSDictionary *)chapter book:(NSString *)book
                 store:(RBReadingStore *)store error:(NSError **)error;
@end
