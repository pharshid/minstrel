#import <UIKit/UIKit.h>

// A single fingerprint check per chapter, followed by verified, merged ranges.
NSArray *RBVerifiedAnnotationRanges(NSDictionary *chapter, NSString *path, NSArray *records);
NSData *RBAnnotationExportData(NSString *book, NSString *title, NSArray *records, NSError **error);

enum { RBAnnotationLayerLimit=1, RBAnnotationRectangleLimit=2048 };
@interface RBAnnotationLayout : NSObject
@property(nonatomic,readonly) NSArray *lines;
- (instancetype)initWithLines:(NSArray *)lines;
- (NSArray *)rectanglesForRanges:(NSArray *)ranges viewport:(CGRect)viewport;
@end
