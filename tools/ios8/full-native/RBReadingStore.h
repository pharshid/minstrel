#import <Foundation/Foundation.h>

// Main-thread SQLite repository. Layout-dependent page numbers are never
// stored. v2 persists independent reading and listening chapters and anchors,
// follow state, and resume mode. Legacy rows migrate without losing offsets.
// v4 adds bookmarks; v5 adds annotations without rewriting saved positions.
// See RBReadingPositionCoordinator for the store-compatible snapshot keys.
extern NSString * const RBAnnotationsDidChangeNotification;
enum { RBAnnotationTextLimit=4096, RBAnnotationNoteLimit=4096 };
BOOL RBAnnotationMatches(NSString *text, NSRange range, NSString *quote);
NSString *RBAnnotationFingerprint(NSString *text);
NSRange RBStoredAnnotationRange(NSDictionary *record);

@interface RBReadingStore : NSObject
- (instancetype)initWithPath:(NSString *)path error:(NSError **)error;
- (NSDictionary *)positionForBook:(NSString *)book error:(NSError **)error;
// Read-only catalog snapshot with the last actual position-write timestamp.
- (NSDictionary *)libraryActivitiesForBooks:(NSArray *)books error:(NSError **)error;
- (BOOL)savePosition:(NSDictionary *)position forBook:(NSString *)book error:(NSError **)error;
- (NSDictionary *)addBookmarkForBook:(NSString *)book chapter:(NSString *)chapter anchor:(NSInteger)anchor excerpt:(NSString *)excerpt error:(NSError **)error;
- (NSArray *)bookmarksForBook:(NSString *)book error:(NSError **)error;
- (BOOL)deleteBookmarkForBook:(NSString *)book chapter:(NSString *)chapter anchor:(NSInteger)anchor error:(NSError **)error;
- (NSArray *)annotationsForBook:(NSString *)book error:(NSError **)error;
- (BOOL)addAnnotationForBook:(NSString *)book chapter:(NSString *)chapter text:(NSString *)text range:(NSRange)range quote:(NSString *)quote note:(NSString *)note error:(NSError **)error;
// A nil note deletes the record. An empty note keeps the highlight.
- (BOOL)changeAnnotation:(NSNumber *)identifier book:(NSString *)book note:(NSString *)note error:(NSError **)error;
@end
