#import "RBReaderStyle.h"
#import "RBReadingUI.h"
#import <dispatch/dispatch.h>
#import <math.h>

static BOOL RBNightAppearance(NSDictionary *options) {return [options[@"theme"] isEqual:@"night"];}
UIColor *RBReaderAccent(NSDictionary *options) {
    return RBNightAppearance(options)?[UIColor colorWithRed:0.56 green:0.78 blue:0.97 alpha:1]:[UIColor colorWithRed:0.13 green:0.35 blue:0.56 alpha:1];
}
UIColor *RBReaderSecondary(NSDictionary *options) {return [UIColor colorWithWhite:RBNightAppearance(options)?0.74:0.36 alpha:1];}
UIColor *RBReaderSeparator(NSDictionary *options) {return [UIColor colorWithWhite:RBNightAppearance(options)?0.30:0.84 alpha:1];}
static void RBIconLine(UIBezierPath *path,CGFloat x1,CGFloat y1,CGFloat x2,CGFloat y2) {
    [path moveToPoint:CGPointMake(x1,y1)];[path addLineToPoint:CGPointMake(x2,y2)];
}
UIImage *RBReaderIcon(NSString *name,CGFloat side) {
    if(!name.length||!isfinite(side)||side<=0||side>256)return nil;
    static NSCache *cache;static dispatch_once_t once;dispatch_once(&once,^{cache=[NSCache new];cache.countLimit=96;});
    NSString *key=[NSString stringWithFormat:@"%@-%.2f",name,side];UIImage *cached=[cache objectForKey:key];if(cached)return cached;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side,side),NO,0);
    CGContextRef context=UIGraphicsGetCurrentContext();if(!context){UIGraphicsEndImageContext();return nil;}
    CGContextScaleCTM(context,side/24.0,side/24.0);
#ifdef RB_IOS6
    // Classic UIImage has no template rendering. This blue contrasts against
    // paper, sepia and night surfaces, including icons replaced during play.
    UIColor *ink=[UIColor colorWithRed:.13 green:.45 blue:.67 alpha:1];
#else
    UIColor *ink=[UIColor blackColor];
#endif
    [ink set];
    UIBezierPath *path=[UIBezierPath bezierPath];path.lineWidth=1.75;path.lineCapStyle=kCGLineCapRound;path.lineJoinStyle=kCGLineJoinRound;BOOL recognized=YES;
    if([name isEqual:@"library"]){
        [path appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(3,4,5,16) cornerRadius:1]];
        [path appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(9.5,4,4.5,16) cornerRadius:1]];
        RBIconLine(path,17,4,21,19);RBIconLine(path,15.7,4.4,19.5,19.7);
        RBIconLine(path,4.5,8,6.5,8);RBIconLine(path,11,16,12.5,16);
    }else if([name isEqual:@"contents"]){
        for(NSUInteger i=0;i<3;i++){CGFloat y=6+i*6;RBIconLine(path,8,y,21,y);[[UIBezierPath bezierPathWithOvalInRect:CGRectMake(2.5,y-1,2,2)] fill];}
    }else if([name isEqual:@"appearance"]){
        UIFont *font=[UIFont fontWithName:@"Georgia" size:18]?:[UIFont systemFontOfSize:18];
#ifdef RB_IOS6
        CGSize size=[@"Aa" sizeWithFont:font];
        [@"Aa" drawAtPoint:CGPointMake((24-size.width)/2,(24-size.height)/2) withFont:font];
#else
        NSDictionary *attributes=@{NSFontAttributeName:font,NSForegroundColorAttributeName:ink};
        CGSize size=[@"Aa" sizeWithAttributes:attributes];[@"Aa" drawAtPoint:CGPointMake((24-size.width)/2,(24-size.height)/2) withAttributes:attributes];
#endif
    }else if([name isEqual:@"help"]){
        [path appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(3,3,18,18)]];
