#import <UIKit/UIKit.h>
@class DTCoreTextLayoutLine;

// Vertical ink bounds, including accents/descenders and attachments, rounded
// outward to device pixels. Empty text uses a conservative typographic band.
CGRect RBPageLineInkBounds(DTCoreTextLayoutLine *line);

// Immutable viewport pagination derived from actual Core Text line geometry.
@interface RBPageMap : NSObject
@property(nonatomic,readonly) NSArray *pages;
@property(nonatomic,readonly) BOOL oversizedLine;
// Some adjacent ink bands cannot be separated by a horizontal page edge.
// Keep those layouts scrollable instead of hiding any of their glyphs.
@property(nonatomic,readonly) BOOL unsafeBoundary;
- (instancetype)initWithLines:(NSArray *)lines usableHeight:(CGFloat)height textLength:(NSUInteger)length;
- (instancetype)initWithLines:(NSArray *)lines usableHeight:(CGFloat)height text:(NSString *)text;
- (NSUInteger)pageForTextOffset:(NSUInteger)offset;
- (NSDictionary *)pageAtIndex:(NSUInteger)index;
@end
