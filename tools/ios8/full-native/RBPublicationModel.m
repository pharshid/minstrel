#import "RBPublicationModel.h"
#import "RBPackageInspection.h"
#import "RBArchiveService.h"
#import "RBBookIdentity.h"
#import "RBLocalization.h"
#import <CommonCrypto/CommonDigest.h>

static NSError *RBModelError(NSString *reason) {
    return [NSError errorWithDomain:@"Minstrel.Publication" code:1 userInfo:@{NSLocalizedDescriptionKey:reason}];
}
static BOOL Named(xmlNodePtr node,const char *name) {
    return node&&node->type==XML_ELEMENT_NODE&&xmlStrEqual(node->name,BAD_CAST name);
}
static NSArray *Words(NSString *string) {
    return [string componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]?:@[];
}
static NSString *Content(xmlNodePtr node) {
    xmlChar *text=xmlNodeGetContent(node);
    NSString *value=text?[NSString stringWithUTF8String:(const char *)text]:nil;
    xmlFree(text);
    return [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]?:@"";
}
static BOOL HasType(xmlNodePtr n,NSString *type) {
    xmlChar *v=xmlGetNsProp(n,BAD_CAST "type",BAD_CAST "http://www.idpf.org/2007/ops");
    NSString *value=v?[NSString stringWithUTF8String:(const char *)v]:nil;
    xmlFree(v);return [Words(value) containsObject:type];
}
static NSDictionary *Anchor(NSString *base,NSString *href) {
    if(!href.length||href.length>4096)return nil;
    NSArray *parts=[href componentsSeparatedByString:@"#"];
    if(parts.count>2)return nil;
    NSString *path=[parts[0] length]?RBPackageReference(base,parts[0]):base;
    NSString *fragment=parts.count>1?[parts[1] stringByRemovingPercentEncoding]:@"";
    return path&&fragment?@{@"path":path,@"fragment":fragment}:nil;
}
static void CollectNavigation(xmlNodePtr first,NSString *base,BOOL toc,BOOL map,NSUInteger depth,
                              NSMutableArray *out,NSUInteger *budget) {
    if(depth>50)return;
    for(xmlNodePtr n=first;n&&out.count<10000&&*budget;n=n->next){
        if(n->type!=XML_ELEMENT_NODE)continue;
        --*budget;
        BOOL nav=Named(n,"nav"),point=Named(n,"navPoint");
        BOOL active=toc||(nav&&HasType(n,map?@"resource-map":@"toc"));
        if(map&&active&&Named(n,"li")){
            NSMutableArray *anchors=[NSMutableArray array];
            for(xmlNodePtr a=n->children;a&&anchors.count<32;a=a->next)if(Named(a,"a")){
                NSDictionary *target=Anchor(base,RBPackageAttribute(a,"href"));
                if(target)[anchors addObject:target];
            }
            if(anchors.count>1)[out addObject:[anchors copy]];
        }
        if(!map&&(point||(active&&Named(n,"a")))){
            NSString *title=nil,*href=nil;
            if(point){
                for(xmlNodePtr a=n->children;a;a=a->next){
                    if(Named(a,"navLabel"))title=Content(a);
                    if(Named(a,"content"))href=RBPackageAttribute(a,"src");
                }
            }else{title=Content(n);href=RBPackageAttribute(n,"href");}
            NSMutableDictionary *target=[Anchor(base,href) mutableCopy];
            if(target&&title.length){
                target[@"title"]=title;target[@"depth"]=@(depth-(point||!depth?0:1));
                [out addObject:target];
            }
        }
        CollectNavigation(n->children,base,active,map,depth+(point||Named(n,"ol")),out,budget);
    }
}
static NSArray *ReadNavigation(NSData *data,NSString *base,BOOL mapping) {
    xmlDocPtr doc=RBReadPublicationXML(data);if(!doc)return @[];
    NSMutableArray *out=[NSMutableArray array];NSUInteger budget=50000;
    CollectNavigation(xmlDocGetRootElement(doc),base,NO,mapping,0,out,&budget);
    xmlFreeDoc(doc);return [out copy];
}
static NSString *Edition(NSString *identity,NSString *opf,NSData *package) {
    NSString *stable=RBStableBookKey([@"publication|renderer-v1|" stringByAppendingString:identity]);
    CC_SHA256_CTX hash;CC_SHA256_Init(&hash);
    CC_SHA256_Update(&hash,stable.UTF8String,(CC_LONG)strlen(stable.UTF8String)+1);
    CC_SHA256_Update(&hash,opf.UTF8String,(CC_LONG)strlen(opf.UTF8String)+1);
    CC_SHA256_Update(&hash,package.bytes,(CC_LONG)package.length);
    unsigned char bytes[CC_SHA256_DIGEST_LENGTH];CC_SHA256_Final(bytes,&hash);
    NSMutableString *hex=[NSMutableString string];
    for(NSUInteger i=0;i<sizeof(bytes);++i)[hex appendFormat:@"%02x",bytes[i]];
    return [hex copy];
}

