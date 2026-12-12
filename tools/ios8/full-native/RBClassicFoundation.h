#pragma once
#ifdef RB_IOS6
#import <UIKit/UIKit.h>

// Use app-specific selectors. Never install a replacement IMP for a system
// selector (the same classic executable can also run on a newer OS).
@interface NSArray<__covariant ObjectType> (RBClassic)
@property(nonatomic,readonly) ObjectType rb_firstObject;
@end
@interface NSString (RBClassic)
- (BOOL)rb_containsString:(NSString *)part;
- (NSString *)rb_stringByRemovingPercentEncoding;
- (CGRect)rb_boundingRectWithSize:(CGSize)size options:(NSStringDrawingOptions)options
                      attributes:(NSDictionary *)attributes context:(id)context;
@end
@interface UIView (RBClassic)
@property(nonatomic,strong) UIColor *rb_tintColor;
@end
NSUserDefaults *RBDefaultsForTests(NSString *name);
@interface NSData (RBClassic)
- (instancetype)initRBBase64:(NSString *)input options:(NSUInteger)options;
@end
#ifndef RB_CLASSIC_IMPLEMENTATION
#define firstObject rb_firstObject
#define containsString rb_containsString
#define stringByRemovingPercentEncoding rb_stringByRemovingPercentEncoding
#define boundingRectWithSize rb_boundingRectWithSize
#define tintColor rb_tintColor
#define initWithBase64EncodedString initRBBase64
#define NSDataBase64DecodingIgnoreUnknownCharacters 1U
#define UITableViewCellSelectionStyleDefault UITableViewCellSelectionStyleBlue
#define UIButtonTypeSystem UIButtonTypeCustom
#endif
#else
#import <Foundation/Foundation.h>
static inline NSUserDefaults *RBDefaultsForTests(NSString *name) {
    return [[NSUserDefaults alloc] initWithSuiteName:name];
}
#endif
