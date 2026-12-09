#import "RBOPDSCatalog.h"
#import "RBArchiveService.h"
#import "RBPackageProperties.h"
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
static BOOL NavigationRelation(NSArray *relations) {
    for(id item in relations){
        NSString *r=String(item);
        if([@[@"next",@"previous",@"prev",@"first",@"last",@"start",@"up"] containsObject:r?:@""])return YES;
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
    if(TransactionRelation(relations)||([link[@"templated"] respondsToSelector:@selector(boolValue)]&&[link[@"templated"] boolValue])||
       properties[@"indirectAcquisition"]||properties[@"price"]||link[@"indirectAcquisition"])return;
    if(kind==RBOPDSCatalog){
        if(!navigation)return;
    }else{
        BOOL direct=NO;
        for(id value in relations)if(RBOPDSDirectRelation(String(value).UTF8String)){direct=YES;break;}
        if(!direct||kind==RBOPDSUnsupported)return;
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
        if(indirect)continue;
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
    return @{@"title":title,@"rows":rows,@"partial":@(partial),@"URL":source};
}
NSString *RBOPDSEPUBPackagePath(NSData *container) {
    if(!container.length||container.length>64*1024)return nil;
    xmlDocPtr doc=RBOPDSReadXML(container.bytes,container.length,NULL);if(!doc)return nil;
    NSString *path=nil;
    xmlNodePtr root=xmlDocGetRootElement(doc);
    for(xmlNodePtr group=root->children;group&&!path;group=group->next)
        for(xmlNodePtr node=group->children;node&&!path;node=node->next)
            if(RBContainerRootfile(node)&&[XMLProperty(node,"media-type") isEqual:@"application/oebps-package+xml"])
                path=XMLProperty(node,"full-path");
    xmlFreeDoc(doc);
    if(!path.length||[path hasPrefix:@"/"]||[path rangeOfString:@"\\"].location!=NSNotFound||
       [path rangeOfString:@":"].location!=NSNotFound||
       [path rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location!=NSNotFound)return nil;
    for(NSString *part in [path componentsSeparatedByString:@"/"])
        if(!part.length||[part isEqual:@"."]||[part isEqual:@".."])return nil;
    return path;
}
BOOL RBOPDSIsPackageDocument(NSData *package) {
    xmlDocPtr doc=RBOPDSReadXML(package.bytes,package.length,NULL);if(!doc)return NO;
    xmlNodePtr root=xmlDocGetRootElement(doc),manifest=NULL,spine=NULL;
    BOOL metadata=NO,valid=RBPackageRootIsValid(root);
    for(xmlNodePtr node=root->children;node;node=node->next){
        if(RBPackageSection(node,"metadata"))metadata=YES;
        if(RBPackageSection(node,"manifest"))manifest=node;
        if(RBPackageSection(node,"spine"))spine=node;
    }
    NSMutableSet *identifiers=[NSMutableSet set];
    for(xmlNodePtr item=manifest?manifest->children:NULL;item;item=item->next){
        if(!RBPackageChild(item,"manifest")||!xmlStrEqual(item->name,BAD_CAST "item"))continue;
        NSString *identifier=XMLProperty(item,"id"),*href=XMLProperty(item,"href");
        if(!identifier.length||!href.length||[identifiers containsObject:identifier]){valid=NO;break;}
        [identifiers addObject:identifier];
    }
    NSUInteger count=0;
    for(xmlNodePtr item=spine?spine->children:NULL;item;item=item->next){
        if(!RBPackageChild(item,"spine")||!xmlStrEqual(item->name,BAD_CAST "itemref"))continue;
        NSString *identifier=XMLProperty(item,"idref");
        if(!identifier||![identifiers containsObject:identifier]){valid=NO;break;}
        count++;
    }
    BOOL supported=valid&&metadata&&manifest&&spine&&count>0;
    xmlFreeDoc(doc);return supported;
}
BOOL RBOPDSValidateDownload(NSString *path,RBOPDSKind kind,NSError **error) {
    if(kind==RBOPDSEPUB){
        RBArchiveService *archive=[RBArchiveService new];
        NSData *mime=[archive dataForMember:@"mimetype" archive:path maximumBytes:64 error:nil];
        NSData *container=[archive dataForMember:@"META-INF/container.xml" archive:path maximumBytes:64*1024 error:nil];
        NSString *packagePath=RBOPDSEPUBPackagePath(container);
        NSData *package=packagePath?[archive dataForMember:packagePath archive:path maximumBytes:RBOPDSFeedLimit error:nil]:nil;
        BOOL valid=[mime isEqual:[@"application/epub+zip" dataUsingEncoding:NSUTF8StringEncoding]]&&RBOPDSIsPackageDocument(package);
        if(!valid&&error)*error=OPDSError(@"The downloaded EPUB has an invalid or unsupported container or package document.");
        return valid;
    }
    if(kind==RBOPDSMP3||kind==RBOPDSM4B){
        AVAudioPlayer *probe=[[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:path] error:nil];
        BOOL valid=probe&&isfinite(probe.duration)&&probe.duration>0;
        if(!valid&&error)*error=OPDSError(@"The downloaded audio is not supported on this device.");
        return valid;
    }
    if(error)*error=OPDSError(@"Unsupported download format.");return NO;
}
