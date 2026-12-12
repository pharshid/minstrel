#import "RBNativeImage.h"
#import <ImageIO/ImageIO.h>
#import <CommonCrypto/CommonDigest.h>
#import <libxml/parser.h>
#import <libxml/tree.h>
#import <sys/stat.h>
#import <math.h>
#import <ctype.h>

static NSString *RBImageString(const xmlChar *value){return value?[NSString stringWithUTF8String:(const char *)value]:nil;}
static NSString *RBImageProperty(xmlNodePtr node,const char *name){xmlChar *v=xmlGetProp(node,(const xmlChar *)name);NSString *s=RBImageString(v);if(v)xmlFree(v);return s;}
static BOOL RBImageIs(xmlNodePtr node,const char *name){return node&&node->type==XML_ELEMENT_NODE&&xmlStrEqual(node->name,(const xmlChar *)name);}
static NSString *RBImageErrorDomain=@"Minstrel.NativeImage";
static NSError *RBImageError(NSString *reason){return [NSError errorWithDomain:RBImageErrorDomain code:1 userInfo:@{NSLocalizedDescriptionKey:reason?:@"Image unavailable"}];}
static CGFloat RBImageBound(double x,double low,double high,double fallback){return isfinite(x)&&x>0?MAX(low,MIN(high,x)):fallback;}
static CGSize RBImageMaximum(CGSize size){return CGSizeMake(RBImageBound(size.width,24,1024,640),RBImageBound(size.height,24,1024,480));}
static CGSize RBImageFit(CGSize source,CGSize maximum){CGFloat scale=MIN(1,MIN(maximum.width/source.width,maximum.height/source.height));return CGSizeMake(MAX(1,ceil(source.width*scale)),MAX(1,ceil(source.height*scale)));}
static BOOL RBImageNumbers(NSString *source,CGFloat *out,NSUInteger capacity,NSUInteger *count){
    const char *p=source.UTF8String;NSUInteger n=0;if(!p)return NO;
    while(*p){while(*p&&(isspace((unsigned char)*p)||*p==','))p++;if(!*p)break;
        char *end=NULL;double v=strtod(p,&end);if(end==p||!isfinite(v)||fabs(v)>10000000||n>=capacity)return NO;
        out[n++]=(CGFloat)v;p=end;
    }if(count)*count=n;return YES;
}
static BOOL RBImageScalar(NSString *source,CGFloat fallback,CGFloat *out){
    if(!source.length){*out=fallback;return YES;}NSString *s=[source stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if([s hasSuffix:@"px"])s=[s substringToIndex:s.length-2];CGFloat values[1];NSUInteger n=0;
    if(!RBImageNumbers(s,values,1,&n)||n!=1)return NO;*out=values[0];return YES;
}
static BOOL RBImageArc(CGMutablePathRef path,CGPoint start,CGFloat rx,CGFloat ry,CGFloat degrees,BOOL large,BOOL sweep,CGPoint end){
    rx=fabs(rx);ry=fabs(ry);if(rx<0.00001||ry<0.00001){CGPathAddLineToPoint(path,NULL,end.x,end.y);return YES;}
    if(fabs(start.x-end.x)<0.00001&&fabs(start.y-end.y)<0.00001)return YES;
    double phi=degrees*M_PI/180,cp=cos(phi),sp=sin(phi),dx=(start.x-end.x)/2,dy=(start.y-end.y)/2;
    double xp=cp*dx+sp*dy,yp=-sp*dx+cp*dy,l=xp*xp/(rx*rx)+yp*yp/(ry*ry);
    if(l>1){rx*=sqrt(l);ry*=sqrt(l);}double rx2=rx*rx,ry2=ry*ry;
    double denominator=rx2*yp*yp+ry2*xp*xp;if(denominator<=0)return NO;
    double coefficient=(large==sweep?-1:1)*sqrt(MAX(0,(rx2*ry2-rx2*yp*yp-ry2*xp*xp)/denominator));
    double cxp=coefficient*rx*yp/ry,cyp=-coefficient*ry*xp/rx;
    double cx=cp*cxp-sp*cyp+(start.x+end.x)/2,cy=sp*cxp+cp*cyp+(start.y+end.y)/2;
    double ux=(xp-cxp)/rx,uy=(yp-cyp)/ry,vx=(-xp-cxp)/rx,vy=(-yp-cyp)/ry;
    double theta=atan2(uy,ux),delta=atan2(ux*vy-uy*vx,ux*vx+uy*vy);
    if(!sweep&&delta>0)delta-=2*M_PI;if(sweep&&delta<0)delta+=2*M_PI;
    NSUInteger pieces=(NSUInteger)ceil(fabs(delta)/(M_PI/2));if(pieces<1||pieces>4)return NO;
    for(NSUInteger i=0;i<pieces;i++){
        double a=theta+delta*i/pieces,b=theta+delta*(i+1)/pieces,k=4.0/3.0*tan((b-a)/4);
        double x1=cos(a)-k*sin(a),y1=sin(a)+k*cos(a),x2=cos(b)+k*sin(b),y2=sin(b)-k*cos(b),x3=cos(b),y3=sin(b);
        CGPathAddCurveToPoint(path,NULL,cx+cp*rx*x1-sp*ry*y1,cy+sp*rx*x1+cp*ry*y1,cx+cp*rx*x2-sp*ry*y2,cy+sp*rx*x2+cp*ry*y2,cx+cp*rx*x3-sp*ry*y3,cy+sp*rx*x3+cp*ry*y3);
    }return YES;
}
static CGPathRef RBImagePath(NSString *data){
    if(!data.length||data.length>1024*1024)return NULL;
    const char *p=data.UTF8String;CGMutablePathRef path=CGPathCreateMutable();CGPoint point=CGPointZero,start=CGPointZero,control=CGPointZero;
    char command=0,previous=0;NSUInteger operations=0;BOOL valid=YES,hasStart=NO;
    while(*p&&valid){
        while(*p&&(isspace((unsigned char)*p)||*p==','))p++;if(!*p)break;
        if(isalpha((unsigned char)*p))command=*p++;else if(!command){valid=NO;break;}
        BOOL relative=islower((unsigned char)command);char upper=toupper((unsigned char)command);
        if(++operations>150000||(!hasStart&&upper!='M')){valid=NO;break;}
        if(upper=='Z'){CGPathCloseSubpath(path);point=start;control=point;previous='Z';command=0;continue;}
        NSUInteger count=upper=='M'||upper=='L'||upper=='T'?2:(upper=='H'||upper=='V'?1:(upper=='C'?6:(upper=='S'||upper=='Q'?4:(upper=='A'?7:0))));
        if(!count){valid=NO;break;}double values[7];
        for(NSUInteger i=0;i<count;i++){
            while(*p&&(isspace((unsigned char)*p)||*p==','))p++;char *end=NULL;values[i]=strtod(p,&end);
            if(end==p||!isfinite(values[i])||fabs(values[i])>10000000){valid=NO;break;}p=end;
        }if(!valid)break;
        CGPoint origin=relative?point:CGPointZero;
        CGPoint next=count>=2?CGPointMake(origin.x+values[count-2],origin.y+values[count-1]):point;
        if(upper=='M'){point=CGPointMake(origin.x+values[0],origin.y+values[1]);CGPathMoveToPoint(path,NULL,point.x,point.y);start=point;hasStart=YES;command=relative?'l':'L';}
        else if(upper=='L'){CGPathAddLineToPoint(path,NULL,next.x,next.y);point=next;}
        else if(upper=='H'){point.x=origin.x+values[0];CGPathAddLineToPoint(path,NULL,point.x,point.y);}
        else if(upper=='V'){point.y=origin.y+values[0];CGPathAddLineToPoint(path,NULL,point.x,point.y);}
        else if(upper=='C'){control=CGPointMake(origin.x+values[2],origin.y+values[3]);CGPathAddCurveToPoint(path,NULL,origin.x+values[0],origin.y+values[1],control.x,control.y,next.x,next.y);point=next;}
        else if(upper=='S'){CGPoint first=(previous=='C'||previous=='S')?CGPointMake(point.x*2-control.x,point.y*2-control.y):point;control=CGPointMake(origin.x+values[0],origin.y+values[1]);CGPathAddCurveToPoint(path,NULL,first.x,first.y,control.x,control.y,next.x,next.y);point=next;}
        else if(upper=='Q'){control=CGPointMake(origin.x+values[0],origin.y+values[1]);CGPathAddQuadCurveToPoint(path,NULL,control.x,control.y,next.x,next.y);point=next;}
        else if(upper=='T'){control=(previous=='Q'||previous=='T')?CGPointMake(point.x*2-control.x,point.y*2-control.y):point;CGPathAddQuadCurveToPoint(path,NULL,control.x,control.y,next.x,next.y);point=next;}
        else if(upper=='A'){if((values[3]!=0&&values[3]!=1)||(values[4]!=0&&values[4]!=1)||!RBImageArc(path,point,values[0],values[1],values[2],values[3]!=0,values[4]!=0,next)){valid=NO;break;}point=next;}
        if(upper!='C'&&upper!='S'&&upper!='Q'&&upper!='T')control=point;previous=upper;
    }
    if(!valid||!hasStart){CGPathRelease(path);return NULL;}return path;
}
static NSDictionary *RBImageDeclarations(NSString *text,BOOL *valid){
    NSMutableDictionary *result=[NSMutableDictionary dictionary];
    NSSet *allowed=[NSSet setWithArray:@[@"fill",@"stroke",@"fill-opacity",@"stroke-opacity",@"opacity",@"stroke-width",@"stroke-linecap",@"stroke-linejoin",@"stroke-miterlimit",@"fill-rule",@"display",@"visibility",@"color"]];
    for(NSString *piece in [text componentsSeparatedByString:@";"]){NSString *trim=[piece stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];if(!trim.length)continue;
        NSRange colon=[trim rangeOfString:@":"];if(colon.location==NSNotFound){*valid=NO;return nil;}
        NSString *key=[[trim substringToIndex:colon.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *value=[[trim substringFromIndex:colon.location+1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if(![allowed containsObject:key]||!value.length||[value containsString:@"url("]||[value containsString:@"!"]){*valid=NO;return nil;}result[key]=value;
    }return result;
}
static NSArray *RBImageStyles(xmlNodePtr root,BOOL *valid){
    NSMutableArray *rules=[NSMutableArray array];
    for(xmlNodePtr node=root->children;node;node=node->next)if(RBImageIs(node,"style")){
        xmlChar *raw=xmlNodeGetContent(node);NSString *css=RBImageString(raw);if(raw)xmlFree(raw);
        if(css.length>16384){*valid=NO;return nil;}
        for(NSString *block in [css componentsSeparatedByString:@"}"]){NSString *trim=[block stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];if(!trim.length)continue;NSRange brace=[trim rangeOfString:@"{"];
            if(brace.location==NSNotFound){*valid=NO;return nil;}NSDictionary *styles=RBImageDeclarations([trim substringFromIndex:brace.location+1],valid);if(!*valid)return nil;
            for(NSString *selector in [[trim substringToIndex:brace.location] componentsSeparatedByString:@","]){NSString *s=[selector stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                NSString *name=([s hasPrefix:@"."]||[s hasPrefix:@"#"])?[s substringFromIndex:1]:s;
                if(!name.length||[name rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"] invertedSet]].location!=NSNotFound||rules.count>=128){*valid=NO;return nil;}
                [rules addObject:@{@"selector":s,@"styles":styles,@"specificity":@([s hasPrefix:@"#"]?100:([s hasPrefix:@"."]?10:1)),@"order":@(rules.count)}];
            }
        }
    }
    [rules sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){NSComparisonResult comparison=[a[@"specificity"] compare:b[@"specificity"]];return comparison==NSOrderedSame?[a[@"order"] compare:b[@"order"]]:comparison;}];
    return rules;
}
static CGColorRef RBImageColor(NSString *value,CGFloat opacity,BOOL *valid){
    NSString *s=[[value?:@"black" lowercaseString] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if([s isEqual:@"none"])return NULL;
    NSDictionary *names=@{@"black":@"#000000",@"white":@"#ffffff",@"red":@"#ff0000",@"green":@"#008000",@"blue":@"#0000ff",@"gray":@"#808080",@"grey":@"#808080",@"silver":@"#c0c0c0",@"yellow":@"#ffff00",@"orange":@"#ffa500",@"purple":@"#800080",@"navy":@"#000080",@"teal":@"#008080",@"transparent":@"#000000"};
    if([s isEqual:@"transparent"])opacity=0;if(names[s])s=names[s];CGFloat components[4]={0,0,0,opacity};
    if([s hasPrefix:@"#"]&&(s.length==4||s.length==7)){
        NSString *hex=[s substringFromIndex:1];if([hex rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet]].location!=NSNotFound){*valid=NO;return NULL;}
        unsigned int bits=0;[[NSScanner scannerWithString:hex] scanHexInt:&bits];
        if(s.length==4){components[0]=((bits>>8)&15)/15.0;components[1]=((bits>>4)&15)/15.0;components[2]=(bits&15)/15.0;}
        else{components[0]=((bits>>16)&255)/255.0;components[1]=((bits>>8)&255)/255.0;components[2]=(bits&255)/255.0;}
    }else if([s hasPrefix:@"rgb("]&&[s hasSuffix:@")"]){CGFloat nums[3];NSUInteger n=0;if(!RBImageNumbers([s substringWithRange:NSMakeRange(4,s.length-5)],nums,3,&n)||n!=3){*valid=NO;return NULL;}for(NSUInteger i=0;i<3;i++)components[i]=MAX(0,MIN(1,nums[i]/255));}
    else{*valid=NO;return NULL;}
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();CGColorRef color=CGColorCreate(space,components);CGColorSpaceRelease(space);return color;
}
static BOOL RBImageTransform(CGContextRef context,NSString *string){
    const char *p=string.UTF8String;if(!p)return YES;NSUInteger operations=0;
    while(*p){while(*p&&(isspace((unsigned char)*p)||*p==','))p++;if(!*p)break;const char *nameStart=p;while(isalpha((unsigned char)*p))p++;
        NSString *name=[[NSString alloc] initWithBytes:nameStart length:p-nameStart encoding:NSASCIIStringEncoding];while(isspace((unsigned char)*p))p++;if(*p++!='('||++operations>32)return NO;
        const char *valuesStart=p;while(*p&&*p!=')')p++;if(!*p)return NO;NSString *numbers=[[NSString alloc] initWithBytes:valuesStart length:p-valuesStart encoding:NSASCIIStringEncoding];p++;
        CGFloat v[6];NSUInteger n=0;if(!RBImageNumbers(numbers,v,6,&n))return NO;CGAffineTransform transform=CGAffineTransformIdentity;
        if([name isEqual:@"matrix"]&&n==6)transform=CGAffineTransformMake(v[0],v[1],v[2],v[3],v[4],v[5]);
        else if([name isEqual:@"translate"]&&(n==1||n==2))transform=CGAffineTransformMakeTranslation(v[0],n==2?v[1]:0);
        else if([name isEqual:@"scale"]&&(n==1||n==2))transform=CGAffineTransformMakeScale(v[0],n==2?v[1]:v[0]);
        else if([name isEqual:@"rotate"]&&(n==1||n==3)){if(n==3)transform=CGAffineTransformTranslate(transform,v[1],v[2]);transform=CGAffineTransformRotate(transform,v[0]*M_PI/180);if(n==3)transform=CGAffineTransformTranslate(transform,-v[1],-v[2]);}
        else if([name isEqual:@"skewX"]&&n==1)transform=CGAffineTransformMake(1,0,tan(v[0]*M_PI/180),1,0,0);
        else if([name isEqual:@"skewY"]&&n==1)transform=CGAffineTransformMake(1,tan(v[0]*M_PI/180),0,1,0,0);
        else return NO;if(!isfinite(transform.a)||!isfinite(transform.b)||!isfinite(transform.c)||!isfinite(transform.d)||fabs(transform.a)>100000||fabs(transform.b)>100000||fabs(transform.c)>100000||fabs(transform.d)>100000)return NO;CGContextConcatCTM(context,transform);
        CGAffineTransform total=CGContextGetCTM(context);if(!isfinite(total.a)||!isfinite(total.b)||!isfinite(total.c)||!isfinite(total.d)||!isfinite(total.tx)||!isfinite(total.ty)||fabs(total.a)>1e12||fabs(total.b)>1e12||fabs(total.c)>1e12||fabs(total.d)>1e12||fabs(total.tx)>1e12||fabs(total.ty)>1e12)return NO;
    }return YES;
}
static BOOL RBImageApplyViewport(CGContextRef context,CGRect viewport,CGRect viewBox,NSString *preserve){
    NSArray *raw=[(preserve?:@"xMidYMid meet") componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];NSMutableArray *tokens=[NSMutableArray array];for(NSString *part in raw)if(part.length)[tokens addObject:part];
    if(!tokens.count||tokens.count>2)return NO;NSString *align=tokens[0],*fit=tokens.count>1?tokens[1]:@"meet";
    double sx=viewport.size.width/viewBox.size.width,sy=viewport.size.height/viewBox.size.height,dx=0,dy=0;
    if(![align isEqual:@"none"]){
        if(![@[@"xMinYMin",@"xMidYMin",@"xMaxYMin",@"xMinYMid",@"xMidYMid",@"xMaxYMid",@"xMinYMax",@"xMidYMax",@"xMaxYMax"] containsObject:align]||![@[@"meet",@"slice"] containsObject:fit])return NO;
        sx=sy=[fit isEqual:@"slice"]?MAX(sx,sy):MIN(sx,sy);double spareX=viewport.size.width-viewBox.size.width*sx,spareY=viewport.size.height-viewBox.size.height*sy;
        dx=[align hasPrefix:@"xMid"]?spareX/2:([align hasPrefix:@"xMax"]?spareX:0);dy=[align hasSuffix:@"YMid"]?spareY/2:([align hasSuffix:@"YMax"]?spareY:0);
    }
    if(!isfinite(sx)||!isfinite(sy)||sx<=0||sy<=0)return NO;CGContextTranslateCTM(context,viewport.origin.x+dx,viewport.origin.y+dy);CGContextScaleCTM(context,sx,sy);CGContextTranslateCTM(context,-viewBox.origin.x,-viewBox.origin.y);return YES;
}
static CGImageRef RBImageDecodeData(NSData *data,NSUInteger maximum){
    if(!data.length||data.length>16*1024*1024)return NULL;CGImageSourceRef source=CGImageSourceCreateWithData((__bridge CFDataRef)data,NULL);if(!source)return NULL;
    NSDictionary *options=@{(id)kCGImageSourceCreateThumbnailFromImageAlways:@YES,(id)kCGImageSourceCreateThumbnailWithTransform:@YES,(id)kCGImageSourceThumbnailMaxPixelSize:@(maximum),(id)kCGImageSourceShouldCache:@NO};
    CGImageRef image=CGImageSourceCreateThumbnailAtIndex(source,0,(__bridge CFDictionaryRef)options);CFRelease(source);return image;
}
static BOOL RBImageDrawNodes(CGContextRef context,xmlNodePtr first,NSDictionary *inherited,NSArray *rules,NSUInteger depth,NSUInteger *elements){
    if(depth>32)return NO;
    NSSet *styleKeys=[NSSet setWithArray:@[@"fill",@"stroke",@"fill-opacity",@"stroke-opacity",@"opacity",@"stroke-width",@"stroke-linecap",@"stroke-linejoin",@"stroke-miterlimit",@"fill-rule",@"display",@"visibility",@"color"]];
    for(xmlNodePtr node=first;node;node=node->next){
        if(node->type!=XML_ELEMENT_NODE)continue;if(++*elements>4096)return NO;
        if(RBImageIs(node,"title")||RBImageIs(node,"desc")||RBImageIs(node,"style")||RBImageIs(node,"metadata"))continue;
        NSString *tag=RBImageString(node->name);if(![@[@"g",@"svg",@"path",@"rect",@"circle",@"ellipse",@"line",@"polyline",@"polygon",@"image"] containsObject:tag]||(depth>0&&RBImageIs(node,"svg")))return NO;
        NSMutableDictionary *styles=[inherited mutableCopy];[styles removeObjectForKey:@"opacity"];
        BOOL valid=YES;NSString *classes=RBImageProperty(node,"class"),*identifier=RBImageProperty(node,"id");NSArray *classList=[classes componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        for(xmlAttrPtr attr=node->properties;attr;attr=attr->next){NSString *key=RBImageString(attr->name);
            if([key hasPrefix:@"on"]||[@[@"filter",@"clip-path",@"mask",@"marker-start",@"marker-end",@"marker-mid",@"stroke-dasharray",@"stroke-dashoffset",@"vector-effect",@"paint-order",@"transform-origin"] containsObject:key])return NO;
            if([styleKeys containsObject:key])styles[key]=RBImageProperty(node,(const char *)attr->name);
        }
        for(NSDictionary *rule in rules){NSString *selector=rule[@"selector"];BOOL match=[selector isEqual:tag]||([selector hasPrefix:@"."]&&[classList containsObject:[selector substringFromIndex:1]])||([selector hasPrefix:@"#"]&&[identifier isEqual:[selector substringFromIndex:1]]);if(match)[styles addEntriesFromDictionary:rule[@"styles"]];}
        [styles addEntriesFromDictionary:RBImageDeclarations(RBImageProperty(node,"style")?:@"",&valid)?:@{}];if(!valid)return NO;
        NSDictionary *enums=@{@"display":@[@"inline",@"none"],@"visibility":@[@"visible",@"hidden"],@"fill-rule":@[@"nonzero",@"evenodd"],@"stroke-linecap":@[@"butt",@"round",@"square"],@"stroke-linejoin":@[@"miter",@"round",@"bevel"]};
        for(NSString *key in enums)if(styles[key]&&![enums[key] containsObject:styles[key]])return NO;
        if([styles[@"display"] isEqual:@"none"]||[styles[@"visibility"] isEqual:@"hidden"])continue;
        CGContextSaveGState(context);if(!RBImageTransform(context,RBImageProperty(node,"transform"))){CGContextRestoreGState(context);return NO;}
        CGFloat opacity=1,fillOpacity=1,strokeOpacity=1,width=1,miter=4;
        valid=RBImageScalar(styles[@"opacity"],1,&opacity)&&RBImageScalar(styles[@"fill-opacity"],1,&fillOpacity)&&RBImageScalar(styles[@"stroke-opacity"],1,&strokeOpacity)&&RBImageScalar(styles[@"stroke-width"],1,&width)&&RBImageScalar(styles[@"stroke-miterlimit"],4,&miter);
        if(!valid||opacity<0||opacity>1||fillOpacity<0||fillOpacity>1||strokeOpacity<0||strokeOpacity>1||width<0||miter<1){
            CGContextRestoreGState(context);return NO;}
        CGContextSetMiterLimit(context,miter);BOOL layer=opacity<1;if(layer){CGContextSetAlpha(context,opacity);CGContextBeginTransparencyLayer(context,NULL);}
        if(RBImageIs(node,"g")||RBImageIs(node,"svg")){valid=RBImageDrawNodes(context,node->children,styles,rules,depth+1,elements);}
        else if(RBImageIs(node,"image")){
            xmlChar *value=xmlGetNoNsProp(node,BAD_CAST "href");
            if(!value)value=xmlGetNsProp(node,BAD_CAST "href",BAD_CAST "http://www.w3.org/1999/xlink");
            NSString *href=RBImageString(value);
            if(value)xmlFree(value);
            if(!([href hasPrefix:@"data:image/png;base64,"]||[href hasPrefix:@"data:image/jpeg;base64,"])||href.length>16*1024*1024)valid=NO;
            else{NSRange comma=[href rangeOfString:@","];NSData *data=[[NSData alloc] initWithBase64EncodedString:[href substringFromIndex:comma.location+1] options:NSDataBase64DecodingIgnoreUnknownCharacters];CGImageRef image=RBImageDecodeData(data,1024);
                CGFloat x=0,y=0,w=0,h=0;valid=image&&RBImageScalar(RBImageProperty(node,"x"),0,&x)&&RBImageScalar(RBImageProperty(node,"y"),0,&y)&&RBImageScalar(RBImageProperty(node,"width"),0,&w)&&RBImageScalar(RBImageProperty(node,"height"),0,&h)&&w>0&&h>0;
                if(valid){CGContextSaveGState(context);CGContextClipToRect(context,CGRectMake(x,y,w,h));CGFloat iw=CGImageGetWidth(image),ih=CGImageGetHeight(image);valid=RBImageApplyViewport(context,CGRectMake(x,y,w,h),CGRectMake(0,0,iw,ih),RBImageProperty(node,"preserveAspectRatio"));if(valid){CGContextTranslateCTM(context,0,ih);CGContextScaleCTM(context,1,-1);CGContextDrawImage(context,CGRectMake(0,0,iw,ih),image);}CGContextRestoreGState(context);}if(image)CGImageRelease(image);
            }
        }else{
            CGPathRef path=NULL;CGMutablePathRef shape=CGPathCreateMutable();CGFloat x=0,y=0,w=0,h=0,rx=0,ry=0;
            if(RBImageIs(node,"path"))path=RBImagePath(RBImageProperty(node,"d"));
            else if(RBImageIs(node,"rect")){
                valid=RBImageScalar(RBImageProperty(node,"x"),0,&x)&&RBImageScalar(RBImageProperty(node,"y"),0,&y)&&RBImageScalar(RBImageProperty(node,"width"),0,&w)&&RBImageScalar(RBImageProperty(node,"height"),0,&h)&&RBImageScalar(RBImageProperty(node,"rx"),0,&rx)&&RBImageScalar(RBImageProperty(node,"ry"),rx,&ry)&&w>=0&&h>=0&&rx>=0&&ry>=0;
                if(!RBImageProperty(node,"rx")&&RBImageProperty(node,"ry"))rx=ry;
                if(valid){if(rx>0||ry>0){
                    UIBezierPath *rounded=[UIBezierPath bezierPathWithRoundedRect:CGRectMake(x,y,w,h)
                        byRoundingCorners:UIRectCornerAllCorners cornerRadii:CGSizeMake(MIN(rx,w/2),MIN(ry,h/2))];
                    CGPathAddPath(shape,NULL,rounded.CGPath);
                }else CGPathAddRect(shape,NULL,CGRectMake(x,y,w,h));path=CGPathCreateCopy(shape);}
            }else if(RBImageIs(node,"circle")||RBImageIs(node,"ellipse")){
                valid=RBImageScalar(RBImageProperty(node,"cx"),0,&x)&&RBImageScalar(RBImageProperty(node,"cy"),0,&y)&&RBImageScalar(RBImageProperty(node,RBImageIs(node,"circle")?"r":"rx"),0,&rx)&&RBImageScalar(RBImageIs(node,"circle")?nil:RBImageProperty(node,"ry"),rx,&ry)&&rx>=0&&ry>=0;
                if(valid){CGPathAddEllipseInRect(shape,NULL,CGRectMake(x-rx,y-ry,rx*2,ry*2));path=CGPathCreateCopy(shape);}
            }else if(RBImageIs(node,"line")){
                valid=RBImageScalar(RBImageProperty(node,"x1"),0,&x)&&RBImageScalar(RBImageProperty(node,"y1"),0,&y)&&RBImageScalar(RBImageProperty(node,"x2"),0,&w)&&RBImageScalar(RBImageProperty(node,"y2"),0,&h);
                if(valid){CGPathMoveToPoint(shape,NULL,x,y);CGPathAddLineToPoint(shape,NULL,w,h);path=CGPathCreateCopy(shape);}
            }else{NSString *points=RBImageProperty(node,"points");NSUInteger capacity=8192,n=0;CGFloat *v=calloc(capacity,sizeof(CGFloat));valid=v&&RBImageNumbers(points,v,capacity,&n)&&n>=4&&n%2==0;
                if(valid){CGPathMoveToPoint(shape,NULL,v[0],v[1]);for(NSUInteger i=2;i<n;i+=2)CGPathAddLineToPoint(shape,NULL,v[i],v[i+1]);if(RBImageIs(node,"polygon"))CGPathCloseSubpath(shape);path=CGPathCreateCopy(shape);}if(v)free(v);
            }
            CGPathRelease(shape);if(!path)valid=NO;
            NSString *fillText=styles[@"fill"]?:@"black",*strokeText=styles[@"stroke"]?:@"none";if([fillText isEqual:@"currentColor"])fillText=styles[@"color"]?:@"black";if([strokeText isEqual:@"currentColor"])strokeText=styles[@"color"]?:@"black";
            CGColorRef fill=valid?RBImageColor(fillText,fillOpacity,&valid):NULL;CGColorRef stroke=valid?RBImageColor(strokeText,strokeOpacity,&valid):NULL;
            if(valid&&path){BOOL even=[styles[@"fill-rule"] isEqual:@"evenodd"];CGContextAddPath(context,path);if(fill)CGContextSetFillColorWithColor(context,fill);if(stroke){CGContextSetStrokeColorWithColor(context,stroke);CGContextSetLineWidth(context,width);NSString *cap=styles[@"stroke-linecap"],*join=styles[@"stroke-linejoin"];CGContextSetLineCap(context,[cap isEqual:@"round"]?kCGLineCapRound:([cap isEqual:@"square"]?kCGLineCapSquare:kCGLineCapButt));CGContextSetLineJoin(context,[join isEqual:@"round"]?kCGLineJoinRound:([join isEqual:@"bevel"]?kCGLineJoinBevel:kCGLineJoinMiter));}
                if(fill&&stroke)CGContextDrawPath(context,even?kCGPathEOFillStroke:kCGPathFillStroke);else if(fill){if(even)CGContextEOFillPath(context);else CGContextFillPath(context);}else if(stroke)CGContextStrokePath(context);else CGContextBeginPath(context);
            }
            if(fill)CGColorRelease(fill);if(stroke)CGColorRelease(stroke);if(path)CGPathRelease(path);
        }
        if(layer)CGContextEndTransparencyLayer(context);CGContextRestoreGState(context);if(!valid)return NO;
    }return YES;
}
static UIImage *RBImageSVG(NSData *data,CGSize maximum,NSError **error){
    if(data.length>2*1024*1024){if(error)*error=RBImageError(@"SVG exceeds the two-megabyte limit");return nil;}
    xmlDocPtr doc=xmlReadMemory(data.bytes,(int)data.length,NULL,NULL,XML_PARSE_NONET|XML_PARSE_NOERROR|XML_PARSE_NOWARNING);
    if(!doc||doc->intSubset||doc->extSubset||!RBImageIs(xmlDocGetRootElement(doc),"svg")){if(doc)xmlFreeDoc(doc);if(error)*error=RBImageError(@"Invalid or unsupported SVG document");return nil;}
    xmlNodePtr root=xmlDocGetRootElement(doc);CGFloat box[4]={0,0,0,0};NSUInteger count=0;NSString *viewBox=RBImageProperty(root,"viewBox");BOOL valid=YES;
    if(viewBox.length)valid=RBImageNumbers(viewBox,box,4,&count)&&count==4;
    else valid=RBImageScalar(RBImageProperty(root,"width"),0,&box[2])&&RBImageScalar(RBImageProperty(root,"height"),0,&box[3]);
    if(!valid||box[2]<=0||box[3]<=0||box[2]>100000||box[3]>100000){xmlFreeDoc(doc);if(error)*error=RBImageError(@"SVG needs a bounded viewBox or dimensions");return nil;}
    CGFloat intrinsicWidth=box[2],intrinsicHeight=box[3];NSString *widthText=RBImageProperty(root,"width"),*heightText=RBImageProperty(root,"height");
    valid=RBImageScalar(widthText,box[2],&intrinsicWidth)&&RBImageScalar(heightText,box[3],&intrinsicHeight)&&intrinsicWidth>0&&intrinsicHeight>0&&intrinsicWidth<=100000&&intrinsicHeight<=100000;
    if(widthText&&!heightText)intrinsicHeight=intrinsicWidth*box[3]/box[2];else if(heightText&&!widthText)intrinsicWidth=intrinsicHeight*box[2]/box[3];
    NSArray *rules=valid?RBImageStyles(root,&valid):nil;CGSize size=RBImageFit(CGSizeMake(intrinsicWidth,intrinsicHeight),maximum);UIImage *result=nil;
    if(valid){UIGraphicsBeginImageContextWithOptions(size,NO,1);CGContextRef context=UIGraphicsGetCurrentContext();NSUInteger elements=0;
        valid=RBImageApplyViewport(context,CGRectMake(0,0,size.width,size.height),CGRectMake(box[0],box[1],box[2],box[3]),RBImageProperty(root,"preserveAspectRatio"))&&RBImageDrawNodes(context,root,@{@"fill":@"black",@"stroke":@"none"},rules,0,&elements);if(valid)result=UIGraphicsGetImageFromCurrentImageContext();UIGraphicsEndImageContext();}
    xmlFreeDoc(doc);if(!result&&error)*error=RBImageError(@"SVG uses content outside the supported static drawing subset");return result;
}
static NSString *RBImageCacheDirectory(void){return [[NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:@"NativeTextImagePreviews-v1"];}
static NSString *RBImageCacheName(NSData *data,CGSize size){CC_SHA256_CTX hash;CC_SHA256_Init(&hash);CC_SHA256_Update(&hash,data.bytes,(CC_LONG)data.length);NSString *configuration=[NSString stringWithFormat:@"native-image-v3:%.0fx%.0f",size.width,size.height];CC_SHA256_Update(&hash,configuration.UTF8String,(CC_LONG)[configuration lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);uint8_t digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256_Final(digest,&hash);NSMutableString *hex=[NSMutableString string];for(NSUInteger i=0;i<sizeof(digest);i++)[hex appendFormat:@"%02x",digest[i]];return [hex stringByAppendingPathExtension:@"png"];}
static BOOL RBImageWritePreview(UIImage *image,NSString *path){
    if(!image)return NO;NSString *directory=RBImageCacheDirectory();NSFileManager *fm=[NSFileManager defaultManager];if(![fm createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil])return NO;
    NSArray *names=[fm contentsOfDirectoryAtPath:directory error:nil];NSMutableArray *entries=[NSMutableArray array];unsigned long long bytes=0;
    for(NSString *name in names){NSString *p=[directory stringByAppendingPathComponent:name];NSDictionary *a=[fm attributesOfItemAtPath:p error:nil];if([a[NSFileType] isEqual:NSFileTypeRegular]){bytes+=[a[NSFileSize] unsignedLongLongValue];[entries addObject:@{@"path":p,@"size":a[NSFileSize],@"date":a[NSFileModificationDate]?:[NSDate distantPast]}];}}
    [entries sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){return [a[@"date"] compare:b[@"date"]];}];
    while(entries.count>48||bytes>24*1024*1024){NSDictionary *entry=entries.firstObject;[fm removeItemAtPath:entry[@"path"] error:nil];bytes-=[entry[@"size"] unsignedLongLongValue];[entries removeObjectAtIndex:0];}
    NSData *encoded=UIImagePNGRepresentation(image);return encoded&&encoded.length<=4*1024*1024&&[encoded writeToFile:path options:NSDataWritingAtomic error:nil];
}
@implementation RBNativeImage
+ (UIImage *)pageImageForData:(NSData *)data svg:(BOOL)svg maximum:(NSUInteger)maximum error:(NSError **)error {
    maximum=MIN(MAX(maximum,64u),1280u);
    if(svg)return RBImageSVG(data,CGSizeMake(maximum,maximum),error);
    CGImageRef decoded=RBImageDecodeData(data,maximum);
    if(!decoded){if(error)*error=RBImageError(@"Page image could not be decoded within the size limit");return nil;}
    UIImage *result=[UIImage imageWithCGImage:decoded];CGImageRelease(decoded);
    return result;
}
+ (NSData *)thumbnailForData:(NSData *)data svg:(BOOL)svg error:(NSError **)error {
    if(!data.length||data.length>8*1024*1024)return nil;
    CGSize maximum=CGSizeMake(160,240);
    UIImage *image=nil;
    if(svg)image=RBImageSVG(data,maximum,error);
    else {
        CGImageRef decoded=RBImageDecodeData(data,240);
        if(decoded){image=[UIImage imageWithCGImage:decoded];CGImageRelease(decoded);}
    }
    if(!image)return nil;
    CGSize size=RBImageFit(image.size,maximum);
    // Flatten transparency against a neutral backdrop and bound disk cost.
    UIGraphicsBeginImageContextWithOptions(size,YES,1);
    [[UIColor whiteColor] setFill];UIRectFill(CGRectMake(0,0,size.width,size.height));
    [image drawInRect:CGRectMake(0,0,size.width,size.height)];
    UIImage *thumbnail=UIGraphicsGetImageFromCurrentImageContext();UIGraphicsEndImageContext();
    NSData *encoded=UIImageJPEGRepresentation(thumbnail,0.82);
    if(encoded.length>48*1024)encoded=UIImageJPEGRepresentation(thumbnail,0.55);
    return encoded.length&&encoded.length<=48*1024?encoded:nil;
}
+ (NSDictionary *)placeholderWithMaximumSize:(CGSize)size reason:(NSString *)reason {
    size=RBImageMaximum(size);size=CGSizeMake(MIN(size.width,160),MIN(size.height,80));NSString *path=[RBImageCacheDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"placeholder-%.0f-%.0f.png",size.width,size.height]];
    if(![[NSFileManager defaultManager] fileExistsAtPath:path]){UIGraphicsBeginImageContextWithOptions(size,NO,1);CGContextRef c=UIGraphicsGetCurrentContext();[[UIColor colorWithWhite:.88 alpha:1] setFill];CGContextFillRect(c,CGRectMake(0,0,size.width,size.height));[[UIColor colorWithWhite:.35 alpha:1] setStroke];CGContextSetLineWidth(c,2);CGContextStrokeRect(c,CGRectMake(1,1,size.width-2,size.height-2));CGContextMoveToPoint(c,8,size.height-10);CGContextAddLineToPoint(c,size.width*.4,size.height*.4);CGContextAddLineToPoint(c,size.width*.65,size.height*.7);CGContextAddLineToPoint(c,size.width-8,12);CGContextStrokePath(c);UIImage *image=UIGraphicsGetImageFromCurrentImageContext();UIGraphicsEndImageContext();RBImageWritePreview(image,path);}
    return @{@"previewPath":path,@"path":path,@"width":@(size.width),@"height":@(size.height),@"supported":@NO,@"reason":reason?:@"Image unavailable"};
}
+ (NSDictionary *)previewForPath:(NSString *)path maximumSize:(CGSize)maximum error:(NSError **)error {
    maximum=RBImageMaximum(maximum);struct stat statBuffer;
    if(lstat(path.fileSystemRepresentation,&statBuffer)||!S_ISREG(statBuffer.st_mode)||statBuffer.st_size<=0||statBuffer.st_size>16*1024*1024){if(error)*error=RBImageError(@"Image missing or larger than sixteen megabytes");return [self placeholderWithMaximumSize:maximum reason:@"Image missing or too large"];}NSData *data=[NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:error];if(!data)return [self placeholderWithMaximumSize:maximum reason:@"Image could not be read"];
    NSString *target=[RBImageCacheDirectory() stringByAppendingPathComponent:RBImageCacheName(data,maximum)];UIImage *image=nil;BOOL svg=[path.pathExtension.lowercaseString isEqual:@"svg"];
    // Avoid a second decode of a valid bounded preview. The source content hash is
    // part of its filename; previews are disposable, never publication evidence.
    if([[NSFileManager defaultManager] fileExistsAtPath:target])image=[UIImage imageWithContentsOfFile:target];
    if(!image){
        if(svg)image=RBImageSVG(data,maximum,error);
        else{CGImageRef decoded=RBImageDecodeData(data,(NSUInteger)ceil(MAX(maximum.width,maximum.height)));if(decoded){UIImage *raw=[UIImage imageWithCGImage:decoded];CGSize fit=RBImageFit(raw.size,maximum);if(CGSizeEqualToSize(fit,raw.size))image=raw;else{UIGraphicsBeginImageContextWithOptions(fit,NO,1);[raw drawInRect:CGRectMake(0,0,fit.width,fit.height)];image=UIGraphicsGetImageFromCurrentImageContext();UIGraphicsEndImageContext();}CGImageRelease(decoded);}else if(error)*error=RBImageError(@"Image format could not be decoded");}
        if(image&&!RBImageWritePreview(image,target)){if(error)*error=RBImageError(@"Could not save bounded image preview");image=nil;}
    }
    if(!image)return [self placeholderWithMaximumSize:maximum reason:error&&*error?(*error).localizedDescription:@"Unsupported image"];
    return @{@"previewPath":target,@"path":target,@"width":@(image.size.width),@"height":@(image.size.height),@"supported":@YES,@"format":svg?@"static-svg":@"raster-first-frame"};
}
@end
