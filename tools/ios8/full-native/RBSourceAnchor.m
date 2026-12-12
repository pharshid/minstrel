#import "RBSourceAnchor.h"
#import "RBTextAudit.h"
#import "RBPackageInspection.h"
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>

enum { RBAnchorFileLimit = 1024*1024, RBAnchorTextLimit = 512*1024, RBAnchorNodeLimit = 50000 };

// Read from the active publication's leased cache. Never resolve a supplied
// absolute path, parent component or symlink as a chapter.
static NSData *RBAnchorRead(NSString *root, NSString *chapter) {
    if (!root.isAbsolutePath || !chapter.length || chapter.length > 4096 ||
        [chapter rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"\\:\0"]].location != NSNotFound)
        return nil;
    NSString *path = root;
    struct stat s;
    NSArray *parts = [chapter componentsSeparatedByString:@"/"];
    if (parts.count > 128 || lstat(path.fileSystemRepresentation,&s) || !S_ISDIR(s.st_mode)) return nil;
    for (NSUInteger i = 0; i < parts.count; ++i) {
        NSString *part = parts[i];
        if (!part.length || [part isEqual:@"."] || [part isEqual:@".."]) return nil;
        path = [path stringByAppendingPathComponent:part];
        if (lstat(path.fileSystemRepresentation,&s) ||
            (i+1 == parts.count ? !S_ISREG(s.st_mode) : !S_ISDIR(s.st_mode))) return nil;
    }
    int fd = open(path.fileSystemRepresentation,O_RDONLY | O_NOFOLLOW);
    if (fd < 0) return nil;
    NSMutableData *data = nil;
    struct stat opened;
    if (!fstat(fd,&opened) && opened.st_ino == s.st_ino && opened.st_dev == s.st_dev &&
        S_ISREG(opened.st_mode) && opened.st_size > 0 && opened.st_size <= RBAnchorFileLimit) {
        data = [NSMutableData dataWithLength:(NSUInteger)opened.st_size];
        size_t used = 0;
        while (used < data.length) {
            ssize_t n = read(fd,(uint8_t *)data.mutableBytes+used,data.length-used);
            if (n <= 0) { data = nil; break; }
            used += (size_t)n;
        }
        if (fstat(fd,&s) || s.st_size != opened.st_size ||
            s.st_mtimespec.tv_sec != opened.st_mtimespec.tv_sec ||
            s.st_mtimespec.tv_nsec != opened.st_mtimespec.tv_nsec) data = nil;
    }
    close(fd);
    return data;
}

static BOOL RBAnchorIs(xmlNodePtr node, const char *name) {
    return node && node->type == XML_ELEMENT_NODE && xmlStrEqual(node->name,BAD_CAST name);
}

typedef struct {
    NSUInteger count, matched;
    xmlNodePtr best;
    NSRange range;
} RBAnchorScope;

// Multiple nested markers may cover one rendered unit. They must be an
// ancestor chain in the source. Never choose between disjoint siblings.
static BOOL RBAnchorSelect(xmlNodePtr n, NSDictionary *ranges, NSUInteger at,
                           NSUInteger length, NSUInteger depth, NSMutableSet *ids,
                           RBAnchorScope *scope) {
    if (depth > 128 || ++scope->count > RBAnchorNodeLimit) return NO;
    if (n->type != XML_ELEMENT_NODE) return n->type != XML_ENTITY_REF_NODE;
    NSString *name = RBPackageAttribute(n,"id");
    if (name.length) {
        if (name.length > 4096 || [ids containsObject:name]) return NO;
        [ids addObject:name];
        NSValue *value = ranges[name];
        if (value) {
            if (![value isKindOfClass:NSValue.class] || strcmp(value.objCType,@encode(NSRange))) return NO;
            NSRange r = value.rangeValue;
            if (r.location > length || r.length > length-r.location) return NO;
            if (NSLocationInRange(at,r)) {
                if (scope->best) {
                    xmlNodePtr ancestor = n->parent;
                    while (ancestor && ancestor != scope->best) ancestor = ancestor->parent;
                    if (!ancestor || r.location < scope->range.location ||
                        NSMaxRange(r) > NSMaxRange(scope->range)) return NO;
                }
                scope->best = n;
                scope->range = r;
                scope->matched++;
            }
        }
    }
    for (xmlNodePtr child = n->children; child; child = child->next)
        if (!RBAnchorSelect(child,ranges,at,length,depth+1,ids,scope)) return NO;
    return YES;
}

