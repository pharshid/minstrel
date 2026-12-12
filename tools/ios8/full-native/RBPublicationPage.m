#import "RBPublicationPage.h"
#import "RBPackageInspection.h"
#import "RBNativeImage.h"
#import "RBSMILTree.h"
#import "RBLocalization.h"
#import <math.h>

static NSString *Trim(NSString *text) {
    return [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}
static NSString *String(const xmlChar *text) {
    return text?[NSString stringWithUTF8String:(const char *)text]:@"";
}
static BOOL Is(xmlNodePtr node,const char *name) {
    return node&&node->type==XML_ELEMENT_NODE&&xmlStrEqual(node->name,BAD_CAST name);
}
static NSError *PageError(NSString *reason) {
    return [NSError errorWithDomain:@"Minstrel.Page" code:1 userInfo:@{NSLocalizedDescriptionKey:reason}];
}
static CGFloat Pixels(NSString *value,CGFloat fallback) {
    if(!value.length)return fallback;
    NSScanner *number=[NSScanner scannerWithString:value];double result=0;
    if(![number scanDouble:&result]||!isfinite(result)||fabs(result)>8192)return fallback;
    [number scanString:@"px" intoString:NULL];
    return number.isAtEnd?(CGFloat)result:fallback;
}
static NSDictionary *Pairs(NSString *raw,NSString *delimiter,NSString *separator) {
    NSMutableDictionary *out=[NSMutableDictionary dictionary];
    if(raw.length>16384)return out;
    for(NSString *pair in [raw componentsSeparatedByString:delimiter]){
        NSRange colon=[pair rangeOfString:separator];if(colon.location==NSNotFound)continue;
        NSString *name=Trim([pair substringToIndex:colon.location]).lowercaseString;
        NSString *value=Trim([pair substringFromIndex:NSMaxRange(colon)]);
        if(name.length&&value.length)out[name]=value;
    }
    return out;
}
static void Rules(NSString *css,NSMutableDictionary *rules) {
    if(!css.length||css.length>128*1024)return;
    for(NSString *block in [css componentsSeparatedByString:@"}"]){
        NSRange brace=[block rangeOfString:@"{"];
        if(brace.location==NSNotFound||rules.count>=256)continue;
        NSDictionary *declarations=Pairs([block substringFromIndex:brace.location+1],@";",@":");
        for(NSString *key in [[block substringToIndex:brace.location] componentsSeparatedByString:@","]){
            NSString *selector=Trim(key);if(!selector.length||rules.count>=256)continue;
            rules[selector]=declarations;
        }
    }
}

typedef struct {
    __unsafe_unretained NSString *member;
    __unsafe_unretained RBPublicationPage *page;
    __unsafe_unretained NSMutableArray *cues;
} RBTimingContext;

static bool CollectTiming(const RBSMILPar *par,void *opaque) {
    RBTimingContext *context=opaque;
    RBPublicationPage *page=context->page;
    NSArray *parts=[String(par->text) componentsSeparatedByString:@"#"];
    if(parts.count!=2||[parts[1] length]>4096)return true;
    NSString *path=RBPackageReference(context->member,parts[0]);
    NSString *fragment=[parts[1] stringByRemovingPercentEncoding];
    if(![path isEqual:page.path]||!fragment.length||!page.anchors[fragment])return true;
    NSUInteger offset=[page.anchors[fragment] unsignedIntegerValue];
    if(offset>=page.text.length)return true;
    NSRange snippet=[page.text rangeOfComposedCharacterSequencesForRange:NSMakeRange(offset,MIN(64,page.text.length-offset))];
    NSString *resource=RBPackageReference(context->member,String(par->audio));
    if(!resource)return true;
    NSString *time=par->hasEnd?[NSString stringWithFormat:@"%.2f – %.2f s",par->begin,par->end]:
        [NSString stringWithFormat:@"%.2f s",par->begin];
    [context->cues addObject:@{@"title":[page.text substringWithRange:snippet],@"detail":[time stringByAppendingFormat:@" · %@",resource.lastPathComponent],
        @"fragment":fragment,@"time":@(par->begin),@"resource":resource}];
    return context->cues.count<4096;
}

@interface RBPublicationPage ()
@property(nonatomic,strong) RBPublicationModel *book;
@property(nonatomic,strong) NSMutableDictionary *styles, *ids;
@property(nonatomic,strong) NSMutableArray *drawings, *targets;
@property(nonatomic,strong) NSMutableString *source;
@property(nonatomic) NSUInteger nodes, pixels, images;
@property(nonatomic) BOOL fixed;
@property(nonatomic) CGFloat top;
@end
@implementation RBPublicationPage

- (void)inspectHead:(xmlNodePtr)head {
    NSUInteger sheets=0;
    for(xmlNodePtr n=head->children;n;n=n->next){
        if(Is(n,"meta")&&[RBPackageAttribute(n,"name").lowercaseString isEqual:@"viewport"]){
            NSString *content=[RBPackageAttribute(n,"content") stringByReplacingOccurrencesOfString:@";" withString:@","];
            NSDictionary *dimensions=Pairs(content,@",",@"=");
            CGFloat width=Pixels(dimensions[@"width"],0),height=Pixels(dimensions[@"height"],0);
            if(width>=32&&height>=32)_viewport=CGSizeMake(width,height);
        }
        if(Is(n,"style")&&sheets++<4){
            xmlChar *text=xmlNodeGetContent(n);Rules(String(text),self.styles);xmlFree(text);
        }else if(Is(n,"link")&&[RBPackageAttribute(n,"rel") isEqual:@"stylesheet"]&&sheets++<4){
            NSString *member=RBPackageReference(_path,RBPackageAttribute(n,"href"));
            NSData *bytes=[self.book dataForAsset:member limit:128*1024 error:nil];
            if(bytes)Rules([[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding],self.styles);
        }
    }
}

- (NSDictionary *)styleForNode:(xmlNodePtr)n identifier:(NSString *)identifier {
    NSMutableDictionary *style=[NSMutableDictionary dictionary];
    [style addEntriesFromDictionary:self.styles[String(n->name)]?:@{}];
    for(NSString *token in [RBPackageAttribute(n,"class") componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]])
        [style addEntriesFromDictionary:self.styles[[@"." stringByAppendingString:token]]?:@{}];
    if(identifier.length)[style addEntriesFromDictionary:self.styles[[@"#" stringByAppendingString:identifier]]?:@{}];
    [style addEntriesFromDictionary:Pairs(RBPackageAttribute(n,"style"),@";",@":")];
    return style;
}
- (UIImage *)image:(NSString *)member error:(NSError **)error {
    if(self.pixels>=1600000||self.images++>=12)return nil;
    NSUInteger maximum=MIN(1200,(NSUInteger)floor(sqrt(1600000-self.pixels)));
    if(maximum<64)return nil;
    NSData *data=[self.book dataForAsset:member limit:16*1024*1024 error:error];if(!data)return nil;
    UIImage *image=[RBNativeImage pageImageForData:data svg:[member.pathExtension.lowercaseString isEqual:@"svg"] maximum:maximum error:error];
    self.pixels+=(NSUInteger)ceil(image.size.width*image.size.height);
    return image;
}
- (void)append:(NSString *)s {
    if(!s.length)return;
    NSCharacterSet *space=[NSCharacterSet whitespaceAndNewlineCharacterSet];
    for(NSString *word in [s componentsSeparatedByCharactersInSet:space]){
        if(word.length)[self.source appendString:word];
        if(self.source.length&&![self.source hasSuffix:@" "]&&![self.source hasSuffix:@"\n"])[self.source appendString:@" "];
    }
    if(![space characterIsMember:[s characterAtIndex:s.length-1]]&&[self.source hasSuffix:@" "])
        [self.source deleteCharactersInRange:NSMakeRange(self.source.length-1,1)];
}
- (BOOL)visit:(xmlNodePtr)n depth:(NSUInteger)depth inside:(BOOL)inside {
    if(depth>64||++self.nodes>50000||self.source.length>500000||self.drawings.count>256)return NO;
    if(n->type==XML_TEXT_NODE||n->type==XML_CDATA_SECTION_NODE){[self append:String(n->content)];return YES;}
    if(n->type!=XML_ELEMENT_NODE)return YES;
    NSString *tag=String(n->name);
    if([@[@"script",@"style",@"object",@"iframe",@"embed",@"audio",@"video",@"canvas"] containsObject:tag]){
        _notice=RBL(@"Embedded media and active content are unavailable in this view.");return YES;
    }
    NSString *identifier=RBPackageAttribute(n,"id");
    NSDictionary *style=self.fixed?[self styleForNode:n identifier:identifier]:nil;
    if([style[@"display"] isEqual:@"none"]||[style[@"visibility"] isEqual:@"hidden"])return YES;
    BOOL positioned=[style[@"position"] isEqual:@"absolute"];
    BOOL paragraph=[@[@"p",@"h1",@"h2",@"h3",@"h4",@"h5",@"h6",@"li",@"figcaption",@"blockquote",@"tr"] containsObject:tag];
    BOOL boundary=paragraph||positioned||Is(n,"br")||Is(n,"div")||Is(n,"section");
    if(boundary&&self.source.length&&![self.source hasSuffix:@"\n"])[self.source appendString:@"\n"];
    NSUInteger offset=self.source.length;
    if(identifier.length&&identifier.length<=4096){
        if(self.ids[identifier])return NO;
        self.ids[identifier]=@(offset);
    }
    BOOL layer=self.fixed&&!inside&&(paragraph||positioned);
    NSString *alt=nil;UIImage *image=nil;
    if(Is(n,"img")||Is(n,"image")){
        NSString *ref=RBPackageAttribute(n,Is(n,"img")?"src":"href");
        if(!ref&&Is(n,"image")){
            xmlChar *xlink=xmlGetNsProp(n,BAD_CAST "href",BAD_CAST "http://www.w3.org/1999/xlink");
            ref=String(xlink);xmlFree(xlink);
        }
        alt=RBPackageAttribute(n,"alt")?:RBPackageAttribute(n,"aria-label")?:ref.lastPathComponent;
        if(self.fixed){
            NSError *error=nil;
            image=[self image:RBPackageReference(_path,ref) error:&error];
            if(!image)_notice=error.localizedDescription?:RBL(@"Image missing or page image budget reached.");
            layer=YES;
        }
        [self append:alt.length?alt:RBL(@"Image")];
    }else{
        for(xmlNodePtr child=n->children;child;child=child->next)
            if(![self visit:child depth:depth+1 inside:inside||layer])return NO;
    }
    NSString *href=Is(n,"a")?RBPackageAttribute(n,"href"):nil;
    if(href.length&&href.length<=4096&&self.targets.count<256){
        NSArray *parts=[href componentsSeparatedByString:@"#"];
        NSString *target=[parts[0] length]?RBPackageReference(_path,parts[0]):_path;
        NSString *fragment=parts.count>1?[parts[1] stringByRemovingPercentEncoding]:@"";
        if(parts.count<=2&&target&&fragment){
            NSString *title=Trim([self.source substringWithRange:NSMakeRange(offset,MIN(160,self.source.length-offset))]);
            [self.targets addObject:@{@"title":title.length?title:href,@"path":target,@"fragment":fragment}];
        }
    }
    if(layer&&offset<self.source.length){
        // A wrapper around an illustration is not a second text layer.
        NSDictionary *last=self.drawings.lastObject;
        if(!image&&last&&[last[@"offset"] unsignedIntegerValue]>=offset)return YES;
        CGFloat size=MAX(8,MIN(256,Pixels(style[@"font-size"],[tag hasPrefix:@"h"]?32:21)));
        CGFloat x=Pixels(style[@"left"]?:RBPackageAttribute(n,"x"),0);
        CGFloat y=Pixels(style[@"top"]?:RBPackageAttribute(n,"y"),positioned?0:self.top);
        CGFloat width=MAX(1,Pixels(style[@"width"]?:RBPackageAttribute(n,"width"),_viewport.width-x));
        NSString *content=Trim([self.source substringFromIndex:offset]);
        CGFloat fit=image?width*image.size.height/MAX(1,image.size.width):
            [content sizeWithFont:[UIFont systemFontOfSize:size] constrainedToSize:CGSizeMake(MAX(1,width-16),8192)].height+16;
        CGFloat height=MAX(1,MIN(8192,Pixels(style[@"height"]?:RBPackageAttribute(n,"height"),fit)));
        CGRect frame=CGRectMake(x,y,width,height);
        if(!positioned)self.top=y+height;
        if(CGRectGetMaxY(frame)>_viewport.height+1)_notice=RBL(@"Some content extends beyond the declared viewport.");
        NSMutableDictionary *item=[@{@"offset":@(offset),@"end":@(self.source.length),@"frame":[NSValue valueWithCGRect:frame],
                                    @"text":content,@"size":@(size),@"style":style?:@{}} mutableCopy];
        if(image)item[@"image"]=image;
        [self.drawings addObject:item];
    }
    if(Is(n,"th")||Is(n,"td"))[self.source appendString:@"   "];
    if(boundary&&![self.source hasSuffix:@"\n"])[self.source appendString:@"\n"];
    return YES;
}
- (BOOL)read:(RBPublicationModel *)book item:(NSDictionary *)item error:(NSError **)error {
    _path=item[@"path"];self.book=book;
    if(item[@"diagnostic"]){if(error)*error=PageError(item[@"diagnostic"]);return NO;}
    self.fixed=[item[@"layout"] isEqual:@"pre-paginated"];
    if(![item[@"type"] isEqual:@"application/xhtml+xml"]){
        UIImage *image=[self image:_path error:error];if(!image)return NO;
        _viewport=image.size;
        _layers=@[@{@"image":image,@"text":_path.lastPathComponent,@"frame":[NSValue valueWithCGRect:(CGRect){CGPointZero,_viewport}]}];
        _text=@"";_anchors=@{};_links=@[];return YES;
    }
    NSData *bytes=[book dataForAsset:_path limit:RBPackageXMLLimit error:error];
    if(!bytes)return NO;
    xmlDocPtr doc=RBReadPublicationXML(bytes);
    self.source=[NSMutableString string];self.styles=[NSMutableDictionary dictionary];
    self.drawings=[NSMutableArray array];self.targets=[NSMutableArray array];self.ids=[NSMutableDictionary dictionary];
    xmlNodePtr root=doc?xmlDocGetRootElement(doc):NULL,body=NULL;
    if(Is(root,"html"))for(xmlNodePtr node=root->children;node;node=node->next){
        if(Is(node,"head")&&self.fixed)[self inspectHead:node];
        if(Is(node,"body"))body=node;
    }
    NSString *reason=nil;
    if(!body)reason=RBL(@"The page has no readable XHTML body.");
    else if(self.fixed&&!_viewport.width)reason=RBL(@"The fixed page needs numeric viewport width and height.");
    else if(![self visit:body depth:0 inside:NO])reason=RBL(@"The page has duplicate IDs or exceeds the layout limits.");
    else if(self.fixed&&!self.drawings.count)reason=RBL(@"No supported image or positioned text on this fixed page.");
    xmlFreeDoc(doc);
    if(reason){if(error)*error=PageError(reason);return NO;}
    _text=[self.source copy];_anchors=[self.ids copy];_layers=[self.drawings copy];_links=[self.targets copy];
    self.source=nil;self.ids=nil;self.drawings=nil;self.targets=nil;self.styles=nil;
    // Resolve shared SMIL by the actual text path and verified fragment.
    // The main reader remains the only narration transport.
    if([item[@"smil"] length]){
        NSString *member=item[@"smil"];
        NSData *bytes=[book dataForAsset:member limit:RBPackageXMLLimit error:nil];
        xmlDocPtr smil=RBReadPublicationXML(bytes);
        NSMutableArray *cues=[NSMutableArray array];
        RBTimingContext context={member,self,cues};size_t count=0;
        RBSMILStatus status=RBSMILVisitDocument(smil,12000,CollectTiming,&context,&count);
        if(status==RBSMILOK)_timings=[cues copy];
        else _notice=RBL(@"Media overlay times could not be resolved for this section.");
        xmlFreeDoc(smil);
    }
    if(self.fixed&&!_notice)_notice=RBL(@"Basic fixed layout. Complex styling may differ.");
    return YES;
}
+ (instancetype)readModel:(RBPublicationModel *)book occurrence:(NSUInteger)index error:(NSError **)error {
    RBPublicationPage *page=[self new];
    if(index>=book.spine.count||![page read:book item:book.spine[index] error:error])return nil;
    page.book=nil;return page;
}
@end