@interface RBPublicationModel ()
@property(nonatomic,copy) NSString *identity;
@property(nonatomic,copy) NSSet *declared;
@property(nonatomic,copy) NSDictionary *indices;
@property(nonatomic,strong) NSCache *cache;
@end
@implementation RBPublicationModel

- (NSUInteger)occurrenceOfPath:(NSString *)path {
    NSNumber *number=path?self.indices[path]:nil;
    return number?number.unsignedIntegerValue:NSNotFound;
}

- (NSData *)dataForAsset:(NSString *)member limit:(NSUInteger)limit error:(NSError **)error {
    if(!member.length||![self.declared containsObject:member]||![self.identity isEqual:RBPublicationFileIdentity(_path)]){
        if(error)*error=RBModelError(RBL(@"The book changed or the resource is missing. Reopen this edition."));
        return nil;
    }
    limit=MIN(limit,16u*1024*1024);
    NSData *data=[self.cache objectForKey:member];
    if(data&&data.length<=limit)return data;
    data=[[RBArchiveService new] dataForMember:member archive:_path maximumBytes:limit error:error];
    if(data&&![self.identity isEqual:RBPublicationFileIdentity(_path)]){
        if(error)*error=RBModelError(RBL(@"This edition changed while reading."));
        return nil;
    }
    if(data.length&&data.length<=1024*1024)[self.cache setObject:data forKey:member cost:data.length];
    return data;
}

