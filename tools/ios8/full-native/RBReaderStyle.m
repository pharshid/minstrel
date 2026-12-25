#import "RBReaderStyle.h"
#import "RBReadingUI.h"
#import "RBIconPaths.h"
#import <dispatch/dispatch.h>
#import <math.h>
#include <stdlib.h>
#include <string.h>

static BOOL RBNightAppearance(NSDictionary *options) {return [options[@"theme"] isEqual:@"night"];}
UIColor *RBReaderAccent(NSDictionary *options) {
    return RBNightAppearance(options)?[UIColor colorWithRed:0.56 green:0.78 blue:0.97 alpha:1]:[UIColor colorWithRed:0.13 green:0.35 blue:0.56 alpha:1];
}
UIColor *RBReaderSecondary(NSDictionary *options) {return [UIColor colorWithWhite:RBNightAppearance(options)?0.74:0.36 alpha:1];}
UIColor *RBReaderSeparator(NSDictionary *options) {return [UIColor colorWithWhite:RBNightAppearance(options)?0.30:0.84 alpha:1];}
// Append generated absolute M, L, C and Z commands to a path.
static void RBAppendIconPath(UIBezierPath *path,const char *text) {
    char op=0;
    while(*text){
        if(*text>='A'&&*text<='Z')op=*text++;
        if(op=='Z'){[path closePath];continue;}
        CGFloat v[6]={0};NSUInteger count=op=='C'?6:2;
        for(NSUInteger i=0;i<count;i++){char *end=NULL;v[i]=(CGFloat)strtod(text,&end);if(end==text)return;text=end;}
        CGPoint point=CGPointMake(v[count-2],v[count-1]);
        if(op=='M')[path moveToPoint:point];
        else if(op=='L')[path addLineToPoint:point];
        else if(op=='C')[path addCurveToPoint:point controlPoint1:CGPointMake(v[0],v[1]) controlPoint2:CGPointMake(v[2],v[3])];
        else return;
    }
}
UIImage *RBReaderIcon(NSString *name,CGFloat side) {
    return RBReaderIconForOptions(name,side,nil);
}
UIImage *RBReaderIconForOptions(NSString *name,CGFloat side,NSDictionary *options) {
    if(!name.length||!isfinite(side)||side<=0||side>256)return nil;
    static NSCache *cache;static dispatch_once_t once;dispatch_once(&once,^{cache=[NSCache new];cache.countLimit=96;});
    NSString *key=[NSString stringWithFormat:@"%@-%.2f-%d",name,side,(int)RBNightAppearance(options)];
    UIImage *cached=[cache objectForKey:key];if(cached)return cached;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side,side),NO,0);
    CGContextRef context=UIGraphicsGetCurrentContext();if(!context){UIGraphicsEndImageContext();return nil;}
    CGContextScaleCTM(context,side/24.0,side/24.0);
#ifdef RB_IOS6
    // Classic UIImage does not inherit the control's tint.
    UIColor *ink=RBReaderAccent(options);
#else
    UIColor *ink=[UIColor blackColor];
#endif
    [ink set];
    BOOL recognized=NO;const char *wanted=name.UTF8String;
    for(size_t i=0;i<sizeof(RBIconPaths)/sizeof(*RBIconPaths);i++){
        if(strcmp(RBIconPaths[i].name,wanted))continue;
        UIBezierPath *stroke=[UIBezierPath bezierPath],*fill=[UIBezierPath bezierPath];
        stroke.lineWidth=2;stroke.lineCapStyle=kCGLineCapRound;stroke.lineJoinStyle=kCGLineJoinRound;
        RBAppendIconPath(stroke,RBIconPaths[i].stroke);RBAppendIconPath(fill,RBIconPaths[i].fill);
        [stroke stroke];[fill fill];recognized=YES;break;
    }
    UIImage *image=recognized?UIGraphicsGetImageFromCurrentImageContext():nil;UIGraphicsEndImageContext();
