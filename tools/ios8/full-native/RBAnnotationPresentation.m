#import "RBAnnotationPresentation.h"
#import "RBAnnotationUI.h"
#import <DTCoreText/DTCoreTextLayoutLine.h>
#import <math.h>

NSArray *RBVerifiedAnnotationRanges(NSDictionary *chapter,NSString *path,NSArray *records) {
    NSAttributedString *rendered=chapter[@"text"];
    if(![rendered isKindOfClass:[NSAttributedString class]]||!path.length||!records.count)return @[];
    NSString *text=RBAnnotationText(chapter);
    if(text.length!=rendered.length)return @[];
    // Reconstruct the renderer's selectable spelling and prove that every
    // restored grapheme has the same UTF-16 length as its visual spelling.
    NSMutableString *expected=[rendered.string mutableCopy];
    __block BOOL mapped=YES;
    if(chapter[@"selectableText"])[rendered enumerateAttribute:@"RBSourceSmallCaps" inRange:NSMakeRange(0,rendered.length) options:0 usingBlock:^(id marker,NSRange range,BOOL *stop){
        if(![marker isKindOfClass:[NSDictionary class]])return;
        NSString *source=marker[@"source"];
        if(![source isKindOfClass:[NSString class]]||source.length!=range.length||
           ![[source uppercaseString] isEqual:[rendered.string substringWithRange:range]])return;
        [source enumerateSubstringsInRange:NSMakeRange(0,source.length) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *part,NSRange units,NSRange enclosing,BOOL *end){
            NSString *upper=[part uppercaseString];
            NSRange visual=NSMakeRange(range.location+units.location,units.length);
            if(upper.length!=units.length||[rendered.string compare:upper options:NSLiteralSearch range:visual]!=NSOrderedSame){mapped=NO;*end=YES;}
        }];
        if(!mapped){*stop=YES;return;}
        [expected replaceCharactersInRange:range withString:source];
    }];
    [expected replaceOccurrencesOfString:@"\uFFFC" withString:@"◇" options:NSLiteralSearch range:NSMakeRange(0,expected.length)];
    if(!mapped||[expected compare:text options:NSLiteralSearch]!=NSOrderedSame)return @[];
    NSString *fingerprint=RBAnnotationFingerprint(text);
    NSMutableArray *ranges=[NSMutableArray array];NSUInteger examined=0;
    for(NSDictionary *record in records){
        if(++examined>1000)break;
        if(![record isKindOfClass:[NSDictionary class]]||![path isEqual:record[@"chapter"]]||![fingerprint isEqual:record[@"fingerprint"]])continue;
        NSRange range=RBStoredAnnotationRange(record);
        if(RBAnnotationMatches(text,range,record[@"quote"]))[ranges addObject:[NSValue valueWithRange:range]];
    }
    [ranges sortUsingComparator:^NSComparisonResult(NSValue *a,NSValue *b){
        NSRange x=a.rangeValue,y=b.rangeValue;
        return x.location<y.location?NSOrderedAscending:x.location>y.location?NSOrderedDescending:
            x.length<y.length?NSOrderedAscending:x.length>y.length?NSOrderedDescending:NSOrderedSame;
    }];
    NSMutableArray *merged=[NSMutableArray array];
    for(NSValue *value in ranges){
        NSRange next=value.rangeValue,previous=merged.count?[merged.lastObject rangeValue]:NSMakeRange(0,0);
        if(merged.count&&next.location<=NSMaxRange(previous)){
            previous.length=MAX(NSMaxRange(previous),NSMaxRange(next))-previous.location;
            merged[merged.count-1]=[NSValue valueWithRange:previous];
        }else [merged addObject:value];
    }
    return merged;
}

