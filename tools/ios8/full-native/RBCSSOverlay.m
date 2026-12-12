#import "RBCSSOverlay.h"
#import "RBCustomCSS.h"
#import "RBUserFonts.h"
#import "RBReadingUI.h"
#import "RBLocalization.h"
#import <DTCoreText/DTCoreTextConstants.h>
#import <math.h>

static RBCSSError RBParseOverlay(id source,RBCSSSheet *sheet,unsigned *line) {
    if(![source isKindOfClass:[NSString class]]||[source length]>RBCSSMaxBytes)return RBCSSSizeLimit;
    NSData *utf8=[source dataUsingEncoding:NSUTF8StringEncoding];
    if(!utf8)return RBCSSSyntaxError;
    return RBCSSParse(utf8.bytes,utf8.length,sheet,line);
}

NSString *RBValidatedCustomCSS(NSDictionary *options) {
    id css=options[@"customCSS"];
    if(![css isKindOfClass:[NSString class]]||![css length]||![options[@"overlayVersion"] isEqual:@1])return @"";
    // Reading margins and controls repeatedly validate the same preferences.
    static NSString *lastValid;
    @synchronized([RBCSSOverlay class]){
        if(![css isEqual:lastValid]){
            RBCSSSheet sheet;
            if(RBParseOverlay(css,&sheet,NULL)!=RBCSSValid)return @"";
            lastValid=[css copy];
        }
        return lastValid;
    }
}

static NSString *RBReason(RBCSSError reason) {
    switch(reason){
        case RBCSSSizeLimit:return RBL(@"Use at most 8 KiB of CSS.");
        case RBCSSRuleLimit:return RBL(@"Use at most 64 rules.");
        case RBCSSCommentError:return RBL(@"Close the comment with */.");
        case RBCSSSelectorError:return RBL(@"Use one supported element, .class or element.class per rule.");
        case RBCSSPropertyError:return RBL(@"Unsupported property. Use font, text, color or spacing controls.");
        case RBCSSValueError:return RBL(@"Unsupported value or unit. Check the allowed range.");
        default:return RBL(@"Check the braces, colons and semicolons.");
    }
}

static CGFloat RBLinearChannel(CGFloat c) {
    return c<=.04045?c/12.92:pow((c+.055)/1.055,2.4);
}
static CGFloat RBLuminance(UIColor *color) {
    CGFloat r,g,b,a;
    if(![color getRed:&r green:&g blue:&b alpha:&a]){
        if(![color getWhite:&r alpha:&a])return 0;
        b=g=r;
    }
    return .2126*RBLinearChannel(r)+.7152*RBLinearChannel(g)+.0722*RBLinearChannel(b);
}

static BOOL RBSpecified(RBCSSStyle style,RBCSSProperty property) {
    return (style.specified&(1u<<property))!=0;
}
static CGFloat RBLength(RBCSSStyle style,RBCSSProperty property,CGFloat base) {
    return style.values[property]*((style.relative&(1u<<property))?base:1);
}

@implementation RBCSSOverlay {
    RBCSSSheet _sheet;
    NSDictionary *_options;
    RBUserFont *_font;
    NSMutableArray *_styles;
    NSMutableDictionary *_indices;
    NSMutableDictionary *_traits;
    CGFloat _background;
}

- (instancetype)initWithOptions:(NSDictionary *)options {
    if((self=[super init])){
        _options=[options copy];_font=[RBUserFont fontForID:options[@"importedFontID"]];
        NSString *source=options[@"customCSS"];
        if([options[@"overlayVersion"] isEqual:@1]&&source){
            unsigned line=1;
            RBCSSError error=RBParseOverlay(source,&_sheet,&line);
            if(error!=RBCSSValid)_diagnostic=[NSString stringWithFormat:@"%@ %u · %@",RBL(@"Line"),line,RBReason(error)];
        }
        if(_sheet.count||_font){
            _traits=[NSMutableDictionary dictionary];
            _background=RBLuminance(RBReadingBackground(options));
        }
    }
    return self;
}

