#import "RBService.h"
@implementation RBRequest
- (id)argumentAtIndex:(NSUInteger)index { return [self argumentAtIndex:index withDefault:nil]; }
- (id)argumentAtIndex:(NSUInteger)index withDefault:(id)value {
    id arg=index<self.arguments.count?self.arguments[index]:nil;
    return !arg||arg==[NSNull null]?value:arg;
}
@end
@implementation RBResult
+ (instancetype)resultWithStatus:(RBResultStatus)status messageAsString:(NSString *)value {
    RBResult *r=[self new];r.status=status;r.payload=value?:[NSNull null];return r;
}
+ (instancetype)resultWithStatus:(RBResultStatus)status messageAsDouble:(double)value {
    RBResult *r=[self new];r.status=status;r.payload=isfinite(value)?@(value):[NSNull null];return r;
}
@end
@implementation RBService
- (AppDelegate *)appDelegate { return (AppDelegate *)[UIApplication sharedApplication].delegate; }
- (void)onMemoryWarning {}
- (void)onReset {}
@end
