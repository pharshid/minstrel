#import "RBBookAppearance.h"
#import "RBCSSOverlay.h"
#import "RBBookIdentity.h"
#import "RBReadingUI.h"
#import <math.h>

static NSDictionary *RBUpgradeLegacyTypography(NSDictionary *options) {
    if(![options isKindOfClass:[NSDictionary class]]||[options[@"typographyProfileVersion"] isEqual:@35])return options;
    NSDictionary *legacy=@{@"fontFamily":@"Georgia",@"fontSize":@23,@"lineHeightMultiple":@1,@"horizontalMargin":@36,@"verticalMargin":@16};
    for(NSString *key in legacy)if(![options[key] isEqual:legacy[key]])return options;
    NSMutableDictionary *updated=[options mutableCopy];NSDictionary *defaults=RBValidatedReadingOptions(nil);
    for(NSString *key in legacy)updated[key]=defaults[key];
    return updated;
}

@implementation RBBookAppearanceStore {
    NSUserDefaults *_defaults;
    NSDictionary *_defaultOptions;
}
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults fallback:(NSDictionary *)fallback {
    if((self=[super init])){_defaults=defaults;_defaultOptions=RBValidatedReadingOptions(RBUpgradeLegacyTypography(fallback));}
    return self;
}
- (NSDictionary *)defaultOptions {return _defaultOptions;}
- (NSString *)keyForBook:(NSString *)book {
    return book.length&&book.length<4096?[@"RBBookAppearance.v1." stringByAppendingString:book]:nil;
}
- (NSDictionary *)optionsForBook:(NSString *)book {
    NSString *key=[self keyForBook:book];id stored=key?[_defaults objectForKey:key]:nil;
    if(!stored&&key){
        // Old preferences lack a timestamp. Migrate only when all matching
        // legacy aliases agree; retain conflicting originals for recovery.
        NSString *prefix=@"RBBookAppearance.v1.";
        NSDictionary *candidate=nil;BOOL conflict=NO;
        NSDictionary *all=[_defaults dictionaryRepresentation];
        for(NSString *old in all){
            if(![old hasPrefix:prefix]||[old isEqual:key])continue;
            NSString *identity=[old substringFromIndex:prefix.length];
            NSString *stable=RBStableBookKey(identity);
            if(![stable isEqual:book]||[identity isEqual:stable]||![all[old] isKindOfClass:[NSDictionary class]])continue;
            NSDictionary *options=RBValidatedReadingOptions(RBUpgradeLegacyTypography(all[old]));
            if(candidate&&![candidate isEqual:options]){conflict=YES;break;}
            candidate=options;
        }
        if(candidate&&!conflict){[self saveOptions:candidate forBook:book];stored=[_defaults objectForKey:key];}
    }
    if(![stored isKindOfClass:[NSDictionary class]])return _defaultOptions;
    NSMutableDictionary *merged=[_defaultOptions mutableCopy];[merged addEntriesFromDictionary:RBUpgradeLegacyTypography(stored)];
    // A corrupt saved overlay must never keep the book from opening.
    id source=stored[@"customCSS"];
    if(source&&![source isEqual:@""]&&!RBValidatedCustomCSS(stored).length){
        merged[@"overlayVersion"]=@1;
        merged[@"customCSS"]=stored[@"previousCSS"]?:@"";
    }
    return RBValidatedReadingOptions(merged);
}
- (void)saveOptions:(NSDictionary *)options forBook:(NSString *)book {
    NSString *key=[self keyForBook:book];if(!key)return;
    NSMutableDictionary *stored=[RBValidatedReadingOptions(options) mutableCopy];stored[@"typographyProfileVersion"]=@35;
    id saved=[_defaults objectForKey:key];
    NSDictionary *old=[saved isKindOfClass:[NSDictionary class]]?saved:nil;
    NSString *previous=RBValidatedCustomCSS(old);
    if([previous isEqual:stored[@"customCSS"]])previous=RBValidatedCustomCSS(@{@"customCSS":old[@"previousCSS"]?:@"",@"overlayVersion":@1});
    if(previous.length&&[stored[@"customCSS"] length])stored[@"previousCSS"]=previous;
    [_defaults setObject:stored forKey:key];
}
@end

@implementation RBBrightnessSession {
    id<RBBrightnessTarget> _target;
    BOOL _overriding;
    CGFloat _baseline,_applied;
}
- (instancetype)initWithTarget:(id<RBBrightnessTarget>)target {
    if((self=[super init]))_target=target;return self;
}
- (BOOL)overriding {return _overriding;}
- (void)applyOptions:(NSDictionary *)options active:(BOOL)active {
    NSDictionary *valid=RBValidatedReadingOptions(options);
    if(!active||![valid[@"brightnessMode"] isEqual:@"manual"]){[self restore];return;}
    CGFloat current=_target.brightness;
    if(!isfinite(current))return;
    if(!_overriding||fabs(current-_applied)>.015)_baseline=current;
    CGFloat requested=[valid[@"brightness"] doubleValue];
    // UIScreen on older iPads can still report the previous brightness on
    // this turn of the run loop. Remember the value we asked the screen to
    // apply, not a stale readback that would lose ownership after it settles.
    _applied=requested;_overriding=YES;_target.brightness=requested;
}
- (void)restore {
    if(!_overriding)return;
    CGFloat current=_target.brightness;
    _overriding=NO;
    // A resignation can precede the first screen update. Supersede that
    // pending write even when the baseline is still visible. Leave any
    // distinct brightness chosen outside the reader alone.
    if(current==_baseline||fabs(current-_applied)<=.015)_target.brightness=_baseline;
}
@end

UIInterfaceOrientationMask RBReadingOrientationMask(BOOL locked,UIInterfaceOrientation orientation) {
    if(!locked)return UIInterfaceOrientationMaskAll;
    switch(orientation){
        case UIInterfaceOrientationPortrait:return UIInterfaceOrientationMaskPortrait;
        case UIInterfaceOrientationPortraitUpsideDown:return UIInterfaceOrientationMaskPortraitUpsideDown;
        case UIInterfaceOrientationLandscapeLeft:return UIInterfaceOrientationMaskLandscapeLeft;
        case UIInterfaceOrientationLandscapeRight:return UIInterfaceOrientationMaskLandscapeRight;
        default:return UIInterfaceOrientationMaskAll;
    }
}
UIEdgeInsets RBReadingMargins(NSDictionary *options) {
    NSDictionary *valid=RBValidatedReadingOptions(options);
    CGFloat horizontal=[valid[@"horizontalMargin"] doubleValue],vertical=[valid[@"verticalMargin"] doubleValue];
    return UIEdgeInsetsMake(vertical,horizontal,vertical,horizontal);
}
BOOL RBReadingRenderOptionsDiffer(NSDictionary *a,NSDictionary *b) {
    NSDictionary *x=RBValidatedReadingOptions(a),*y=RBValidatedReadingOptions(b);
    for(NSString *key in @[@"fontFamily",@"fontSize",@"lineHeightMultiple",@"theme",@"horizontalMargin",@"verticalMargin",@"importedFontID",@"customCSS"])
        if(![x[key] isEqual:y[key]])return YES;
    return NO;
}
