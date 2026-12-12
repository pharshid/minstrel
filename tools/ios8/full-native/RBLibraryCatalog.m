#import "RBLibraryCatalog.h"
#import "RBCatalogFields.h"
#import "RBPackageInspection.h"
#import "RBReadingProgress.h"
#import "RBLocalLibrary.h"
#import "RBArchiveService.h"
#import "RBNativeImage.h"
#import <libxml/parser.h>
#import <libxml/tree.h>
#import <sqlite3.h>
#import <sys/stat.h>
#import <errno.h>
#import <math.h>

static NSString *RBString(const xmlChar *s){return s?[[NSString alloc] initWithUTF8String:(const char *)s]:nil;}
static BOOL RBIs(xmlNodePtr n,const char *name){return n&&n->type==XML_ELEMENT_NODE&&xmlStrEqual(n->name,(const xmlChar *)name);}
static NSString *RBProp(xmlNodePtr n,const char *key){if(!n)return nil;xmlChar *raw=xmlGetNoNsProp(n,(const xmlChar *)key);NSString *value=RBString(raw);if(raw)xmlFree(raw);return value;}
static xmlNodePtr RBChild(xmlNodePtr n,const char *name){for(xmlNodePtr c=n?n->children:NULL;c;c=c->next)if(RBPackageSection(c,name))return c;return NULL;}
static NSString *RBText(xmlNodePtr n){
    if(!n)return @"";
    xmlChar *raw=xmlNodeGetContent(n);NSString *s=RBString(raw)?:@"";if(raw)xmlFree(raw);
    // Bound label lengths before normalization.
    if(s.length>2048)s=[s substringToIndex:2048];
    NSMutableArray *words=[NSMutableArray array];
    for(NSString *part in [s componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]])if(part.length)[words addObject:part];
    return [words componentsJoinedByString:@" "];
}
static xmlDocPtr RBMetadataXML(NSData *data){
    if(!data.length||data.length>4*1024*1024)return NULL;
    xmlDocPtr d=xmlReadMemory(data.bytes,(int)data.length,NULL,NULL,XML_PARSE_NONET|XML_PARSE_NOERROR|XML_PARSE_NOWARNING);
    // No entity expansion or external subset loading. Catalog wrappers with
    // external doctypes simply have no preview; the reader has its own parser.
    if(d&&(d->extSubset||(d->intSubset&&(d->intSubset->SystemID||d->intSubset->ExternalID||d->intSubset->entities||d->intSubset->pentities)))){xmlFreeDoc(d);return NULL;}
    return d;
}
static NSString *RBResolve(NSString *base,NSString *href){
    if(!href.length||href.length>4096)return nil;
    NSString *part=[[[href componentsSeparatedByString:@"#"] firstObject] stringByRemovingPercentEncoding];
    if(!part.length||[part hasPrefix:@"/"]||[part containsString:@":"]||[part containsString:@"\\"]||[part containsString:@"?"]||[part rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location!=NSNotFound)return nil;
    NSMutableArray *pieces=[NSMutableArray array];
    for(NSString *p in [[[base stringByDeletingLastPathComponent] stringByAppendingPathComponent:part] componentsSeparatedByString:@"/"]){
        if(!p.length||[p isEqual:@"."])continue;
        if([p isEqual:@".."]){if(!pieces.count)return nil;[pieces removeLastObject];}else [pieces addObject:p];
    }
    return pieces.count?[pieces componentsJoinedByString:@"/"]:nil;
}
static NSString *RBWrapperImage(xmlNodePtr n,NSString *base){
    for(xmlNodePtr c=n;c;c=c->next){
        if(RBIs(c,"img")||RBIs(c,"image")){
            NSString *href=RBIs(c,"img")?RBProp(c,"src"):RBProp(c,"href");
            if(!href&&RBIs(c,"image")){xmlChar *v=xmlGetNsProp(c,(const xmlChar *)"href",(const xmlChar *)"http://www.w3.org/1999/xlink");href=RBString(v);if(v)xmlFree(v);}
            NSString *member=RBResolve(base,href);if(member)return member;
        }
        if(c->type==XML_ELEMENT_NODE){NSString *member=RBWrapperImage(c->children,base);if(member)return member;}
    }
    return nil;
}
static NSData *RBRead(RBArchiveService *archive,NSString *path,NSString *name,NSUInteger max,NSMutableDictionary *stats){
    if(!name.length)return nil;
    stats[@"memberReadAttempts"]=@([stats[@"memberReadAttempts"] unsignedIntegerValue]+1);
    NSData *data=[archive dataForMember:name archive:path maximumBytes:max error:nil];
    if(data){stats[@"memberReads"]=@([stats[@"memberReads"] unsignedIntegerValue]+1);stats[@"bytesRead"]=@([stats[@"bytesRead"] unsignedLongLongValue]+data.length);}
    return data;
}
static void RBAddField(void *context,const char *field,const xmlChar *raw){
    NSMutableDictionary *record=(__bridge NSMutableDictionary *)context;
    NSString *key=[NSString stringWithUTF8String:field];
    NSMutableArray *values=record[key];
    if(values.count>=32||xmlStrlen(raw)>1024)return;
    NSString *value=[RBString(raw) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if(!value.length)return;
    for(NSString *existing in values)if([existing caseInsensitiveCompare:value]==NSOrderedSame)return;
    if(!values){values=[NSMutableArray array];record[key]=values;}
    [values addObject:value];
}
static NSDictionary *RBScanBook(NSDictionary *inventory,NSMutableDictionary *stats){
    NSString *path=inventory[@"path"];
    NSMutableDictionary *r=[inventory mutableCopy];
    r[@"fieldsVersion"]=@4;r[@"author"]=@"";r[@"sections"]=@[];r[@"linearSections"]=@[];
    r[@"timedSections"]=@[];r[@"metadataOK"]=@NO;r[@"coverStatus"]=@"No cover";
    RBArchiveService *archive=[RBArchiveService new];
    NSError *archiveError=nil;
    NSArray *members=[archive entriesForArchive:path error:&archiveError];
    if(!members){
        r[@"packageStatus"]=@(RBPackageNeedsInspection);
        r[@"packageReason"]=archiveError.localizedDescription?:@"Cannot inspect the EPUB archive.";
        return r;
    }
    NSData *container=RBRead(archive,path,@"META-INF/container.xml",RBPackageXMLLimit,stats);
    xmlDocPtr doc=RBParsePackageXML(container.bytes,container.length);
    xmlChar *firstPath=NULL;
    RBInspectContainerDocument(doc,&firstPath);
    NSString *package=RBString(firstPath);
    xmlFree(firstPath);xmlFreeDoc(doc);
    NSData *packageData=RBRead(archive,path,package,RBPackageXMLLimit,stats);
    // Inspect cold metadata only. Reuse the same archive index and bytes and
    // retain normal title, cover and author metadata even for rejected books.
    NSString *reason=nil;
    RBPackageStatus status=RBInspectEPUBHeaders(container,packageData,[NSSet setWithArray:members],&reason);
    if(status==RBPackageUnsupported&&[members containsObject:@"META-INF/encryption.xml"])
        reason=RBProtectionReason(RBRead(archive,path,@"META-INF/encryption.xml",256*1024,stats));
    r[@"packageStatus"]=@(status);r[@"packageReason"]=reason?:@"";
    doc=RBMetadataXML(packageData);if(!doc)return r;
    xmlNodePtr root=xmlDocGetRootElement(doc);
    xmlNodePtr metadata=RBChild(root,"metadata"),manifest=RBChild(root,"manifest"),spine=RBChild(root,"spine");
    if(!RBPackageRootIsValid(root)||!metadata||!manifest||!spine){xmlFreeDoc(doc);return r;}
    RBCatalogReadFields(metadata,RBAddField,(__bridge void *)r);
    NSString *title=nil,*coverID=nil,*coverMember=nil,*guideCover=nil,*version=RBProp(root,"version");
    NSMutableArray *authors=[NSMutableArray array];
    for(xmlNodePtr n=metadata->children;n;n=n->next){
        if(RBPackageDCMetadata(n,"title")&&!title.length)title=RBText(n);
        if(RBPackageDCMetadata(n,"creator")&&authors.count<8){NSString *author=RBText(n);if(author.length)[authors addObject:author];}
        if(RBPackageChild(n,"metadata")&&RBIs(n,"meta")&&[RBProp(n,"name") isEqual:@"cover"])coverID=RBProp(n,"content");
    }
    NSMutableDictionary *items=[NSMutableDictionary dictionary];
    for(xmlNodePtr n=manifest->children;n&&items.count<20000;n=n->next){
        if(!RBPackageChild(n,"manifest")||!RBIs(n,"item"))continue;
        NSString *identifier=RBProp(n,"id"),*member=RBPackageReference(package,RBProp(n,"href"));
        if(!identifier.length||!member)continue;
        items[identifier]=@{@"member":member,@"type":RBProp(n,"media-type")?:@"",@"overlay":RBProp(n,"media-overlay")?:@""};
        NSArray *properties=[(RBProp(n,"properties")?:@"") componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if(!coverMember&&[properties containsObject:@"cover-image"])coverMember=member;
    }
    if(!coverMember&&coverID)coverMember=items[coverID][@"member"];
    if(!coverMember)for(xmlNodePtr n=RBChild(root,"guide")?RBChild(root,"guide")->children:NULL;n;n=n->next){
        if(RBPackageChild(n,"guide")&&RBIs(n,"reference")&&[RBProp(n,"type") isEqual:@"cover"]){guideCover=RBResolve(package,RBProp(n,"href"));break;}
    }
    NSMutableArray *sections=[NSMutableArray array],*timed=[NSMutableArray array],*linear=[NSMutableArray array];
    BOOL completeSpine=YES;
    for(xmlNodePtr n=spine->children;n&&sections.count<20000;n=n->next){
        if(!RBPackageChild(n,"spine")||!RBIs(n,"itemref"))continue;
        NSDictionary *item=items[RBProp(n,"idref")?:@""];
        if(![item[@"type"] isEqual:@"application/xhtml+xml"]){completeSpine=NO;continue;}
        [sections addObject:item[@"member"]];if([item[@"overlay"] length])[timed addObject:item[@"member"]];
        if(![RBProp(n,"linear") isEqual:@"no"])[linear addObject:item[@"member"]];
    }
    xmlFreeDoc(doc);
    r[@"title"]=title.length?title:r[@"title"];r[@"author"]=[authors componentsJoinedByString:@", "];
    r[@"epubVersion"]=version?:@"";r[@"sections"]=sections;r[@"timedSections"]=timed;r[@"metadataOK"]=@YES;
    if(completeSpine&&[NSSet setWithArray:sections].count==sections.count)r[@"linearSections"]=linear;
    if(!coverMember)coverMember=guideCover;
    if(coverMember.length&&[@[@"xhtml",@"html",@"htm"] containsObject:coverMember.pathExtension.lowercaseString]){
        xmlDocPtr wrapper=RBMetadataXML(RBRead(archive,path,coverMember,256*1024,stats));
        NSString *image=wrapper?RBWrapperImage(xmlDocGetRootElement(wrapper),coverMember):nil;
        if(wrapper)xmlFreeDoc(wrapper);
        coverMember=image;
    }
    if(coverMember.length){
        r[@"coverStatus"]=@"Cover unavailable";
        NSData *data=RBRead(archive,path,coverMember,8*1024*1024,stats);
        NSData *thumb=[RBNativeImage thumbnailForData:data svg:[coverMember.pathExtension.lowercaseString isEqual:@"svg"] error:nil];
        if(thumb.length){r[@"cover"]=thumb;r[@"coverStatus"]=@"Cover";}
    }
    return r;
}

static BOOL RBStringArray(id value,NSUInteger count,NSUInteger length){
    if(![value isKindOfClass:[NSArray class]]||[value count]>count)return NO;
    for(id item in value)if(![item isKindOfClass:[NSString class]]||[item length]>length)return NO;
    return YES;
}
static BOOL RBCachedMetadataValid(NSDictionary *record,NSString *path,NSString *identity){
    if(![record[@"fieldsVersion"] isEqual:@4]||![record[@"identity"] isEqual:identity]||![record[@"path"] isEqual:path])return NO;
    NSNumber *status=record[@"packageStatus"];
    if(![status isKindOfClass:[NSNumber class]]||status.integerValue<RBPackageSupported||status.integerValue>RBPackageNeedsInspection||
       ![record[@"packageReason"] isKindOfClass:[NSString class]]||!RBStringArray(record[@"linearSections"],20000,8192))return NO;
    for(NSString *field in @[@"title",@"author",@"coverStatus",@"epubVersion"])
        if(record[field]&&![record[field] isKindOfClass:[NSString class]])return NO;
    if(![record[@"title"] isKindOfClass:[NSString class]]||![record[@"author"] isKindOfClass:[NSString class]]||![record[@"metadataOK"] isKindOfClass:[NSNumber class]])return NO;
    if(!RBStringArray(record[@"sections"],20000,8192)||!RBStringArray(record[@"timedSections"],20000,8192))return NO;
    for(NSString *field in @[@"tags",@"languages",@"series"])
        if(record[field]&&!RBStringArray(record[field],32,1024))return NO;
    id cover=record[@"cover"];
    return !cover||([cover isKindOfClass:[NSData class]]&&[cover length]<=48*1024);
}
static NSError *RBError(sqlite3 *db,NSString *operation){
    return [NSError errorWithDomain:@"Minstrel.LibraryCatalog" code:db?sqlite3_errcode(db):1 userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"%@: %s",operation,db?sqlite3_errmsg(db):"catalog unavailable"]}];
}
static BOOL RBBind(sqlite3_stmt *stmt,int i,NSString *s){return s&&sqlite3_bind_text(stmt,i,s.UTF8String,-1,SQLITE_TRANSIENT)==SQLITE_OK;}
static NSDictionary *RBDecode(sqlite3_stmt *stmt,int column){
    int n=sqlite3_column_bytes(stmt,column);
    if(n<=0||n>4*1024*1024)return nil;
    NSData *data=[NSData dataWithBytes:sqlite3_column_blob(stmt,column) length:(NSUInteger)n];
    id record=[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:nil];
    return [record isKindOfClass:[NSDictionary class]]?record:nil;
}
static BOOL RBWrite(sqlite3 *db,const char *sql,NSString *path,NSString *identity,NSDictionary *value){
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:value format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if(!data.length||data.length>4*1024*1024)return NO;
    sqlite3_stmt *stmt=NULL;
    BOOL ok=sqlite3_prepare_v2(db,sql,-1,&stmt,NULL)==SQLITE_OK&&RBBind(stmt,1,path)&&RBBind(stmt,2,identity)&&sqlite3_bind_blob(stmt,3,data.bytes,(int)data.length,SQLITE_TRANSIENT)==SQLITE_OK&&sqlite3_step(stmt)==SQLITE_DONE;
    sqlite3_finalize(stmt);return ok;
}
static NSDictionary *RBLookup(sqlite3 *db,const char *sql,NSString *path,NSString *identity){
    sqlite3_stmt *stmt=NULL;NSDictionary *r=nil;
    if(sqlite3_prepare_v2(db,sql,-1,&stmt,NULL)==SQLITE_OK&&RBBind(stmt,1,path)&&RBBind(stmt,2,identity)&&sqlite3_step(stmt)==SQLITE_ROW)r=RBDecode(stmt,0);
    sqlite3_finalize(stmt);return r;
}

// Use the actual DTCoreText inputs, independent of controls such as Follow,
// brightness or screen-step buttons. Bump the prefix if the renderer changes
// its UTF-16 output for the same options.
static NSString *RBReadingProfile(NSDictionary *options) {
    if(![options isKindOfClass:[NSDictionary class]])return nil;
    NSMutableArray *values=[NSMutableArray array];
    for(NSString *key in @[@"fontFamily",@"fontSize",@"lineHeightMultiple",@"theme",@"maximumImageWidth",@"maximumImageHeight"]){
        id value=options[key];
        if(value&&![value isKindOfClass:[NSString class]]&&![value isKindOfClass:[NSNumber class]])return nil;
        [values addObject:value?:[NSNull null]];
    }
    NSData *encoded=[NSJSONSerialization dataWithJSONObject:values options:0 error:nil];
    NSString *json=encoded.length&&encoded.length<=1000?[[NSString alloc] initWithData:encoded encoding:NSUTF8StringEncoding]:nil;
    return json?[@"rendered-utf16-v2|" stringByAppendingString:json]:nil;
}
static NSDictionary *RBManualAnchor(NSDictionary *position) {
    if(![position isKindOfClass:[NSDictionary class]])return nil;
    NSString *chapter=position[@"chapter"];NSNumber *anchor=position[@"textAnchor"];
    if(![chapter isKindOfClass:[NSString class]]||!chapter.length||chapter.length>8192||
       ![anchor isKindOfClass:[NSNumber class]]||anchor.longLongValue<0)return nil;
    return @{@"chapter":chapter,@"textAnchor":anchor};
}
static NSDictionary *RBMeasuredLengths(sqlite3 *db,NSString *path,NSString *identity,NSString *profile) {
    if(!path.length||!identity.length||!profile.length)return nil;
    sqlite3_stmt *stmt=NULL;
    const char *sql="SELECT chapter, units FROM reading_length WHERE profile_id="
        "(SELECT id FROM reading_profile WHERE path=? AND identity=? AND profile=?) LIMIT 20001";
    BOOL ok=sqlite3_prepare_v2(db,sql,-1,&stmt,NULL)==SQLITE_OK&&RBBind(stmt,1,path)&&RBBind(stmt,2,identity)&&RBBind(stmt,3,profile);
    NSMutableDictionary *lengths=[NSMutableDictionary dictionary];
    int rc=SQLITE_ERROR;
    while(ok&&(rc=sqlite3_step(stmt))==SQLITE_ROW){
        const unsigned char *name=sqlite3_column_text(stmt,0);
        NSString *chapter=name?[NSString stringWithUTF8String:(const char *)name]:nil;
        sqlite3_int64 length=sqlite3_column_int64(stmt,1);
        if(!chapter.length||chapter.length>8192||length<0||length>UINT32_MAX||lengths.count>=20000){ok=NO;break;}
        lengths[chapter]=@(length);
    }
    sqlite3_finalize(stmt);
    return ok&&rc==SQLITE_DONE?lengths:nil;
}
// Load only a compact summary into a catalog row. Measurements and intermediate
// dictionaries are released between books, not retained with the UI inventory.
static NSDictionary *RBReadingSummary(sqlite3 *db,NSDictionary *row) {
    NSString *path=row[@"path"],*identity=row[@"identity"];
    NSString *book=[RBLocalLibrary readingKeyForPath:path identity:identity];
    NSDictionary *saved=RBLookup(db,"SELECT data FROM reading_intent WHERE book=? AND format=?",book,@"v1");
    NSDictionary *manual=RBManualAnchor(saved[@"manual"]),*linear=RBManualAnchor(saved[@"linear"]);
    NSString *profile=saved[@"profile"];
    if(!manual||!linear||![profile isKindOfClass:[NSString class]]||
       ![profile hasPrefix:@"rendered-utf16-v2|"]||profile.length>1024)return nil;
    NSArray *sections=row[@"linearSections"];
    NSUInteger index=[sections indexOfObject:linear[@"chapter"]];
    if(index==NSNotFound||!sections.count||sections.count>20000)return nil;
    BOOL complete=[saved[@"complete"] isEqual:@YES]&&index==sections.count-1;
    NSDictionary *lengths=complete?nil:RBMeasuredLengths(db,path,identity,profile);
    NSMutableData *storage=[NSMutableData dataWithLength:sections.count*sizeof(uint64_t)];
    uint64_t *units=storage.mutableBytes;
    if(!units)return nil;
    for(NSUInteger i=0;i<sections.count;i++){
        NSNumber *length=lengths[sections[i]];
        units[i]=length?length.unsignedLongLongValue:UINT64_MAX;
    }
    RBReadingProgress value=RBMeasureReading(units,sections.count,index,[linear[@"textAnchor"] unsignedLongLongValue],complete);
    return @{@"manual":manual,@"linear":linear,@"known":@(value.known),@"complete":@(value.complete),
        @"percent":@(value.percent),@"fraction":@(value.fraction)};
}

@implementation RBLibraryCatalog {
    sqlite3 *_db;
}
+ (NSString *)defaultPath {
    NSString *support=[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,NSUserDomainMask,YES) firstObject];
    return [[support stringByAppendingPathComponent:@"Minstrel"] stringByAppendingPathComponent:@"library-v1.sqlite"];
}
- (instancetype)initWithPath:(NSString *)path error:(NSError **)error {
    if(!(self=[super init]))return nil;
    if(![[NSFileManager defaultManager] createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:error])return nil;
    if(sqlite3_open_v2(path.fileSystemRepresentation,&_db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE,NULL)!=SQLITE_OK){if(error)*error=RBError(_db,@"Open library");return nil;}
    sqlite3_busy_timeout(_db,1000);
    // Application Support survives ordinary upgrades and reboots. Keep this
    // database with the reading store in backups. Only the path-indexed rows
    // are disposable. reading_intent must survive metadata rebuilds.
    const char *sql="PRAGMA journal_mode=DELETE; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON;"
       "CREATE TABLE IF NOT EXISTS reading_intent (book TEXT PRIMARY KEY NOT NULL, format TEXT NOT NULL, data BLOB NOT NULL);"
       "CREATE TABLE IF NOT EXISTS reading_profile (id INTEGER PRIMARY KEY, path TEXT NOT NULL, identity TEXT NOT NULL,"
       " profile TEXT NOT NULL, UNIQUE(path,identity,profile));"
       "CREATE TABLE IF NOT EXISTS reading_length (profile_id INTEGER NOT NULL REFERENCES reading_profile(id) ON DELETE CASCADE,"
       " chapter TEXT NOT NULL, units INTEGER NOT NULL CHECK(units>=0 AND units<=4294967295), PRIMARY KEY(profile_id,chapter));"
       // Bound each book's derived measurements to the three newest render
       // profiles and remove stale editions without changing reading positions.
       "CREATE TRIGGER IF NOT EXISTS trim_reading_profiles AFTER INSERT ON reading_profile BEGIN"
       " DELETE FROM reading_profile WHERE path=NEW.path AND (identity<>NEW.identity OR id NOT IN"
       " (SELECT id FROM reading_profile WHERE path=NEW.path AND identity=NEW.identity ORDER BY id DESC LIMIT 3)); END;"
       "CREATE TABLE IF NOT EXISTS metadata (path TEXT PRIMARY KEY NOT NULL, identity TEXT NOT NULL, data BLOB NOT NULL);"
       "CREATE TABLE IF NOT EXISTS listening_summary (path TEXT PRIMARY KEY NOT NULL, identity TEXT NOT NULL, data BLOB NOT NULL);";
    if(sqlite3_exec(_db,sql,NULL,NULL,NULL)!=SQLITE_OK){if(error)*error=RBError(_db,@"Initialize library");return nil;}
    return self;
}
- (void)dealloc {if(_db)sqlite3_close(_db);}
- (BOOL)recordReadingLength:(NSUInteger)length chapter:(NSString *)chapter path:(NSString *)path
                  identity:(NSString *)identity options:(NSDictionary *)options error:(NSError **)error {
    NSString *profile=RBReadingProfile(options);
    if(!profile||!chapter.length||chapter.length>8192||!path.length||!identity.length||
       length>UINT32_MAX||![identity isEqual:RBPublicationFileIdentity(path)])return NO;
    // A repeat render does not change the stored count. Avoid rewriting the
    // whole book's measurements for every prefetch or search hit.
    sqlite3_stmt *s=NULL;
    BOOL ok=sqlite3_prepare_v2(_db,"INSERT OR IGNORE INTO reading_profile(path,identity,profile) VALUES(?,?,?)",-1,&s,NULL)==SQLITE_OK&&
        RBBind(s,1,path)&&RBBind(s,2,identity)&&RBBind(s,3,profile)&&sqlite3_step(s)==SQLITE_DONE;
    sqlite3_finalize(s);s=NULL;
    const char *sql="INSERT OR REPLACE INTO reading_length(profile_id,chapter,units)"
        " SELECT id,?4,?5 FROM reading_profile WHERE path=?1 AND identity=?2 AND profile=?3"
        " AND NOT EXISTS(SELECT 1 FROM reading_length WHERE profile_id=reading_profile.id AND chapter=?4 AND units=?5)";
    ok=ok&&sqlite3_prepare_v2(_db,sql,-1,&s,NULL)==SQLITE_OK&&RBBind(s,1,path)&&RBBind(s,2,identity)&&
        RBBind(s,3,profile)&&RBBind(s,4,chapter)&&sqlite3_bind_int64(s,5,(sqlite3_int64)length)==SQLITE_OK&&
        sqlite3_step(s)==SQLITE_DONE;
    sqlite3_finalize(s);
    if(!ok&&error)*error=RBError(_db,@"Cache rendered section length");
    return ok;
}
- (NSSet *)measuredChaptersForPath:(NSString *)path identity:(NSString *)identity options:(NSDictionary *)options {
    NSDictionary *lengths=RBMeasuredLengths(_db,path,identity,RBReadingProfile(options));
    return [NSSet setWithArray:lengths.allKeys?:@[]];
}
- (BOOL)recordReadingPosition:(NSDictionary *)position path:(NSString *)path identity:(NSString *)identity
                      options:(NSDictionary *)options nonlinear:(NSSet *)nonlinear complete:(BOOL)complete
                        error:(NSError **)error {
    if(!path.length||!identity.length||![identity isEqual:RBPublicationFileIdentity(path)])return NO;
    NSString *book=[RBLocalLibrary readingKeyForPath:path identity:identity];
    return [self saveIntent:position book:book options:options nonlinear:nonlinear complete:complete error:error];
}
- (BOOL)recordOnlineReadingPosition:(NSDictionary *)position readingKey:(NSString *)key
                     options:(NSDictionary *)options nonlinear:(NSSet *)nonlinear complete:(BOOL)complete
                       error:(NSError **)error {
    if(![key hasPrefix:@"online|"]||key.length!=71)return NO;
    return [self saveIntent:position book:key options:options nonlinear:nonlinear complete:complete error:error];
}
- (BOOL)saveIntent:(NSDictionary *)position book:(NSString *)book options:(NSDictionary *)options
          nonlinear:(NSSet *)nonlinear complete:(BOOL)complete error:(NSError **)error {
    NSDictionary *manual=RBManualAnchor(position);
    NSString *profile=RBReadingProfile(options);
    if(!manual||!profile||!book.length)return NO;
    NSDictionary *old=RBLookup(_db,"SELECT data FROM reading_intent WHERE book=? AND format=?",book,@"v1");
    BOOL supplement=[nonlinear containsObject:manual[@"chapter"]];
    NSDictionary *prior=RBManualAnchor(old[@"linear"]);
    NSDictionary *linear=supplement?prior:manual;
    // A supplement has no place in the denominator. Preserve the last linear
    // anchor while there. A subsequent move within the main text clears Finish.
    BOOL finished=(!supplement&&complete)||([linear isEqual:prior]&&[old[@"complete"] isEqual:@YES]);
    NSDictionary *record=@{@"manual":manual,@"linear":linear?:@{},@"profile":profile,@"complete":@(finished)};
    if([old isEqual:record])return YES;
    // Use full durability for user intent without imposing a full sync on
    // every background section measurement.
    BOOL ok=sqlite3_exec(_db,"PRAGMA synchronous=FULL",NULL,NULL,NULL)==SQLITE_OK&&
        RBWrite(_db,"INSERT OR REPLACE INTO reading_intent(book,format,data) VALUES(?,?,?)",book,@"v1",record);
    if(!ok&&error)*error=RBError(_db,@"Save reading intent");
    sqlite3_exec(_db,"PRAGMA synchronous=NORMAL",NULL,NULL,NULL);
    return ok;
}
- (BOOL)recordListeningSummary:(NSDictionary *)summary path:(NSString *)path identity:(NSString *)identity error:(NSError **)error {
    if(!summary||!path.length||!identity.length)return NO;
    BOOL ok=RBWrite(_db,"INSERT OR REPLACE INTO listening_summary(path,identity,data) VALUES(?,?,?)",path,identity,summary);
    if(!ok&&error)*error=RBError(_db,@"Save listening summary");return ok;
}
- (NSArray *)scanInventory:(NSArray *)inventory statistics:(NSDictionary **)statistics error:(NSError **)error {
    double start=[NSProcessInfo processInfo].systemUptime;
    NSMutableDictionary *stats=[@{@"discovered":@(inventory.count),@"cacheHits":@0,@"metadataScans":@0,@"memberReads":@0,@"memberReadAttempts":@0,@"bytesRead":@0,@"removed":@0,@"invalidated":@0,@"metadataFailures":@0,@"covers":@0} mutableCopy];
    NSMutableArray *result=[NSMutableArray array];NSMutableSet *seen=[NSMutableSet set];
    BOOL ok=YES;
    for(NSDictionary *entry in inventory){
        if(result.count>=500)break;
        @autoreleasepool {
            NSString *path=entry[@"path"],*identity=entry[@"identity"];
            if(!path.length||!identity.length||[seen containsObject:path])continue;
            [seen addObject:path];
            if(![identity isEqual:RBPublicationFileIdentity(path)])continue;
            NSDictionary *r=RBLookup(_db,"SELECT data FROM metadata WHERE path=? AND identity=?",path,identity);
            if(RBCachedMetadataValid(r,path,identity)){
                stats[@"cacheHits"]=@([stats[@"cacheHits"] unsignedIntegerValue]+1);
            }else{
                stats[@"metadataScans"]=@([stats[@"metadataScans"] unsignedIntegerValue]+1);
                r=RBScanBook(entry,stats);
                if(![identity isEqual:RBPublicationFileIdentity(path)])continue;
                sqlite3_stmt *existing=NULL;
                if(sqlite3_prepare_v2(_db,"SELECT 1 FROM metadata WHERE path=?",-1,&existing,NULL)==SQLITE_OK&&RBBind(existing,1,path)&&sqlite3_step(existing)==SQLITE_ROW)stats[@"invalidated"]=@([stats[@"invalidated"] unsignedIntegerValue]+1);
                sqlite3_finalize(existing);
                if(!RBWrite(_db,"INSERT OR REPLACE INTO metadata(path,identity,data) VALUES(?,?,?)",path,identity,r)){ok=NO;break;}
            }
            NSMutableDictionary *row=[r mutableCopy];
            NSDictionary *summary=RBLookup(_db,"SELECT data FROM listening_summary WHERE path=? AND identity=?",path,identity);
            if(summary)row[@"listeningSummary"]=summary;
            NSDictionary *reading=RBReadingSummary(_db,r);
            if(reading)row[@"readingSummary"]=reading;
            if(![r[@"metadataOK"] boolValue])stats[@"metadataFailures"]=@([stats[@"metadataFailures"] unsignedIntegerValue]+1);
            if([r[@"cover"] length])stats[@"covers"]=@([stats[@"covers"] unsignedIntegerValue]+1);
            [result addObject:row];
        }
    }
    // Remove records only for actually missing regular files, never a user
    // book. A transient directory enumeration failure must not wipe the DB.
    NSMutableArray *missing=[NSMutableArray array];sqlite3_stmt *all=NULL;
    if(ok&&sqlite3_prepare_v2(_db,"SELECT path FROM metadata UNION SELECT path FROM listening_summary UNION SELECT path FROM reading_profile",-1,&all,NULL)==SQLITE_OK){
        while(sqlite3_step(all)==SQLITE_ROW){
            const unsigned char *p=sqlite3_column_text(all,0);NSString *path=p?[[NSString alloc] initWithUTF8String:(const char *)p]:nil;
            if(path.length&&![seen containsObject:path]){
                struct stat st;if(lstat(path.fileSystemRepresentation,&st)!=0&&errno==ENOENT)[missing addObject:path];
            }
        }
    }
    sqlite3_finalize(all);
    for(NSString *path in missing){
        for(NSString *sql in @[@"DELETE FROM metadata WHERE path=?",@"DELETE FROM listening_summary WHERE path=?",
                             @"DELETE FROM reading_profile WHERE path=?"]){
            sqlite3_stmt *s=NULL;
            ok=ok&&sqlite3_prepare_v2(_db,sql.UTF8String,-1,&s,NULL)==SQLITE_OK&&RBBind(s,1,path)&&sqlite3_step(s)==SQLITE_DONE;
            sqlite3_finalize(s);
        }
    }
    stats[@"removed"]=@(missing.count);stats[@"seconds"]=@([NSProcessInfo processInfo].systemUptime-start);
    if(statistics)*statistics=[stats copy];
    if(!ok){if(error)*error=RBError(_db,@"Update library");return nil;}
    return result;
}
@end

