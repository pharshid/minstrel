#import "RBTextAudit.h"
#import "RBArchiveService.h"
#import <libxml/parser.h>
#import <libxml/tree.h>
#import <DTCoreText/DTHTMLAttributedStringBuilder.h>
#import <DTCoreText/DTCoreTextConstants.h>

static NSString *RBString(const xmlChar *value) {
    return value?[[NSString alloc] initWithUTF8String:(const char *)value]:nil;
}
static NSString *RBProperty(xmlNodePtr node,const char *name) {
    if(!node)return nil;
    xmlChar *v=xmlGetProp(node,(const xmlChar *)name);
    NSString *s=RBString(v); if(v)xmlFree(v); return s;
}
static NSString *RBContent(xmlNodePtr node) {
    xmlChar *v=xmlNodeGetContent(node);NSString *s=RBString(v);if(v)xmlFree(v);return s?:@"";
}
static BOOL RBIs(xmlNodePtr node,const char *name) {
    return node && node->type==XML_ELEMENT_NODE && xmlStrEqual(node->name,(const xmlChar *)name);
}
static xmlNodePtr RBChild(xmlNodePtr node,const char *name) {
    for(xmlNodePtr child=node?node->children:NULL;child;child=child->next)if(RBIs(child,name))return child;
    return NULL;
}
static void RBWalk(xmlNodePtr node,void(^visitor)(xmlNodePtr)) {
    for(xmlNodePtr current=node;current;current=current->next){
        if(current->type!=XML_ELEMENT_NODE)continue;
        visitor(current);
        RBWalk(current->children,visitor);
    }
}
static NSError *RBError(NSString *message) {
    return [NSError errorWithDomain:@"Minstrel.TextPrototype" code:1 userInfo:@{NSLocalizedDescriptionKey:message?:@"Failed"}];
}
static BOOL RBFail(NSError **error,NSString *message){if(error)*error=RBError(message);return NO;}
// The first prototype accepts local EPUB paths only. No external resources.
static NSString *RBResolve(NSString *base,NSString *reference) {
    if(!reference.length)return nil;
    NSString *decoded=[reference stringByRemovingPercentEncoding];
    if(!decoded.length||[decoded hasPrefix:@"/"]||[decoded rangeOfString:@":"].location!=NSNotFound||[decoded rangeOfString:@"\\"].location!=NSNotFound)return nil;
    // Resolve archive-relative paths lexically, without consulting the filesystem.
    NSString *joined=[[base stringByDeletingLastPathComponent] stringByAppendingPathComponent:decoded];
    NSMutableArray *components=[NSMutableArray array];
    for(NSString *part in [joined componentsSeparatedByString:@"/"]){
        if(!part.length||[part isEqual:@"."])continue;
        if([part isEqual:@".."]){if(!components.count)return nil;[components removeLastObject];}
        else [components addObject:part];
    }
    return components.count?[components componentsJoinedByString:@"/"]:nil;
}
static NSNumber *RBClock(NSString *value) {
    if(!value.length)return nil;
    NSString *s=[value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    double multiplier=1.0;
    NSArray *units=@[@"min",@"ms",@"h",@"s"];
    NSArray *multipliers=@[@60.0,@0.001,@3600.0,@1.0];
    for(NSUInteger i=0;i<units.count;i++)if([s hasSuffix:units[i]]){
        multiplier=[multipliers[i] doubleValue];s=[s substringToIndex:s.length-[units[i] length]];break;
    }
    NSArray *parts=[s componentsSeparatedByString:@":"];
    if(parts.count>3||(![s isEqual:value]&&parts.count>1))return nil;
    double seconds=0;
    for(NSUInteger i=0;i<parts.count;i++){
        NSScanner *scanner=[NSScanner scannerWithString:parts[i]];
        double number=0;
        if(![scanner scanDouble:&number]||!scanner.isAtEnd||!isfinite(number)||number<0||(i>0&&number>=60))return nil;
        seconds=seconds*60+number;
    }
    return @(seconds*multiplier);
}
static NSString *RBNorm(NSString *text) {
    // Whitespace normalization only; punctuation and repeated text remain significant.
    NSArray *parts=[text componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSMutableArray *words=[NSMutableArray array];
    for(NSString *part in parts)if(part.length)[words addObject:part];
    return [[words componentsJoinedByString:@" "] precomposedStringWithCanonicalMapping];
}
// Logical content model: line breaks and inline objects are explicit tokens,
// rather than ignoring arbitrary differences in rendered strings.
static void RBAppendSource(xmlNodePtr node,NSMutableString *result) {
    for(xmlNodePtr child=node->children;child;child=child->next){
        if(child->type==XML_TEXT_NODE||child->type==XML_CDATA_SECTION_NODE){
            [result appendString:RBString(child->content)?:@""];
        } else if(RBIs(child,"br"))[result appendString:@"\u2028"];
        else if(RBIs(child,"img"))[result appendString:@"\ufffc"];
        else if(child->type==XML_ELEMENT_NODE)RBAppendSource(child,result);
    }
}
static NSString *RBLogicalSource(xmlNodePtr node) {
    NSMutableString *text=[NSMutableString string];RBAppendSource(node,text);
    return RBNorm(text);
}
static NSString *RBLogicalRendered(NSAttributedString *text,NSRange range,BOOL *valid) {
    NSMutableString *logical=[NSMutableString string];
    __block BOOL consistent=YES;
    [text enumerateAttribute:@"RBSourceSmallCaps" inRange:range options:0 usingBlock:^(NSDictionary *marker,NSRange run,BOOL *stop){
        NSString *visible=[text.string substringWithRange:run];
        if(marker){
            NSString *source=marker[@"source"];
            if(!source.length||![[source uppercaseString] isEqual:visible])consistent=NO;
            else [logical appendString:source];
        }else [logical appendString:visible];
    }];
    if(valid)*valid=consistent;
    return RBNorm(logical);
}
static xmlDocPtr RBXML(NSData *data) {
    if(!data.length||data.length>4*1024*1024)return NULL;
    return xmlReadMemory(data.bytes,(int)data.length,NULL,NULL,XML_PARSE_NONET|XML_PARSE_NOERROR|XML_PARSE_NOWARNING);
}
@interface RBTextAudit ()
@property(nonatomic,readwrite) NSString *cache;
@property(nonatomic,readwrite) NSString *bookPath;
@property(nonatomic,readwrite) NSArray *chapterPaths;
@property(nonatomic,readwrite) NSDictionary *cuesByChapter;
@property(nonatomic,strong) RBArchiveService *archive;
@property(nonatomic,readwrite) NSString *activeAudio;
@end
@implementation RBTextAudit
- (BOOL)prepare:(NSError **)error {
    // Intentionally scoped to the user's already copied, known Moby-Dick fixture.
    self.bookPath=@"/var/mobile/Media/Downloads/Moby-Dick (Frank Muller, read-along).epub";
    self.archive=[RBArchiveService new];
    self.cache=[[NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:@"NativeTextPrototype"];
    NSFileManager *fm=[NSFileManager defaultManager];
    if([fm fileExistsAtPath:self.cache]&&![fm removeItemAtPath:self.cache error:error])return NO;
    NSArray *members=[self.archive extractArchive:self.bookPath intoFolder:self.cache mode:@"allStructure" options:@{@"extensions":@[@".xml",@".opf",@".ncx",@".xhtml",@".html",@".smil",@".css",@".jpg",@".jpeg",@".png",@".gif",@".svg"]} error:error];
    if(!members)return NO;
    NSSet *memberSet=[NSSet setWithArray:members];
    // Parse the package spine, not alphabetic ZIP member order.
    xmlDocPtr container=RBXML([NSData dataWithContentsOfFile:[self.cache stringByAppendingPathComponent:@"META-INF/container.xml"]]);
    if(!container)return RBFail(error,@"Invalid container.xml");
    __block NSString *opf=nil;
    RBWalk(xmlDocGetRootElement(container),^(xmlNodePtr n){if(!opf&&RBIs(n,"rootfile"))opf=RBProperty(n,"full-path");});
    xmlFreeDoc(container);
    if(![memberSet containsObject:opf?:@""])return RBFail(error,@"Missing package document");
    xmlDocPtr package=RBXML([NSData dataWithContentsOfFile:[self.cache stringByAppendingPathComponent:opf]]);
    if(!package)return RBFail(error,@"Invalid package document");
    NSMutableDictionary *manifest=[NSMutableDictionary dictionary];
    NSMutableArray *spine=[NSMutableArray array];
    RBWalk(xmlDocGetRootElement(package),^(xmlNodePtr n){
        if(RBIs(n,"item")){
            NSString *identifier=RBProperty(n,"id");
            NSString *path=RBResolve(opf,RBProperty(n,"href"));
            if(identifier.length&&path.length)manifest[identifier]=path;
        }
        if(RBIs(n,"itemref")){
            NSString *identifier=RBProperty(n,"idref");
            if(identifier.length)[spine addObject:identifier];
        }
    });
    xmlFreeDoc(package);
    NSMutableDictionary *cues=[NSMutableDictionary dictionary];
    for(NSString *member in members)if([member.pathExtension.lowercaseString isEqual:@"smil"]){
        __block NSString *failure=nil;
        @autoreleasepool {
            xmlDocPtr smil=RBXML([NSData dataWithContentsOfFile:[self.cache stringByAppendingPathComponent:member]]);
            if(!smil)failure=@"Invalid SMIL document";
            else {
            RBWalk(xmlDocGetRootElement(smil),^(xmlNodePtr n){
                if(!RBIs(n,"par")||failure)return;
                xmlNodePtr text=RBChild(n,"text"),audio=RBChild(n,"audio");
                NSString *ref=RBProperty(text,"src");
                NSRange hash=[ref rangeOfString:@"#"];
                if(!ref.length||hash.location==NSNotFound){failure=@"SMIL reference has no fragment";return;}
                NSString *chapter=RBResolve(member,[ref substringToIndex:hash.location]);
                NSString *fragment=[[ref substringFromIndex:hash.location+1] stringByRemovingPercentEncoding];
                if(!chapter.length||!fragment.length||![memberSet containsObject:chapter]){failure=@"Unresolvable SMIL text resource";return;}
                NSString *sound=RBResolve(member,RBProperty(audio,"src"));
                NSNumber *begin=RBClock(RBProperty(audio,"clipBegin"))?:@0;
                NSNumber *end=RBClock(RBProperty(audio,"clipEnd"));
                if(audio&&(!sound||!end||[end doubleValue]<[begin doubleValue])){failure=@"Unsupported clip boundaries";return;}
                xmlChar *role=xmlGetNsProp(n,(const xmlChar *)"type",(const xmlChar *)"http://www.idpf.org/2007/ops");
                NSDictionary *cue=@{@"fragment":fragment,@"audio":sound?:@"",@"begin":begin,@"end":end?:@0,@"role":RBString(role)?:@""};
                if(role)xmlFree(role);
                if(!cues[chapter])cues[chapter]=[NSMutableArray array];
                [cues[chapter] addObject:cue];
            });
            xmlFreeDoc(smil);
            }
        }
        if(failure)return RBFail(error,[NSString stringWithFormat:@"%@: %@",member,failure]);
    }
    NSMutableArray *chapters=[NSMutableArray array];
    for(NSString *identifier in spine){
        NSString *path=manifest[identifier];
        if(path&&cues[path]&&![chapters containsObject:path])[chapters addObject:path];
    }
    if(chapters.count!=cues.count)return RBFail(error,@"A synchronized chapter is missing from the package spine");
    self.chapterPaths=chapters;self.cuesByChapter=cues;
    return YES;
}
- (NSDictionary *)renderChapter:(NSString *)chapter error:(NSError **)error {
    NSString *path=[self.cache stringByAppendingPathComponent:chapter];
    NSArray *cues=self.cuesByChapter[chapter];
    if(!cues){RBFail(error,@"Unknown synchronized chapter");return nil;}
    NSMutableSet *wanted=[NSMutableSet set];
    for(NSDictionary *cue in cues)[wanted addObject:cue[@"fragment"]];
    xmlDocPtr document=RBXML([NSData dataWithContentsOfFile:path]);
    if(!document){RBFail(error,@"Invalid XHTML");return nil;}
    NSMutableDictionary *expected=[NSMutableDictionary dictionary],*semantic=[NSMutableDictionary dictionary];
    // Unique per-element marker keys keep parent/child IDs separate through DTCoreText.
    __block NSUInteger sequence=0;
    __block BOOL duplicate=NO;
    RBWalk(xmlDocGetRootElement(document),^(xmlNodePtr n){
        NSString *identifier=RBProperty(n,"id");
        if(!identifier||![wanted containsObject:identifier])return;
        if(expected[identifier]){duplicate=YES;return;}
        expected[identifier]=RBNorm(RBContent(n));
        semantic[identifier]=RBLogicalSource(n);
        NSString *key=[NSString stringWithFormat:@"data-rb-cue-%lu",(unsigned long)++sequence];
        xmlSetProp(n,(const xmlChar *)key.UTF8String,(const xmlChar *)identifier.UTF8String);
    });
    if(duplicate){xmlFreeDoc(document);RBFail(error,@"Duplicate XHTML ID");return nil;}
    xmlChar *bytes=NULL;int length=0;
    xmlDocDumpMemoryEnc(document,&bytes,&length,"UTF-8");
    NSData *html=bytes&&length>0?[NSData dataWithBytes:bytes length:length]:nil;
    if(bytes)xmlFree(bytes);xmlFreeDoc(document);
    if(!html){RBFail(error,@"Could not serialize XHTML");return nil;}
    NSDictionary *options=@{DTProcessCustomHTMLAttributes:@YES,DTDefaultFontSize:@23,DTDefaultFontFamily:@"Georgia",DTUseiOS6Attributes:@YES,NSBaseURLDocumentOption:[NSURL fileURLWithPath:path]};
    DTHTMLAttributedStringBuilder *builder=[[DTHTMLAttributedStringBuilder alloc] initWithHTML:html options:options documentAttributes:NULL];
    NSAttributedString *attributed=[builder generatedAttributedString];
    if(!attributed.length){RBFail(error,@"Native renderer returned empty text");return nil;}
    NSMutableDictionary *ranges=[NSMutableDictionary dictionary];
    NSMutableSet *discontinuous=[NSMutableSet set];
    [attributed enumerateAttribute:DTCustomAttributesAttribute inRange:NSMakeRange(0,attributed.length) options:0 usingBlock:^(NSDictionary *attrs,NSRange range,BOOL *stop){
        for(NSString *key in attrs){
            if(![key hasPrefix:@"data-rb-cue-"])continue;
            NSString *identifier=attrs[key];
            if(![wanted containsObject:identifier])continue;
            NSRange markerRange=range;
            NSValue *old=ranges[identifier];
            if(old){
                NSRange previous=old.rangeValue;
                if(NSMaxRange(previous)!=range.location)[discontinuous addObject:identifier];
                markerRange=NSUnionRange(previous,range);
            }
            ranges[identifier]=[NSValue valueWithRange:markerRange];
        }
    }];
    NSUInteger matched=0,missing=0,mismatched=0,rawMatches=0,typography=0,structure=0,both=0;
    NSMutableArray *issues=[NSMutableArray array];
    NSMutableDictionary *logicalByFragment=[NSMutableDictionary dictionary];
    for(NSDictionary *cue in cues){
        NSString *identifier=cue[@"fragment"];
        NSValue *value=ranges[identifier];
        if(!value||!value.rangeValue.length){
            missing++;
            [issues addObject:@{@"fragment":identifier,@"reason":@"missing range"}];
        } else {
            NSString *actual=RBNorm([attributed.string substringWithRange:value.rangeValue]);
            NSString *source=expected[identifier],*semanticSource=semantic[identifier];
            BOOL valid=NO;
            NSString *logical=RBLogicalRendered(attributed,value.rangeValue,&valid);
            BOOL contiguous=![discontinuous containsObject:identifier];
            BOOL raw=source.length&&[source isEqual:actual]&&contiguous;
            if(raw)rawMatches++;
            if(valid&&contiguous&&semanticSource.length&&[semanticSource isEqual:logical]){
                matched++;
                logicalByFragment[identifier]=logical;
                if(!raw){
                    BOOL cap=![actual isEqual:logical],layout=![source isEqual:semanticSource];
                    if(cap&&layout)both++;
                    else if(cap)typography++;
                    else if(layout)structure++;
                }
            }else{
                mismatched++;
                [issues addObject:@{@"fragment":identifier,@"reason":!valid?@"invalid typography provenance":(!contiguous?@"discontinuous range":@"logical text differs"),@"source":semanticSource?:@"",@"rendered":actual?:@"",@"logical":logical?:@""}];
            }
        }
    }
    return @{@"text":attributed,@"ranges":ranges,@"logicalTextByFragment":logicalByFragment,@"cues":cues,@"total":@(cues.count),@"matched":@(matched),@"rawMatches":@(rawMatches),@"typographyDifferences":@(typography),@"structureDifferences":@(structure),@"combinedDifferences":@(both),@"missing":@(missing),@"mismatched":@(mismatched),@"issues":issues};
}

- (NSString *)extractAudio:(NSString *)member error:(NSError **)error {
    if(![member.pathExtension.lowercaseString isEqual:@"m4a"]){RBFail(error,@"Unsupported audio format");return nil;}
    NSString *path=[self.cache stringByAppendingPathComponent:member];
    if([path isEqual:self.activeAudio]&&[[NSFileManager defaultManager] fileExistsAtPath:path])return path;
    if(self.activeAudio)[[NSFileManager defaultManager] removeItemAtPath:self.activeAudio error:nil];
    self.activeAudio=nil;
    if(![self.archive extractArchive:self.bookPath intoFolder:self.cache mode:@"selected" options:@{@"entries":@[member]} error:error])return nil;
    self.activeAudio=path;
    return path;
}
- (NSDictionary *)auditAllChapters {
    NSTimeInterval start=[NSProcessInfo processInfo].systemUptime;
    NSUInteger total=0,matched=0,raw=0,missing=0,mismatched=0,failed=0,typography=0,structure=0,both=0;
    NSMutableArray *issues=[NSMutableArray array],*chapters=[NSMutableArray array];
    NSString *checkpoint=[[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:@"native-text-audit-progress.plist"];
    for(NSString *chapter in self.chapterPaths){
        @autoreleasepool {
            NSError *error=nil;
            NSDictionary *r=[self renderChapter:chapter error:&error];
            NSUInteger count=[self.cuesByChapter[chapter] count];
            total+=count;
            if(!r){
                failed++;missing+=count;
                [issues addObject:@{@"chapter":chapter,@"error":error.localizedDescription?:@"render failed"}];
            }else{
                matched+=[r[@"matched"] unsignedIntegerValue];raw+=[r[@"rawMatches"] unsignedIntegerValue];
                missing+=[r[@"missing"] unsignedIntegerValue];mismatched+=[r[@"mismatched"] unsignedIntegerValue];
                typography+=[r[@"typographyDifferences"] unsignedIntegerValue];structure+=[r[@"structureDifferences"] unsignedIntegerValue];both+=[r[@"combinedDifferences"] unsignedIntegerValue];
                [chapters addObject:@{@"chapter":chapter,@"total":r[@"total"],@"matched":r[@"matched"],@"rawMatches":r[@"rawMatches"],@"missing":r[@"missing"],@"mismatched":r[@"mismatched"]}];
                if([r[@"issues"] count])[issues addObject:@{@"chapter":chapter,@"issues":r[@"issues"]}];
            }
            if((chapters.count+failed)%5==0)[@{@"processedChapters":@(chapters.count+failed),@"cues":@(total),@"logicalMatches":@(matched),@"unresolved":@(missing+mismatched),@"seconds":@([NSProcessInfo processInfo].systemUptime-start)} writeToFile:checkpoint atomically:YES];
        }
    }
    return @{@"ok":@(total>0&&matched==total&&failed==0),@"chapters":@(self.chapterPaths.count),@"cues":@(total),@"exactNormalizedTextMatches":@(raw),@"verifiedLogicalMatches":@(matched),@"typographyDifferences":@(typography),@"structureDifferences":@(structure),@"combinedDifferences":@(both),@"missing":@(missing),@"mismatched":@(mismatched),@"failedChapters":@(failed),@"seconds":@([NSProcessInfo processInfo].systemUptime-start),@"issues":issues,@"perChapter":chapters};
}
@end