// DTCoreText propagates custom HTML attributes over the element's text.
// Separate keys per depth preserve inheritance when selectors are nested.
// Only integer tokens cross the XML boundary, never the reader's CSS.
- (void)markDocument:(xmlDocPtr)document {
    if(!_sheet.count||!document)return;
    _indices=[NSMutableDictionary dictionary];_styles=[NSMutableArray array];
    xmlNodePtr root=xmlDocGetRootElement(document),node=root;
    unsigned depth=0;
    while(node){
        if(node->type==XML_ELEMENT_NODE){
            xmlChar *classes=xmlGetProp(node,(const xmlChar *)"class");
            RBCSSStyle style=RBCSSMatch(&_sheet,(const char *)node->name,(const char *)classes);
            if(classes)xmlFree(classes);
            if(style.specified){
                NSData *value=[NSData dataWithBytes:&style length:sizeof(style)];
                NSString *index=_indices[value];
                if(!index){
                    index=[@(_styles.count) stringValue];_indices[value]=index;[_styles addObject:value];
                }
                NSString *key=[NSString stringWithFormat:@"data-rb-style-%06u",depth];
                xmlSetProp(node,(const xmlChar *)key.UTF8String,(const xmlChar *)index.UTF8String);
            }
        }
        if(node->children&&node->type==XML_ELEMENT_NODE){node=node->children;depth++;continue;}
        while(node!=root&&!node->next){node=node->parent;depth--;}
        if(node==root)break;
        node=node->next;
    }
    _indices=nil;
}

- (void)apply:(RBCSSStyle)style attributes:(NSDictionary *)attrs range:(NSRange)range to:(NSMutableAttributedString *)text {
    if(attrs[NSAttachmentAttributeName]||!(style.specified||_font))return;
    UIFont *font=attrs[NSFontAttributeName];
    CGFloat size=font?font.pointSize:[_options[@"fontSize"] doubleValue];
    if(RBSpecified(style,RBCSSSize))size=MAX(12,MIN(64,RBLength(style,RBCSSSize,size)));
    if(font&&(_font||(style.specified&((1u<<RBCSSColor)-1)))){
        NSNumber *bits=_traits[font.fontName];
        if(!bits){
#ifdef RB_IOS6
            bits=@(RBClassicFontTraits(font));
#else
            bits=@(font.fontDescriptor.symbolicTraits);
#endif
            _traits[font.fontName]=bits;
        }
        CTFontSymbolicTraits traits=bits.unsignedIntValue;
        if(RBSpecified(style,RBCSSWeight))traits=style.values[RBCSSWeight]?traits|kCTFontBoldTrait:traits&~kCTFontBoldTrait;
        if(RBSpecified(style,RBCSSItalic))traits=style.values[RBCSSItalic]?traits|kCTFontItalicTrait:traits&~kCTFontItalicTrait;
        if(UIAccessibilityIsBoldTextEnabled())traits|=kCTFontBoldTrait;
        NSString *family=_options[@"fontFamily"];
        BOOL override=RBSpecified(style,RBCSSFamily);
        if(override)family=RBReadingFontFamilies()[(NSUInteger)style.values[RBCSSFamily]];
        UIFont *newFont=override?nil:[_font fontWithSize:size traits:traits];
        newFont=newFont?:RBReadingFont(family,size,(UIFontDescriptorSymbolicTraits)traits);
        if(newFont)[text addAttribute:NSFontAttributeName value:newFont range:range];
    }
    if(RBSpecified(style,RBCSSColor)&&!attrs[DTLinkAttribute]){
        unsigned rgb=(unsigned)style.values[RBCSSColor];
        UIColor *ink=[UIColor colorWithRed:(rgb>>16)/255.0 green:((rgb>>8)&255)/255.0 blue:(rgb&255)/255.0 alpha:1];
        CGFloat foreground=RBLuminance(ink);
        if((MAX(foreground,_background)+.05)/(MIN(foreground,_background)+.05)>=4.5)
            [text addAttribute:NSForegroundColorAttributeName value:ink range:range];
    }
    if(style.specified>>RBCSSAlign){
        NSMutableParagraphStyle *paragraph=[attrs[NSParagraphStyleAttributeName] mutableCopy]?:[NSMutableParagraphStyle new];
        if(RBSpecified(style,RBCSSAlign)){
            const NSTextAlignment alignments[]={NSTextAlignmentLeft,NSTextAlignmentCenter,NSTextAlignmentRight,NSTextAlignmentJustified};
            paragraph.alignment=alignments[(unsigned)style.values[RBCSSAlign]];
        }
        if(RBSpecified(style,RBCSSLineHeight)){
            paragraph.lineHeightMultiple=style.values[RBCSSLineHeight];
            paragraph.minimumLineHeight=paragraph.maximumLineHeight=0;
        }
        if(RBSpecified(style,RBCSSMarginLeft))paragraph.headIndent=paragraph.firstLineHeadIndent=MIN(64,RBLength(style,RBCSSMarginLeft,size));
        if(RBSpecified(style,RBCSSMarginRight))paragraph.tailIndent=-MIN(64,RBLength(style,RBCSSMarginRight,size));
        if(RBSpecified(style,RBCSSMarginTop))paragraph.paragraphSpacingBefore=MIN(96,RBLength(style,RBCSSMarginTop,size));
        if(RBSpecified(style,RBCSSMarginBottom))paragraph.paragraphSpacing=MIN(96,RBLength(style,RBCSSMarginBottom,size));
        [text addAttribute:NSParagraphStyleAttributeName value:paragraph range:range];
    }
}

