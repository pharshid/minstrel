#include "RBBookSearch.h"
#include <libxml/parser.h>
#include <libxml/xmlstring.h>
#include <stdlib.h>
#include <string.h>

const RBSearchLimits RBSearchDefaults = {512, 2<<20, 16<<20, 128, 256<<10, 100};

typedef struct {
    xmlParserCtxtPtr parser;
    uint16_t *text;
    size_t used, depth, hidden, excluded;
    RBSearchLimits limits;
    int body, sawBody, space, failed;
} Chapter;

static void reject(Chapter *c) {
    c->failed = 1;
    xmlStopParser(c->parser);
}

static void doctype(void *ctx, const xmlChar *name, const xmlChar *external,
                    const xmlChar *system) {
    (void)name; (void)external; (void)system;
    reject(ctx);
}

static int whitespace(unsigned u) {
    return (u >= 9 && u <= 13) || u == 32 || u == 0x85 || u == 0xa0 ||
           u == 0x1680 || (u >= 0x2000 && u <= 0x200a) || u == 0x2028 ||
           u == 0x2029 || u == 0x202f || u == 0x205f || u == 0x3000;
}

static void append(Chapter *c, uint16_t u) {
    if (c->used == c->limits.textUnits) reject(c);
    else c->text[c->used++] = u;
}

static void recordCharacters(void *ctx, const xmlChar *s, int length) {
    Chapter *c = ctx;
    if (!c->body || c->hidden) return;
    while (length && !c->failed) {
        int n = length;
        int u = xmlGetUTF8Char(s, &n);
        if (u < 0 || !n) { reject(c); return; }
        s += n;
        length -= n;
        if (whitespace(u)) { c->space = 1; continue; }
        if (c->space && c->used && c->text[c->used-1]) append(c, ' ');
        c->space = 0;
        if (u >= 0x10000) {
            u -= 0x10000;
            append(c, 0xd800 + (u >> 10));
            u = 0xdc00 + (u & 1023);
        }
        append(c, u);
    }
}

static int named(const xmlChar *name, const char *names) {
    size_t n = strlen((const char *)name);
    while (*names) {
        size_t len = strcspn(names, " ");
        if (n == len && !xmlStrncmp(name, BAD_CAST names, (int)len)) return 1;
        names += len;
        if (*names) names++;
    }
    return 0;
}
static const char blocks[] = "p div section article aside nav main header footer li ul ol dl dt dd h1 h2 h3 h4 h5 h6 br hr pre blockquote figure figcaption address";

static void start(void *ctx, const xmlChar *name, const xmlChar *prefix,
                  const xmlChar *uri, int ns, const xmlChar **namespaces,
                  int attrs, int defaults, const xmlChar **attributes) {
    Chapter *c = ctx;
    (void)prefix; (void)ns; (void)namespaces; (void)attrs; (void)defaults; (void)attributes;
    if (++c->depth > c->limits.depth) { reject(c); return; }
    int foreign = uri && !xmlStrEqual(uri, BAD_CAST "http://www.w3.org/1999/xhtml");
    if (c->depth == 1 && (foreign || !named(name,"html"))) { reject(c); return; }
    if (!foreign && c->depth == 2 && named(name,"body")) {
        if (c->sawBody) { reject(c); return; }
        c->body = c->sawBody = 1;
    }
    if (!c->body || c->hidden) return;
    if (foreign || named(name,"head script style img svg math table iframe object embed audio video canvas noscript template input select textarea button")) {
        c->hidden = c->depth;
        c->excluded++;
        if (c->used && c->text[c->used-1]) append(c, 0);
    } else if (named(name,blocks)) c->space = 1;
}

static void end(void *ctx, const xmlChar *name, const xmlChar *prefix, const xmlChar *uri) {
    Chapter *c = ctx;
    (void)prefix; (void)uri;
    if (c->body && !c->hidden && named(name,blocks)) c->space = 1;
    if (c->hidden == c->depth) c->hidden = 0;
    if (c->depth == 2) c->body = 0;
    c->depth--;
}

static int cancelled(RBSearchSource s) { return s.cancelled && s.cancelled(s.context); }
static unsigned fold(unsigned u) { return u >= 'A' && u <= 'Z' ? u + 32 : u; }

