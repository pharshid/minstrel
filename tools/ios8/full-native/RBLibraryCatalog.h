#import <Foundation/Foundation.h>

// Derived, queue-confined catalog. The ordinary reading database remains
// authoritative. Metadata and cover blobs are keyed by file fingerprint.
@interface RBLibraryCatalog : NSObject
+ (NSString *)defaultPath;
- (instancetype)initWithPath:(NSString *)path error:(NSError **)error;
- (NSArray *)scanInventory:(NSArray *)inventory statistics:(NSDictionary **)statistics error:(NSError **)error;
- (BOOL)recordListeningSummary:(NSDictionary *)summary path:(NSString *)path identity:(NSString *)identity error:(NSError **)error;
@end

// A small snapshot, not a second reading position. It is valid only for the
// exact saved cue/offset/resource and source identity used to calculate it.
NSDictionary *RBCatalogListeningSummary(NSDictionary *position,NSArray *chapters,NSDictionary *cues);
NSArray *RBCatalogRows(NSArray *records,NSDictionary *activities,NSString *selectedPath);
NSArray *RBCatalogFilterAndSort(NSArray *rows,NSString *sort,NSString *query);
NSArray *RBCatalogSearch(NSArray *rows,NSString *sort,NSString *query,NSString *field);
