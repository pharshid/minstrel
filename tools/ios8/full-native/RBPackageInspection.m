#import "RBPackageInspection.h"
#import "RBArchiveService.h"
#import "RBOPDSCore.h"

NSString *RBProtectionReason(NSData *encryption) {
    xmlDocPtr doc=RBParsePackageXML(encryption.bytes,encryption.length);
    BOOL fonts=RBPackageOnlyObfuscatedFonts(doc);xmlFreeDoc(doc);
    return fonts?@"EPUB with obfuscated embedded fonts. This reader cannot load those fonts.":
        @"Encrypted or obfuscated EPUB resources are not supported.";
}
static NSString *RBXMLString(const xmlChar *text) {
    return text?[NSString stringWithUTF8String:(const char *)text]:nil;
}
xmlDocPtr RBReadPublicationXML(NSData *data) {
    if(!data.length||data.length>4*1024*1024)return NULL;
    xmlDocPtr doc=xmlReadMemory(data.bytes,(int)data.length,NULL,NULL,XML_PARSE_NONET|XML_PARSE_NOERROR|XML_PARSE_NOWARNING);
    // Allow a plain HTML5 doctype, but not external subsets or DTD entities.
    if(doc){
        xmlDtdPtr dtd=doc->intSubset;
        BOOL allowed=YES;
        if(dtd&&(dtd->SystemID||dtd->ExternalID)){
            NSString *system=RBXMLString(dtd->SystemID),*publicID=RBXMLString(dtd->ExternalID);
            NSDictionary *known=@{
              @"http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd":@"-//W3C//DTD XHTML 1.1//EN",
              @"http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd":@"-//W3C//DTD XHTML 1.0 Strict//EN",
              @"http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd":@"-//W3C//DTD XHTML 1.0 Transitional//EN",
              @"http://www.daisy.org/z3986/2005/ncx-2005-1.dtd":@"-//NISO//DTD ncx 2005-1//EN"
            };
            allowed=system&&publicID&&[known[system] isEqual:publicID];
        }
        if(!allowed||doc->extSubset||(dtd&&(dtd->entities||dtd->pentities))){
            xmlFreeDoc(doc);return NULL;
        }
    }
    return doc;
}

NSString *RBPackageAttribute(xmlNodePtr node, const char *name) {
    xmlChar *value=xmlGetNoNsProp(node,BAD_CAST name);
    NSString *s=value?[NSString stringWithUTF8String:(const char *)value]:nil;
    xmlFree(value);
    return s;
}

