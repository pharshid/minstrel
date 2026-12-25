#import "RBTextAudit.h"
#import "RBRemotePublication.h"
#include "RBOnlineCachePolicy.h"
#import "RBCSSOverlay.h"
#import "RBReadingUI.h"
#include "RBPackageInspection.h"
#import "RBArchiveService.h"
#include "RBCacheGeneration.h"
#include "RBArchiveService.limits.h"
#import "RBNativeImage.h"
#import "RBSMILTree.h"
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <libxml/parser.h>
#import <libxml/tree.h>
#import <CommonCrypto/CommonDigest.h>
#import <sys/stat.h>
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
typedef bool (^RBParVisitor)(const RBSMILPar *);
static bool RBVisitParBlock(const RBSMILPar *par,void *context) {
    RBParVisitor visitor=(__bridge RBParVisitor)context;
    return visitor(par);
}
static const NSUInteger RBAudioSlotLimit=64*1024*1024;
static const NSUInteger RBDurationProbeTotalLimit=512*1024*1024;
static const NSUInteger RBDurationProbeCountLimit=256;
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

// Source identity changes on ordinary replacement/edit. The cache is not
// a substitute for authenticating a maliciously modified source archive.
static NSString *RBIdentity(NSString *path) {return RBPublicationFileIdentity(path);}
static BOOL RBSafeCachedMember(NSString *name) {
    if(![name isKindOfClass:[NSString class]]||!name.length||name.length>4096||[name hasPrefix:@"/"]||[name containsString:@"\\"]||[name containsString:@":"])return NO;
    for(NSString *part in [name componentsSeparatedByString:@"/"])if(!part.length||[part isEqual:@"."]||[part isEqual:@".."])return NO;
    return YES;
}
static NSString *RBDigest(NSString *file,NSUInteger maximum) {
    struct stat s;
    if(lstat(file.fileSystemRepresentation,&s)!=0||!S_ISREG(s.st_mode)||s.st_size<0||(uint64_t)s.st_size>maximum)return nil;
    NSInputStream *stream=[NSInputStream inputStreamWithFileAtPath:file];[stream open];
    CC_SHA256_CTX ctx;CC_SHA256_Init(&ctx);
    uint8_t bytes[16384],digest[CC_SHA256_DIGEST_LENGTH];uint64_t total=0;
    NSInteger n=0;
    while((n=[stream read:bytes maxLength:sizeof(bytes)])>0){
        total+=(uint64_t)n;if(total>maximum){n=-1;break;}
        CC_SHA256_Update(&ctx,bytes,(CC_LONG)n);
    }
    [stream close];
    if(n<0||total!=(uint64_t)s.st_size)return nil;
    CC_SHA256_Final(digest,&ctx);
    static const char digits[]="0123456789abcdef";
    char hex[2*sizeof(digest)];
    for(NSUInteger i=0;i<sizeof(digest);i++){
        hex[2*i]=digits[digest[i]>>4];hex[2*i+1]=digits[digest[i]&15];
    }
    return [[NSString alloc] initWithBytes:hex length:sizeof(hex) encoding:NSASCIIStringEncoding];
}
// Reading presentation metadata is independent of SMIL cue indexing.
static CGFloat RBRenderNumber(NSDictionary *options,NSString *key,CGFloat fallback,CGFloat minimum,CGFloat maximum){
    id value=options[key];double number=[value respondsToSelector:@selector(doubleValue)]?[value doubleValue]:fallback;
    return isfinite(number)?MAX(minimum,MIN(maximum,number)):fallback;
}
static void RBAppendReadable(xmlNodePtr node,NSMutableString *text){
    if(text.length>200000)return;
    for(xmlNodePtr child=node?node->children:NULL;child;child=child->next){
        if(child->type==XML_TEXT_NODE||child->type==XML_CDATA_SECTION_NODE)[text appendString:RBString(child->content)?:@""];
        else if(child->type==XML_ELEMENT_NODE){
            if(RBIs(child,"script")||RBIs(child,"style"))continue;
            if(RBIs(child,"br")){[text appendString:@"\n"];continue;}
            if(RBIs(child,"img")){NSString *alt=RBProperty(child,"alt");if(alt.length)[text appendFormat:@" [%@] ",alt];continue;}
            BOOL block=RBIs(child,"p")||RBIs(child,"div")||RBIs(child,"li")||RBIs(child,"section")||RBIs(child,"aside")||RBIs(child,"tr")||RBIs(child,"h1")||RBIs(child,"h2")||RBIs(child,"h3")||RBIs(child,"h4")||RBIs(child,"blockquote");
            if(block&&text.length&&![text hasSuffix:@"\n"])[text appendString:@"\n"];
            RBAppendReadable(child,text);
            if(block&&![text hasSuffix:@"\n"])[text appendString:@"\n"];
            else if(RBIs(child,"td")||RBIs(child,"th"))[text appendString:@"\t"];
        }
        if(text.length>200000)break;
    }
}
static NSString *RBReadableChecked(xmlNodePtr node,BOOL *truncated){
    NSMutableString *text=[NSMutableString string];RBAppendReadable(node,text);
    // Normalization can discard the whitespace that crossed the extraction
    // budget. Preserve that evidence before constructing the display string.
    if(truncated)*truncated=text.length>200000;
    NSMutableArray *lines=[NSMutableArray array];
    for(NSString *line in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]){NSString *clean=RBNorm(line);if(clean.length)[lines addObject:clean];}
    return [lines componentsJoinedByString:@"\n\n"];
}
static NSString *RBEPUBTypes(xmlNodePtr node){xmlChar *raw=xmlGetNsProp(node,(const xmlChar *)"type",(const xmlChar *)"http://www.idpf.org/2007/ops");NSString *types=RBString(raw);if(raw)xmlFree(raw);return types?:@"";}
static NSDictionary *RBLinkMetadata(xmlNodePtr node,NSString *chapter,NSString *cache,RBRemotePublication *online){
    NSString *href=RBProperty(node,"href");if(!href.length||href.length>8192)return nil;
    NSString *title=RBNorm(RBContent(node));if(!title.length)title=RBProperty(node,"aria-label")?:RBProperty(node,"title")?:href;
    NSArray *types=[RBEPUBTypes(node) componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    BOOL note=[types containsObject:@"noteref"]||[RBProperty(node,"role") isEqual:@"doc-noteref"];
    NSURL *absolute=[NSURL URLWithString:href relativeToURL:[NSURL fileURLWithPath:[cache stringByAppendingPathComponent:chapter]]];
    if([href rangeOfString:@":"].location!=NSNotFound||[href hasPrefix:@"//"]){
        NSString *scheme=absolute.scheme.lowercaseString;if(![@[@"http",@"https",@"mailto"] containsObject:scheme])return nil;
        return @{@"href":href,@"url":absolute.absoluteURL.absoluteString?:href,@"title":title,@"chapter":@"",@"fragment":@"",@"footnote":@NO,@"external":@YES};
    }
    NSArray *parts=[href componentsSeparatedByString:@"#"];if(parts.count>2||[parts[0] containsString:@"?"])return nil;
    NSString *member=[parts[0] length]?RBResolve(chapter,parts[0]):chapter;
    NSString *fragment=parts.count>1?[parts[1] stringByRemovingPercentEncoding]:@"";
    if(!member||!fragment||fragment.length>4096||!RBSafeCachedMember(member)||![@[@"xhtml",@"html"] containsObject:member.pathExtension.lowercaseString])return nil;
    NSString *local=[cache stringByAppendingPathComponent:member];if(![[NSFileManager defaultManager] isReadableFileAtPath:local]&&![online.members containsObject:member])return nil;
    NSURLComponents *url=[NSURLComponents componentsWithURL:[NSURL fileURLWithPath:local] resolvingAgainstBaseURL:NO];if(fragment.length)url.fragment=fragment;
    return @{@"href":href,@"url":url.URL.absoluteString,@"title":title,@"chapter":member,@"fragment":fragment,@"footnote":@(note),@"external":@NO};
}
static void RBTableRows(xmlNodePtr node,NSMutableArray *rows){
    for(xmlNodePtr child=node?node->children:NULL;child;child=child->next){if(RBIs(child,"table"))continue;if(RBIs(child,"tr")){if(rows.count<501)[rows addObject:[NSValue valueWithPointer:child]];}else if(child->type==XML_ELEMENT_NODE)RBTableRows(child,rows);}
}
static NSDictionary *RBTableMetadata(xmlNodePtr table,NSUInteger ordinal){
    BOOL captionTruncated=NO;
    NSString *caption=RBReadableChecked(RBChild(table,"caption"),&captionTruncated);if(!caption.length)caption=[NSString stringWithFormat:@"Table %lu",(unsigned long)ordinal];
    NSMutableArray *nodes=[NSMutableArray array],*rows=[NSMutableArray array],*headers=[NSMutableArray array],*remaining=[NSMutableArray array],*spanning=[NSMutableArray array];RBTableRows(table,nodes);
    for(NSUInteger i=0;i<32;i++){[remaining addObject:@0];[spanning addObject:@""];}
    BOOL mergedCells=NO,truncated=NO;NSUInteger totalCharacters=0;
    for(NSValue *rowValue in [nodes subarrayWithRange:NSMakeRange(0,MIN(nodes.count,(NSUInteger)500))]){xmlNodePtr row=rowValue.pointerValue;NSMutableArray *values=[NSMutableArray array],*occupied=[NSMutableArray array];BOOL allHeaders=YES,anyCell=NO;NSUInteger last=0;
        for(NSUInteger c=0;c<32;c++){NSInteger count=[remaining[c] integerValue];[values addObject:count>0?spanning[c]:@""];[occupied addObject:@(count>0)];if(count>0){remaining[c]=@(count-1);last=c+1;}}
        NSUInteger column=0;
        for(xmlNodePtr cell=row->children;cell;cell=cell->next){if(!RBIs(cell,"td")&&!RBIs(cell,"th"))continue;anyCell=YES;if(RBIs(cell,"td"))allHeaders=NO;
            while(column<32&&[occupied[column] boolValue])column++;if(column>=32){truncated=YES;break;}
            BOOL cellTruncated=NO;
            NSString *text=RBReadableChecked(cell,&cellTruncated);totalCharacters+=text.length;
            if(cellTruncated||totalCharacters>200000){truncated=YES;break;}
            NSUInteger cols=MAX(1,MIN(32,[RBProperty(cell,"colspan") integerValue])),spanRows=MAX(1,MIN(500,[RBProperty(cell,"rowspan") integerValue]));if(cols>1||spanRows>1)mergedCells=YES;
            if(column+cols>32){cols=32-column;truncated=YES;}
            for(NSUInteger c=column;c<column+cols;c++){if([occupied[c] boolValue]){truncated=YES;continue;}values[c]=text;occupied[c]=@YES;if(spanRows>1){remaining[c]=@(spanRows-1);spanning[c]=text;}}
            column+=cols;last=MAX(last,column);
        }
        if(!anyCell&&last==0)continue;NSArray *trim=[values subarrayWithRange:NSMakeRange(0,last)];
        if(!headers.count&&!rows.count&&allHeaders)[headers addObjectsFromArray:trim];else [rows addObject:trim];
        if(truncated)break;
    }
    return @{@"title":caption,@"headers":headers,@"rows":rows,@"complex":@(mergedCells),@"truncated":@(truncated||captionTruncated||nodes.count>500),@"readingOrder":@"row-major; merged values repeated across occupied cells"};
}
static NSString *RBSelectableText(NSAttributedString *text){
    NSMutableString *result=[text.string mutableCopy];[text enumerateAttribute:@"RBSourceSmallCaps" inRange:NSMakeRange(0,text.length) options:0 usingBlock:^(NSDictionary *marker,NSRange range,BOOL *stop){NSString *source=marker[@"source"];if(source.length==range.length&&[[source uppercaseString] isEqual:[text.string substringWithRange:range]])[result replaceCharactersInRange:range withString:source];}];return result;
}
static NSAttributedString *RBReaderTypography(NSAttributedString *source,NSDictionary *options){
    if(!options.count)return source;NSMutableAttributedString *text=[source mutableCopy];NSString *family=options[@"fontFamily"],*theme=options[@"theme"];
    if(![RBReadingFontFamilies() containsObject:family])family=nil;
#ifdef RB_IOS6
    // A chapter can contain thousands of short runs with the same few faces.
    // Ask Core Text about each original face once, independent of point size.
    NSMutableDictionary *traitsByFace=[NSMutableDictionary dictionary];
#endif
    CGFloat spacing=RBRenderNumber(options,@"lineHeightMultiple",1,1,1.8);BOOL adjustSpacing=options[@"lineHeightMultiple"]!=nil;
    BOOL night=[theme isEqual:@"night"],sepia=[theme isEqual:@"sepia"],day=[theme isEqual:@"day"];
    UIColor *foreground=night?[UIColor colorWithWhite:.91 alpha:1]:(sepia?[UIColor colorWithRed:.20 green:.16 blue:.12 alpha:1]:[UIColor colorWithWhite:.10 alpha:1]);
    UIColor *link=night?[UIColor colorWithRed:.47 green:.75 blue:1 alpha:1]:[UIColor colorWithRed:.05 green:.29 blue:.56 alpha:1];
    [source enumerateAttributesInRange:NSMakeRange(0,source.length) options:0 usingBlock:^(NSDictionary *attributes,NSRange range,BOOL *stop){
        UIFont *font=attributes[NSFontAttributeName];if(family&&[font isKindOfClass:[UIFont class]]){UIFont *replacement=nil;
#ifdef RB_IOS6
            NSString *face=font.fontName?:@"";
            NSNumber *traits=traitsByFace[face];
            if(!traits)traitsByFace[face]=traits=@(RBClassicFontTraits(font));
            replacement=RBReadingFont(family,font.pointSize,traits.unsignedIntValue);
#else
            if([family isEqual:@"Libron"]){
                // Keep source-string and run offsets unchanged; use explicit
                // PostScript faces and preserve existing bold/italic traits.
                replacement=RBReadingFont(family,font.pointSize,font.fontDescriptor.symbolicTraits);
            }else{
                UIFontDescriptor *descriptor=[font.fontDescriptor fontDescriptorWithFamily:family];descriptor=[descriptor fontDescriptorWithSymbolicTraits:font.fontDescriptor.symbolicTraits]?:descriptor;replacement=[UIFont fontWithDescriptor:descriptor size:font.pointSize];
            }
#endif
            if(replacement)[text addAttribute:NSFontAttributeName value:replacement range:range];}
        if(adjustSpacing){NSParagraphStyle *paragraph=attributes[NSParagraphStyleAttributeName];NSMutableParagraphStyle *style=paragraph?[paragraph mutableCopy]:[NSMutableParagraphStyle new];style.lineHeightMultiple=attributes[NSAttachmentAttributeName]?1:spacing;style.minimumLineHeight=0;style.maximumLineHeight=0;[text addAttribute:NSParagraphStyleAttributeName value:style range:range];}
        if(night||sepia||day){[text addAttribute:NSForegroundColorAttributeName value:attributes[DTLinkAttribute]?link:foreground range:range];[text removeAttribute:NSBackgroundColorAttributeName range:range];}
    }];return text;
}
@interface RBTextAudit ()
@property(nonatomic,readwrite) NSString *cache;
@property(nonatomic,readwrite) NSString *bookPath;
@property(nonatomic,readwrite) NSString *bookTitle;
@property(nonatomic,readwrite) NSString *author;
@property(nonatomic,readwrite) NSDictionary *chapterTitles;
@property(nonatomic,readwrite) NSUInteger omittedSpineCount;
@property(nonatomic,readwrite) NSUInteger timedChapterCount;
@property(nonatomic,readwrite) NSUInteger skippedCueCount;
@property(nonatomic,readwrite) NSArray *navigationEntries;
@property(nonatomic,readwrite) NSSet *nonlinearChapters;
@property(nonatomic,readwrite) NSString *publicationIdentity;
@property(nonatomic,readwrite) BOOL structureCacheHit;
@property(nonatomic,readwrite) BOOL indexCacheHit;
@property(nonatomic,readwrite) BOOL audioCacheHit;
@property(nonatomic,readwrite) BOOL audioPrefetchHit;
@property(nonatomic,readwrite) NSUInteger durationProbeCount;
@property(nonatomic,readwrite) NSUInteger durationProbeBytes;
@property(nonatomic,strong) NSMutableDictionary *audioReceipts;
@property(nonatomic,strong) NSMutableSet *verifiedAudio;
@property(nonatomic,copy) NSString *prefetchedMember;
@property(nonatomic,strong) NSSet *audioMembers;
@property(nonatomic,readwrite) NSArray *chapterPaths;
@property(nonatomic,readwrite) NSDictionary *cuesByChapter;
@property(nonatomic,strong) RBArchiveService *archive;
@property(nonatomic,readwrite) NSString *activeAudio;
@property(nonatomic) NSInteger lastWarmChapterIndex;
@property(nonatomic) NSInteger warmDirection;
@property(nonatomic) BOOL hasWarmChapterIndex;
@end
// A custom stylesheet can make even rows and captions inline, and the HTML
// builder strips some trailing whitespace. Restore only missing cell breaks,
// before deriving any reader, search, annotation or timed fragment ranges.
static NSAttributedString *RBTableBreaks(NSAttributedString *source) {
    NSMutableIndexSet *missing=[NSMutableIndexSet indexSet];
    __block NSString *previous=nil;
    NSCharacterSet *space=[NSCharacterSet whitespaceAndNewlineCharacterSet];
    [source enumerateAttribute:DTCustomAttributesAttribute inRange:NSMakeRange(0,source.length) options:0
        usingBlock:^(NSDictionary *attrs,NSRange range,BOOL *stop){
            NSString *cell=attrs[@"data-rb-cell"];
            if(cell&&previous&&![cell isEqual:previous]&&range.location&&
               ![space characterIsMember:[source.string characterAtIndex:range.location-1]]&&
               ![space characterIsMember:[source.string characterAtIndex:range.location]])
                [missing addIndex:range.location];
            previous=cell;
        }];
    if(!missing.count)return source;
    NSMutableAttributedString *result=[source mutableCopy];
    [missing enumerateIndexesWithOptions:NSEnumerationReverse usingBlock:^(NSUInteger i,BOOL *stop){
        [result replaceCharactersInRange:NSMakeRange(i,0) withString:@"\u2003"];
    }];
    return result;
}
@implementation RBTextAudit
- (BOOL)adoptIndex:(NSDictionary *)index members:(NSSet *)members {
    if(![index isKindOfClass:[NSDictionary class]]||[index[@"format"] integerValue]!=5||
        ![index[@"title"] isKindOfClass:[NSString class]]||![index[@"author"] isKindOfClass:[NSString class]]||
        ![index[@"chapterTitles"] isKindOfClass:[NSDictionary class]]||
        ![index[@"navigation"] isKindOfClass:[NSArray class]]||![index[@"nonlinear"] isKindOfClass:[NSArray class]])return NO;
    NSArray *chapters=index[@"chapters"];NSDictionary *cues=index[@"cues"];
    if(![chapters isKindOfClass:[NSArray class]]||!chapters.count||chapters.count>20000||
        ![cues isKindOfClass:[NSDictionary class]]||chapters.count!=cues.count)return NO;
    NSMutableSet *audio=[NSMutableSet set],*seen=[NSMutableSet set];NSUInteger count=0,timed=0;
    for(NSString *chapter in chapters){
        if(!RBSafeCachedMember(chapter)||![members containsObject:chapter]||[seen containsObject:chapter])return NO;
        [seen addObject:chapter];
        NSArray *list=cues[chapter];
        if(![list isKindOfClass:[NSArray class]]||list.count>100000-count)return NO;
        count+=list.count;if(list.count)timed++;
        for(NSDictionary *cue in list){
            if(![cue isKindOfClass:[NSDictionary class]])return NO;
            NSString *fragment=cue[@"fragment"],*resource=cue[@"audio"];
            NSNumber *begin=cue[@"begin"],*end=cue[@"end"];
            if(![fragment isKindOfClass:[NSString class]]||!fragment.length||
                ![resource isKindOfClass:[NSString class]]||!resource.length||resource.length>4096||
                ![begin isKindOfClass:[NSNumber class]]||![end isKindOfClass:[NSNumber class]]||
                !RBSMILValidSeconds(begin.doubleValue)||!RBSMILValidSeconds(end.doubleValue)||end.doubleValue<=begin.doubleValue)return NO;
            // Members enter the set only after validation. A nonliteral match
            // must still pass every path check, even on a Unicode alias.
            NSString *verified=[audio member:resource];
            if(verified!=resource&&(!verified||verified.length!=resource.length||
               [verified compare:resource options:NSLiteralSearch]!=NSOrderedSame)){
                if(!RBSafeCachedMember(resource)||![@[@"m4a",@"mp3"] containsObject:resource.pathExtension.lowercaseString])return NO;
                [audio addObject:resource];
            }
        }
    }
    NSDictionary *titles=index[@"chapterTitles"];
    for(NSString *chapter in chapters)if(![titles[chapter] isKindOfClass:[NSString class]]||![titles[chapter] length])return NO;
    NSArray *nav=index[@"navigation"],*nonlinear=index[@"nonlinear"];
    if(!nav.count||nav.count>50000||nonlinear.count>chapters.count)return NO;
    NSMutableSet *represented=[NSMutableSet set];
    for(NSDictionary *entry in nav){
        if(![entry isKindOfClass:[NSDictionary class]]||![entry[@"chapter"] isKindOfClass:[NSString class]]||![seen containsObject:entry[@"chapter"]]||
            ![entry[@"title"] isKindOfClass:[NSString class]]||![entry[@"title"] length]||
            ![entry[@"fragment"] isKindOfClass:[NSString class]]||![entry[@"depth"] isKindOfClass:[NSNumber class]]||
            [entry[@"depth"] integerValue]<0||[entry[@"depth"] integerValue]>50)return NO;
        [represented addObject:entry[@"chapter"]];
    }
    if(![represented isEqual:seen])return NO;
    for(id chapter in nonlinear)if(![chapter isKindOfClass:[NSString class]]||![seen containsObject:chapter])return NO;
    self.navigationEntries=[nav copy];self.nonlinearChapters=[NSSet setWithArray:nonlinear];self.timedChapterCount=timed;
    self.bookTitle=index[@"title"];self.author=index[@"author"];self.chapterTitles=[titles copy];
    self.omittedSpineCount=[index[@"omitted"] unsignedIntegerValue];
    self.chapterPaths=[chapters copy];self.cuesByChapter=[cues copy];self.audioMembers=audio;
    return YES;
}
- (BOOL)restoreIndexWithStructure:(NSString *)structure members:(NSSet *)members {
    NSString *path=[self.cache stringByAppendingPathComponent:@".publication-index-v2.plist"];
    NSString *receiptPath=[self.cache stringByAppendingPathComponent:@".publication-index-receipt-v1.plist"];
    NSDictionary *receipt=[NSDictionary dictionaryWithContentsOfFile:receiptPath];
    if(![receipt[@"identity"] isEqual:self.publicationIdentity]||![receipt[@"structure"] isEqual:structure]||
       ![receipt[@"package"] isEqual:self.packagePath]||![receipt[@"parser"] isEqual:@6])return NO;
    NSString *digest=RBDigest(path,8*1024*1024);
    if(!digest||![digest isEqual:receipt[@"digest"]])return NO;
    NSData *data=[NSData dataWithContentsOfFile:path];
    id index=data?[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:nil]:nil;
    return [self adoptIndex:index members:members];
}
- (void)commitIndexWithStructure:(NSString *)structure {
    if(!structure)return;
    NSString *path=[self.cache stringByAppendingPathComponent:@".publication-index-v2.plist"];
    NSString *receiptPath=[self.cache stringByAppendingPathComponent:@".publication-index-receipt-v1.plist"];
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:@{@"format":@5,@"chapters":self.chapterPaths,@"cues":self.cuesByChapter,@"title":self.bookTitle,@"author":self.author,@"chapterTitles":self.chapterTitles,@"navigation":self.navigationEntries,@"nonlinear":self.nonlinearChapters.allObjects,@"omitted":@(self.omittedSpineCount)} format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if(!data||data.length>8*1024*1024||![data writeToFile:path options:NSDataWritingAtomic error:nil])return;
    NSString *digest=RBDigest(path,8*1024*1024);
    if(digest)[@{@"identity":self.publicationIdentity,@"structure":structure,@"digest":digest,@"parser":@6,@"package":self.packagePath} writeToFile:receiptPath atomically:YES];
}
- (NSString *)durationProbeDirectory {
    NSString *root=[NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES) firstObject];
    return [root stringByAppendingPathComponent:@"NativeTextDurationProbe-v1"];
}
- (NSNumber *)probeDurationForAudio:(NSString *)member remainingBytes:(NSUInteger *)remaining error:(NSError **)error {
    if(!remaining||!*remaining||!RBSafeCachedMember(member)){
        RBFail(error,@"Audio duration probe budget exhausted");return nil;
    }
    NSFileManager *fm=[NSFileManager defaultManager];
    NSString *folder=[self durationProbeDirectory];
    if([fm fileExistsAtPath:folder]&&![fm removeItemAtPath:folder error:error])return nil;
    NSUInteger limit=MIN(*remaining,RBAudioSlotLimit);
    NSNumber *result=nil;
    // Archive service validates member size, CRC, local paths and free space.
    // Probe only one required source at a time; it never becomes a playback
    // slot and cannot evict a prepared decoder. No audio session is started.
    NSError *problem=nil;
    @try {
        NSArray *extracted=self.online?[self.online extractAudio:member inFolder:folder maximumBytes:limit error:&problem]:
            [self.archive extractArchive:self.bookPath intoFolder:folder mode:@"selected"
                 options:@{@"entries":@[member],@"maximumMemberBytes":@(limit)} error:&problem];
        if(extracted){
            NSString *filePath=[folder stringByAppendingPathComponent:member];
            NSDictionary *attributes=[fm attributesOfItemAtPath:filePath error:&problem];
            unsigned long long bytes=[attributes[NSFileSize] unsignedLongLongValue];
            if(!attributes||!bytes||bytes>limit){
                problem=RBError(@"Invalid or oversized audio duration probe");
            }else{
                *remaining-=(NSUInteger)bytes;
                self.durationProbeCount++;self.durationProbeBytes+=(NSUInteger)bytes;
                @autoreleasepool {
                    NSURL *url=[NSURL fileURLWithPath:filePath];
                    NSError *openError=nil;double duration=0;
#ifndef RB_IOS6
                    AVAudioFile *file=nil;
                    @try {
                        file=[[AVAudioFile alloc] initForReading:url error:&openError];
                        double rate=file.processingFormat.sampleRate;
                        if(file&&file.length>0&&isfinite(rate)&&rate>0)duration=(double)file.length/rate;
                    }@catch(NSException *exception){duration=0;}
#endif
                    // Use the compatibility decoder's duration when the
                    // scheduled decoder cannot inspect this local resource.
                    if(!RBSMILValidSeconds(duration)||duration<=0){
                        AVAudioPlayer *player=nil;
                        @try {player=[[AVAudioPlayer alloc] initWithContentsOfURL:url error:&openError];duration=player.duration;}
                        @catch(NSException *exception){duration=0;}
                    }
                    if(RBSMILValidSeconds(duration)&&duration>0)result=@(duration);
                    else problem=RBError(@"Cannot determine a positive source-audio duration");
                }
            }
        }
        if(![self.publicationIdentity isEqual:RBIdentity(self.bookPath)]){
            result=nil;problem=RBError(@"Book changed during audio duration probe");
        }
    }@finally{
        NSError *cleanupError=nil;
        if([fm fileExistsAtPath:folder]&&![fm removeItemAtPath:folder error:&cleanupError]){
            result=nil;problem=cleanupError?:RBError(@"Cannot remove temporary duration probe");
        }
    }
    if(!result&&error)*error=problem?:RBError(@"Audio duration probe failed");
    return result;
}
static bool RBRemoveCacheGeneration(const char *path) {
    return [[NSFileManager defaultManager] removeItemAtPath:[NSString stringWithUTF8String:path] error:nil];
}
static NSString *RBPublicationCacheRoot(void) {
    return [NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES) firstObject];
}
+ (NSString *)currentCacheDirectory {
    @synchronized([RBTextAudit class]){
        RBCacheGeneration g;
        if(!RBCacheOpen(&g,RBPublicationCacheRoot().fileSystemRepresentation))return nil;
        return [NSString stringWithUTF8String:g.directory[g.current]];
    }
}
- (BOOL)prepareBookAtPath:(NSString *)path error:(NSError **)error {
    // Serialize the shared generation switch and the duration probe even when
    // the reader and an isolated validator use different worker queues.
    @synchronized([RBTextAudit class]){
        static NSHashTable *readers;
        if(!readers)readers=[NSHashTable weakObjectsHashTable];
        if([readers containsObject:self])return RBFail(error,@"Open a new publication before replacing a live cache");
        RBCacheGeneration g;
        NSString *root=self.online?self.online.structurePath.stringByDeletingLastPathComponent:RBPublicationCacheRoot();
        if(!root||![[NSFileManager defaultManager] createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:error])return NO;
        if(!RBCacheOpen(&g,root.fileSystemRepresentation))return RBFail(error,@"Could not read the publication cache record");
        unsigned leased=0;
        for(RBTextAudit *reader in readers){
            for(int i=0;i<RBCacheSlots;i++)
                if([reader.cache isEqual:[NSString stringWithUTF8String:g.directory[i]]])leased|=1u<<i;
        }
        if(!RBCacheRecover(&g,leased,RBRemoveCacheGeneration))return RBFail(error,@"Could not recover the publication cache");
        self.cache=[NSString stringWithUTF8String:g.directory[g.current]];
        BOOL prepared=NO;
        @try {
            BOOL indexed=[self prepareStructureAtPath:path generation:&g leased:leased error:error];
            if(indexed&&![self.publicationIdentity isEqual:RBIdentity(self.bookPath)])
                indexed=RBFail(error,@"Book changed during publication indexing");
            if(indexed&&g.stage>=0){
                NSDictionary *disk=[[NSFileManager defaultManager] attributesOfFileSystemForPath:root error:nil];
                if(!disk||!RBArchiveSpaceAvailable([disk[NSFileSystemFreeSize] unsignedLongLongValue],0))
                    indexed=RBFail(error,@"Insufficient free space to publish the cached book");
            }
            prepared=indexed;
        }@finally{
            if(g.stage>=0){
                BOOL committed=RBCacheFinish(&g,prepared,leased,RBRemoveCacheGeneration);
                if(prepared&&!committed)prepared=RBFail(error,@"Could not switch to the verified publication cache");
            }
            if(!prepared)self.cache=nil;
        }
        if(prepared)[readers addObject:self];
        return prepared;
    }
}
- (BOOL)prepareStructureAtPath:(NSString *)path generation:(RBCacheGeneration *)generation
                       leased:(unsigned)leased error:(NSError **)error {
    self.bookPath=[path copy];
    if(!self.bookPath.length||![self.bookPath.pathExtension.lowercaseString isEqual:@"epub"])return RBFail(error,@"Select a local EPUB");
    self.archive=[RBArchiveService new];
    NSFileManager *fm=[NSFileManager defaultManager];
    NSString *probeFolder=[self durationProbeDirectory];
    // Remove only this app's disposable probe left by an interrupted launch.
    if([fm fileExistsAtPath:probeFolder]&&![fm removeItemAtPath:probeFolder error:error])return NO;
    self.durationProbeCount=0;self.durationProbeBytes=0;
    self.publicationIdentity=RBIdentity(self.bookPath);
    if(!self.publicationIdentity)return RBFail(error,@"Book file is missing");
    // All cached resources belong to this experiment's own Caches directory.
    NSString *marker=[self.cache stringByAppendingPathComponent:@".structure-v1.plist"];
    NSDictionary *saved=[NSDictionary dictionaryWithContentsOfFile:marker];
    NSDictionary *digests=saved[@"digests"];
    NSArray *members=nil;
    self.structureCacheHit=NO;self.indexCacheHit=NO;self.audioCacheHit=NO;self.audioPrefetchHit=NO;self.activeAudio=nil;self.audioReceipts=nil;self.verifiedAudio=[NSMutableSet set];self.prefetchedMember=nil;
    if([saved[@"identity"] isEqual:self.publicationIdentity]&&[digests isKindOfClass:[NSDictionary class]]&&digests.count>0&&digests.count<=20000){
        BOOL valid=YES;
        for(NSString *member in digests){
            @autoreleasepool {
                if(!RBSafeCachedMember(member)||![[digests objectForKey:member] isKindOfClass:[NSString class]]){valid=NO;break;}
                NSString *path=[self.cache stringByAppendingPathComponent:member];
                NSString *hash=RBDigest(path,256*1024*1024);
                if(![hash isEqual:digests[member]]){valid=NO;break;}
            }
        }
        if(valid){members=[digests.allKeys sortedArrayUsingSelector:@selector(compare:)];self.structureCacheHit=YES;}
    }
    if(!members){
        if(!RBCacheStage(generation,leased))return RBFail(error,@"No free publication cache slot. Close other books or check storage.");
        self.cache=[NSString stringWithUTF8String:generation->directory[generation->stage]];
        marker=[self.cache stringByAppendingPathComponent:@".structure-staging"];
        if(self.online){
            // These are disposable, CRC-checked cache files. The archive and
            // digest receipt let us repair them without flushing 300 tiny
            // temporary files individually to flash before the first page.
            NSArray *entries=[self.archive entriesForArchive:self.bookPath error:error];
            if(!entries)return NO;
            members=[self.archive extractArchive:self.bookPath intoFolder:self.cache mode:@"selected"
                options:@{@"entries":entries} error:error];
        }else{
            members=[self.archive extractDisposableStructureFromArchive:self.bookPath intoFolder:self.cache
                extensions:@[@".xml",@".opf",@".ncx",@".xhtml",@".html",@".smil",@".css",@".jpg",@".jpeg",@".png",@".gif",@".svg"] error:error];
        }
        if(!members)return NO;
        NSMutableDictionary *verified=[NSMutableDictionary dictionary];
        BOOL valid=YES;
        for(NSString *member in members){
            @autoreleasepool {
                if(self.online.cancelled)return RBFail(error,@"Opening cancelled.");
                NSString *hash=RBDigest([self.cache stringByAppendingPathComponent:member],256*1024*1024);
                if(!RBSafeCachedMember(member)||!hash){valid=NO;break;}
                verified[member]=hash;
            }
        }
        if(!valid||![self.publicationIdentity isEqual:RBIdentity(self.bookPath)])return RBFail(error,@"Book changed or cached resource validation failed");
        // This receipt remains private until package indexing succeeds.
        if(![@{@"identity":self.publicationIdentity,@"digests":verified} writeToFile:marker atomically:YES])
            return RBFail(error,@"Could not commit structure cache");
    }
    NSSet *memberSet=[NSSet setWithArray:self.online.members?:members];
    // Preflight even a warm 0.36 index. Multiple renditions may open the
    // validated primary package locally. Other unverified reads have no DOM.
    NSString *opf=nil,*reason=nil;
    xmlDocPtr package=NULL;
    RBInspectEPUBCache(self.cache,memberSet,&opf,&package,&reason);
    if(!package)return RBFail(error,reason?:@"Cannot verify EPUB package.");
    _packagePath=[opf copy];
    NSString *structure=RBDigest(marker,8*1024*1024);
    if(self.structureCacheHit&&[self restoreIndexWithStructure:structure members:memberSet]){
        xmlFreeDoc(package);self.indexCacheHit=YES;return YES;
    }
    // Parse the package spine, not alphabetic ZIP member order.
    NSMutableDictionary *manifest=[NSMutableDictionary dictionary],*overlays=[NSMutableDictionary dictionary],*types=[NSMutableDictionary dictionary];
    NSMutableArray *spine=[NSMutableArray array];
    NSMutableSet *nonlinearIDs=[NSMutableSet set];
    __block NSString *title=nil,*author=nil,*nav=nil,*ncxID=nil;
    RBWalk(xmlDocGetRootElement(package),^(xmlNodePtr n){
        if(RBIs(n,"item")&&RBPackageChild(n,"manifest")){
            NSString *identifier=RBPackageAttribute(n,"id");
            NSString *path=RBPackageReference(opf,RBPackageAttribute(n,"href"));
            if(identifier.length&&path.length){
                manifest[identifier]=path;types[identifier]=RBPackageAttribute(n,"media-type")?:@"";
                NSString *overlay=RBPackageAttribute(n,"media-overlay");if(overlay.length)overlays[identifier]=overlay;
                NSArray *properties=[(RBPackageAttribute(n,"properties")?:@"") componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if([properties containsObject:@"nav"])nav=path;
            }
        }
        if(RBPackageDCMetadata(n,"title")&&!title.length)title=RBNorm(RBContent(n));
        if(RBPackageDCMetadata(n,"creator")&&!author.length)author=RBNorm(RBContent(n));
        if(RBPackageSection(n,"spine"))ncxID=RBPackageAttribute(n,"toc");
        if(RBIs(n,"itemref")&&RBPackageChild(n,"spine")){
            NSString *identifier=RBPackageAttribute(n,"idref");
            if(identifier.length){
                [spine addObject:identifier];
                if([RBPackageAttribute(n,"linear") isEqual:@"no"])[nonlinearIDs addObject:identifier];
            }
        }
    });
    xmlFreeDoc(package);
    NSMutableDictionary *chapterOverlay=[NSMutableDictionary dictionary];
    NSMutableArray *orderedOverlays=[NSMutableArray array],*chapters=[NSMutableArray array],*nonlinear=[NSMutableArray array];
    NSMutableSet *seen=[NSMutableSet set];
    NSUInteger omitted=0;
    NSMutableDictionary *cues=[NSMutableDictionary dictionary];
    for(NSString *identifier in spine){
        NSString *chapter=manifest[identifier],*overlayID=overlays[identifier],*overlay=overlayID?manifest[overlayID]:nil;
        if(!chapter||![memberSet containsObject:chapter]||![types[identifier] isEqual:@"application/xhtml+xml"]||[seen containsObject:chapter])
            return RBFail(error,@"Unsupported, duplicate or missing XHTML spine resource");
        [chapters addObject:chapter];[seen addObject:chapter];
        if([nonlinearIDs containsObject:identifier])[nonlinear addObject:chapter];
        if(!overlayID){cues[chapter]=@[];continue;}
        if(!overlay||![memberSet containsObject:overlay]||![types[overlayID] isEqual:@"application/smil+xml"]||chapterOverlay[overlay])
            return RBFail(error,@"Invalid or shared media-overlay manifest association");
        chapterOverlay[overlay]=chapter;[orderedOverlays addObject:overlay];
    }
    if(!chapters.count)return RBFail(error,@"No readable XHTML spine entries");
    NSArray *archiveEntries=self.online.members?:[self.archive entriesForArchive:self.bookPath error:error];
    if(!archiveEntries)return NO;
    NSSet *archiveMembers=[NSSet setWithArray:archiveEntries];
    NSSet *declaredAssets=[NSSet setWithArray:manifest.allValues];
    NSMutableSet *requiresDuration=[NSMutableSet set];
    NSUInteger cueCount=0,skipped=0;
    for(NSString *member in orderedOverlays){
        if(self.online.cancelled)return RBFail(error,@"Opening cancelled.");
        __block NSString *failure=nil;
        @autoreleasepool {
            xmlDocPtr smil=RBReadPublicationXML([NSData dataWithContentsOfFile:[self.cache stringByAppendingPathComponent:member]]);
            if(!smil)failure=@"Invalid SMIL document";
            else {
                // A sequence often contains hundreds of cues for the same
                // two files. Cache only the last successful literal reference
                // of each kind, scoped to this overlay and its relative base.
                __block NSString *lastText=nil,*lastChapter=nil,*lastAudio=nil,*lastSound=nil;
                __block NSMutableArray *timeline=nil;
                RBParVisitor visit=^bool(const RBSMILPar *par){
                    NSString *ref=RBString(par->text);
                    NSRange hash=[ref rangeOfString:@"#"];
                    if(!ref.length||hash.location==NSNotFound){failure=@"SMIL reference has no fragment";return false;}
                    NSString *text=[ref substringToIndex:hash.location];
                    NSString *fragment=[[ref substringFromIndex:hash.location+1] stringByRemovingPercentEncoding];
                    if(!text.length||!fragment.length){
                        failure=@"SMIL text must reference its associated spine chapter";return false;
                    }
                    if(lastText.length!=text.length||[lastText compare:text options:NSLiteralSearch]!=NSOrderedSame){
                        NSString *resolved=RBResolve(member,text);
                        if(!resolved.length||![resolved isEqual:chapterOverlay[member]]){
                            failure=@"SMIL text must reference its associated spine chapter";return false;
                        }
                        lastText=text;lastChapter=resolved;
                    }
                    NSString *audio=RBString(par->audio);
                    if(!audio.length){failure=@"Unsupported or invalid timed audio reference";return false;}
                    if(lastAudio.length!=audio.length||[lastAudio compare:audio options:NSLiteralSearch]!=NSOrderedSame){
                        NSString *resolved=RBResolve(member,audio);
                        if(!RBSafeCachedMember(resolved)||![@[@"m4a",@"mp3"] containsObject:resolved.pathExtension.lowercaseString]||
                           ![archiveMembers containsObject:resolved]||![declaredAssets containsObject:resolved]){
                            failure=@"Unsupported or invalid timed audio reference";return false;
                        }
                        lastAudio=audio;lastSound=resolved;
                    }
                    // Build explicit clips once. If any clip omits its end,
                    // the later duration pass also checks and clamps explicit
                    // clips on that source, regardless of cue order.
                    NSString *role=RBString(par->role)?:@"";
                    NSDictionary *cue;
                    if(par->hasEnd){
                        double end=0;
                        if(!RBSMILResolveClip(par->begin,true,par->end,false,0,&end)){
                            failure=@"Invalid resolved audio interval";return false;
                        }
                        cue=@{@"fragment":fragment,@"audio":lastSound,@"begin":@(par->begin),@"role":role,@"end":@(end)};
                    }else{
                        [requiresDuration addObject:lastSound];
                        cue=@{@"fragment":fragment,@"audio":lastSound,@"begin":@(par->begin),@"role":role};
                    }
                    // Each overlay is associated with exactly one chapter.
                    // An empty overlay must still fail the missing timeline check.
                    if(!timeline){timeline=[NSMutableArray array];cues[lastChapter]=timeline;}
                    [timeline addObject:cue];
                    return true;
                };
                size_t visited=0;
                RBSMILStatus status=RBSMILVisitDocument(smil,100000-cueCount,RBVisitParBlock,(__bridge void *)visit,&visited);
                if(status!=RBSMILOK&&!failure)failure=[NSString stringWithUTF8String:RBSMILStatusText(status)];
                cueCount+=visited;
                skipped+=visited-MIN(visited,(size_t)timeline.count);
                // Entries were present but none had usable times. Keep the
                // chapter readable as text instead of refusing the book.
                if(!failure&&visited&&!timeline)cues[chapterOverlay[member]]=@[];
                xmlFreeDoc(smil);
            }
        }
        if(failure)return RBFail(error,[NSString stringWithFormat:@"%@: %@",member,failure]);
    }
    if(chapters.count!=cues.count)return RBFail(error,@"A synchronized spine chapter is missing its timeline");
    // Omitted clipEnd means the physical source duration, not the next
    // SMIL cue or package media:duration. Do this after structural validation
    // so each required source is probed once, irrespective of cue order.
    if(requiresDuration.count>RBDurationProbeCountLimit)return RBFail(error,@"Too many audio duration probes required");
    NSMutableDictionary *durations=[NSMutableDictionary dictionary];
    NSUInteger remaining=RBDurationProbeTotalLimit;
    for(NSString *member in [requiresDuration.allObjects sortedArrayUsingSelector:@selector(compare:)]){
        NSError *problem=nil;
        NSNumber *duration=[self probeDurationForAudio:member remainingBytes:&remaining error:&problem];
        if(!duration)return RBFail(error,[NSString stringWithFormat:@"%@: %@",member,problem.localizedDescription?:@"Cannot determine audio duration"]);
        durations[member]=duration;
    }
    if(durations.count)for(NSString *chapter in chapters){
        NSMutableArray *timeline=cues[chapter];NSMutableIndexSet *unusable=[NSMutableIndexSet indexSet];
        for(NSUInteger i=0;i<timeline.count;i++){
            NSDictionary *cue=timeline[i];
            NSNumber *end=cue[@"end"],*duration=durations[cue[@"audio"]];double resolved=0;
            if(!RBSMILResolveClip([cue[@"begin"] doubleValue],end!=nil,end.doubleValue,duration!=nil,duration.doubleValue,&resolved)){
                // The clip starts at or after the end of its audio file.
                [unusable addIndex:i];continue;
            }
            if(!end||end.doubleValue!=resolved){
                NSMutableDictionary *updated=[cue mutableCopy];
                updated[@"end"]=@(resolved);timeline[i]=updated;
            }
        }
        if(unusable.count){[timeline removeObjectsAtIndexes:unusable];skipped+=unusable.count;}
    }
    self.skippedCueCount=skipped;
    NSMutableDictionary *titles=[NSMutableDictionary dictionary],*byChapter=[NSMutableDictionary dictionary];
    void (^appendNav)(NSString *,NSString *,NSString *,NSUInteger)=^(NSString *base,NSString *ref,NSString *label,NSUInteger depth){
        if(!ref.length||!label.length)return;
        NSRange hash=[ref rangeOfString:@"#"];
        NSString *part=hash.location==NSNotFound?ref:[ref substringToIndex:hash.location];
        NSString *target=part.length?RBResolve(base,part):base;
        NSString *fragment=hash.location==NSNotFound?@"":[[ref substringFromIndex:hash.location+1] stringByRemovingPercentEncoding];
        if(!target||!cues[target]||!fragment)return;
        if(!titles[target])titles[target]=label;
        if(!byChapter[target])byChapter[target]=[NSMutableArray array];
        NSDictionary *entry=@{@"chapter":target,@"fragment":fragment,@"title":label,@"depth":@(MIN(depth,50))};
        if(![byChapter[target] containsObject:entry])[byChapter[target] addObject:entry];
    };
    if(nav&&[memberSet containsObject:nav]){
        [self.online materialize:nav inFolder:self.cache error:nil];
        xmlDocPtr toc=RBReadPublicationXML([NSData dataWithContentsOfFile:[self.cache stringByAppendingPathComponent:nav]]);
        if(toc){
            RBWalk(xmlDocGetRootElement(toc),^(xmlNodePtr n){
                if(!RBIs(n,"nav"))return;
                xmlChar *raw=xmlGetNsProp(n,(const xmlChar *)"type",(const xmlChar *)"http://www.idpf.org/2007/ops");
                NSString *role=RBString(raw);if(raw)xmlFree(raw);
                if(![[(role?:@"") componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] containsObject:@"toc"])return;
                RBWalk(n->children,^(xmlNodePtr link){
                    if(!RBIs(link,"a"))return;
                    NSUInteger depth=0;
                    for(xmlNodePtr parent=link->parent;parent&&parent!=n;parent=parent->parent)if(RBIs(parent,"li"))depth++;
                    appendNav(nav,RBProperty(link,"href"),RBNorm(RBContent(link)),depth?depth-1:0);
                });
            });
            xmlFreeDoc(toc);
        }
    }
    // EPUB 2, or EPUB 3 without usable XHTML navigation, uses its declared NCX.
    NSString *ncx=ncxID?manifest[ncxID]:nil;
    if(!byChapter.count&&ncx&&[memberSet containsObject:ncx]){
        xmlDocPtr toc=RBReadPublicationXML([NSData dataWithContentsOfFile:[self.cache stringByAppendingPathComponent:ncx]]);
        if(toc){
            RBWalk(xmlDocGetRootElement(toc),^(xmlNodePtr n){
                if(!RBIs(n,"navPoint"))return;
                xmlNodePtr label=RBChild(n,"navLabel"),content=RBChild(n,"content");
                if(!label||!content)return;
                NSUInteger depth=0;
                for(xmlNodePtr parent=n->parent;parent;parent=parent->parent)if(RBIs(parent,"navPoint"))depth++;
                appendNav(ncx,RBProperty(content,"src"),RBNorm(RBContent(label)),depth);
            });
            xmlFreeDoc(toc);
        }
    }
    NSMutableArray *navigation=[NSMutableArray array];
    for(NSString *chapter in chapters){
        if(!titles[chapter])titles[chapter]=chapter.lastPathComponent.stringByDeletingPathExtension;
        if(byChapter[chapter])[navigation addObjectsFromArray:byChapter[chapter]];
        else [navigation addObject:@{@"chapter":chapter,@"fragment":@"",@"title":titles[chapter],@"depth":@0}];
    }
    NSDictionary *index=@{@"format":@5,@"chapters":chapters,@"cues":cues,@"title":title.length?title:self.bookPath.lastPathComponent.stringByDeletingPathExtension,@"author":author?:@"",@"chapterTitles":titles,@"navigation":navigation,@"nonlinear":nonlinear,@"omitted":@(omitted)};
    if(![self adoptIndex:index members:memberSet])return RBFail(error,@"Invalid or unsupported publication timeline");
    if(![self.publicationIdentity isEqual:RBIdentity(self.bookPath)])return RBFail(error,@"Book changed during publication indexing");
    [self commitIndexWithStructure:structure];
    return YES;
}
- (void)warmAroundChapter:(NSInteger)index {
    if(!self.online||index<0||index>=(NSInteger)self.chapterPaths.count)return;
    if(self.hasWarmChapterIndex&&index!=self.lastWarmChapterIndex)
        self.warmDirection=index>self.lastWarmChapterIndex?1:-1;
    else if(!self.hasWarmChapterIndex)self.warmDirection=1;
    self.lastWarmChapterIndex=index;self.hasWarmChapterIndex=YES;
    size_t ordered[3];
    size_t count=RBOnlineCacheNeighborOrder((size_t)index,(size_t)self.chapterPaths.count,
                                             (int)self.warmDirection,ordered);
    NSMutableArray *neighbors=[NSMutableArray array],*audio=[NSMutableArray array];
    NSDictionary *space=[[NSFileManager defaultManager] attributesOfFileSystemForPath:self.cache error:nil];
    uint64_t freeBytes=[space[NSFileSystemFreeSize] unsignedLongLongValue];
    unsigned lanes=[self.online.rangeSummary[@"selected"] unsignedIntValue];if(!lanes)lanes=1;
    size_t audioLimit=RBOnlineCacheAudioPrefetchCount(freeBytes,lanes);
    NSUInteger activeCount=self.online.activeAudioMembers.count;
    size_t audioSlots=audioLimit>activeCount?audioLimit-activeCount:0;
    NSString *currentTrack=[self.cuesByChapter[self.chapterPaths[index]] firstObject][@"audio"];
    if(currentTrack&&audioSlots&&![self.online.activeAudioMembers containsObject:currentTrack])[audio addObject:currentTrack];
    // Prioritize the last navigation direction; repeated renders retain it.
    for(size_t i=0;i<count;i++){
        NSString *chapter=self.chapterPaths[ordered[i]];
        [neighbors addObject:chapter];
        NSString *track=[self.cuesByChapter[chapter] firstObject][@"audio"];
        if(track&&audio.count<audioSlots&&![audio containsObject:track]&&![self.online.activeAudioMembers containsObject:track])[audio addObject:track];
    }
    if(!self.online.warmArtwork){
        __weak RBTextAudit *weakReader=self;
        self.online.warmArtwork=^(NSString *section){
            RBTextAudit *reader=weakReader;
            if(!reader||reader.online.cancelled||!RBSafeCachedMember(section))return;
            xmlDocPtr x=RBReadPublicationXML([NSData dataWithContentsOfFile:[reader.cache stringByAppendingPathComponent:section]]);
            if(!x)return;
            __block unsigned remaining=4;
            RBWalk(xmlDocGetRootElement(x),^(xmlNodePtr node){
                if(!remaining||!RBIs(node,"img")||reader.online.cancelled)return;
                NSString *image=RBResolve(section,RBProperty(node,"src"));
                if(RBSafeCachedMember(image)&&[@[@"png",@"jpg",@"jpeg",@"gif",@"svg"] containsObject:image.pathExtension.lowercaseString]){
                    remaining--;[reader.online materialize:image inFolder:reader.cache error:nil];
                }
            });
            xmlFreeDoc(x);
        };
    }
    [self.online warmChapters:neighbors audio:audio inFolder:self.cache lease:self];
}
- (NSDictionary *)footnoteForChapter:(NSString *)chapter fragment:(NSString *)fragment error:(NSError **)error {
    if(!RBSafeCachedMember(chapter)||![@[@"xhtml",@"html"] containsObject:chapter.pathExtension.lowercaseString]||!fragment.length||fragment.length>4096){RBFail(error,@"This is not a local note target");return nil;}
    if(self.online&&![self.online materialize:chapter inFolder:self.cache error:error])return nil;
    xmlDocPtr document=RBReadPublicationXML([NSData dataWithContentsOfFile:[self.cache stringByAppendingPathComponent:chapter]]);if(!document){RBFail(error,@"The note document is unavailable");return nil;}
    __block xmlNodePtr match=NULL;__block NSUInteger matches=0;
    RBWalk(xmlDocGetRootElement(document),^(xmlNodePtr node){if([RBProperty(node,"id") isEqual:fragment]){match=node;matches++;}});
    if(matches!=1){xmlFreeDoc(document);RBFail(error,matches?@"The note target is ambiguous":@"The note target was not found");return nil;}
    BOOL textTruncated=NO;
    NSString *text=RBReadableChecked(match,&textTruncated),*title=RBProperty(match,"aria-label")?:RBProperty(match,"title");
    if(textTruncated||text.length>200000){xmlFreeDoc(document);RBFail(error,@"This note is too long for the popup; open its section instead");return nil;}
    if(!title.length){xmlNodePtr heading=RBChild(match,"h1")?:RBChild(match,"h2")?:RBChild(match,"h3");title=heading?RBNorm(RBContent(heading)):@"Footnote";}
    NSDictionary *note=text.length?@{@"title":title,@"text":text,@"chapter":chapter,@"fragment":fragment}:nil;xmlFreeDoc(document);
    if(!note)RBFail(error,@"This note contains no readable text");return note;
}
- (NSDictionary *)renderChapter:(NSString *)chapter error:(NSError **)error {
    return [self renderChapter:chapter measuring:NO cachedOnly:NO error:error];
}
- (NSDictionary *)renderCachedTextChapter:(NSString *)chapter {
    if(!self.online||[self.renderOptions[@"findTextOnly"] boolValue]||
       ![self.online hasCachedChapter:chapter inFolder:self.cache])return nil;
    return [self renderChapter:chapter measuring:NO cachedOnly:YES error:nil];
}
- (void)measureChapterIfTextOnly:(NSString *)chapter {
    if(self.didMeasureText)[self renderChapter:chapter measuring:YES cachedOnly:NO error:nil];
}
- (NSDictionary *)renderChapter:(NSString *)chapter measuring:(BOOL)measuring cachedOnly:(BOOL)cachedOnly error:(NSError **)error {
    NSDictionary *presentation=[self.renderOptions copy]?:@{};
    BOOL findTextOnly=self.online&&[presentation[@"findTextOnly"] boolValue];
    CGFloat fontSize=RBRenderNumber(presentation,@"fontSize",23,16,36),spacing=RBRenderNumber(presentation,@"lineHeightMultiple",1,1,1.8);
    CGSize imageMaximum=CGSizeMake(RBRenderNumber(presentation,@"maximumImageWidth",640,24,1024),RBRenderNumber(presentation,@"maximumImageHeight",480,24,1024));
    NSString *family=[RBReadingFontFamilies() containsObject:presentation[@"fontFamily"]]?presentation[@"fontFamily"]:@"Georgia";
    NSMutableArray *links=[NSMutableArray array],*images=[NSMutableArray array],*tables=[NSMutableArray array],*contentWarnings=[NSMutableArray array];
    NSString *path=[self.cache stringByAppendingPathComponent:chapter];
    NSArray *cues=self.cuesByChapter[chapter];
    if(!cues){RBFail(error,@"Unknown publication chapter");return nil;}
    if(self.online){
        if(!measuring&&!findTextOnly)[self.online setVisibleChapter:chapter];
        if((measuring||findTextOnly)&&![[NSFileManager defaultManager] isReadableFileAtPath:path])return nil;
        if(!measuring&&!findTextOnly&&!cachedOnly&&![self.online materialize:chapter inFolder:self.cache error:error])return nil;
    }
    NSMutableSet *wanted=[NSMutableSet set];
    for(NSDictionary *cue in cues)[wanted addObject:cue[@"fragment"]];
    // Only timed fragments consume normalized source text. Navigation,
    // links and measuring still need all the original range markers.
    NSSet *timedIDs=!measuring&&wanted.count?[wanted copy]:nil;
    for(NSDictionary *entry in self.navigationEntries)
        if([entry[@"chapter"] isEqual:chapter]&&[entry[@"fragment"] length])[wanted addObject:entry[@"fragment"]];
    xmlDocPtr document=RBReadPublicationXML([NSData dataWithContentsOfFile:path]);
    if(!document){RBFail(error,@"Invalid XHTML");return nil;}
    // Decoding an unseen illustration would evict previews the reader is
    // currently using. Let the next normal render measure these sections.
    if(measuring||cachedOnly){
        __block BOOL illustrated=NO;
        RBWalk(xmlDocGetRootElement(document),^(xmlNodePtr n){
            if(RBIs(n,"img")||RBIs(n,"svg")||RBIs(n,"image"))illustrated=YES;
        });
        if(illustrated){xmlFreeDoc(document);return nil;}
    }
    __block BOOL unsupported=NO;__block NSUInteger imagePixels=0,cellIndex=0;
    RBWalk(xmlDocGetRootElement(document),^(xmlNodePtr n){
        // Reserved marker attributes always come from this renderer.
        for(xmlAttrPtr attr=n->properties;attr;){xmlAttrPtr next=attr->next;if([RBString(attr->name) hasPrefix:@"data-rb-"])xmlRemoveProp(attr);attr=next;}
        NSString *identifier=RBProperty(n,"id");if(identifier.length){if(identifier.length>4096||wanted.count>=50000)unsupported=YES;else [wanted addObject:identifier];}
        if(RBIs(n,"script")||RBIs(n,"iframe")||RBIs(n,"base")||RBIs(n,"object")||RBIs(n,"embed")||RBIs(n,"video")||RBIs(n,"audio"))unsupported=YES;
        NSString *ref=RBIs(n,"link")?RBProperty(n,"href"):(RBIs(n,"img")?RBProperty(n,"src"):nil);
        if(ref.length){
            NSString *local=RBResolve(chapter,ref);
            NSString *resource=local?[self.cache stringByAppendingPathComponent:local]:nil;
            BOOL valid=local&&RBSafeCachedMember(local);
            // Do not wait on artwork before displaying text. The img below
            // always gets a local bounded preview or placeholder. A missing
            // stylesheet, active element or non-local path still fails closed.
            if(!valid||(![[NSFileManager defaultManager] isReadableFileAtPath:resource]&&
               !(self.online&&RBIs(n,"img"))))unsupported=YES;
        }
        if(RBIs(n,"a")&&RBProperty(n,"href")){
            NSDictionary *link=RBLinkMetadata(n,chapter,self.cache,self.online);
            if(link&&links.count<5000){NSString *index=[NSString stringWithFormat:@"%lu",(unsigned long)links.count];xmlSetProp(n,(const xmlChar *)"data-rb-link-index",(const xmlChar *)index.UTF8String);[links addObject:[link mutableCopy]];}
            else xmlUnsetProp(n,(const xmlChar *)"href");
        }
        if(RBIs(n,"table")&&tables.count<64){NSString *index=[NSString stringWithFormat:@"%lu",(unsigned long)tables.count];xmlSetProp(n,(const xmlChar *)"data-rb-table-index",(const xmlChar *)index.UTF8String);[tables addObject:[RBTableMetadata(n,tables.count+1) mutableCopy]];}
        // DTCoreText treats table cells as inline spans. Normalize a real
        // boundary before the semantic audit, even for minified XHTML.
        if(RBIs(n,"td")||RBIs(n,"th")||RBIs(n,"caption")){
            if(++cellIndex>16000){unsupported=YES;return;}
            NSString *ordinal=[NSString stringWithFormat:@"%lu",(unsigned long)cellIndex];
            xmlSetProp(n,BAD_CAST "data-rb-cell",BAD_CAST ordinal.UTF8String);
            xmlAddChild(n,xmlNewText(BAD_CAST "\xE2\x80\x83"));
        }
        if(RBIs(n,"tr")||RBIs(n,"caption")){NSString *style=[(RBProperty(n,"style")?:@"") stringByAppendingString:@";display:block;"];xmlSetProp(n,(const xmlChar *)"style",(const xmlChar *)style.UTF8String);}
        if(RBIs(n,"img")){
            NSString *source=RBResolve(chapter,RBProperty(n,"src")),*local=source?[self.cache stringByAppendingPathComponent:source]:nil;
            NSError *imageError=nil;NSDictionary *preview=nil;
            BOOL eligible=images.count<24&&imagePixels<2*1024*1024&&local&&!unsupported;
            BOOL pending=eligible&&!findTextOnly&&self.online&&
                ![[NSFileManager defaultManager] isReadableFileAtPath:local]&&
                [@[@"png",@"jpg",@"jpeg",@"gif",@"svg"] containsObject:source.pathExtension.lowercaseString]&&
                [self.online.members containsObject:source];
            if(pending||findTextOnly)preview=[RBNativeImage placeholderWithMaximumSize:CGSizeMake(160,80)
                reason:pending?@"Illustration loading":@"Text search"];
            else if(eligible)preview=[RBNativeImage previewForPath:local maximumSize:imageMaximum error:&imageError];
            else preview=[RBNativeImage placeholderWithMaximumSize:CGSizeMake(160,80) reason:@"Chapter image preview budget reached"];
            imagePixels+=[preview[@"width"] unsignedIntegerValue]*[preview[@"height"] unsignedIntegerValue];
            NSMutableDictionary *image=[preview mutableCopy];image[@"source"]=source?:@"";image[@"alt"]=RBProperty(n,"alt")?:RBProperty(n,"aria-label")?:source.lastPathComponent?:@"Image";
            if(pending)image[@"pending"]=@YES;
            if(![image[@"alt"] length])image[@"alt"]=@"Decorative image";
            if(![preview[@"supported"] boolValue])[contentWarnings addObject:@{@"kind":@"image",@"source":source?:@"",@"reason":preview[@"reason"]?:@"Image unavailable"}];
            NSString *index=[NSString stringWithFormat:@"%lu",(unsigned long)images.count];xmlSetProp(n,(const xmlChar *)"data-rb-image-index",(const xmlChar *)index.UTF8String);[images addObject:image];
            NSString *url=[NSURL fileURLWithPath:preview[@"previewPath"]].absoluteString;xmlSetProp(n,(const xmlChar *)"src",(const xmlChar *)url.UTF8String);
            // Explicit bounded intrinsic size prevents unscaled SVG/large raster
            // dimensions from forcing an unusable, oversized page.
            NSString *width=[preview[@"width"] stringValue],*height=[preview[@"height"] stringValue];xmlSetProp(n,(const xmlChar *)"width",(const xmlChar *)width.UTF8String);xmlSetProp(n,(const xmlChar *)"height",(const xmlChar *)height.UTF8String);
        }
    });
    if(unsupported){xmlFreeDoc(document);RBFail(error,@"Unsupported active content, non-local resource or excessive XHTML IDs");return nil;}
    NSMutableDictionary *expected=[NSMutableDictionary dictionary],*semantic=[NSMutableDictionary dictionary];
    // Unique per-element marker keys keep parent/child IDs separate through DTCoreText.
    __block NSUInteger sequence=0;
    __block BOOL duplicate=NO;
    RBWalk(xmlDocGetRootElement(document),^(xmlNodePtr n){
        NSString *identifier=RBProperty(n,"id");
        if(!identifier||![wanted containsObject:identifier])return;
        if(expected[identifier]){duplicate=YES;return;}
        if([timedIDs containsObject:identifier]){
            expected[identifier]=RBNorm(RBContent(n));
            semantic[identifier]=RBLogicalSource(n);
        }else expected[identifier]=@""; // Keep duplicate detection for every ID.
        NSString *key=[NSString stringWithFormat:@"data-rb-cue-%lu",(unsigned long)++sequence];
        xmlSetProp(n,(const xmlChar *)key.UTF8String,(const xmlChar *)identifier.UTF8String);
    });
    if(duplicate){xmlFreeDoc(document);RBFail(error,@"Duplicate XHTML ID");return nil;}
    RBCSSOverlay *overlay=[[RBCSSOverlay alloc] initWithOptions:presentation];
    [overlay markDocument:document];
    // The parsed known EPUB2 doctype need not reach the rendering library.
    if(document->intSubset){
        xmlDtdPtr dtd=document->intSubset;document->intSubset=NULL;
        xmlUnlinkNode((xmlNodePtr)dtd);xmlFreeDtd(dtd);
    }
    xmlChar *bytes=NULL;int length=0;
    xmlDocDumpMemoryEnc(document,&bytes,&length,"UTF-8");
    NSData *html=bytes&&length>0?[NSData dataWithBytes:bytes length:length]:nil;
    if(bytes)xmlFree(bytes);xmlFreeDoc(document);
    if(!html){RBFail(error,@"Could not serialize XHTML");return nil;}
    NSDictionary *options=@{DTProcessCustomHTMLAttributes:@YES,DTDefaultFontSize:@23,DTDefaultFontFamily:([family isEqual:@"Libron"]?@"Georgia":family),NSTextSizeMultiplierDocumentOption:@(fontSize/23.0),DTDefaultLineHeightMultiplier:@(spacing),DTMaxImageSize:[NSValue valueWithCGSize:imageMaximum],DTUseiOS6Attributes:@YES,NSBaseURLDocumentOption:[NSURL fileURLWithPath:path]};
    DTHTMLAttributedStringBuilder *builder=[[DTHTMLAttributedStringBuilder alloc] initWithHTML:html options:options documentAttributes:NULL];
    NSAttributedString *attributed=RBReaderTypography([builder generatedAttributedString],presentation);
    if(cellIndex)attributed=RBTableBreaks(attributed);
    attributed=[overlay applyToText:attributed];
    if(!attributed.length){RBFail(error,@"Native renderer returned empty text");return nil;}
    if(measuring){
        self.didMeasureText(chapter,attributed.length,presentation);
        return nil;
    }
    NSMutableDictionary *ranges=[NSMutableDictionary dictionary];
    NSMutableSet *discontinuous=[NSMutableSet set];
    NSDictionary *collections=@{@"data-rb-link-index":links,@"data-rb-image-index":images,@"data-rb-table-index":tables};
    [attributed enumerateAttribute:DTCustomAttributesAttribute inRange:NSMakeRange(0,attributed.length) options:0 usingBlock:^(NSDictionary *attrs,NSRange range,BOOL *stop){
        for(NSString *key in collections){NSString *marker=attrs[key];NSArray *entries=collections[key];NSInteger index=[marker integerValue];if(marker&&index>=0&&(NSUInteger)index<entries.count){NSMutableDictionary *entry=entries[(NSUInteger)index];NSValue *previous=entry[@"range"];entry[@"range"]=[NSValue valueWithRange:previous?NSUnionRange(previous.rangeValue,range):range];}}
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
    if(self.didMeasureText&&!findTextOnly)self.didMeasureText(chapter,attributed.length,presentation);
    return @{@"text":attributed,@"selectableText":RBSelectableText(attributed),@"ranges":ranges,@"logicalTextByFragment":logicalByFragment,@"links":links,@"images":images,@"tables":tables,@"contentWarnings":contentWarnings,@"renderOptions":@{@"fontSize":@(fontSize),@"fontFamily":family,@"lineHeightMultiple":@(spacing),@"maximumImageWidth":@(imageMaximum.width),@"maximumImageHeight":@(imageMaximum.height),@"theme":presentation[@"theme"]?:@"publisher"},@"cues":cues,@"total":@(cues.count),@"matched":@(matched),@"rawMatches":@(rawMatches),@"typographyDifferences":@(typography),@"structureDifferences":@(structure),@"combinedDifferences":@(both),@"missing":@(missing),@"mismatched":@(mismatched),@"issues":issues};
}

// Two verified audio slots, at most 64 MiB per file for this fixture.
// All access is serialized by the host. A prefetch never evicts the
// active player's resource and is rejected if its protection is stale.
- (NSUInteger)audioCacheCount {return self.audioReceipts.count;}
- (NSString *)audioReceiptPath {return [self.cache stringByAppendingPathComponent:@".audio-v2.plist"];}
- (void)loadAudioReceipts {
    if(self.audioReceipts)return;
    self.audioReceipts=[NSMutableDictionary dictionary];
    NSDictionary *receipt=[NSDictionary dictionaryWithContentsOfFile:[self audioReceiptPath]];
    NSDictionary *entries=receipt[@"members"];
    if([receipt[@"identity"] isEqual:self.publicationIdentity]&&[entries isKindOfClass:[NSDictionary class]]&&entries.count<=2){
        for(NSString *name in entries){
            if([self.audioMembers containsObject:name]&&[entries[name] isKindOfClass:[NSString class]])self.audioReceipts[name]=entries[name];
        }
    }else{
        // Migration of the verified single-slot cache from 0.4.
        NSDictionary *old=[NSDictionary dictionaryWithContentsOfFile:[self.cache stringByAppendingPathComponent:@".audio-v1.plist"]];
        if([old[@"identity"] isEqual:self.publicationIdentity]&&[self.audioMembers containsObject:old[@"member"]?:@""]&&[old[@"digest"] isKindOfClass:[NSString class]])self.audioReceipts[old[@"member"]]=old[@"digest"];
    }
}
- (BOOL)commitAudioReceipts:(NSError **)error {
    if([@{@"identity":self.publicationIdentity,@"members":self.audioReceipts} writeToFile:[self audioReceiptPath] atomically:YES])return YES;
    return RBFail(error,@"Could not commit audio receipts");
}
- (BOOL)pruneAudioKeeping:(NSSet *)keep error:(NSError **)error {
    NSFileManager *fm=[NSFileManager defaultManager];NSMutableArray *stale=[NSMutableArray array];
    for(NSString *entry in [fm enumeratorAtPath:self.cache])
        if(RBSafeCachedMember(entry)&&[@[@"m4a",@"mp3"] containsObject:entry.pathExtension.lowercaseString]&&![keep containsObject:entry])[stale addObject:entry];
    for(NSString *entry in stale)if(![fm removeItemAtPath:[self.cache stringByAppendingPathComponent:entry] error:error])return NO;
    for(NSString *entry in [self.audioReceipts.allKeys copy])if(![keep containsObject:entry]){
        [self.audioReceipts removeObjectForKey:entry];[self.verifiedAudio removeObject:entry];
    }
    if(self.prefetchedMember&&![keep containsObject:self.prefetchedMember])self.prefetchedMember=nil;
    return [self commitAudioReceipts:error];
}
- (NSString *)ensureAudio:(NSString *)member error:(NSError **)error {
    if(![self.audioMembers containsObject:member]||!RBSafeCachedMember(member)){RBFail(error,@"Unknown audio resource");return nil;}
    if(![self.publicationIdentity isEqual:RBIdentity(self.bookPath)]){RBFail(error,@"Book changed while open");return nil;}
    NSString *path=[self.cache stringByAppendingPathComponent:member];
    NSFileManager *fm=[NSFileManager defaultManager];
    if(self.audioReceipts[member]){
        if([self.verifiedAudio containsObject:member]&&[fm fileExistsAtPath:path])return path;
        NSString *digest=RBDigest(path,RBAudioSlotLimit);
        if(digest&&[digest isEqual:self.audioReceipts[member]]){[self.verifiedAudio addObject:member];return path;}
        [self.audioReceipts removeObjectForKey:member];[self.verifiedAudio removeObject:member];
    }
    NSArray *extracted=self.online?[self.online extractAudio:member inFolder:self.cache maximumBytes:RBAudioSlotLimit error:error]:
        [self.archive extractArchive:self.bookPath intoFolder:self.cache mode:@"selected"
            options:@{@"entries":@[member],@"maximumMemberBytes":@(RBAudioSlotLimit)} error:error];
    if(![extracted containsObject:member])return nil;
    NSString *digest=RBDigest(path,RBAudioSlotLimit);
    if(!digest||![self.publicationIdentity isEqual:RBIdentity(self.bookPath)]){
        [fm removeItemAtPath:path error:nil];RBFail(error,@"Audio resource exceeds slot budget or failed validation");return nil;
    }
    self.audioCacheHit=NO;self.audioPrefetchHit=NO;
    self.audioReceipts[member]=digest;[self.verifiedAudio addObject:member];
    if(![self commitAudioReceipts:error]){[self.audioReceipts removeObjectForKey:member];[self.verifiedAudio removeObject:member];[fm removeItemAtPath:path error:nil];return nil;}
    return path;
}
- (NSString *)extractAudio:(NSString *)member error:(NSError **)error {
    NSString *prefix=[self.cache stringByAppendingString:@"/"];
    NSSet *resources=[self.activeAudio hasPrefix:prefix]?[NSSet setWithObject:[self.activeAudio substringFromIndex:prefix.length]]:[NSSet set];
    return [self extractAudio:member protecting:resources error:error];
}
- (NSString *)extractAudio:(NSString *)member protecting:(NSSet *)resources error:(NSError **)error {
    if(![self.audioMembers containsObject:member]||!RBSafeCachedMember(member)){RBFail(error,@"Unknown audio resource");return nil;}
    NSMutableSet *keep=[NSMutableSet setWithObject:member];
    for(NSString *resource in resources){if(![resource isKindOfClass:[NSString class]]||![self.audioMembers containsObject:resource]){RBFail(error,@"Unknown protected audio resource");return nil;}[keep addObject:resource];}
    if(keep.count>2){RBFail(error,@"Both audio cache slots are still in use");return nil;}
    [self loadAudioReceipts];
    NSString *cachedPath=[self.cache stringByAppendingPathComponent:member];
    // The serial worker already verified this slot during prefetch. Its
    // activation need not enumerate the cache or rewrite the receipt.
    if([self.prefetchedMember isEqual:member]&&[self.verifiedAudio containsObject:member]&&self.audioReceipts[member]&&[self.publicationIdentity isEqual:RBIdentity(self.bookPath)]&&[[NSFileManager defaultManager] fileExistsAtPath:cachedPath]){
        self.audioCacheHit=YES;self.audioPrefetchHit=YES;self.activeAudio=cachedPath;
        NSMutableSet *leased=[NSMutableSet setWithSet:resources?:[NSSet set]];[leased addObject:member];
        self.online.activeAudioMembers=leased;self.prefetchedMember=nil;
        return cachedPath;
    }
    if(![self pruneAudioKeeping:keep error:error])return nil;
    self.audioCacheHit=self.audioReceipts[member]!=nil;
    self.audioPrefetchHit=[self.prefetchedMember isEqual:member]&&[self.verifiedAudio containsObject:member];
    NSString *path=[self ensureAudio:member error:error];
    if(path){
        self.activeAudio=path;
        NSMutableSet *leased=[NSMutableSet setWithSet:resources?:[NSSet set]];[leased addObject:member];
        self.online.activeAudioMembers=leased;
        if([self.prefetchedMember isEqual:member])self.prefetchedMember=nil;
    }
    else {self.audioCacheHit=NO;self.audioPrefetchHit=NO;}
    return path;
}
- (BOOL)prefetchAudio:(NSString *)member protecting:(NSString *)current error:(NSError **)error {
    return [self prefetchAudio:member protecting:current retaining:nil error:error];
}
- (BOOL)prefetchAudio:(NSString *)member protecting:(NSString *)current retaining:(NSSet *)resources error:(NSError **)error {
    if(![self.audioMembers containsObject:member]||![self.audioMembers containsObject:current]||[member isEqual:current])return NO;
    // The compatibility path has a single active extraction. The scheduled
    // backend supplies explicit ownership because its extraction can be ahead
    // of the file currently being rendered.
    if(resources){if(![resources containsObject:current])return NO;}
    else if(![self.activeAudio isEqual:[self.cache stringByAppendingPathComponent:current]])return NO;
    NSMutableSet *keep=[NSMutableSet setWithObjects:current,member,nil];
    for(NSString *resource in resources){if(![resource isKindOfClass:[NSString class]]||![self.audioMembers containsObject:resource])return RBFail(error,@"Unknown protected audio resource");[keep addObject:resource];}
    if(keep.count>2)return RBFail(error,@"Both audio cache slots are still in use");
    [self loadAudioReceipts];
    if(![self pruneAudioKeeping:keep error:error])return NO;
    NSString *path=[self ensureAudio:member error:error];
    if(!path)return NO;
    self.prefetchedMember=member;return YES;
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
    return @{@"ok":@(self.chapterPaths.count>0&&matched==total&&failed==0),@"chapters":@(self.chapterPaths.count),@"timedChapters":@(self.timedChapterCount),@"untimedChapters":@(self.chapterPaths.count-self.timedChapterCount),@"cues":@(total),@"exactNormalizedTextMatches":@(raw),@"verifiedLogicalMatches":@(matched),@"typographyDifferences":@(typography),@"structureDifferences":@(structure),@"combinedDifferences":@(both),@"missing":@(missing),@"mismatched":@(mismatched),@"failedChapters":@(failed),@"seconds":@([NSProcessInfo processInfo].systemUptime-start),@"issues":issues,@"perChapter":chapters};
}
@end
