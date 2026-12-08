#import <Foundation/Foundation.h>

// Queue-confined archive service. No WebKit, app delegate, or bridge dependency.
// The caller owns authorization of source and destination directories.
@interface RBArchiveService : NSObject
- (NSArray *)entriesForArchive:(NSString *)path error:(NSError **)error;
- (NSArray *)extractArchive:(NSString *)path
                  intoFolder:(NSString *)folder
                        mode:(NSString *)mode
                     options:(NSDictionary *)options
                       error:(NSError **)error;
@end