static NSData *RBExportInvalid(NSError **error) {
    if(error)*error=[NSError errorWithDomain:@"Minstrel.Annotations" code:1 userInfo:@{NSLocalizedDescriptionKey:@"The saved notes could not be exported"}];
    return nil;
}
NSData *RBAnnotationExportData(NSString *book,NSString *title,NSArray *records,NSError **error) {
    if(![book isKindOfClass:[NSString class]]||!book.length||![records isKindOfClass:[NSArray class]]||records.count>1000)return RBExportInvalid(error);
    NSMutableArray *entries=[NSMutableArray arrayWithCapacity:records.count];
    for(NSDictionary *record in records){
        if(![record isKindOfClass:[NSDictionary class]])return RBExportInvalid(error);
        for(NSString *key in @[@"chapter",@"quote",@"note",@"fingerprint"])
            if(![record[key] isKindOfClass:[NSString class]])return RBExportInvalid(error);
        NSRange range=RBStoredAnnotationRange(record);
        if(range.location==NSNotFound||range.length>RBAnnotationTextLimit||[record[@"quote"] length]!=range.length||
           [record[@"fingerprint"] length]!=64||[record[@"note"] length]>RBAnnotationNoteLimit)return RBExportInvalid(error);
        [entries addObject:@{@"chapter":record[@"chapter"],@"quote":record[@"quote"],@"note":record[@"note"],
            @"location":@{@"start":@(range.location),@"length":@(range.length),@"chapterTextSHA256":record[@"fingerprint"],@"encoding":@"UTF-16LE"}}];
    }
    NSDictionary *export=@{@"format":@"Minstrel Text annotations",@"version":@1,
        @"book":@{@"localKey":book,@"title":[title isKindOfClass:[NSString class]]?title:@""},
        @"locationScope":@"Local selectable-text offsets. These are not cross-device compatible location identifiers.",@"annotations":entries};
    return [NSJSONSerialization dataWithJSONObject:export options:NSJSONWritingPrettyPrinted error:error];
}

@implementation RBAnnotationLayout {
    NSData *_maximumBottoms;
}
- (instancetype)initWithLines:(NSArray *)lines {
    if(!(self=[super init]))return nil;
    if(lines.count>NSUIntegerMax/sizeof(CGFloat))return nil;
    NSMutableData *bottoms=[NSMutableData dataWithLength:lines.count*sizeof(CGFloat)];
    CGFloat *values=bottoms.mutableBytes,previousTop=-CGFLOAT_MAX,maximum=-CGFLOAT_MAX;
    NSUInteger previousEnd=0,index=0;
    for(DTCoreTextLayoutLine *line in lines){
        CGRect frame=line.frame;NSRange range=line.stringRange;
        if(!isfinite(frame.origin.y)||!isfinite(frame.size.height)||!isfinite(CGRectGetMaxY(frame))||frame.size.height<=0||
           frame.origin.y<previousTop||range.location==NSNotFound||range.location<previousEnd||range.length>NSUIntegerMax-range.location)return nil;
        previousTop=frame.origin.y;previousEnd=NSMaxRange(range);
        maximum=MAX(maximum,CGRectGetMaxY(frame));values[index++]=maximum;
    }
    _lines=lines;_maximumBottoms=bottoms;return self;
}
- (NSArray *)rectanglesForRanges:(NSArray *)ranges viewport:(CGRect)viewport {
    if(!ranges.count||CGRectIsEmpty(viewport)||!isfinite(viewport.origin.x)||!isfinite(viewport.origin.y)||
       !isfinite(viewport.size.width)||!isfinite(viewport.size.height))return @[];
    const CGFloat *bottoms=_maximumBottoms.bytes;
    NSUInteger lo=0,hi=self.lines.count;
    while(lo<hi){NSUInteger mid=lo+(hi-lo)/2;if(bottoms[mid]<=CGRectGetMinY(viewport))lo=mid+1;else hi=mid;}
    NSMutableArray *rectangles=[NSMutableArray array];NSUInteger firstRange=0;
    for(NSUInteger i=lo;i<self.lines.count&&rectangles.count<RBAnnotationRectangleLimit;i++){
        DTCoreTextLayoutLine *line=self.lines[i];CGRect frame=line.frame;NSRange lineRange=line.stringRange;
        if(CGRectGetMinY(frame)>=CGRectGetMaxY(viewport))break;
        if(CGRectGetMaxY(frame)<=CGRectGetMinY(viewport))continue;
        while(firstRange<ranges.count&&NSMaxRange([ranges[firstRange] rangeValue])<=lineRange.location)firstRange++;
        for(NSUInteger j=firstRange;j<ranges.count&&rectangles.count<RBAnnotationRectangleLimit;j++){
            NSRange range=[ranges[j] rangeValue];if(range.location>=NSMaxRange(lineRange))break;
            NSRange part=NSIntersectionRange(range,lineRange);if(!part.length)continue;
            CGFloat first=[line offsetForStringIndex:(NSInteger)part.location],last=[line offsetForStringIndex:(NSInteger)NSMaxRange(part)];
            CGRect rect=CGRectMake(frame.origin.x+MIN(first,last),frame.origin.y,MAX(1,fabs(last-first)),frame.size.height);
            if(!isfinite(rect.origin.x)||!isfinite(rect.size.width))continue;
            rect=CGRectIntersection(rect,viewport);
            if(!CGRectIsNull(rect)&&!CGRectIsEmpty(rect))[rectangles addObject:[NSValue valueWithCGRect:rect]];
        }
    }
    return rectangles;
}
@end