#ifndef RB_IOS6
    image=[image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
#endif
    if(image)[cache setObject:image forKey:key];return image;
}
void RBStyleActionButton(UIButton *button,NSString *iconName,NSString *visibleTitle,NSString *accessibilityLabel) {
    [button setImage:RBReaderIcon(iconName,24) forState:UIControlStateNormal];[button setTitle:visibleTitle forState:UIControlStateNormal];
    button.titleLabel.font=[UIFont systemFontOfSize:16];button.titleLabel.numberOfLines=1;button.titleLabel.adjustsFontSizeToFitWidth=YES;button.titleLabel.minimumScaleFactor=0.9;
#ifdef RB_IOS6
    // A custom button would otherwise default to white text on a light panel.
    [button setTitleColor:RBReaderAccent(nil) forState:UIControlStateNormal];
#endif
    button.imageView.contentMode=UIViewContentModeCenter;
    BOOL paired=iconName.length&&visibleTitle.length;
    button.contentEdgeInsets=UIEdgeInsetsMake(0,paired?8:4,0,paired?8:4);
    button.imageEdgeInsets=UIEdgeInsetsMake(0,paired?-2:0,0,paired?2:0);
    button.titleEdgeInsets=UIEdgeInsetsMake(0,paired?3:0,0,paired?-3:0);
    button.isAccessibilityElement=YES;button.accessibilityLabel=accessibilityLabel?:visibleTitle;button.accessibilityTraits=UIAccessibilityTraitButton;button.exclusiveTouch=YES;
}
// A stretchable plate leaves four points of transparent clearance on every
// side. The entire UIButton frame remains available to touches and VoiceOver.
// Explicit images avoid the iOS 8 synthesized system selected background.
static UIImage *RBReaderPlate(UIColor *fill,UIColor *stroke,BOOL primary) {
    static NSCache *cache;static dispatch_once_t once;
    dispatch_once(&once,^{cache=[NSCache new];cache.countLimit=128;});
    CGFloat scale=MAX(1,[UIScreen mainScreen].scale);
    NSString *key=[NSString stringWithFormat:@"%@|%@|%d|%g",fill,stroke,primary,scale];
    UIImage *cached=[cache objectForKey:key];if(cached)return cached;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(44,44),NO,scale);
    CGFloat margin=primary?6:4,weight=1/scale;
    CGRect rect=CGRectInset(CGRectMake(0,0,44,44),margin+weight/2,margin+weight/2);
    UIBezierPath *path=[UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:primary?15:7];
    [fill setFill];[path fill];
    [stroke setStroke];path.lineWidth=weight;[path stroke];
    UIImage *image=UIGraphicsGetImageFromCurrentImageContext();
#ifndef RB_IOS6
    image=[image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
#endif
    image=[image resizableImageWithCapInsets:UIEdgeInsetsMake(20,20,20,20) resizingMode:UIImageResizingModeStretch];
    UIGraphicsEndImageContext();if(image)[cache setObject:image forKey:key];return image;
}
static void RBSetReaderButtonStates(UIButton *button, RBReaderButtonStyle style, BOOL toggle, BOOL selected, NSDictionary *options) {
    if(!button)return;
    UIColor *accent=RBReaderAccent(options),*secondary=RBReaderSecondary(options),*rule=RBReaderSeparator(options),*clear=[UIColor clearColor];
    BOOL primary=style==RBReaderButtonPrimary,chip=style==RBReaderButtonChip;
    UIColor *plate=accent;
#ifdef RB_IOS6
    // Keep the background dark behind light, theme-specific glyphs.
    if(RBNightAppearance(options))plate=[UIColor colorWithRed:.15 green:.22 blue:.32 alpha:1];
#endif
    UIColor *offFill=chip?[plate colorWithAlphaComponent:.025]:clear;
    UIColor *offStroke=chip?[rule colorWithAlphaComponent:.65]:clear;
    UIColor *onFill=[plate colorWithAlphaComponent:primary?.20:.13];
    UIColor *onStroke=[accent colorWithAlphaComponent:primary?.42:.58];
    UIImage *normal=RBReaderPlate(primary||selected?onFill:offFill,primary||selected?onStroke:offStroke,primary);
    UIImage *active=RBReaderPlate([plate colorWithAlphaComponent:primary?.28:.18],[accent colorWithAlphaComponent:.65],primary);
    UIImage *pressed=RBReaderPlate([plate colorWithAlphaComponent:.28],[accent colorWithAlphaComponent:.78],primary);
    UIImage *disabled=RBReaderPlate(clear,chip?[rule colorWithAlphaComponent:.28]:clear,primary);
    NSArray *images=@[normal,active,pressed,pressed,disabled,disabled];
    NSArray *states=@[@(UIControlStateNormal),@(UIControlStateSelected),@(UIControlStateHighlighted),@(UIControlStateHighlighted|UIControlStateSelected),@(UIControlStateDisabled),@(UIControlStateDisabled|UIControlStateSelected)];
    for(NSUInteger i=0;i<states.count;i++){
        UIControlState state=[states[i] unsignedIntegerValue];
        if([button backgroundImageForState:state]!=images[i])[button setBackgroundImage:images[i] forState:state];
    }
    button.backgroundColor=clear;button.layer.borderWidth=0;button.layer.cornerRadius=0;button.layer.masksToBounds=NO;
    button.adjustsImageWhenHighlighted=NO;button.adjustsImageWhenDisabled=YES;button.showsTouchWhenHighlighted=NO;
    button.selected=toggle&&selected;button.tintColor=accent;
    [button setTitleColor:toggle&&!selected&&chip?RBReadingForeground(options):accent forState:UIControlStateNormal];
    [button setTitleColor:accent forState:UIControlStateSelected];
    [button setTitleColor:accent forState:UIControlStateHighlighted];
    [button setTitleColor:secondary forState:UIControlStateDisabled];
    [button setTitleColor:secondary forState:UIControlStateDisabled|UIControlStateSelected];
    button.accessibilityTraits=UIAccessibilityTraitButton|(toggle&&selected?UIAccessibilityTraitSelected:0);
}
void RBStyleInsetButton(UIButton *button,RBReaderButtonStyle style,NSDictionary *options) {
    RBSetReaderButtonStates(button,style,NO,NO,options);
}
void RBStyleToggleButton(UIButton *button,BOOL selected,NSDictionary *options) {
    RBSetReaderButtonStates(button,[button titleForState:UIControlStateNormal].length?RBReaderButtonChip:RBReaderButtonQuiet,YES,selected,options);
}
UIImage *RBReaderSliderThumb(NSDictionary *options,BOOL pressed) {
    static NSCache *cache;static dispatch_once_t once;
    dispatch_once(&once,^{cache=[NSCache new];cache.countLimit=12;});
    UIColor *accent=RBReaderAccent(options),*background=RBReadingBackground(options);
    NSString *key=[NSString stringWithFormat:@"%@|%@|%d",accent,background,pressed];
    UIImage *image=[cache objectForKey:key];if(image)return image;
    // Transparent 24pt canvas around a 14pt visible thumb; the native slider
    // remains 44pt tall and keeps its existing adjustment/seek semantics.
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(24,24),NO,0);
    CGFloat inset=pressed?3:5;
    UIBezierPath *path=[UIBezierPath bezierPathWithOvalInRect:CGRectInset(CGRectMake(0,0,24,24),inset,inset)];
    [accent setFill];[path fill];[background setStroke];path.lineWidth=1/[UIScreen mainScreen].scale;[path stroke];
    image=UIGraphicsGetImageFromCurrentImageContext();
