#import "RBReadingPositionCoordinator.h"
#import <math.h>
#import <limits.h>

static NSError *RBPositionError(NSString *reason) {
    return [NSError errorWithDomain:@"Minstrel.ReadingPosition" code:1 userInfo:@{NSLocalizedDescriptionKey:reason}];
}
static NSString *RBPositionString(id value) {
    return value==nil?@"":[value isKindOfClass:[NSString class]]?value:nil;
}
static BOOL RBPositionInteger(id value,long long *result) {
    if(value==nil){*result=0;return YES;}
    if(![value isKindOfClass:[NSNumber class]])return NO;
    double number=[value doubleValue];
    if(!isfinite(number)||number<0||floor(number)!=number||[value compare:@(LLONG_MAX)]==NSOrderedDescending)return NO;
    *result=[value longLongValue];return *result>=0;
}
NSDictionary *RBValidatedReadingPosition(NSDictionary *position,NSError **error) {
    if(position&&![position isKindOfClass:[NSDictionary class]]){
        if(error)*error=RBPositionError(@"Reading position must be a dictionary");return nil;
    }
    NSDictionary *p=position?:@{};
    NSString *chapter=RBPositionString(p[@"chapter"]),*fragment=RBPositionString(p[@"fragment"]),*resource=RBPositionString(p[@"resource"]);
    BOOL legacy=p[@"listeningChapter"]==nil;
    NSString *listening=legacy?(resource.length?chapter:@""):RBPositionString(p[@"listeningChapter"]);
    NSString *mode=p[@"resumeMode"]?:@"reading";
    long long cue=0,anchor=0,listeningAnchor=0;
    id offsetValue=p[@"offset"];
    double offset=offsetValue?[offsetValue respondsToSelector:@selector(doubleValue)]?[offsetValue doubleValue]:NAN:0;
    id followValue=p[@"followPlayback"];
    BOOL valid=chapter&&fragment&&resource&&listening&&[mode isKindOfClass:[NSString class]]&&([mode isEqual:@"reading"]||[mode isEqual:@"listening"])&&
        RBPositionInteger(p[@"cue"],&cue)&&RBPositionInteger(p[@"textAnchor"],&anchor)&&
        RBPositionInteger(p[@"listeningTextAnchor"]?:([listening isEqual:chapter]?p[@"textAnchor"]:nil),&listeningAnchor)&&
        (!offsetValue||[offsetValue isKindOfClass:[NSNumber class]])&&isfinite(offset)&&offset>=0&&
        (!followValue||([followValue isKindOfClass:[NSNumber class]]&&isfinite([followValue doubleValue])))&&
        (!resource.length||listening.length);
    if(!valid){if(error)*error=RBPositionError(@"Invalid reading or listening anchor");return nil;}
    if(!resource.length){listening=@"";fragment=@"";cue=0;offset=0;listeningAnchor=0;if([mode isEqual:@"listening"])mode=@"reading";}
    return @{@"positionVersion":@2,@"chapter":[chapter copy],@"textAnchor":@(anchor),@"fragment":[fragment copy],@"resource":[resource copy],@"cue":@(cue),@"offset":@(offset),@"listeningChapter":[listening copy],@"listeningTextAnchor":@(listeningAnchor),@"followPlayback":@(followValue?[followValue boolValue]:YES),@"resumeMode":[mode copy]};
}

@implementation RBReadingPositionCoordinator {
    NSDictionary *_position;
}
- (instancetype)initWithSnapshot:(NSDictionary *)snapshot defaultChapter:(NSString *)chapter {
    if(!(self=[super init]))return nil;
    NSMutableDictionary *p=[(RBValidatedReadingPosition(snapshot,nil)?:RBValidatedReadingPosition(nil,nil)) mutableCopy];
    if(![p[@"chapter"] length]&&[chapter isKindOfClass:[NSString class]]&&chapter.length)p[@"chapter"]=[chapter copy];
    _position=[p copy];return self;
}
- (NSDictionary *)snapshot {return _position;}
- (NSDictionary *)readingPosition {
    return [_position[@"chapter"] length]?@{@"chapter":_position[@"chapter"],@"textAnchor":_position[@"textAnchor"]}:nil;
}
- (NSDictionary *)listeningPosition {
    if(![_position[@"listeningChapter"] length]||![_position[@"resource"] length])return nil;
    return @{@"chapter":_position[@"listeningChapter"],@"textAnchor":_position[@"listeningTextAnchor"],@"fragment":_position[@"fragment"],@"resource":_position[@"resource"],@"cue":_position[@"cue"],@"offset":_position[@"offset"]};
}
- (BOOL)followsPlayback {return [_position[@"followPlayback"] boolValue];}
- (void)setFollowsPlayback:(BOOL)follows {
    NSMutableDictionary *p=[_position mutableCopy];p[@"followPlayback"]=@(follows);
    p[@"resumeMode"]=follows&&self.listeningPosition?@"listening":@"reading";_position=[p copy];
}
- (NSString *)resumeMode {return _position[@"resumeMode"];}
- (BOOL)recordReadingChapter:(NSString *)chapter textAnchor:(NSUInteger)anchor {
    if(![chapter isKindOfClass:[NSString class]]||!chapter.length||anchor==NSNotFound)return NO;
    NSMutableDictionary *p=[_position mutableCopy];p[@"chapter"]=[chapter copy];p[@"textAnchor"]=@(anchor);
    NSDictionary *valid=RBValidatedReadingPosition(p,nil);if(!valid)return NO;_position=valid;return YES;
}
- (BOOL)recordListeningChapter:(NSString *)chapter cueIndex:(NSUInteger)index cue:(NSDictionary *)cue offset:(double)offset textAnchor:(NSUInteger)anchor {
    if(![chapter isKindOfClass:[NSString class]]||!chapter.length||![cue isKindOfClass:[NSDictionary class]]||index==NSNotFound||anchor==NSNotFound||!isfinite(offset)||offset<0)return NO;
    if(![cue[@"audio"] isKindOfClass:[NSString class]]||![cue[@"audio"] length]||![cue[@"fragment"] isKindOfClass:[NSString class]]||
        ![cue[@"begin"] isKindOfClass:[NSNumber class]]||![cue[@"end"] isKindOfClass:[NSNumber class]])return NO;
    double begin=[cue[@"begin"] doubleValue],end=[cue[@"end"] doubleValue];
    if(!isfinite(begin)||!isfinite(end)||begin<0||end<begin)return NO;
    NSMutableDictionary *p=[_position mutableCopy];p[@"listeningChapter"]=[chapter copy];p[@"listeningTextAnchor"]=@(anchor);
    p[@"fragment"]=[cue[@"fragment"] copy];p[@"resource"]=[cue[@"audio"] copy];p[@"cue"]=@(index);p[@"offset"]=@(MIN(offset,end-begin));
    NSDictionary *valid=RBValidatedReadingPosition(p,nil);if(!valid)return NO;_position=valid;return YES;
}
- (NSDictionary *)resumeReading {
    NSDictionary *position=self.readingPosition;if(position)self.followsPlayback=NO;return position;
}
- (NSDictionary *)resumeListening {
    NSDictionary *position=self.listeningPosition;if(position)self.followsPlayback=YES;return position;
}
@end
