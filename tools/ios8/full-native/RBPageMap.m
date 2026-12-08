#import "RBPageMap.h"
#import <DTCoreText/DTCoreTextLayoutLine.h>
@implementation RBPageMap
- (instancetype)initWithLines:(NSArray *)lines usableHeight:(CGFloat)height textLength:(NSUInteger)length {
    if(!(self=[super init]))return nil;
    if(!lines.count||!isfinite(height)||height<=1)return nil;
    NSMutableArray *pages=[NSMutableArray array];
    NSUInteger first=0,previousEnd=0;
    CGFloat top=0,bottom=0;
    for(NSUInteger i=0;i<lines.count;i++){
        DTCoreTextLayoutLine *line=lines[i];
        CGRect rect=line.frame;NSRange range=line.stringRange;
        if(!isfinite(rect.origin.y)||!isfinite(rect.size.height)||rect.size.height<=0||range.location>length||range.length>length-range.location)return nil;
        if(i&&range.location<previousEnd)return nil;
        if(!i){top=CGRectGetMinY(rect);bottom=CGRectGetMaxY(rect);}
        if(i>first&&CGRectGetMaxY(rect)-top>height){
            DTCoreTextLayoutLine *start=lines[first];
            [pages addObject:@{@"start":@(start.stringRange.location),@"end":@(range.location),@"top":@(top),@"bottom":@(bottom),@"firstLine":@(first),@"lineCount":@(i-first)}];
            first=i;top=CGRectGetMinY(rect);bottom=CGRectGetMaxY(rect);
        }
        bottom=MAX(bottom,CGRectGetMaxY(rect));
        if(rect.size.height>height)_oversizedLine=YES;
        previousEnd=NSMaxRange(range);
    }
    DTCoreTextLayoutLine *lastStart=lines[first];
    [pages addObject:@{@"start":@(lastStart.stringRange.location),@"end":@(length),@"top":@(top),@"bottom":@(bottom),@"firstLine":@(first),@"lineCount":@(lines.count-first)}];
    _pages=[pages copy];
    return self;
}
- (NSUInteger)pageForTextOffset:(NSUInteger)offset {
    NSUInteger lo=0,hi=self.pages.count;
    while(lo+1<hi){
        NSUInteger mid=lo+(hi-lo)/2;
        if([self.pages[mid][@"start"] unsignedIntegerValue]<=offset)lo=mid;else hi=mid;
    }
    return lo;
}
- (NSDictionary *)pageAtIndex:(NSUInteger)index { return index<self.pages.count?self.pages[index]:nil; }
@end