typedef struct {
    xmlNodePtr node;
    NSUInteger start, length;
} RBAnchorSpan;

static BOOL RBAnchorAppend(xmlNodePtr n, NSMutableString *text, NSMutableData *spans) {
    if (n->type == XML_TEXT_NODE || n->type == XML_CDATA_SECTION_NODE) {
        NSString *raw = n->content ? [NSString stringWithUTF8String:(const char *)n->content] : @"";
        if (!raw || text.length + raw.length > RBAnchorTextLimit) return NO;
        RBAnchorSpan span = {n,text.length,raw.length};
        [spans appendBytes:&span length:sizeof(span)];
        [text appendString:raw];
    } else if (RBAnchorIs(n,"img")) {
        [text appendString:@"\ufffc"];
    } else if (RBAnchorIs(n,"br")) {
        [text appendString:@"\n"];
    } else if (n->type == XML_ELEMENT_NODE && !RBAnchorIs(n,"style") && !RBAnchorIs(n,"script")) {
        static NSSet *blocks;
        static dispatch_once_t once;
        dispatch_once(&once,^{
            blocks = [NSSet setWithArray:@[@"p",@"div",@"section",@"article",@"aside",@"blockquote",
                @"li",@"h1",@"h2",@"h3",@"h4",@"h5",@"h6",@"tr",@"td",@"th",@"caption",@"figure",@"figcaption"]];
        });
        BOOL block = [blocks containsObject:[NSString stringWithUTF8String:(const char *)n->name]];
        if (block) [text appendString:@"\n"];
        for (xmlNodePtr child = n->children; child; child = child->next)
            if (!RBAnchorAppend(child,text,spans)) return NO;
        if (block) [text appendString:@"\n"];
    }
    return text.length <= RBAnchorTextLimit;
}

// Reverse small-caps substitutions only when the renderer supplied their
// exact provenance. An interior offset in an expanded glyph is not guessed.
static NSString *RBAnchorVisible(NSAttributedString *text, NSRange range, NSUInteger at, NSUInteger *logicalAt) {
    NSMutableString *logical = [NSMutableString string];
    *logicalAt = NSNotFound;
    [text enumerateAttribute:@"RBSourceSmallCaps" inRange:range options:0 usingBlock:^(id marker,NSRange run,BOOL *stop) {
        NSString *visible = [text.string substringWithRange:run], *source = visible;
        if (marker) {
            source = [marker isKindOfClass:NSDictionary.class] ? marker[@"source"] : nil;
            if (![source isKindOfClass:NSString.class] || !source.length || source.length > RBAnchorTextLimit ||
                ![source.uppercaseString isEqual:visible]) {
                *logicalAt = NSNotFound; *stop = YES; return;
            }
        }
        if (NSLocationInRange(at,run)) {
            if (at != run.location && source.length != run.length) { *stop = YES; return; }
            *logicalAt = logical.length + at-run.location;
        }
        [logical appendString:source];
        if (logical.length > RBAnchorTextLimit) { *logicalAt = NSNotFound; *stop = YES; }
    }];
    return *logicalAt == NSNotFound ? nil : logical;
}

// Collapse Unicode whitespace, retaining the original coordinate for each
// surviving UTF-16 unit. Synthetic breaks and attachments are never anchors.
static NSString *RBAnchorNormalize(NSString *text, NSUInteger probe, NSUInteger *coordinate, NSMutableData *map) {
    NSUInteger length = text.length, used = 0;
    NSMutableData *buffer = [NSMutableData dataWithLength:length*sizeof(unichar)];
    unichar *chars = buffer.mutableBytes;
    [text getCharacters:chars range:NSMakeRange(0,length)];
    [map setLength:length*sizeof(uint32_t)];
    uint32_t *positions = map.mutableBytes;
    NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    BOOL gap = NO;
    for (NSUInteger i = 0; i < length; ++i) {
        unichar c = chars[i];
        if ([spaces characterIsMember:c]) { gap = used > 0; continue; }
        if (gap) {
            if (positions) positions[used] = UINT32_MAX;
            chars[used++] = ' ';
            gap = NO;
        }
        if (probe == i && c != 0xfffc && coordinate) *coordinate = used;
        if (positions) positions[used] = (uint32_t)i;
        chars[used++] = c;
    }
    return [NSString stringWithCharacters:chars length:used];
}