- (NSAttributedString *)applyToText:(NSAttributedString *)source {
    if((!_sheet.count&&!_font)||!source.length)return source;
    NSMutableAttributedString *text=[source mutableCopy];
    [source enumerateAttributesInRange:NSMakeRange(0,source.length) options:0 usingBlock:^(NSDictionary *attrs,NSRange range,BOOL *stop){
        RBCSSStyle style={0};
        NSDictionary *markers=attrs[DTCustomAttributesAttribute];
        if(self->_sheet.count)for(NSString *key in [markers.allKeys sortedArrayUsingSelector:@selector(compare:)]){
            if(![key hasPrefix:@"data-rb-style-"])continue;
            NSUInteger index=[markers[key] integerValue];
            if(index<self->_styles.count){
                NSData *data=self->_styles[index];
                RBCSSStyle item;[data getBytes:&item length:sizeof(item)];RBCSSMerge(&style,&item);
            }
        }
        [self apply:style attributes:attrs range:range to:text];
    }];
    return text;
}

- (NSAttributedString *)preview {
    NSMutableAttributedString *preview=[NSMutableAttributedString new];
    RBCSSStyle body=RBCSSMatch(&_sheet,"body",NULL);
    for(NSString *sample in @[@"Call me Ishmael.\n",@"Some years ago, never mind how long precisely…\n",@"Français · Ελληνικά · العربية · हिन्दी · 中文"]){
        NSUInteger index=preview.length;
        RBCSSStyle style=body;
        RBCSSStyle element=RBCSSMatch(&_sheet,index?"p":"h1",index?"lead":NULL);
        RBCSSMerge(&style,&element);
        NSMutableParagraphStyle *paragraph=[NSMutableParagraphStyle new];
        paragraph.lineHeightMultiple=[_options[@"lineHeightMultiple"] doubleValue];
        UIFont *font=RBReadingFont(_options[@"fontFamily"],[_options[@"fontSize"] doubleValue],0);
        NSDictionary *attrs=@{NSFontAttributeName:font,NSParagraphStyleAttributeName:paragraph,NSForegroundColorAttributeName:RBReadingForeground(_options)};
        [preview appendAttributedString:[[NSAttributedString alloc] initWithString:sample attributes:attrs]];
        [self apply:style attributes:attrs range:NSMakeRange(index,sample.length) to:preview];
    }
    return preview;
}
@end
