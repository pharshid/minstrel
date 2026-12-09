#import <Foundation/Foundation.h>

// Main-thread SQLite repository. Layout-dependent page numbers are never
// stored. v2 persists independent reading and listening chapters and anchors,
// follow state, and resume mode. Legacy rows migrate without losing offsets.
// See RBReadingPositionCoordinator for the store-compatible snapshot keys.
@interface RBReadingStore : NSObject
- (instancetype)initWithPath:(NSString *)path error:(NSError **)error;
- (NSDictionary *)positionForBook:(NSString *)book error:(NSError **)error;
// Read-only catalog snapshot with the last actual position-write timestamp.
- (NSDictionary *)libraryActivitiesForBooks:(NSArray *)books error:(NSError **)error;
- (BOOL)savePosition:(NSDictionary *)position forBook:(NSString *)book error:(NSError **)error;
- (NSDictionary *)addBookmarkForBook:(NSString *)book chapter:(NSString *)chapter anchor:(NSInteger)anchor excerpt:(NSString *)excerpt error:(NSError **)error;
- (NSArray *)bookmarksForBook:(NSString *)book error:(NSError **)error;
- (BOOL)deleteBookmarkForBook:(NSString *)book chapter:(NSString *)chapter anchor:(NSInteger)anchor error:(NSError **)error;
@end