// NFC and NFD can represent the same cluster with different UTF-16 lengths.
// Require equality of the entire scope and of the exact prefix up to the
// requested cluster. Never search elsewhere for an occurrence of the quote.
static NSUInteger RBAnchorEquivalentIndex(NSString *visible, NSString *source, NSUInteger index) {
    if (index >= visible.length || [visible rangeOfComposedCharacterSequenceAtIndex:index].location != index)
        return NSNotFound;
    if ([visible isEqualToString:source]) return index;
    if (![visible.precomposedStringWithCanonicalMapping isEqualToString:source.precomposedStringWithCanonicalMapping])
        return NSNotFound;
    NSString *prefix = [[visible substringToIndex:index] precomposedStringWithCanonicalMapping];
    __block NSUInteger mapped = NSNotFound, length = 0;
    [source enumerateSubstringsInRange:NSMakeRange(0,source.length)
                               options:NSStringEnumerationByComposedCharacterSequences
                            usingBlock:^(NSString *cluster,NSRange r,NSRange enclosing,BOOL *stop) {
        if (length == prefix.length) { mapped = r.location; *stop = YES; }
        else length += cluster.precomposedStringWithCanonicalMapping.length;
    }];
    if (mapped == NSNotFound || ![[[source substringToIndex:mapped] precomposedStringWithCanonicalMapping] isEqual:prefix])
        return NSNotFound;
    return mapped;
}

static NSDictionary *RBAnchorAddress(xmlNodePtr root, RBAnchorSpan span, NSUInteger raw,
                                     NSString *chapter, NSString *fragment, NSUInteger offset) {
    NSMutableArray *path = [NSMutableArray array];
    for (xmlNodePtr n = span.node; n != root; n = n->parent) {
        if (!n || path.count >= 128) return nil;
        NSUInteger childIndex = 0;
        for (xmlNodePtr prev = n->prev; prev; prev = prev->prev) childIndex++;
        [path insertObject:@(childIndex) atIndex:0];
    }
    // Verify that the address round-trips through the original tree.
    xmlNodePtr node = root;
    for (NSNumber *childIndex in path) {
        node = node->children;
        for (NSUInteger i = 0; node && i < childIndex.unsignedIntegerValue; ++i) node = node->next;
        if (!node) return nil;
    }
    if (node != span.node || !node->content) return nil;
    NSString *text = [NSString stringWithUTF8String:(const char *)node->content];
    NSUInteger at = raw-span.start;
    if (at >= text.length || [text rangeOfComposedCharacterSequenceAtIndex:at].location != at) return nil;
    NSUInteger start = at > 32 ? [text rangeOfComposedCharacterSequenceAtIndex:at-32].location : 0;
    NSUInteger end = NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:MIN(text.length-1,at+47)]);
    NSUInteger after = NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:MIN(text.length-1,end+31)]);
    if (after-start > 256) return nil;
    return @{@"version":@1,@"chapter":chapter,@"fragment":fragment ?: @"",
        @"sourceNode":path.copy,@"sourceOffset":@(at),@"renderedOffset":@(offset),
        @"prefix":[text substringWithRange:NSMakeRange(start,at-start)],
        @"quote":[text substringWithRange:NSMakeRange(at,end-at)],
        @"suffix":[text substringWithRange:NSMakeRange(end,after-end)]};
}

