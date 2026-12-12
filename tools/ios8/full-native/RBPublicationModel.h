#import <Foundation/Foundation.h>

// Immutable snapshot. Opening secondary panes, inspecting a cover or paging a
// spread never changes RBTextAudit's leased cache or narration slots.
@interface RBPublicationModel : NSObject
@property(nonatomic,readonly) NSString *path, *title, *language, *rootfile, *edition;
@property(nonatomic,readonly) BOOL rightToLeft, requiresWorkspace;
@property(nonatomic,readonly) NSArray *assets; // path, type, id, properties, overlay
@property(nonatomic,readonly) NSArray *spine;  // + linear, layout, side, spread, orientation, occurrence
@property(nonatomic,readonly) NSArray *navigation; // title, path, fragment
@property(nonatomic,readonly) NSArray *mappings; // groups of {path, fragment} anchors
+ (NSArray *)modelsAtPath:(NSString *)path error:(NSError **)error;
// Returns NSNotFound for missing or ambiguous targets (including repetitions).
- (NSUInteger)occurrenceOfPath:(NSString *)path;
- (NSData *)dataForAsset:(NSString *)member limit:(NSUInteger)limit error:(NSError **)error;
@end