#ifndef RB_IOS6
    image=[image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
#endif
    UIGraphicsEndImageContext();if(image)[cache setObject:image forKey:key];return image;
}
UIColor *RBReaderNarrationHighlight(NSDictionary *options) {
    // The overlay is above the text. Keep its alpha low enough that glyphs
    // remain legible even in night mode and the cue does not become a lamp.
    return RBNightAppearance(options)?[UIColor colorWithRed:.85 green:.65 blue:.18 alpha:.18]:
        [UIColor colorWithRed:1 green:.81 blue:.20 alpha:.22];
}
void RBStyleToggleSwitch(UISwitch *toggle,NSDictionary *options) {
    if(!toggle)return;
    toggle.onTintColor=RBReaderAccent(options);
    toggle.tintColor=RBReaderSeparator(options);
    toggle.thumbTintColor=[UIColor whiteColor];
}
void RBStyleNavigationController(UINavigationController *navigation) {
    navigation.navigationBar.translucent=NO;navigation.toolbar.translucent=NO;
#ifdef RB_IOS6
    // The classic tint colors the bar itself. UIKit uses the alpha channel
    // of bar-button symbols to draw their light foreground on a dark bar.
    navigation.navigationBar.barStyle=UIBarStyleBlack;
    navigation.toolbar.barStyle=UIBarStyleBlack;
    navigation.navigationBar.tintColor=RBReaderAccent(nil);
    navigation.toolbar.tintColor=RBReaderAccent(nil);
    navigation.navigationBar.titleTextAttributes=@{UITextAttributeTextColor:[UIColor whiteColor],
        UITextAttributeFont:[UIFont boldSystemFontOfSize:17]};
#else
    navigation.navigationBar.tintColor=RBReaderAccent(nil);navigation.navigationBar.barTintColor=[UIColor colorWithWhite:0.98 alpha:1];
    navigation.navigationBar.titleTextAttributes=@{NSForegroundColorAttributeName:[UIColor colorWithWhite:0.13 alpha:1],NSFontAttributeName:[UIFont boldSystemFontOfSize:17]};
    navigation.toolbar.tintColor=RBReaderAccent(nil);
#endif
}
void RBStyleTableView(UITableView *table) {
    table.backgroundColor=[UIColor colorWithWhite:0.97 alpha:1];table.separatorColor=RBReaderSeparator(nil);
    table.rowHeight=56;
#ifdef RB_IOS6
    table.backgroundView=nil;
#else
    table.tintColor=RBReaderAccent(nil);
    table.separatorInset=UIEdgeInsetsMake(0,20,0,20);table.estimatedRowHeight=56;
    table.layoutMargins=UIEdgeInsetsMake(0,20,0,20);
#endif
    if(!table.tableFooterView)table.tableFooterView=[UIView new];
}
void RBStyleCell(UITableViewCell *cell) {
    cell.textLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];cell.textLabel.textColor=[UIColor colorWithWhite:0.13 alpha:1];
    cell.detailTextLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];cell.detailTextLabel.textColor=RBReaderSecondary(nil);
    cell.backgroundColor=[UIColor whiteColor];
#ifndef RB_IOS6
    cell.tintColor=RBReaderAccent(nil);
    cell.separatorInset=UIEdgeInsetsMake(0,20,0,20);cell.preservesSuperviewLayoutMargins=NO;cell.layoutMargins=UIEdgeInsetsMake(0,20,0,20);
#endif
    UIView *selected=[UIView new];selected.backgroundColor=[RBReaderAccent(nil) colorWithAlphaComponent:.09];cell.selectedBackgroundView=selected;
}
