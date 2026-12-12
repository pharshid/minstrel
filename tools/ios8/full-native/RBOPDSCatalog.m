#import "RBOPDSCatalog.h"
#import "RBPackageInspection.h"
#import <AVFoundation/AVFoundation.h>
#import <libxml/parser.h>
#import <math.h>

static NSError *OPDSError(NSString *message) {
    return [NSError errorWithDomain:@"Minstrel.OPDS" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
}
static NSString *String(id value) {
    return [value isKindOfClass:[NSString class]]&&[value length]<=RBOPDSStringLimit?value:nil;
}
static NSDictionary *Dictionary(id value) {
    return [value isKindOfClass:[NSDictionary class]]?value:nil;
}
static NSString *Title(id value) {
    NSString *text=String(value);
    if(!text&&[value isKindOfClass:[NSDictionary class]]){
        NSDictionary *localized=value;
        for(NSString *language in [NSLocale preferredLanguages]){
            text=String(localized[language])?:String(localized[[language componentsSeparatedByString:@"-"].firstObject]);
            if(text.length)break;
        }
        if(!text.length)text=String(localized[@"en"])?:String(localized[@"und"]);
        if(!text.length&&localized.count<=32)
            for(NSString *key in [[localized allKeys] sortedArrayUsingSelector:@selector(compare:)]){
                text=String(localized[key]);if(text.length)break;
            }
    }
    text=[text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if(text.length>512)text=[text substringWithRange:[text rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,512)]];
    return text.length?text:nil;
}
NSURL *RBOPDSURL(NSString *reference,NSURL *base) {
    NSString *value=String(reference);
    if(!value.length||[value rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location!=NSNotFound)return nil;
    xmlChar *resolved=RBOPDSResolveURL(base.absoluteString.UTF8String,value.UTF8String);
    if(!resolved)return nil;
    NSURL *url=[NSURL URLWithString:[NSString stringWithUTF8String:(const char *)resolved]];xmlFree(resolved);
    return url.host.length&&!url.user&&!url.password?url:nil;
}
NSString *RBOPDSFormatName(RBOPDSKind kind) {
    return kind==RBOPDSEPUB?@"EPUB":kind==RBOPDSMP3?@"MP3":kind==RBOPDSM4B?@"M4B":@"Catalog";
}
NSString *RBOPDSFileExtension(RBOPDSKind kind) {
    return kind==RBOPDSEPUB?@"epub":kind==RBOPDSMP3?@"mp3":kind==RBOPDSM4B?@"m4b":nil;
}
static NSArray *Array(id value,NSUInteger limit,BOOL *partial) {
    if(!value)return @[];
    if(![value isKindOfClass:[NSArray class]]){*partial=YES;return @[];}
    if([value count]>limit){*partial=YES;return [value subarrayWithRange:NSMakeRange(0,limit)];}
    return value;
}
static NSArray *Relations(id value) {
    if([value isKindOfClass:[NSString class]])return [value componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if([value isKindOfClass:[NSArray class]]&&[value count]<=32)return value;
    return @[];
}
// Support a single query parameter, never substitution into host, path,
// scheme or port. Search terms are encoded one UTF-8 byte at a time.
NSURL *RBOPDSExpandSearch(NSString *pattern,NSURL *base,NSString *terms) {
    if(!base||!String(pattern).length||!terms.length||terms.length>256)return nil;
    NSString *value=[pattern stringByReplacingOccurrencesOfString:@"{?searchTerms}" withString:@"?searchTerms={searchTerms}"];
    value=[value stringByReplacingOccurrencesOfString:@"{?q}" withString:@"?q={q}"];
    value=[value stringByReplacingOccurrencesOfString:@"{?query}" withString:@"?query={query}"];
    NSRange query=[value rangeOfString:@"?"];
    if(query.location==NSNotFound||[value rangeOfString:@"#"].location!=NSNotFound)return nil;
    NSData *utf8=[terms dataUsingEncoding:NSUTF8StringEncoding];const unsigned char *bytes=utf8.bytes;
    NSMutableString *encoded=[NSMutableString string];
    for(NSUInteger i=0;i<utf8.length;i++){
        unsigned char c=bytes[i];
        if((c>='a'&&c<='z')||(c>='A'&&c<='Z')||(c>='0'&&c<='9')||c=='-'||c=='_'||c=='.'||c=='~')
            [encoded appendFormat:@"%c",c];
        else [encoded appendFormat:@"%%%02X",c];
    }
    for(NSString *token in @[@"{searchTerms}",@"{searchTerms?}",@"{q}",@"{query}"]){
        NSRange slot=[value rangeOfString:token];
        if(slot.location==NSNotFound||slot.location<=query.location||[value characterAtIndex:slot.location-1]!='=')continue;
        if(NSMaxRange(slot)!=value.length&&[value characterAtIndex:NSMaxRange(slot)]!='&')continue;
        NSString *expanded=[value stringByReplacingCharactersInRange:slot withString:encoded];
        if([expanded rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"{}"]].location!=NSNotFound)return nil;
        NSURL *url=RBOPDSURL(expanded,base);
        if([url.scheme.lowercaseString isEqual:base.scheme.lowercaseString]&&[url.host.lowercaseString isEqual:base.host.lowercaseString]&&
           url.port.integerValue==base.port.integerValue)return url;
    }
    return nil;
}
static BOOL NavigationRelation(NSArray *relations) {
    for(id item in relations){
        NSString *r=String(item);
        if([@[@"next",@"previous",@"prev",@"first",@"last",@"start",@"up",@"search",@"http://opds-spec.org/facet"] containsObject:r?:@""])return YES;
    }
    return NO;
}
static BOOL TransactionRelation(NSArray *relations) {
    for(id item in relations){
        NSString *r=String(item);
        if([@[@"buy",@"borrow",@"subscribe",@"http://opds-spec.org/acquisition/buy",
            @"http://opds-spec.org/acquisition/borrow",@"http://opds-spec.org/acquisition/subscribe"] containsObject:r?:@""])return YES;
    }
    return NO;
}
static void AddLink(NSMutableArray *rows,NSMutableSet *seen,NSDictionary *link,NSString *title,
                    NSURL *base,BOOL navigation,BOOL *partial) {
    if(!link){*partial=YES;return;}
    NSString *type=String(link[@"type"]);
    RBOPDSKind kind=RBOPDSKindForType(type.UTF8String);
    NSArray *relations=Relations(link[@"rel"]);
    NSDictionary *properties=Dictionary(link[@"properties"]);
    if(TransactionRelation(relations)||properties[@"indirectAcquisition"]||properties[@"price"]||
       properties[@"encrypted"]||link[@"indirectAcquisition"]){[seen addObject:@"restricted"];return;}
    if([relations containsObject:@"search"]){
        NSString *pattern=String(link[@"href"]);
        if((kind!=RBOPDSCatalog&&type.length)||!RBOPDSExpandSearch(pattern,base,@"example")){*partial=YES;return;}
        if(rows.count>=RBOPDSRowLimit){*partial=YES;return;}
        NSString *key=[@"search:" stringByAppendingString:pattern];
        if(![seen containsObject:key]){
            [seen addObject:key];
            [rows addObject:@{@"title":Title(title)?:@"Search catalog",@"URL":base,@"kind":@(RBOPDSCatalog),@"searchTemplate":pattern}];
        }
        return;
    }
    if([link[@"templated"] respondsToSelector:@selector(boolValue)]&&[link[@"templated"] boolValue]){*partial=YES;return;}
    if(kind==RBOPDSCatalog){
        if(!navigation)return;
    }else{
        BOOL direct=NO;
        for(id value in relations)if(RBOPDSDirectRelation(String(value).UTF8String)){direct=YES;break;}
        if(!direct)return;
        if(kind==RBOPDSUnsupported){[seen addObject:@"restricted"];return;}
    }
    NSURL *url=RBOPDSURL(String(link[@"href"]),base);
    if(!url){*partial=YES;return;}
    title=Title(title)?:Title(link[@"title"])?:@"Untitled";
    NSString *key=[NSString stringWithFormat:@"%u:%@:%@",(unsigned)kind,url.absoluteString,title];
    if([seen containsObject:key])return;
    if(rows.count>=RBOPDSRowLimit){*partial=YES;return;}
    [seen addObject:key];
    [rows addObject:@{@"title":title,@"URL":url,@"kind":@(kind),@"type":type?:@""}];
}
static BOOL Atom(xmlNodePtr node,const char *name) {
    return node&&node->type==XML_ELEMENT_NODE&&xmlStrEqual(node->name,BAD_CAST name)&&
        node->ns&&xmlStrEqual(node->ns->href,BAD_CAST "http://www.w3.org/2005/Atom");
}
static NSString *XMLText(xmlNodePtr node) {
    xmlChar *text=xmlNodeGetContent(node);
    NSString *value=text?[NSString stringWithUTF8String:(const char *)text]:nil;
    xmlFree(text);return Title(value);
}
static NSString *XMLProperty(xmlNodePtr node,const char *name) {
    xmlChar *text=xmlGetNoNsProp(node,BAD_CAST name);
    NSString *value=text?[NSString stringWithUTF8String:(const char *)text]:nil;
    xmlFree(text);return String(value);
}
static NSString *AtomTitle(xmlNodePtr node) {
    for(xmlNodePtr child=node->children;child;child=child->next)if(Atom(child,"title"))return XMLText(child);
    return nil;
}
static void AtomLinks(xmlDocPtr doc,xmlNodePtr container,NSURL *source,NSString *title,
                       BOOL feed,NSMutableArray *rows,NSMutableSet *seen,BOOL *partial) {
    NSUInteger count=0;
    for(xmlNodePtr link=container->children;link;link=link->next){
        if(!Atom(link,"link"))continue;
        if(++count>RBOPDSLinkLimit){*partial=YES;break;}
        BOOL indirect=NO;
        for(xmlNodePtr child=link->children;child;child=child->next)
            if(child->type==XML_ELEMENT_NODE&&child->ns&&
               xmlStrEqual(child->ns->href,BAD_CAST "http://opds-spec.org/2010/catalog")&&
               (xmlStrEqual(child->name,BAD_CAST "indirectAcquisition")||xmlStrEqual(child->name,BAD_CAST "price")))indirect=YES;
        if(indirect){[seen addObject:@"restricted"];continue;}
        NSString *rel=XMLProperty(link,"rel")?:@"alternate";
        NSDictionary *item=@{@"href":XMLProperty(link,"href")?:@"",@"type":XMLProperty(link,"type")?:@"",@"rel":rel};
        xmlChar *rawBase=xmlNodeGetBase(doc,link);
        NSURL *base=rawBase?RBOPDSURL([NSString stringWithUTF8String:(const char *)rawBase],source):source;
        xmlFree(rawBase);
        if(!base){*partial=YES;continue;}
        NSString *label=feed?(XMLProperty(link,"title")?:[rel capitalizedString]):title;
        NSArray *relations=Relations(rel);
        AddLink(rows,seen,item,label,base,feed?NavigationRelation(relations):![relations containsObject:@"self"],partial);
    }
}
static void JSONCollection(NSDictionary *collection,NSURL *source,NSMutableArray *rows,
                           NSMutableSet *seen,BOOL *partial) {
    for(id value in Array(collection[@"navigation"],RBOPDSRowLimit,partial)){
        NSDictionary *link=Dictionary(value);
        AddLink(rows,seen,link,Title(link[@"title"]),source,YES,partial);
    }
    for(id value in Array(collection[@"publications"],RBOPDSRowLimit,partial)){
        NSDictionary *publication=Dictionary(value);
        if(!publication){*partial=YES;continue;}
        NSString *title=Title(Dictionary(publication[@"metadata"])[@"title"])?:@"Untitled publication";
        for(id item in Array(publication[@"links"],RBOPDSLinkLimit,partial)){
            NSDictionary *link=Dictionary(item);
            NSArray *relations=Relations(link[@"rel"]);
            BOOL nav=![relations containsObject:@"self"];
            AddLink(rows,seen,link,title,source,nav,partial);
        }
    }
    for(id item in Array(collection[@"links"],RBOPDSLinkLimit,partial)){
        NSDictionary *link=Dictionary(item);
        if(NavigationRelation(Relations(link[@"rel"])))
            AddLink(rows,seen,link,Title(link[@"title"])?:[String([Relations(link[@"rel"]) firstObject]) capitalizedString],source,YES,partial);
    }
}
NSDictionary *RBOPDSParseCatalog(NSData *data,NSURL *source,NSError **error) {
    if(!data.length||data.length>RBOPDSFeedLimit||!RBOPDSURL(source.absoluteString,nil)){
        if(error)*error=OPDSError(@"Catalog exceeds the 256 KiB limit or has an invalid address.");return nil;
    }
    NSMutableArray *rows=[NSMutableArray array];NSMutableSet *seen=[NSMutableSet set];
    BOOL partial=NO;NSString *title=nil;
    const unsigned char *bytes=data.bytes;NSUInteger start=0;
    if(data.length>=3&&bytes[0]==0xef&&bytes[1]==0xbb&&bytes[2]==0xbf)start=3;
    while(start<data.length&&(bytes[start]==' '||bytes[start]=='\t'||bytes[start]=='\n'||bytes[start]=='\r'))start++;
    if(start<data.length&&bytes[start]=='<'){
        xmlDocPtr doc=RBOPDSReadAtom(data.bytes,data.length,source.absoluteString.UTF8String);
        if(!doc){if(error)*error=OPDSError(@"This is not a supported Atom catalog. DTDs and deeply nested feeds are unsupported.");return nil;}
        xmlNodePtr root=xmlDocGetRootElement(doc);title=AtomTitle(root);
        if(Atom(root,"entry"))AtomLinks(doc,root,source,title,NO,rows,seen,&partial);
        else{
            AtomLinks(doc,root,source,nil,YES,rows,seen,&partial);NSUInteger entries=0;
            for(xmlNodePtr entry=root->children;entry;entry=entry->next){
                if(!Atom(entry,"entry"))continue;
                if(++entries>RBOPDSRowLimit){partial=YES;break;}
                AtomLinks(doc,entry,source,AtomTitle(entry),NO,rows,seen,&partial);
            }
        }
        xmlFreeDoc(doc);
    }else{
        if(!RBOPDSJSONWithinDepth(data.bytes,data.length)){if(error)*error=OPDSError(@"Catalog JSON exceeds supported input or nesting limits.");return nil;}
        NSDictionary *root=Dictionary([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]);
        if(!root){if(error)*error=OPDSError(@"This is not a supported JSON catalog.");return nil;}
        title=Title(Dictionary(root[@"metadata"])[@"title"]);
        if(!root[@"navigation"]&&!root[@"publications"]&&!root[@"groups"]){
            JSONCollection(@{@"publications":@[root]},source,rows,seen,&partial);
        }else JSONCollection(root,source,rows,seen,&partial);
        for(id value in Array(root[@"groups"],RBOPDSLinkLimit,&partial)){
            NSDictionary *group=Dictionary(value);
            if(!group){partial=YES;continue;}
            JSONCollection(group,source,rows,seen,&partial);
            if(group[@"groups"])partial=YES;
        }
        for(id value in Array(root[@"facets"],RBOPDSLinkLimit,&partial)){
            NSDictionary *facet=Dictionary(value);
            if(!facet){partial=YES;continue;}
            for(id link in Array(facet[@"links"],RBOPDSLinkLimit,&partial))
                AddLink(rows,seen,Dictionary(link),nil,source,YES,&partial);
        }
    }
    if(!title.length){if(error)*error=OPDSError(@"Catalog title is missing or unsupported.");return nil;}
    return @{@"title":title,@"rows":rows,@"partial":@(partial),@"URL":source,@"restricted":@([seen containsObject:@"restricted"])};
}
NSString *RBOPDSEPUBPackagePath(NSData *container) {
    if(container.length>64*1024)return nil;
    xmlDocPtr doc=RBOPDSReadXML(container.bytes,container.length,NULL);
    xmlChar *first=NULL;
    RBInspectContainerDocument(doc,&first);
    NSString *path=first?[NSString stringWithUTF8String:(const char *)first]:nil;
    xmlFree(first);xmlFreeDoc(doc);
    return path;
}
BOOL RBOPDSIsPackageDocument(NSData *package) {
    if(package.length>RBOPDSFeedLimit)return NO;
    xmlDocPtr doc=RBOPDSReadXML(package.bytes,package.length,NULL);
    RBPackageInspection result=RBInspectPackageProfile(doc,false,true,NULL,NULL);
    xmlFreeDoc(doc);
    return result.status==RBPackageSupported;
}
BOOL RBOPDSValidateDownload(NSString *path,RBOPDSKind kind,NSError **error) {
    if(kind==RBOPDSEPUB){
        NSString *reason=nil;
        RBPackageStatus status=RBInspectEPUBDownload(path,&reason);
        if(status==RBPackageSupported)return YES;
        if(error)*error=OPDSError(reason?:@"The EPUB package could not be verified.");
        return NO;
    }
    if(kind==RBOPDSMP3||kind==RBOPDSM4B){
        AVAudioPlayer *probe=[[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:path] error:nil];
        BOOL valid=probe&&isfinite(probe.duration)&&probe.duration>0;
        if(!valid&&error)*error=OPDSError(@"The downloaded audio is not supported on this device.");
        return valid;
    }
    if(error)*error=OPDSError(@"Unsupported download format.");return NO;
}
