#import "RBOPDSCatalog.h"
#import "RBTransferRecord.h"
#import "RBRemoteAudioSource.h"
#import "RBPackageInspection.h"
#import "RBOPDSController.h"
#import "RBRangeClient.h"
#import "RBRemotePublication.h"
#import "RBTransferManager.h"
#import "RBStorytellerLogin.h"

static NSDictionary *Parse(NSString *source) {
    return RBOPDSParseCatalog([source dataUsingEncoding:NSUTF8StringEncoding],
        [NSURL URLWithString:@"https://catalog.example/base/feed"],nil);
}
NSDictionary *RBOPDSNativeValidation(void) {
    NSMutableDictionary *checks=[NSMutableDictionary dictionary];
    NSDictionary *atom=Parse(@"<feed xmlns='http://www.w3.org/2005/Atom' xml:base='/catalog/'><title>Native Atom</title><link rel='next' href='../page2' type='application/opds+json'/><entry xml:base='books/'><title>Book</title><link rel='http://opds-spec.org/acquisition/open-access' href='../novel.epub' type='application/epub+zip'/><link rel='http://opds-spec.org/acquisition/buy' href='purchase' type='application/epub+zip'/></entry><entry><title>Audio</title><link rel='http://opds-spec.org/acquisition' href='book.m4b' type='audio/mp4'/><link rel='http://opds-spec.org/acquisition/open-access' href='book.mp3' type='audio/mpeg'/></entry><entry xmlns='https://foreign.example'><title>Ignore</title><link href='bad.epub' rel='download' type='application/epub+zip'/></entry></feed>");
    NSArray *rows=atom[@"rows"];
    checks[@"opdsAtomNamespacedRows"]=@(rows.count==4&&[atom[@"title"] isEqual:@"Native Atom"]);
    checks[@"opdsAtomXMLBase"]=@(rows.count==4&&[[rows[1][@"URL"] absoluteString] isEqual:@"https://catalog.example/catalog/novel.epub"]);
    checks[@"opdsAtomPaginationAndFormats"]=@(rows.count==4&&[rows[0][@"kind"] unsignedIntegerValue]==RBOPDSCatalog&&
        [rows[1][@"kind"] unsignedIntegerValue]==RBOPDSEPUB&&[rows[2][@"kind"] unsignedIntegerValue]==RBOPDSM4B&&[rows[3][@"kind"] unsignedIntegerValue]==RBOPDSMP3);
    NSDictionary *json=Parse(@"{\"metadata\":{\"title\":{\"en\":\"Native JSON\"}},\"navigation\":[{\"title\":\"New books\",\"href\":\"../new\",\"type\":\"application/opds+json\"}],\"publications\":[{\"metadata\":{\"title\":\"A book\"},\"links\":[{\"rel\":[\"alternate\",\"download\"],\"href\":\"books/a.epub\",\"type\":\"application/epub+zip\"},{\"rel\":\"buy\",\"href\":\"paid.epub\",\"type\":\"application/epub+zip\"},{\"rel\":\"download\",\"href\":\"license\",\"type\":\"application/epub+zip\",\"properties\":{\"indirectAcquisition\":[]}}]}],\"groups\":[{\"metadata\":{\"title\":\"Authors\"},\"navigation\":[{\"title\":\"All authors\",\"href\":\"authors\",\"type\":\"application/opds+json\"}]}]}");
    rows=json[@"rows"];
    checks[@"opdsJSONNavigationGroupsAndDownloadAlias"]=@(rows.count==3&&[json[@"title"] isEqual:@"Native JSON"]&&
        [[rows[1][@"URL"] absoluteString] isEqual:@"https://catalog.example/base/books/a.epub"]);
    NSDictionary *unsafe=Parse(@"{\"metadata\":{\"title\":\"Unsafe links\"},\"publications\":[{\"metadata\":{\"title\":\"Book\"},\"links\":[{\"rel\":\"download\",\"href\":\"https://user:secret@catalog.example/book.epub\",\"type\":\"application/epub+zip\"},{\"rel\":\"download\",\"href\":\"file:///tmp/book.epub\",\"type\":\"application/epub+zip\"},{\"rel\":\"download\",\"href\":\"https://catalog.example/\\u0000book.epub\",\"type\":\"application/epub+zip\"}]}]}");
    checks[@"opdsUnsafeURLsOmitted"]=@(unsafe&&[unsafe[@"rows"] count]==0&&[unsafe[@"partial"] boolValue]);
    NSDictionary *malformed=Parse(@"{\"metadata\":{\"title\":\"Malformed optional rows\"},\"navigation\":[null,12],\"publications\":[null,{\"metadata\":null,\"links\":[null,{\"rel\":3,\"href\":false,\"type\":12}]}]}");
    checks[@"opdsMalformedOptionalRowsBounded"]=@(malformed&&[malformed[@"rows"] count]==0&&[malformed[@"partial"] boolValue]);
    checks[@"opdsRejectsMissingTitle"]=@(Parse(@"{\"publications\":[]}")==nil);
    checks[@"opdsRejectsDTD"]=@(Parse(@"<!DOCTYPE feed [<!ENTITY x 'value'>]><feed xmlns='http://www.w3.org/2005/Atom'><title>&x;</title></feed>")==nil);
    NSMutableArray *navigation=[NSMutableArray array];
    for(NSUInteger i=0;i<257;i++)[navigation addObject:@{@"title":[NSString stringWithFormat:@"Item %lu",(unsigned long)i],
        @"href":[NSString stringWithFormat:@"page/%lu",(unsigned long)i],@"type":@"application/opds+json"}];
    NSData *many=[NSJSONSerialization dataWithJSONObject:@{@"metadata":@{@"title":@"Bounded list"},@"navigation":navigation} options:0 error:nil];
    NSDictionary *bounded=RBOPDSParseCatalog(many,[NSURL URLWithString:@"https://catalog.example/feed"],nil);
    checks[@"opdsRowLimitReported"]=@([bounded[@"rows"] count]==256&&[bounded[@"partial"] boolValue]);
    NSData *large=[NSMutableData dataWithLength:RBOPDSFeedLimit+1];
    checks[@"opdsFeedByteLimit"]=@(RBOPDSParseCatalog(large,[NSURL URLWithString:@"https://catalog.example/feed"],nil)==nil);
    NSDictionary *attributes=Parse(@"<feed xmlns='http://www.w3.org/2005/Atom' xmlns:x='https://foreign.example'><title>Attributes</title><entry><title>Book</title><link x:href='bad1.epub' rel='http://opds-spec.org/acquisition/open-access' type='application/epub+zip'/><link href='bad2.epub' x:rel='http://opds-spec.org/acquisition/open-access' type='application/epub+zip'/><link href='bad3.epub' rel='http://opds-spec.org/acquisition/open-access' x:type='application/epub+zip'/><link href='good.epub' rel='http://opds-spec.org/acquisition/open-access' type='application/epub+zip'/></entry></feed>");
    checks[@"opdsForeignAttributesIgnored"]=@([attributes[@"rows"] count]==1&&[[[attributes[@"rows"] firstObject][@"URL"] lastPathComponent] isEqual:@"good.epub"]);
    NSString *container=@"<container xmlns='urn:oasis:names:tc:opendocument:xmlns:container'><rootfiles><rootfile full-path='Book/package.opf' media-type='application/oebps-package+xml'/></rootfiles></container>";
    checks[@"opdsEPUBContainerRootfile"]=@([RBOPDSEPUBPackagePath([container dataUsingEncoding:NSUTF8StringEncoding]) isEqual:@"Book/package.opf"]);
    checks[@"opdsEPUBRejectsInvalidContainer"]=@(RBOPDSEPUBPackagePath([@"<container>not a rootfile</container>" dataUsingEncoding:NSUTF8StringEncoding])==nil&&
        RBOPDSEPUBPackagePath([[container stringByReplacingOccurrencesOfString:@"Book/package.opf" withString:@"../package.opf"] dataUsingEncoding:NSUTF8StringEncoding])==nil);
    NSString *package=@"<package xmlns='http://www.idpf.org/2007/opf' version='3.0'><metadata/><manifest><item id='chapter' href='chapter.xhtml' media-type='application/xhtml+xml'/></manifest><spine><itemref idref='chapter'/></spine></package>";
    checks[@"opdsEPUBPackageStructure"]=@(RBOPDSIsPackageDocument([package dataUsingEncoding:NSUTF8StringEncoding]));
    checks[@"opdsEPUBRejectsMissingSpineTarget"]=@(!RBOPDSIsPackageDocument([[package stringByReplacingOccurrencesOfString:@"idref='chapter'" withString:@"idref='absent'"] dataUsingEncoding:NSUTF8StringEncoding]));
    NSData *containerData=[container dataUsingEncoding:NSUTF8StringEncoding],*packageData=[package dataUsingEncoding:NSUTF8StringEncoding];
    NSSet *headers=[NSSet setWithObjects:@"META-INF/container.xml",@"Book/package.opf",nil];
    NSSet *members=[headers setByAddingObject:@"Book/chapter.xhtml"];
    NSString *reason=nil;
    checks[@"opdsEPUBVerifiedHeaders"]=@(RBInspectEPUBHeaders(containerData,packageData,members,&reason)==RBPackageSupported&&!reason);
    checks[@"opdsEPUBMissingSection"]=@(RBInspectEPUBHeaders(containerData,packageData,headers,&reason)==RBPackageCorrupt&&reason.length);
    checks[@"opdsEPUBEncrypted"]=@(RBInspectEPUBHeaders(containerData,packageData,[members setByAddingObject:@"META-INF/encryption.xml"],&reason)==RBPackageUnsupported&&reason.length);
    checks[@"opdsEPUBUnverified"]=@(RBInspectEPUBHeaders(containerData,nil,members,&reason)==RBPackageNeedsInspection&&reason.length);
    NSString *fixed=[package stringByReplacingOccurrencesOfString:@"<itemref " withString:@"<itemref properties='rendition:layout-pre-paginated' "];
    NSData *fixedData=[fixed dataUsingEncoding:NSUTF8StringEncoding];
    checks[@"opdsEPUBFixedLayout"]=@(RBOPDSIsPackageDocument(fixedData)&&RBInspectEPUBHeaders(containerData,fixedData,members,&reason)==RBPackageSupported&&!reason);
    NSString *relative=[package stringByReplacingOccurrencesOfString:@"href='chapter.xhtml'" withString:@"href='../Book/%63hapter.xhtml'"];
    checks[@"opdsEPUBResolvedSpine"]=@(RBInspectEPUBHeaders(containerData,[relative dataUsingEncoding:NSUTF8StringEncoding],members,&reason)==RBPackageSupported&&!reason);
    NSDictionary *search=Parse(@"{\"metadata\":{\"title\":\"Catalog\"},\"publications\":[],\"links\":[{\"rel\":\"search\",\"type\":\"application/opds+json\",\"templated\":true,\"href\":\"../find{?q}\"}]}");
    NSDictionary *searchRow=[search[@"rows"] firstObject];
    NSURL *base=searchRow[@"URL"],*expanded=RBOPDSExpandSearch(searchRow[@"searchTemplate"],base,@"a & b");
    checks[@"opdsTemplatedSearchEscapesTerms"]=@([expanded.host isEqual:@"catalog.example"]&&[expanded.path isEqual:@"/find"]&&
        [expanded.absoluteString rangeOfString:@"q=a%20%26%20b"].location!=NSNotFound);
    NSDictionary *storySearch=Parse(@"{\"metadata\":{\"title\":\"All Books\"},\"publications\":[],\"links\":[{\"rel\":\"search\",\"type\":\"application/opds+json\",\"templated\":true,\"href\":\"/opds/v2/search{?query}\"}]}");
    NSDictionary *storyRow=[storySearch[@"rows"] firstObject];
    NSURL *query=RBOPDSExpandSearch(storyRow[@"searchTemplate"],storyRow[@"URL"],@"Moby & 海");
    checks[@"opdsStorytellerQueryLink"]=@(storyRow&&![storySearch[@"partial"] boolValue]&&
        [query.absoluteString isEqual:@"https://catalog.example/opds/v2/search?query=Moby%20%26%20%E6%B5%B7"]&&
        [RBOPDSExpandSearch(@"/opds/v2/search?query={query}",base,@"Moby & 海") isEqual:query]&&
        !RBOPDSExpandSearch(@"https://other.invalid/search{?query}",base,@"x")&&
        !RBOPDSExpandSearch(@"/search?query={query}-suffix",base,@"x"));
    checks[@"opdsSearchRejectsForeignOriginAndUnsafeSlots"]=@(base&&!RBOPDSExpandSearch(@"https://other.example/?q={searchTerms}",base,@"test")&&
        !RBOPDSExpandSearch(@"/{searchTerms}",base,@"test")&&!RBOPDSExpandSearch(@"?q={q}&other={q}",base,@"test"));
    checks[@"opdsExplainsUnsupportedAcquisitions"]=@([atom[@"restricted"] boolValue]&&[json[@"restricted"] boolValue]);
    [checks addEntriesFromDictionary:RBTransferRecordValidation()];
    [checks addEntriesFromDictionary:RBTransferQueueValidation()];
    [checks addEntriesFromDictionary:RBOPDSCatalogUIValidation()];
    [checks addEntriesFromDictionary:RBRangeClientValidation()];
    [checks addEntriesFromDictionary:RBRemotePublicationValidation()];
    [checks addEntriesFromDictionary:RBRemoteAudioValidation()];
    [checks addEntriesFromDictionary:RBStorytellerLoginNativeValidation()];
    [checks addEntriesFromDictionary:RBOPDSTransferNativeValidation()];
    BOOL ok=YES;for(NSNumber *value in checks.allValues)ok=ok&&value.boolValue;
    checks[@"ok"]=@(ok);return checks;
}