static NSDictionary *RBAnchorMap(xmlDocPtr doc, NSString *chapter, NSDictionary *rendered, NSUInteger offset) {
    NSAttributedString *text = rendered[@"text"];
    NSDictionary *ranges = rendered[@"ranges"] ?: @{};
    if (![text isKindOfClass:NSAttributedString.class] || text.length > RBAnchorTextLimit ||
        offset >= text.length || ![ranges isKindOfClass:NSDictionary.class] || ranges.count > RBAnchorNodeLimit)
        return nil;
    xmlNodePtr root = xmlDocGetRootElement(doc), body = NULL;
    if (!RBAnchorIs(root,"html")) return nil;
    for (xmlNodePtr n = root->children; n; n = n->next) {
        if (!RBAnchorIs(n,"body")) continue;
        if (body) return nil;
        body = n;
    }
    RBAnchorScope scope = {0,0,NULL,NSMakeRange(0,text.length)};
    if (!body || !RBAnchorSelect(body,ranges,offset,text.length,0,[NSMutableSet set],&scope)) return nil;
    // A renderer marker covering this position must have a unique source ID.
    NSUInteger covering = 0;
    for (NSValue *value in ranges.allValues) {
        if (![value isKindOfClass:NSValue.class] || strcmp(value.objCType,@encode(NSRange))) return nil;
        NSRange range = value.rangeValue;
        if (range.location > text.length || range.length > text.length-range.location) return nil;
        if (NSLocationInRange(offset,range)) covering++;
    }
    if (scope.matched != covering) return nil;
    NSString *fragment = scope.best ? RBPackageAttribute(scope.best,"id") : @"";
    for (NSDictionary *issue in rendered[@"issues"])
        if ([issue[@"fragment"] isEqual:fragment]) return nil;
    NSMutableString *source = [NSMutableString string];
    NSMutableData *spans = [NSMutableData data], *map = [NSMutableData data];
    if (!RBAnchorAppend(scope.best ?: body,source,spans) || !source.length) return nil;
    NSUInteger logicalAt, coordinate = NSNotFound;
    NSString *visible = RBAnchorVisible(text,scope.range,offset,&logicalAt);
    if (!visible.length) return nil;
    NSString *v = RBAnchorNormalize(visible,logicalAt,&coordinate,nil);
    NSString *s = RBAnchorNormalize(source,NSNotFound,NULL,map);
    NSUInteger index = RBAnchorEquivalentIndex(v,s,coordinate);
    if (index >= s.length) return nil;
    NSUInteger raw = ((const uint32_t *)map.bytes)[index];
    const RBAnchorSpan *records = spans.bytes;
    for (NSUInteger i = 0; i < spans.length/sizeof(*records); ++i) {
        RBAnchorSpan span = records[i];
        if (raw >= span.start && raw-span.start < span.length)
            return RBAnchorAddress(root,span,raw,chapter,fragment,offset);
    }
    return nil;
}

static NSDictionary *RBAnchorFromData(NSData *data, NSString *chapter, NSDictionary *rendered, NSUInteger offset) {
    xmlDocPtr doc = RBReadPublicationXML(data);
    if (!doc) return nil;
    NSDictionary *result = RBAnchorMap(doc,chapter,rendered,offset);
    xmlFreeDoc(doc);
    return result;
}

NSDictionary *RBSourceAnchor(RBTextAudit *publication, NSString *chapter, NSDictionary *rendered, NSUInteger offset) {
    @autoreleasepool {
        if (![chapter isKindOfClass:NSString.class] || ![publication.chapterPaths containsObject:chapter]) return nil;
        NSData *bytes = RBAnchorRead(publication.cache,chapter);
        return bytes ? RBAnchorFromData(bytes,chapter,rendered,offset) : nil;
    }
}

static NSDictionary *RBAnchorFixture(NSString *body, NSString *text, NSDictionary *ranges, NSUInteger at) {
    NSString *xml = [NSString stringWithFormat:@"<html xmlns='http://www.w3.org/1999/xhtml'><head/><body>%@</body></html>",body];
    NSDictionary *rendered = @{@"text":[[NSAttributedString alloc] initWithString:text],@"ranges":ranges ?: @{}};
    return RBAnchorFromData([xml dataUsingEncoding:NSUTF8StringEncoding],@"fixture.xhtml",rendered,at);
}

