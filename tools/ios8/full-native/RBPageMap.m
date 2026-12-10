#import "RBPageMap.h"
#import <DTCoreText/DTCoreTextLayoutLine.h>
#import <math.h>

static CGFloat RBPageFloor(CGFloat y){CGFloat scale=MAX(1,[UIScreen mainScreen].scale);return floor(y*scale)/scale;}
static CGFloat RBPageCeil(CGFloat y){CGFloat scale=MAX(1,[UIScreen mainScreen].scale);return ceil(y*scale)/scale;}

static NSString *RBPageParagraphKey(NSString *text,NSRange range) {
    if(!text.length)return nil;
    NSUInteger location=MIN(range.location,text.length-1),start=0,end=0,contentsEnd=0;
    [text getParagraphStart:&start end:&end contentsEnd:&contentsEnd forRange:NSMakeRange(location,1)];
    return [NSString stringWithFormat:@"%lu:%lu",(unsigned long)start,(unsigned long)end];
}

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
    return [self initWithLines:lines usableHeight:height text:nil textLength:length];
}
- (instancetype)initWithLines:(NSArray *)lines usableHeight:(CGFloat)height text:(NSString *)text {
    if(![text isKindOfClass:[NSString class]])return nil;
    return [self initWithLines:lines usableHeight:height text:text textLength:text.length];
}
- (instancetype)initWithLines:(NSArray *)lines usableHeight:(CGFloat)height text:(NSString *)text textLength:(NSUInteger)length {
    if(!(self=[super init]))return nil;
    if(!lines.count||!isfinite(height)||height<=1||(text&&text.length!=length))return nil;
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
        NSString *paragraph=RBPageParagraphKey(text,range);
        [geometry addObject:[@{@"top":@(top),@"bottom":@(bottom),@"inkTop":@(CGRectGetMinY(ink)),@"inkBottom":@(CGRectGetMaxY(ink)),@"prefixInkBottom":@(previousInkBottom),@"paragraph":paragraph?:@""} mutableCopy]];
        previousEnd=NSMaxRange(range);
    }
    // Record each paragraph's exact line interval. A page may split a
    // paragraph only when at least two lines remain on BOTH pages.
    for(NSUInteger first=0;first<count;){
        NSString *key=geometry[first][@"paragraph"];NSUInteger end=first+1;
        while(end<count&&[geometry[end][@"paragraph"] isEqual:key])end++;
        if(key.length)for(NSUInteger i=first;i<end;i++){
            geometry[i][@"paragraphFirst"]=@(first);
            geometry[i][@"paragraphEnd"]=@(end);
        }
        first=end;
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
            BOOL inkSafe=end==count||[geometry[i][@"prefixInkBottom"] doubleValue]<=[geometry[end][@"suffixInkTop"] doubleValue];
            BOOL paragraphSafe=YES;
            if(end<count){
                NSString *before=geometry[end-1][@"paragraph"],*after=geometry[end][@"paragraph"];
                if(before.length&&[before isEqual:after]){
                    NSUInteger paragraphFirst=[geometry[end-1][@"paragraphFirst"] unsignedIntegerValue];
                    NSUInteger paragraphEnd=[geometry[end-1][@"paragraphEnd"] unsignedIntegerValue];
                    NSUInteger currentLines=end-MAX(first,paragraphFirst),followingLines=paragraphEnd-end;
                    paragraphSafe=currentLines>=2&&followingLines>=2;
                }
            }
            if(inkSafe&&paragraphSafe){lastSafe=end;lastSafeBottom=bottom;}
        }
        // Prefer a whole-line cut that cannot slice neighboring ink or leave
        // a one-line widow/orphan. If no such cut fits, scroll continuously.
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