- (BOOL)loadPackage:(NSData *)package path:(NSString *)path rootfile:(NSString *)opf members:(NSSet *)members
           identity:(NSString *)identity mappings:(NSArray *)mapping error:(NSError **)error {
    xmlDocPtr doc=RBParsePackageXML(package.bytes,package.length);
    RBPackageInspection check=RBInspectPackageProfile(doc,false,true,NULL,NULL);
    if(check.status!=RBPackageSupported){
        if(error)*error=RBModelError([NSString stringWithUTF8String:check.reason]);
        xmlFreeDoc(doc);return NO;
    }
    _rootfile=[opf copy];_path=[path copy];self.identity=identity;
    _edition=Edition(identity,opf,package);_mappings=mapping;
    self.cache=[NSCache new];self.cache.totalCostLimit=2*1024*1024;self.cache.countLimit=16;
    NSMutableArray *assets=[NSMutableArray array],*spine=[NSMutableArray array];
    NSMutableDictionary *ids=[NSMutableDictionary dictionary],*indices=[NSMutableDictionary dictionary];
    NSMutableSet *declared=[NSMutableSet set],*usedSMIL=[NSMutableSet set];
    NSMutableDictionary *defaults=[@{@"layout":@"reflowable",@"orientation":@"auto",@"spread":@"auto",@"side":@"auto"} mutableCopy];
    NSString *nav=nil,*ncx=nil;
    xmlNodePtr refs=NULL;
    for(xmlNodePtr section=xmlDocGetRootElement(doc)->children;section;section=section->next){
        if(RBPackageSection(section,"spine")){
            _rightToLeft=[RBPackageAttribute(section,"page-progression-direction") isEqual:@"rtl"];
            refs=section;ncx=RBPackageAttribute(section,"toc");
        }
        for(xmlNodePtr n=section->children;n;n=n->next){
            if(RBPackageDCMetadata(n,"title")&&!_title.length)_title=Content(n);
            if(RBPackageDCMetadata(n,"language")&&!_language.length)_language=Content(n);
            if(Named(n,"meta")&&RBPackageChild(n,"metadata")&&!RBPackageAttribute(n,"refines").length){
                NSString *property=RBPackageAttribute(n,"property");
                if([property hasPrefix:@"rendition:"]){
                    NSString *name=[property substringFromIndex:10];
                    if(defaults[name])defaults[name]=Content(n);
                }
            }
            if(!Named(n,"item")||!RBPackageChild(n,"manifest"))continue;
            NSString *identifier=RBPackageAttribute(n,"id");
            NSString *member=RBPackageReference(opf,RBPackageAttribute(n,"href"));
            NSArray *tokens=Words(RBPackageAttribute(n,"properties"));
            NSMutableDictionary *item=[@{@"path":member?:@"",@"type":RBPackageAttribute(n,"media-type")?:@"",
                @"id":identifier,@"properties":tokens,@"overlay":RBPackageAttribute(n,"media-overlay")?:@""} mutableCopy];
            if(!member||![members containsObject:member])item[@"diagnostic"]=RBL(@"Missing or external resource");
            else{
                [declared addObject:member];
                if([tokens containsObject:@"nav"])nav=member;
            }
            ids[identifier]=[item copy];[assets addObject:ids[identifier]];
        }
    }
    if(!_title.length)_title=[opf lastPathComponent];
    if(!_language)_language=@"";
    if(!nav&&ncx)nav=ids[ncx][@"path"];
    for(xmlNodePtr n=refs->children;n;n=n->next){
        if(!Named(n,"itemref")||!RBPackageChild(n,"spine"))continue;
        NSMutableDictionary *entry=[ids[RBPackageAttribute(n,"idref")] mutableCopy];
        [entry addEntriesFromDictionary:defaults];
        entry[@"linear"]=@(![RBPackageAttribute(n,"linear") isEqual:@"no"]);
        entry[@"occurrence"]=@(spine.count);
        NSArray *hints=Words(RBPackageAttribute(n,"properties"));entry[@"hints"]=hints;
        for(NSString *property in hints){
            NSString *hint=[property hasPrefix:@"rendition:"]?[property substringFromIndex:10]:property;
            for(NSString *key in @[@"layout",@"spread",@"orientation",@"page-spread"]){
                NSString *prefix=[key stringByAppendingString:@"-"];
                if([hint hasPrefix:prefix])entry[[key isEqual:@"page-spread"]?@"side":key]=[hint substringFromIndex:prefix.length];
            }
        }
        NSString *member=entry[@"path"],*overlay=entry[@"overlay"],*type=entry[@"type"];
        if([@[@"image/svg+xml",@"image/jpeg",@"image/png",@"image/gif"] containsObject:type])entry[@"layout"]=@"pre-paginated";
        else if(![type isEqual:@"application/xhtml+xml"])entry[@"diagnostic"]=RBL(@"Unsupported spine media type");
        if(overlay.length){
            NSString *smil=ids[overlay][@"path"];
            entry[@"smil"]=smil;
            if([usedSMIL containsObject:smil])_requiresWorkspace=YES;
            [usedSMIL addObject:smil];
        }
        if([entry[@"layout"] isEqual:@"pre-paginated"]||indices[member])_requiresWorkspace=YES;
        indices[member]=indices[member]?@(NSNotFound):@(spine.count);
        [spine addObject:[entry copy]];
    }
    xmlFreeDoc(doc);
    self.indices=indices;self.declared=declared;_spine=[spine copy];_assets=[assets copy];
    _navigation=nav.length?ReadNavigation([self dataForAsset:nav limit:RBPackageXMLLimit error:nil],nav,NO):@[];
    return YES;
}