// Resolve OPF member names lexically. Do not query or standardize filesystem paths.
NSString *RBPackageReference(NSString *packagePath, NSString *href) {
    if(!href.length||href.length>4096)return nil;
    NSString *decoded=[href stringByRemovingPercentEncoding];
    if(!decoded.length||[decoded hasPrefix:@"/"]||[decoded containsString:@":"]||
       [decoded containsString:@"\\"]||[decoded rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location!=NSNotFound)return nil;
    NSMutableArray *parts=[[packagePath componentsSeparatedByString:@"/"] mutableCopy];
    [parts removeLastObject];
    for(NSString *part in [decoded componentsSeparatedByString:@"/"]){
        if(!part.length||[part isEqual:@"."])continue;
        if(![part isEqual:@".."])[parts addObject:part];
        else if(parts.count)[parts removeLastObject];
        else return nil;
    }
    return parts.count?[parts componentsJoinedByString:@"/"]:nil;
}

// Mirror the structure cache's extraction filter, including legacy extensions.
static BOOL RBPackageCachedPath(NSString *path) {
    return [@[@"xml",@"opf",@"ncx",@"xhtml",@"html",@"smil",@"css",@"jpg",@"jpeg",@"png",@"gif",@"svg"]
        containsObject:path.pathExtension.lowercaseString];
}

typedef struct {
    __unsafe_unretained NSString *base;
    __unsafe_unretained NSSet *members;
    __unsafe_unretained NSMutableSet *resolved;
    bool workspace;
} RBMemberCheckContext;

static RBPackageInspection RBCheckMember(xmlNodePtr item,void *context) {
    RBMemberCheckContext *index=context;
    @autoreleasepool {
        NSString *name=RBPackageReference(index->base,RBPackageAttribute(item,"href"));
        if(!name)return RBPackageResult(RBPackageUnsupported,"Only local EPUB reading resources are supported.");
        if(!RBPackageCachedPath(name))return RBPackageResult(RBPackageUnsupported,"An EPUB reading resource has an unsupported file extension.");
        if(index->members&&![index->members containsObject:name])
            return RBPackageResult(RBPackageCorrupt,"An EPUB reading section or media overlay is missing from the archive.");
        if(index->workspace){
            NSString *type=RBPackageAttribute(item,"media-type");
            if(![@[@"application/xhtml+xml",@"application/smil+xml",@"image/jpeg",@"image/png",@"image/gif",@"image/svg+xml"] containsObject:type])
                return RBPackageResult(RBPackageUnsupported,"Unsupported media type in the reading order.");
        }
        if(!index->workspace&&[index->resolved containsObject:name])
            return RBPackageResult(RBPackageUnsupported,"Repeated EPUB reading resources are not supported.");
        [index->resolved addObject:name];
        return RBPackageResult(RBPackageSupported,NULL);
    }
}

static RBPackageStatus RBReportPackage(RBPackageInspection result,NSString **reason) {
    if(reason)*reason=result.reason?[NSString stringWithUTF8String:result.reason]:nil;
    return result.status;
}

typedef NSData *(^RBReadOPF)(NSString *member);
// Preserve the OPDS UTF-8, node-count and nesting limits on network input.
static xmlDocPtr RBReadHeaderXML(NSData *data, BOOL download) {
    return download?RBOPDSReadXML(data.bytes,data.length,NULL):RBParsePackageXML(data.bytes,data.length);
}
static RBPackageStatus RBInspectHeaders(NSData *container,NSSet *members,BOOL download,RBReadOPF read,
                                        NSString **path,xmlDocPtr *document,NSString **reason) {
    if(path)*path=nil;
    if(document)*document=NULL;
    if([members containsObject:@"META-INF/encryption.xml"])
        return RBReportPackage(RBInspectPackageDocument(NULL,true),reason);
    if(members&&![members containsObject:@"META-INF/container.xml"])
        return RBReportPackage(RBPackageResult(RBPackageCorrupt,"The EPUB is missing META-INF/container.xml."),reason);
    if(!container||container.length>RBPackageXMLLimit)
        return RBReportPackage(RBPackageResult(RBPackageNeedsInspection,"The EPUB container could not be read within the inspection limit."),reason);
    xmlDocPtr xml=RBReadHeaderXML(container,download);
    xmlChar *raw=NULL;
    RBPackageInspection root=RBInspectContainerDocument(xml,&raw);
    xmlFreeDoc(xml);
    if(!raw)return RBReportPackage(root,reason);
    NSString *opf=[NSString stringWithUTF8String:(const char *)raw];
    xmlFree(raw);
    if(!RBPackageCachedPath(opf))
        return RBReportPackage(RBPackageResult(RBPackageUnsupported,"This EPUB package file extension is not supported."),reason);
    if(members&&![members containsObject:opf])
        return RBReportPackage(RBPackageResult(RBPackageCorrupt,"The EPUB package document is missing."),reason);
    NSData *package=read(opf);
    if(!package||package.length>RBPackageXMLLimit)
        return RBReportPackage(RBPackageResult(RBPackageNeedsInspection,"The EPUB package could not be read within the inspection limit."),reason);
    xmlDocPtr doc=RBReadHeaderXML(package,download);
    // Keep the Objective-C objects alive for the synchronous C walker.
    __attribute__((objc_precise_lifetime)) NSMutableSet *seen=[NSMutableSet set];
    // The narrated renderer asks for a DOM and accepts only its original
    // unambiguous flow profile. Library and acquisition may also route to
    // the occurrence-aware workspace. Both profiles validate local members.
    RBMemberCheckContext context={opf,members,seen,document==NULL};
    RBPackageInspection result=RBInspectPackageProfile(doc,false,context.workspace,RBCheckMember,&context);
    if(result.status==RBPackageSupported){
        if(path)*path=opf;
        if(document){*document=doc;doc=NULL;}
        if(root.status!=RBPackageSupported)result=root;
        else if(!members)result=RBPackageResult(RBPackageNeedsInspection,"EPUB archive entries have not been verified.");
    }
    xmlFreeDoc(doc);
    return RBReportPackage(result,reason);
}

RBPackageStatus RBInspectEPUBHeaders(NSData *container,NSData *package,NSSet *members,NSString **reason) {
    return RBInspectHeaders(container,members,NO,^NSData *(NSString *opf){return package;},NULL,NULL,reason);
}

static RBPackageStatus RBInspectArchive(NSString *path,BOOL download,NSString **reason) {
    RBArchiveService *archive=[RBArchiveService new];
    NSError *error=nil;
    NSArray *entries=[archive entriesForArchive:path error:&error];
    if(!entries){
        if(reason)*reason=error.localizedDescription?:@"Cannot inspect the EPUB archive.";
        return RBPackageNeedsInspection;
    }
    if([entries containsObject:@"META-INF/encryption.xml"]){
        if(reason)*reason=RBProtectionReason([archive dataForMember:@"META-INF/encryption.xml" archive:path maximumBytes:256*1024 error:nil]);
        return RBPackageUnsupported;
    }
    if(download){
        NSData *mime=[archive dataForMember:@"mimetype" archive:path maximumBytes:64 error:nil];
        if(![mime isEqual:[@"application/epub+zip" dataUsingEncoding:NSUTF8StringEncoding]])
            return RBReportPackage(RBPackageResult(RBPackageCorrupt,"The download is missing the EPUB file type declaration."),reason);
    }
    NSData *container=[archive dataForMember:@"META-INF/container.xml" archive:path
                                 maximumBytes:download?64*1024:RBPackageXMLLimit error:nil];
    return RBInspectHeaders(container,[NSSet setWithArray:entries],download,^NSData *(NSString *opf){
        return [archive dataForMember:opf archive:path maximumBytes:download?RBOPDSFeedLimit:RBPackageXMLLimit error:nil];
    },NULL,NULL,reason);
}

RBPackageStatus RBInspectEPUBAtPath(NSString *path,NSString **reason) {
    return RBInspectArchive(path,NO,reason);
}
RBPackageStatus RBInspectEPUBDownload(NSString *path,NSString **reason) {
    return RBInspectArchive(path,YES,reason);
}

static NSData *RBReadCachedHeader(NSString *folder,NSString *member) {
    NSString *path=[folder stringByAppendingPathComponent:member];
    NSDictionary *attrs=[[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
    if(![attrs[NSFileType] isEqual:NSFileTypeRegular]||[attrs fileSize]>RBPackageXMLLimit)return nil;
    return [NSData dataWithContentsOfFile:path];
}

RBPackageStatus RBInspectEPUBCache(NSString *folder,NSSet *members,NSString **path,xmlDocPtr *document,NSString **reason) {
    NSData *container=[members containsObject:@"META-INF/container.xml"]?RBReadCachedHeader(folder,@"META-INF/container.xml"):nil;
    return RBInspectHeaders(container,members,NO,^NSData *(NSString *opf){
        return RBReadCachedHeader(folder,opf);
    },path,document,reason);
}