#ifdef RB_IOS6
        [@"?" drawAtPoint:CGPointMake(8,3) withFont:[UIFont boldSystemFontOfSize:14]];
#else
        [@"?" drawAtPoint:CGPointMake(8,3) withAttributes:@{NSFontAttributeName:[UIFont boldSystemFontOfSize:14],NSForegroundColorAttributeName:ink}];
#endif
    }else if([name isEqual:@"more"]){
        for(NSUInteger i=0;i<3;i++)[[UIBezierPath bezierPathWithOvalInRect:CGRectMake(4+i*7,10.5,3,3)] fill];
    }else if([name isEqual:@"back"]||[name isEqual:@"forward"]){
        BOOL forward=[name isEqual:@"forward"];CGFloat x=forward?8:16,tip=forward?15:9;
        [path moveToPoint:CGPointMake(x,4)];[path addLineToPoint:CGPointMake(tip,12)];[path addLineToPoint:CGPointMake(x,20)];
    }else if([name isEqual:@"play"]){
        [path moveToPoint:CGPointMake(8,4)];[path addLineToPoint:CGPointMake(20,12)];[path addLineToPoint:CGPointMake(8,20)];[path closePath];[path fill];[path removeAllPoints];
    }else if([name isEqual:@"pause"]){
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(6,4,4,16) cornerRadius:0.6] fill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(14,4,4,16) cornerRadius:0.6] fill];
    }else if([name isEqual:@"skip-back"]||[name isEqual:@"skip-forward"]){
        BOOL forward=[name isEqual:@"skip-forward"];if(!forward){CGContextTranslateCTM(context,24,0);CGContextScaleCTM(context,-1,1);}
        [path addArcWithCenter:CGPointMake(12,13) radius:8 startAngle:-M_PI_4 endAngle:M_PI*1.5 clockwise:YES];
        [path moveToPoint:CGPointMake(8,1)];[path addLineToPoint:CGPointMake(12,5)];[path addLineToPoint:CGPointMake(8,9)];[path stroke];[path removeAllPoints];
        if(!forward){CGContextTranslateCTM(context,24,0);CGContextScaleCTM(context,-1,1);}
        NSString *number=forward?@"30":@"15";
#ifdef RB_IOS6
        [number drawInRect:CGRectMake(5,8,14,12) withFont:[UIFont boldSystemFontOfSize:8.5]
            lineBreakMode:NSLineBreakByClipping alignment:NSTextAlignmentCenter];
#else
        NSMutableParagraphStyle *style=[NSMutableParagraphStyle new];style.alignment=NSTextAlignmentCenter;
        [number drawInRect:CGRectMake(5,8.5,14,10) withAttributes:@{NSFontAttributeName:[UIFont boldSystemFontOfSize:8.5],NSForegroundColorAttributeName:ink,NSParagraphStyleAttributeName:style}];
#endif
    }else if([name isEqual:@"bookmark"]){
        [path moveToPoint:CGPointMake(6,3)];[path addLineToPoint:CGPointMake(18,3)];[path addLineToPoint:CGPointMake(18,21)];[path addLineToPoint:CGPointMake(12,17)];[path addLineToPoint:CGPointMake(6,21)];[path closePath];
    }else if([name isEqual:@"search"]){
        [path appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(3,3,13,13)]];RBIconLine(path,14.4,14.4,21,21);
    }else if([name isEqual:@"scroll-up"]||[name isEqual:@"scroll-down"]){
        BOOL up=[name isEqual:@"scroll-up"];
        RBIconLine(path,6,up?15:9,12,up?9:15);RBIconLine(path,12,up?9:15,18,up?15:9);
    }else if([name isEqual:@"check"]){
        RBIconLine(path,5,12,10,17);RBIconLine(path,10,17,19,7);
    }else if([name isEqual:@"close"]){RBIconLine(path,6,6,18,18);RBIconLine(path,18,6,6,18);
    }else if([name isEqual:@"follow"]){
        [path appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(6,6,12,12)]];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(10,10,4,4)] fill];
        RBIconLine(path,12,2,12,5);RBIconLine(path,12,19,12,22);RBIconLine(path,2,12,5,12);RBIconLine(path,19,12,22,12);
    }else if([name isEqual:@"headphones"]){
        [path addArcWithCenter:CGPointMake(12,12) radius:8 startAngle:M_PI endAngle:0 clockwise:YES];
        [path appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(3,11,4,9) cornerRadius:1.5]];
        [path appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(17,11,4,9) cornerRadius:1.5]];
    }else if([name isEqual:@"caption"]){
        [path appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(2,4,20,16) cornerRadius:2]];
        RBIconLine(path,6,9,18,9);RBIconLine(path,6,13,18,13);RBIconLine(path,6,16,13,16);
    }else if([name isEqual:@"expand"]||[name isEqual:@"collapse"]){
        BOOL expand=[name isEqual:@"expand"];
        for(NSUInteger i=0;i<4;i++){CGContextSaveGState(context);CGContextTranslateCTM(context,12,12);CGContextRotateCTM(context,i*M_PI_2);CGContextTranslateCTM(context,-12,-12);
            UIBezierPath *corner=[UIBezierPath bezierPath];corner.lineWidth=1.75;corner.lineCapStyle=kCGLineCapRound;corner.lineJoinStyle=kCGLineJoinRound;
            if(expand){[corner moveToPoint:CGPointMake(4,9)];[corner addLineToPoint:CGPointMake(4,4)];[corner addLineToPoint:CGPointMake(9,4)];}
            else{[corner moveToPoint:CGPointMake(3,8)];[corner addLineToPoint:CGPointMake(8,8)];[corner addLineToPoint:CGPointMake(8,3)];}[corner stroke];CGContextRestoreGState(context);}
    }else if([name isEqual:@"settings"]){
        for(NSUInteger i=0;i<3;i++){CGFloat y=5+i*7,x=i==1?15:8;RBIconLine(path,3,y,x-2,y);RBIconLine(path,x+2,y,21,y);[path appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(x-2,y-2,4,4)]];}
    }else if([name isEqual:@"download"]){
        RBIconLine(path,12,3,12,15);[path moveToPoint:CGPointMake(7,10)];[path addLineToPoint:CGPointMake(12,15)];[path addLineToPoint:CGPointMake(17,10)];
        [path moveToPoint:CGPointMake(4,16)];[path addLineToPoint:CGPointMake(4,21)];[path addLineToPoint:CGPointMake(20,21)];[path addLineToPoint:CGPointMake(20,16)];
    }else if([name isEqual:@"note"]){
        [path moveToPoint:CGPointMake(17,3)];[path addLineToPoint:CGPointMake(21,7)];[path addLineToPoint:CGPointMake(9,19)];[path addLineToPoint:CGPointMake(3,21)];[path addLineToPoint:CGPointMake(5,15)];[path closePath];RBIconLine(path,15,5,19,9);RBIconLine(path,5,15,9,19);
    }else if([name isEqual:@"moon"]){
        [path moveToPoint:CGPointMake(16.7,3.8)];[path addCurveToPoint:CGPointMake(19.8,18.1) controlPoint1:CGPointMake(10,5.2) controlPoint2:CGPointMake(11,16.3)];
        [path addCurveToPoint:CGPointMake(3.2,12) controlPoint1:CGPointMake(13.5,24.5) controlPoint2:CGPointMake(3.2,20.2)];[path addCurveToPoint:CGPointMake(16.7,3.8) controlPoint1:CGPointMake(3.2,4.7) controlPoint2:CGPointMake(10.3,0.2)];[path closePath];
    }else recognized=NO;
    [path stroke];UIImage *image=recognized?UIGraphicsGetImageFromCurrentImageContext():nil;UIGraphicsEndImageContext();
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
    // A light overlaid fill would obscure an untinted glyph on night paper.
    // Keep the edge bright to distinguish selection and touch feedback.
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