+ (NSArray *)modelsAtPath:(NSString *)path error:(NSError **)error {
    NSString *identity=RBPublicationFileIdentity(path);
    RBArchiveService *archive=[RBArchiveService new];
    NSArray *entries=identity?[archive entriesForArchive:path error:error]:nil;
    if(!entries)return nil;
    NSSet *members=[NSSet setWithArray:entries];
    if([members containsObject:@"META-INF/encryption.xml"]){
        if(error)*error=RBModelError(RBProtectionReason([archive dataForMember:@"META-INF/encryption.xml" archive:path maximumBytes:256*1024 error:nil]));
        return nil;
    }
    NSData *container=[archive dataForMember:@"META-INF/container.xml" archive:path maximumBytes:RBPackageXMLLimit error:error];
    if(!container)return nil;
    xmlDocPtr xml=RBParsePackageXML(container.bytes,container.length);
    RBPackageInspection check=RBInspectContainerDocument(xml,NULL);
    if(check.status==RBPackageCorrupt){
        if(error)*error=RBModelError([NSString stringWithUTF8String:check.reason]);
        xmlFreeDoc(xml);return nil;
    }
    NSMutableArray *packages=[NSMutableArray array];
    NSString *map=nil;
    xmlNodePtr root=xmlDocGetRootElement(xml);
    for(xmlNodePtr group=root->children;group;group=group->next)if(group->type==XML_ELEMENT_NODE){
        for(xmlNodePtr n=group->children;n;n=n->next){
            if(RBContainerRootfile(n)&&[RBPackageAttribute(n,"media-type") isEqual:@"application/oebps-package+xml"]){
                NSString *opf=RBPackageAttribute(n,"full-path");
                if(![packages containsObject:opf])[packages addObject:opf];
                if(packages.count>16)break;
            }
            if(Named(group,"links")&&Named(n,"link")&&[Words(RBPackageAttribute(n,"rel")) containsObject:@"mapping"])
                map=RBPackageReference(@"container.xml",RBPackageAttribute(n,"href"));
        }
        if(packages.count>16)break;
    }
    xmlFreeDoc(xml);
    if(packages.count>16){if(error)*error=RBModelError(RBL(@"This book has more than 16 renditions."));return nil;}
    NSArray *mapping=@[];
    if(map&&[members containsObject:map]){
        NSData *bytes=[archive dataForMember:map archive:path maximumBytes:RBPackageXMLLimit error:nil];
        mapping=ReadNavigation(bytes,map,YES);
    }
    NSMutableArray *models=[NSMutableArray array];
    NSUInteger remaining=12*1024*1024,total=0;
    for(NSString *opf in packages)@autoreleasepool{
        NSError *problem=nil;
        NSData *bytes=[archive dataForMember:opf archive:path maximumBytes:MIN(remaining,RBPackageXMLLimit) error:&problem];
        RBPublicationModel *model=[RBPublicationModel new];
        if(!bytes||![model loadPackage:bytes path:path rootfile:opf members:members identity:identity mappings:mapping error:&problem]){
            if(!models.count){if(error)*error=problem;return nil;}
            // A damaged alternate must never replace a validated primary.
            continue;
        }
        remaining-=bytes.length;
        total+=model.spine.count+model.assets.count+model.navigation.count;
        if(total>50000){if(error)*error=RBModelError(RBL(@"Too many entries across EPUB renditions."));return nil;}
        [models addObject:model];
        if(!remaining)break;
    }
    if(![identity isEqual:RBPublicationFileIdentity(path)]){
        if(error)*error=RBModelError(RBL(@"This edition changed while reading."));
        return nil;
    }
    return [models copy];
}
@end
