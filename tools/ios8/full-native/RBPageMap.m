#import "RBPageMap.h"
#import <DTCoreText/DTCoreTextLayoutLine.h>
#import <math.h>

static CGFloat RBPageFloor(CGFloat y){CGFloat scale=MAX(1,[UIScreen mainScreen].scale);return floor(y*scale)/scale;}
static CGFloat RBPageCeil(CGFloat y){CGFloat scale=MAX(1,[UIScreen mainScreen].scale);return ceil(y*scale)/scale;}
CGRect RBPageLineInkBounds(DTCoreTextLayoutLine *line) {
    CGRect frame=line.frame;CGFloat top=CGRectGetMinY(frame),bottom=CGRectGetMaxY(frame);
    // Core Text's image bounds are relative to its y-up baseline. Convert
    // them into DT's y-down layout space; keep the typographic band for
    // inline attachments and rules (which DT draws separately).
    CGRect ink=[line imageBoundsInContext:NULL];
    if(!line.attachments.count&&CGRectGetWidth(frame)<1000000&&!CGRectIsNull(ink)&&!CGRectIsEmpty(ink)&&isfinite(CGRectGetMinY(ink))&&isfinite(CGRectGetMaxY(ink))){
        top=line.baselineOrigin.y-CGRectGetMaxY(ink);
        bottom=line.baselineOrigin.y-CGRectGetMinY(ink);
    }
    top=RBPageFloor(top);bottom=RBPageCeil(bottom);
    return CGRectMake(frame.origin.x,top,frame.size.width,MAX(0,bottom-top));
}

@implementation RBPageMap
- (instancetype)initWithLines:(NSArray *)lines usableHeight:(CGFloat)height textLength:(NSUInteger)length {
    if(!(self=[super init]))return nil;
    if(!lines.count||!isfinite(height)||height<=1)return nil;
    NSUInteger count=lines.count,previousEnd=0;
    NSMutableArray *geometry=[NSMutableArray arrayWithCapacity:count];
    CGFloat previousInkBottom=-CGFLOAT_MAX;
    for(NSUInteger i=0;i<count;i++){
        DTCoreTextLayoutLine *line=lines[i];CGRect rect=line.frame,ink=RBPageLineInkBounds(line);NSRange range=line.stringRange;
        if(!isfinite(rect.origin.y)||!isfinite(rect.size.height)||rect.size.height<=0||!isfinite(CGRectGetMinY(ink))||!isfinite(CGRectGetMaxY(ink))||range.location>length||range.length>length-range.location)return nil;
        if(i&&range.location<previousEnd)return nil;
        CGFloat top=RBPageFloor(MIN(CGRectGetMinY(rect),CGRectGetMinY(ink)));
        CGFloat bottom=RBPageCeil(MAX(CGRectGetMaxY(rect),CGRectGetMaxY(ink)));
        if(bottom-top>height)_oversizedLine=YES;
        previousInkBottom=MAX(previousInkBottom,CGRectGetMaxY(ink));
        [geometry addObject:[@{@"top":@(top),@"bottom":@(bottom),@"inkTop":@(CGRectGetMinY(ink)),@"inkBottom":@(CGRectGetMaxY(ink)),@"prefixInkBottom":@(previousInkBottom)} mutableCopy]];
        previousEnd=NSMaxRange(range);
    }
    CGFloat nextInkTop=CGFLOAT_MAX;
    for(NSUInteger j=count;j>0;j--){
        NSMutableDictionary *g=geometry[j-1];nextInkTop=MIN(nextInkTop,[g[@"inkTop"] doubleValue]);g[@"suffixInkTop"]=@(nextInkTop);
    }
    NSMutableArray *pages=[NSMutableArray array];NSUInteger first=0;
    while(first<count){
        CGFloat top=[geometry[first][@"top"] doubleValue],bottom=top,lastSafeBottom=top;
        NSUInteger end=first,lastSafe=first;
        for(NSUInteger i=first;i<count;i++){
            CGFloat candidate=MAX(bottom,[geometry[i][@"bottom"] doubleValue]);
            if(i>first&&candidate-top>height)break;
            bottom=candidate;end=i+1;
            if(end==count||[geometry[i][@"prefixInkBottom"] doubleValue]<=[geometry[end][@"suffixInkTop"] doubleValue]){
                lastSafe=end;lastSafeBottom=bottom;
            }
        }
        // Prefer a whole-line cut that cannot slice any neighboring ink.
        // If a publication has inseparable ink or an oversized attachment,
        // retain logical pages for anchors but display it continuously.
        if(lastSafe>first){end=lastSafe;bottom=lastSafeBottom;}
        else{_unsafeBoundary=YES;end=MAX(first+1,end);}
        CGFloat clipTop=top,clipBottom=bottom;
        if(first)clipTop=MAX(clipTop,[geometry[first-1][@"prefixInkBottom"] doubleValue]);
        if(end<count)clipBottom=MIN(clipBottom,[geometry[end][@"suffixInkTop"] doubleValue]);
        DTCoreTextLayoutLine *start=lines[first];
        NSUInteger endOffset=end<count?((DTCoreTextLayoutLine *)lines[end]).stringRange.location:length;
        [pages addObject:@{@"start":@(start.stringRange.location),@"end":@(endOffset),@"top":@(top),@"bottom":@(bottom),
            @"clipTop":@(clipTop),@"clipBottom":@(clipBottom),@"firstLine":@(first),@"lineCount":@(end-first)}];
        first=end;
    }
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