NSDictionary *RBSourceAnchorValidation(void) {
    NSMutableDictionary *checks = [NSMutableDictionary dictionary];
    NSDictionary *ranges = @{@"a":[NSValue valueWithRange:NSMakeRange(0,4)],
                             @"b":[NSValue valueWithRange:NSMakeRange(5,4)]};
    NSString *body = @"<!--marker--><p id='a'>echo</p><p id='b'>echo</p>";
    NSDictionary *second = RBAnchorFixture(body,@"echo\necho",ranges,6);
    checks[@"duplicateQuoteById"] = @([second[@"fragment"] isEqual:@"b"] &&
        [second[@"sourceNode"] isEqual:@[@1,@2,@0]] && [second[@"sourceOffset"] isEqual:@1] &&
        [second[@"prefix"] isEqual:@"e"] && [second[@"quote"] isEqual:@"cho"]);
    NSDictionary *ambiguous = @{@"a":ranges[@"a"],@"b":ranges[@"a"]};
    checks[@"ambiguousRejected"] = @(!RBAnchorFixture(body,@"echo",ambiguous,0) &&
        !RBAnchorFixture(@"<p id='a'>echo</p><p id='a'>echo</p>",@"echo\necho",ranges,0));
    NSDictionary *nested = @{@"p":[NSValue valueWithRange:NSMakeRange(0,16)],
                             @"w":[NSValue valueWithRange:NSMakeRange(7,9)]};
    NSDictionary *word = RBAnchorFixture(@"<p id='p'>Before <em id='w'>two   words</em></p>",
                                         @"Before two words",nested,11);
    checks[@"nestedWhitespace"] = @([word[@"sourceOffset"] isEqual:@6] && [word[@"fragment"] isEqual:@"w"] &&
        [word[@"quote"] isEqual:@"words"]);
    NSDictionary *canonical = RBAnchorFixture(@"<p>Cafe\u0301 😀雪</p>",@"Café 😀雪",nil,7);
    checks[@"canonicalUTF16"] = @([canonical[@"sourceOffset"] isEqual:@8] && [canonical[@"quote"] isEqual:@"雪"] &&
        !RBAnchorFixture(@"<p>😀</p>",@"😀",nil,1));
    NSDictionary *inlineText = RBAnchorFixture(@"<p>See<img src='x'/>now<br/>next</p>",@"See\ufffcnow\nnext",nil,4);
    checks[@"inlineObjects"] = @([inlineText[@"sourceNode"] isEqual:@[@1,@0,@2]] &&
        !RBAnchorFixture(@"<p>See<img src='x'/>now</p>",@"See\ufffcnow",nil,3));
    checks[@"changedRejected"] = @(!RBAnchorFixture(@"<p>edited echo</p>",@"echo",nil,0) &&
        !RBAnchorFixture(@"<p>echo</p>",@"echo",nil,4) &&
        !RBAnchorFixture(@"<p>bad",@"bad",nil,0));
    NSMutableAttributedString *caps = [[NSMutableAttributedString alloc] initWithString:@"SMALL"];
    [caps addAttribute:@"RBSourceSmallCaps" value:@{@"source":@"small"} range:NSMakeRange(0,5)];
    NSData *fixture = [@"<html><body><p>small</p></body></html>" dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *mapped = RBAnchorFromData(fixture,@"fixture.xhtml",@{@"text":caps},1);
    [caps addAttribute:@"RBSourceSmallCaps" value:@{@"source":@"wrong"} range:NSMakeRange(0,5)];
    checks[@"smallCaps"] = @([mapped[@"quote"] isEqual:@"mall"] &&
        !RBAnchorFromData(fixture,@"fixture.xhtml",@{@"text":caps},1));
    checks[@"serializable"] = @(second && [NSJSONSerialization isValidJSONObject:second]);
    checks[@"containment"] = @(!RBAnchorRead(NSTemporaryDirectory(),@"../outside.xhtml") &&
        !RBAnchorRead(NSTemporaryDirectory(),@"/outside.xhtml"));
    return @{@"ok":@(![checks.allValues containsObject:@NO]),@"checks":checks};
}
