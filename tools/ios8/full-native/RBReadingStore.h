#import <Foundation/Foundation.h>

// Main-thread SQLite repository. Layout-dependent page numbers are never
// stored; a text offset and a separate audio cue anchor are persisted.
@interface RBReadingStore : NSObject
- (instancetype)initWithPath:(NSString *)path error:(NSError **)error;
- (NSDictionary *)positionForBook:(NSString *)book error:(NSError **)error;
- (BOOL)savePosition:(NSDictionary *)position forBook:(NSString *)book error:(NSError **)error;
@end
