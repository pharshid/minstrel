#import <UIKit/UIKit.h>
@class DTCoreTextLayoutLine;

// Immutable viewport pagination derived from actual Core Text line geometry.
@interface RBPageMap : NSObject
@property(nonatomic,readonly) NSArray *pages;
@property(nonatomic,readonly) BOOL oversizedLine;
- (instancetype)initWithLines:(NSArray *)lines usableHeight:(CGFloat)height textLength:(NSUInteger)length;
- (NSUInteger)pageForTextOffset:(NSUInteger)offset;
- (NSDictionary *)pageAtIndex:(NSUInteger)index;
@end