RBSearchReport RBSearchBook(RBSearchSource s, size_t chapters, const uint16_t *q,
                            size_t len, RBSearchLimits l) {
    RBSearchReport r = {RBSearchInvalid,0,0,0,0,0};
    if (!q || !s.open || !s.hit || l.textUnits > RBSearchDefaults.textUnits ||
        l.chapters > RBSearchDefaults.chapters || l.rows > RBSearchDefaults.rows ||
        l.chapterBytes > RBSearchDefaults.chapterBytes || l.totalBytes > RBSearchDefaults.totalBytes ||
        l.depth > RBSearchDefaults.depth) return r;
    while (len && whitespace(*q)) { q++; len--; }
    while (len && whitespace(q[len-1])) len--;
    if (!len || len > 128) return r;
    for (size_t i = 0; i < len; i++) {
        unsigned u = q[i];
        if (!u || (u >= 0xdc00 && u <= 0xdfff)) return r;
        if (u >= 0xd800 && u <= 0xdbff &&
            (++i == len || q[i] < 0xdc00 || q[i] > 0xdfff)) return r;
    }
    xmlSAXHandler sax = {0};
    sax.initialized = XML_SAX2_MAGIC;
    sax.internalSubset = doctype;
    sax.startElementNs = start;
    sax.endElementNs = end;
    sax.characters = sax.cdataBlock = recordCharacters;
    uint16_t *text = malloc((1+l.textUnits)*sizeof(*text));
    if (!text) { r.status = RBSearchNoMemory; return r; }
    r.status = RBSearchFinished;
    for (size_t i = 0; i < chapters; i++) {
        if (cancelled(s)) { r.status = RBSearchCancelled; break; }
        if (i == l.chapters) { r.status = RBSearchChapterLimit; break; }
        if (r.rows == l.rows) { r.status = RBSearchRowLimit; break; }
        if (r.bytes == l.totalBytes) { r.status = RBSearchByteLimit; break; }
        size_t size = 0;
        FILE *f = s.open(s.context,i,&size);
        if (!f || size > l.chapterBytes) {
            if (f) fclose(f);
            r.examined++; r.skipped++;
            continue;
        }
        if (size > l.totalBytes-r.bytes) { fclose(f); r.status = RBSearchByteLimit; break; }
        Chapter c = {.text=text,.limits=l};
        c.parser = xmlCreatePushParserCtxt(&sax,&c,NULL,0,NULL);
        if (!c.parser) { fclose(f); r.status = RBSearchNoMemory; break; }
        xmlCtxtUseOptions(c.parser, XML_PARSE_NONET);
        char chunk[16384];
        while (size && !c.failed) {
            if (cancelled(s)) { r.status = RBSearchCancelled; break; }
            size_t want = size < sizeof(chunk) ? size : sizeof(chunk);
            size_t n = fread(chunk,1,want,f);
            size -= n;
            r.bytes += n;
            if (n != want || xmlParseChunk(c.parser,chunk,(int)n,0)) c.failed = 1;
        }
        if (!c.failed && r.status == RBSearchFinished && xmlParseChunk(c.parser,NULL,0,1))
            c.failed = 1;
        xmlFreeParserCtxt(c.parser);
        fclose(f);
        if (r.status == RBSearchCancelled) break;
        r.examined++;
        if (c.failed || !c.sawBody) { r.skipped++; continue; }
        r.excludedRegions += c.excluded;
        size_t attempts = 0;
        for (size_t j = 0; j + len <= c.used;) {
            if (attempts++ % 128 == 0 && cancelled(s)) { r.status = RBSearchCancelled; break; }
            size_t k = 0;
            while (k < len && fold(text[j+k]) == fold(q[k])) k++;
            if (k != len) { j++; continue; }
            s.hit(s.context,i,text,c.used,j,len);
            j += len;
            r.rows++;
            if (cancelled(s)) { r.status = RBSearchCancelled; break; }
            if (r.rows == l.rows) { r.status = RBSearchRowLimit; break; }
        }
        if (r.status != RBSearchFinished) break;
    }
    free(text);
    return r;
}
