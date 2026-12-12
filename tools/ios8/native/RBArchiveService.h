#import <Foundation/Foundation.h>

// Shared source fingerprint. This is a local cache identity, not authentication.
NSString *RBPublicationFileIdentity(NSString *path);

// Queue-confined archive service. No WebKit, app delegate, or bridge dependency.
// The caller owns authorization of source and destination directories.
@interface RBArchiveService : NSObject
- (NSArray *)entriesForArchive:(NSString *)path error:(NSError **)error;
// Bounded, CRC-checked member read without creating any extracted files.
- (NSData *)dataForMember:(NSString *)member archive:(NSString *)path maximumBytes:(NSUInteger)maximum error:(NSError **)error;
// Only for a disposable staging directory with a separately published
// digest receipt. The caller must revalidate every member before reuse.
// Preserves allStructure filtering and space checks without per-file fsync.
- (NSArray *)extractDisposableStructureFromArchive:(NSString *)path
                                       intoFolder:(NSString *)folder
                                       extensions:(NSArray *)extensions
                                            error:(NSError **)error;
- (NSArray *)extractArchive:(NSString *)path
                  intoFolder:(NSString *)folder
                        mode:(NSString *)mode
                     options:(NSDictionary *)options
                       error:(NSError **)error;
@end