static NSDictionary *RBListeningAnchor(NSDictionary *p){
    if(![p[@"listeningChapter"] length]||![p[@"resource"] length])return nil;
    return @{@"chapter":p[@"listeningChapter"],@"resource":p[@"resource"],@"fragment":p[@"fragment"]?:@"",@"cue":p[@"cue"]?:@0,@"offset":p[@"offset"]?:@0};
}
NSDictionary *RBCatalogListeningSummary(NSDictionary *position,NSArray *chapters,NSDictionary *cues){
    NSDictionary *anchor=RBListeningAnchor(position);if(!anchor)return nil;
    double total=0,elapsed=0;BOOL found=NO;
    NSUInteger target=[anchor[@"cue"] unsignedIntegerValue];
    for(NSString *chapter in chapters){
        NSArray *list=cues[chapter];NSUInteger i=0;
        for(NSDictionary *cue in list){
            double duration=[cue[@"end"] doubleValue]-[cue[@"begin"] doubleValue];
            if(!isfinite(duration)||duration<=0)return nil;
            if([chapter isEqual:anchor[@"chapter"]]&&i==target){
                if(![cue[@"audio"] isEqual:anchor[@"resource"]]||![cue[@"fragment"] isEqual:anchor[@"fragment"]])return nil;
                double offset=[anchor[@"offset"] doubleValue];if(!isfinite(offset)||offset<0)return nil;
                elapsed=total+MIN(offset,duration);found=YES;
            }
            total+=duration;i++;
        }
    }
    return found&&total>0&&isfinite(total)?@{@"anchor":anchor,@"elapsed":@(elapsed),@"duration":@(total)}:nil;
}
static NSString *RBTime(double seconds){
    unsigned long long s=(unsigned long long)MAX(0,floor(seconds));
    return [NSString stringWithFormat:@"%llu:%02llu:%02llu",s/3600,(s/60)%60,s%60];
}
NSArray *RBCatalogRows(NSArray *records,NSDictionary *activities,NSString *selectedPath){
    NSMutableArray *rows=[NSMutableArray arrayWithCapacity:records.count];
    for(NSDictionary *record in records){
        NSMutableDictionary *r=[record mutableCopy];
        NSString *key=[RBLocalLibrary readingKeyForPath:r[@"path"] identity:r[@"identity"]];
        NSDictionary *activity=key?activities[key]:nil,*position=activity[@"position"];
        NSArray *sections=r[@"linearSections"],*timed=r[@"timedSections"];
        r[@"recent"]=activity[@"updated"]?:@0;r[@"selected"]=@([selectedPath isEqual:r[@"path"]]);
        r[@"readingProgress"]=@0;r[@"listeningProgress"]=@0;
        NSDictionary *manual=RBManualAnchor(position),*reading=r[@"readingSummary"];
        // The derived snapshot may lag a normal save or survive a restore of
        // an older reading database. Never use a different anchor's progress.
        if(![manual isEqual:reading[@"manual"]])reading=nil;
        NSString *current=manual[@"chapter"];
        BOOL supplement=current&&[r[@"sections"] containsObject:current]&&![sections containsObject:current];
        if(!supplement&&![manual isEqual:reading[@"linear"]])reading=nil;
        NSString *chapter=supplement?reading[@"linear"][@"chapter"]:current;
        NSUInteger index=chapter?[sections indexOfObject:chapter]:NSNotFound;
        BOOL known=index!=NSNotFound&&[reading[@"known"] boolValue];
        r[@"readingKnown"]=@(known);
        r[@"readingComplete"]=@(known&&[reading[@"complete"] boolValue]);
        r[@"readingText"]=!manual?@"Reading • Not started":supplement?@"Reading • Supplement":@"Reading • Position unavailable";
        if(index!=NSNotFound){
            NSString *section=[NSString stringWithFormat:@"Section %lu/%lu",(unsigned long)index+1,(unsigned long)sections.count];
            NSString *progress=known?[NSString stringWithFormat:@"%@%% • ",reading[@"percent"]]:@"";
            r[@"readingText"]=[NSString stringWithFormat:@"Reading • %@%@%@",progress,section,supplement?@" • Supplement":@""];
            if(known)r[@"readingProgress"]=reading[@"fraction"];
        }
        [r removeObjectForKey:@"readingSummary"];
        r[@"listeningText"]=timed.count?@"Listening • Not started":@"Listening • No timed sections";
        NSDictionary *summary=r[@"listeningSummary"],*anchor=RBListeningAnchor(position);
        NSUInteger listening=anchor?[timed indexOfObject:anchor[@"chapter"]]:NSNotFound;
        double duration=[summary[@"duration"] doubleValue],elapsed=[summary[@"elapsed"] doubleValue];
        if(anchor&&[summary[@"anchor"] isEqual:anchor]&&isfinite(duration)&&isfinite(elapsed)&&duration>0&&elapsed>=0&&elapsed<=duration){
            r[@"listeningProgress"]=@(elapsed/duration);r[@"listeningText"]=[NSString stringWithFormat:@"Listening • %@ / %@",RBTime(elapsed),RBTime(duration)];r[@"listeningExact"]=@YES;
        }else if(listening!=NSNotFound){
            r[@"listeningProgress"]=@((double)(listening+1)/timed.count);r[@"listeningText"]=[NSString stringWithFormat:@"Listening • Timed section %lu/%lu",(unsigned long)listening+1,(unsigned long)timed.count];
        }
        if(![r[@"metadataOK"] boolValue]){r[@"readingText"]=@"Metadata unavailable";r[@"listeningText"]=@"";}
        [r removeObjectForKey:@"listeningSummary"];
        [rows addObject:r];
    }
    return rows;
}
NSArray *RBCatalogFilterAndSort(NSArray *rows,NSString *sort,NSString *query){
    return RBCatalogSearch(rows,sort,query,nil);
}
NSArray *RBCatalogSearch(NSArray *rows,NSString *sort,NSString *query,NSString *field){
    query=[query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSArray *fields=@[@"tags",@"languages",@"series"];
    BOOL scoped=[fields containsObject:field?:@""];
    NSMutableArray *filtered=[NSMutableArray array];
    for(NSDictionary *r in rows){
        BOOL match=!query.length&&!scoped;
        for(NSString *key in scoped?@[field]:fields){
            for(NSString *value in r[key])if(!query.length||[value rangeOfString:query options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch].location!=NSNotFound){match=YES;break;}
            if(match)break;
        }
        if(!scoped)for(NSString *key in @[@"title",@"author",@"path"])if(!match&&[(r[key]?:@"") rangeOfString:query options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch].location!=NSNotFound)match=YES;
        if(match)[filtered addObject:r];
    }
    [filtered sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){
        if([sort isEqual:@"recent"]){
            NSComparisonResult result=[b[@"recent"] compare:a[@"recent"]];if(result!=NSOrderedSame)return result;
        }else if([sort isEqual:@"series"]){
            NSString *left=[a[@"series"] firstObject],*right=[b[@"series"] firstObject];
            if(left && !right)return NSOrderedAscending;
            if(right && !left)return NSOrderedDescending;
            if(left && right){NSComparisonResult order=[left localizedCaseInsensitiveCompare:right];if(order!=NSOrderedSame)return order;}
        }else if([sort isEqual:@"author"]){
            NSString *aa=a[@"author"],*ba=b[@"author"];
            if(aa.length!=0&&ba.length==0)return NSOrderedAscending;if(aa.length==0&&ba.length!=0)return NSOrderedDescending;
            NSComparisonResult result=[aa localizedCaseInsensitiveCompare:ba];if(result!=NSOrderedSame)return result;
        }
        NSComparisonResult result=[a[@"title"] localizedCaseInsensitiveCompare:b[@"title"]];
        return result==NSOrderedSame?[a[@"path"] compare:b[@"path"]]:result;
    }];
    return filtered;
}
