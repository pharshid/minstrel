#import <Foundation/Foundation.h>

// Queue-confined catalog. The schema-5 reading database is authoritative for
// the current manual location. The catalog also holds the user's explicit
// Finish choice and last linear place (reading_intent). Retain this table
// when clearing derived metadata, covers, measurements or listening summaries.
// The key survives remounts and app-container path changes for the same file.
// Copying or replacing a file may change its inode or timestamp and its key.
@interface RBLibraryCatalog : NSObject
+ (NSString *)defaultPath;
- (instancetype)initWithPath:(NSString *)path error:(NSError **)error;
- (NSArray *)scanInventory:(NSArray *)inventory statistics:(NSDictionary **)statistics error:(NSError **)error;
// Record only successful renders and committed manual positions on the
// catalog worker. Opening the last page does not itself mean "finished".
- (BOOL)recordReadingLength:(NSUInteger)length chapter:(NSString *)chapter path:(NSString *)path
                  identity:(NSString *)identity options:(NSDictionary *)options error:(NSError **)error;
- (NSSet *)measuredChaptersForPath:(NSString *)path identity:(NSString *)identity options:(NSDictionary *)options;
- (BOOL)recordReadingPosition:(NSDictionary *)position path:(NSString *)path identity:(NSString *)identity
                      options:(NSDictionary *)options nonlinear:(NSSet *)nonlinear complete:(BOOL)complete
                        error:(NSError **)error;
// Reading a remote edition can produce a finish mark before it has a local
// file. The signed edition's opaque key survives a later offline acquisition.
- (BOOL)recordOnlineReadingPosition:(NSDictionary *)position readingKey:(NSString *)key
                     options:(NSDictionary *)options nonlinear:(NSSet *)nonlinear complete:(BOOL)complete
                       error:(NSError **)error;
- (BOOL)recordListeningSummary:(NSDictionary *)summary path:(NSString *)path identity:(NSString *)identity error:(NSError **)error;
@end

// A small snapshot, not a second reading position. It is valid only for the
// exact saved cue/offset/resource and source identity used to calculate it.
NSDictionary *RBCatalogListeningSummary(NSDictionary *position,NSArray *chapters,NSDictionary *cues);
NSArray *RBCatalogRows(NSArray *records,NSDictionary *activities,NSString *selectedPath);
NSArray *RBCatalogFilterAndSort(NSArray *rows,NSString *sort,NSString *query);
NSArray *RBCatalogSearch(NSArray *rows,NSString *sort,NSString *query,NSString *field);
