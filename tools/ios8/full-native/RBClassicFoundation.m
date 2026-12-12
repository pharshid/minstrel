#ifdef RB_IOS6
#define RB_CLASSIC_IMPLEMENTATION
#import "RBClassicFoundation.h"
#import <objc/runtime.h>
#import "RBClassicBase64.h"

@implementation NSArray (RBClassic)
- (id)rb_firstObject { return self.count ? [self objectAtIndex:0] : nil; }
@end

@implementation NSString (RBClassic)
- (BOOL)rb_containsString:(NSString *)part { return [self rangeOfString:part].location!=NSNotFound; }
- (NSString *)rb_stringByRemovingPercentEncoding {
    return [self stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
}
- (CGRect)rb_boundingRectWithSize:(CGSize)size options:(NSStringDrawingOptions)options
                      attributes:(NSDictionary *)attributes context:(id)context {
    UIFont *font=attributes[NSFontAttributeName] ?: [UIFont systemFontOfSize:17];
    CGSize measured=[self sizeWithFont:font constrainedToSize:size lineBreakMode:NSLineBreakByWordWrapping];
    return (CGRect){CGPointZero,measured};
}
@end

@implementation UIView (RBClassic)
- (UIColor *)rb_tintColor {
    return objc_getAssociatedObject(self,@selector(rb_tintColor)) ?: self.superview.rb_tintColor;
}
- (void)setRb_tintColor:(UIColor *)color {
    objc_setAssociatedObject(self,@selector(rb_tintColor),color,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // Some individual UIKit controls supported tint before UIView did.
    if([self respondsToSelector:@selector(setTintColor:)])
        [self performSelector:@selector(setTintColor:) withObject:color];
    else if([self isKindOfClass:[UIProgressView class]])[(UIProgressView *)self setProgressTintColor:color];
    else if([self isKindOfClass:[UISlider class]])[(UISlider *)self setMinimumTrackTintColor:color];
    else if([self isKindOfClass:[UIButton class]])[(UIButton *)self setTitleColor:color forState:UIControlStateNormal];
}
@end

// Only test fixtures ask for a suite. Keep their defaults isolated and visible
// across fresh instances without routing writes into the user's preferences.
@interface RBClassicTestDefaults : NSUserDefaults
@property(nonatomic,copy) NSString *rb_domain;
@end
@implementation RBClassicTestDefaults
- (NSDictionary *)dictionaryRepresentation {
    return [[NSUserDefaults standardUserDefaults] persistentDomainForName:_rb_domain] ?: @{};
}
- (id)objectForKey:(NSString *)key {return [self dictionaryRepresentation][key];}
- (void)setObject:(id)value forKey:(NSString *)key {
    NSMutableDictionary *domain=[[self dictionaryRepresentation] mutableCopy];
    if(value)domain[key]=value;else [domain removeObjectForKey:key];
    [[NSUserDefaults standardUserDefaults] setPersistentDomain:domain forName:_rb_domain];
}
- (void)removeObjectForKey:(NSString *)key {[self setObject:nil forKey:key];}
- (void)removePersistentDomainForName:(NSString *)name {
    if([_rb_domain isEqual:name])[[NSUserDefaults standardUserDefaults] removePersistentDomainForName:name];
}
- (BOOL)synchronize {return [[NSUserDefaults standardUserDefaults] synchronize];}
@end

NSUserDefaults *RBDefaultsForTests(NSString *name) {
    RBClassicTestDefaults *test=[RBClassicTestDefaults new];
    test.rb_domain=name;
    return test;
}

@implementation NSData (RBClassic)
- (instancetype)initRBBase64:(NSString *)input options:(NSUInteger)options {
    NSData *ascii=[input dataUsingEncoding:NSASCIIStringEncoding];
    if(!ascii || ascii.length>16u*1024u*1024u)return nil;
    NSMutableData *bytes=[NSMutableData dataWithLength:(ascii.length/4+1)*3];
    size_t count=0;
    if(!RBClassicDecode(ascii.bytes,ascii.length,options!=0,bytes.mutableBytes,&count))return nil;
    return [self initWithBytes:bytes.bytes length:count];
}
@end
#endif
