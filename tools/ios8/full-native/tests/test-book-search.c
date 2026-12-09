#include "../RBBookSearch.h"
#include <assert.h>
#include <libxml/parser.h>
#include <stdlib.h>
#include <string.h>

#define DOC(x) "<html><body>" x "</body></html>"
typedef struct {
    const char *docs[5];
    size_t count, opened, checks, stop, hits;
    size_t chapter[100], offset[100], length[100];
    uint16_t lastText[128];
    size_t lastUnits;
} Fixture;

static FILE *openChapter(void *ctx, size_t i, size_t *size) {
    Fixture *f = ctx;
    assert(i == f->opened++ && i < f->count);
    if (!f->docs[i]) return NULL;
    FILE *stream = tmpfile();
    assert(stream);
    *size = strlen(f->docs[i]);
    assert(fwrite(f->docs[i],1,*size,stream) == *size);
    rewind(stream);
    return stream;
}
static int cancel(void *ctx) {
    Fixture *f = ctx;
    return ++f->checks == f->stop;
}
static void hit(void *ctx, size_t i, const uint16_t *text, size_t units, size_t pos, size_t len) {
    Fixture *f = ctx;
    assert(f->hits < 100 && pos+len <= units);
    f->chapter[f->hits] = i;
    f->offset[f->hits] = pos;
    f->length[f->hits++] = len;
    if (units <= 128) memcpy(f->lastText,text,units*sizeof(*text));
    f->lastUnits = units;
}
static RBSearchReport run(Fixture *f, const uint16_t *q, size_t n, RBSearchLimits l) {
    f->checks = f->hits = f->opened = 0;
    RBSearchSource s = {f,openChapter,cancel,hit};
    RBSearchReport r = RBSearchBook(s,f->count,q,n,l);
    assert(r.rows == f->hits && r.rows <= l.rows && r.bytes <= l.totalBytes);
    return r;
}
static int externalReads;
static xmlParserInputPtr external(const char *url, const char *id, xmlParserCtxtPtr ctx) {
    (void)url; (void)id; (void)ctx;
    externalReads++;
    return NULL;
}
static void extraction(void) {
    Fixture f = {.docs={"<html xmlns='http://www.w3.org/1999/xhtml'><head>ab</head>"
        "<body><p id='same'>A<b>b</b>   ab</p><p>😀<![CDATA[aB]]></p>"
        "a<img/>b<style>ab</style><table>ab</table>"
        "<svg xmlns='http://www.w3.org/2000/svg'>ab</svg></body></html>",
        DOC("éab")},.count=2};
    const uint16_t q[] = {32,'a','b',9};
    RBSearchReport r = run(&f,q,4,RBSearchDefaults);
    assert(r.status == RBSearchFinished && !r.skipped && r.examined == 2 && r.rows == 4);
    assert(r.excludedRegions == 4 && r.bytes == strlen(f.docs[0])+strlen(f.docs[1]));
    assert(f.offset[0]==0 && f.offset[1]==3 && f.offset[2]==8 && f.offset[3]==2);
    assert(f.chapter[0]==0 && f.chapter[2]==0 && f.chapter[3]==1);
    const uint16_t across[] = {'b',' ',0xd83d,0xde00,'a'};
    assert(run(&f,across,5,RBSearchDefaults).rows == 1 && f.offset[0]==4);
    const uint16_t barrier[] = {'a',' ','b'};
    assert(run(&f,barrier,3,RBSearchDefaults).rows == 0);
    const uint16_t accent[] = {'e',0x301};
    assert(run(&f,accent,2,RBSearchDefaults).rows == 1 && f.length[0]==2);
}
static void failures(void) {
    Fixture f = {.docs={DOC("X") "<oops",NULL,
        "<!DOCTYPE html SYSTEM 'file:///unread'><html><body>X</body></html>",
        "<!DOCTYPE html [<!ENTITY x SYSTEM 'https://invalid.test/x'>]>"
        "<html><body>&x;</body></html>", DOC("X")},.count=5};
    xmlExternalEntityLoader old = xmlGetExternalEntityLoader();
    xmlSetExternalEntityLoader(external);
    const uint16_t x = 'x';
    RBSearchReport r = run(&f,&x,1,RBSearchDefaults);
    xmlSetExternalEntityLoader(old);
    assert(!externalReads && r.skipped==4 && r.examined==5 && r.rows==1 && f.chapter[0]==4);
    assert(r.bytes==strlen(f.docs[0])+strlen(f.docs[2])+strlen(f.docs[3])+strlen(f.docs[4]));
    RBSearchLimits l = RBSearchDefaults;
    l.totalBytes = r.bytes-1;
    r = run(&f,&x,1,l);
    assert(r.status==RBSearchByteLimit && r.rows==0 && r.examined==4 && r.skipped==4);
}
static void limits(void) {
    Fixture f = {.docs={DOC("<p>xx😀</p>"),DOC("x")},.count=2};
    RBSearchLimits l = RBSearchDefaults;
    const uint16_t x = 'x';
    l.chapterBytes = strlen(f.docs[0]);
    l.totalBytes = l.chapterBytes+strlen(f.docs[1]);
    l.depth = 3; l.textUnits = 4; l.chapters = 2; l.rows = 4;
    RBSearchReport r = run(&f,&x,1,l);
    assert(r.status==RBSearchFinished && r.rows==3 && !r.skipped && r.bytes==l.totalBytes);
    l.chapterBytes--;
    r = run(&f,&x,1,l);
    assert(r.rows==1 && r.skipped==1 && r.bytes==strlen(f.docs[1]));
    l.chapterBytes++;
    l.depth--;
    r = run(&f,&x,1,l);
    assert(r.rows==1 && r.skipped==1);
    l.depth++;
    l.textUnits--;
    r = run(&f,&x,1,l);
    assert(r.rows==1 && r.skipped==1);
    l.textUnits++;
    l.chapters--;
    r = run(&f,&x,1,l);
    assert(r.status==RBSearchChapterLimit && r.rows==2 && r.examined==1);
    f.docs[0]=DOC("aaaaa");
    const uint16_t aa[] = {'a','a'};
    r = run(&f,aa,2,RBSearchDefaults);
    assert(r.rows==2 && f.offset[1]==2);
}
static void normalizedText(void) {
    char doc[2048];
    char id[513];
    memset(id,'k',sizeof(id)-1);
    id[sizeof(id)-1] = 0;
    snprintf(doc,sizeof(doc),"<html><body>  <p id='%s'>a&#160; b</p>"
             "<h6> c&amp;d</h6><img/><span>😀</span>  </body></html>",id);
    Fixture f = {.docs={doc},.count=1};
    const uint16_t q = 'c';
    const uint16_t expected[] = {'a',' ','b',' ','c','&','d',0,0xd83d,0xde00};
    RBSearchReport r = run(&f,&q,1,RBSearchDefaults);
    assert(r.status==RBSearchFinished && r.rows==1 && f.offset[0]==4);
    assert(f.lastUnits==sizeof(expected)/sizeof(*expected));
    assert(!memcmp(expected,f.lastText,sizeof(expected)));
    f.docs[0]=DOC("<body/>") "<malformed";
    r = run(&f,&q,1,RBSearchDefaults);
    assert(r.skipped==1 && r.rows==0);
}
static void longChapter(void) {
    size_t n = 40000;
    char *doc = malloc(n+100);
    assert(doc);
    strcpy(doc,"<html><body>");
    size_t prefix = strlen(doc);
    memset(doc+prefix,'x',n);
    strcpy(doc+prefix+n,"</body></html>");
    Fixture f = {.docs={doc},.count=1,.stop=3};
    const uint16_t x = 'x';
    RBSearchReport r = run(&f,&x,1,RBSearchDefaults);
    assert(r.status==RBSearchCancelled && r.bytes==16384 && !r.rows && !r.examined);
    f.stop=0;
    r = run(&f,&x,1,RBSearchDefaults);
    assert(r.status==RBSearchRowLimit && r.rows==100 && f.offset[99]==99);
    uint16_t q[129];
    for (size_t i=0;i<129;i++) q[i]='x';
    assert(run(&f,q,128,RBSearchDefaults).rows==100);
    assert(run(&f,q,129,RBSearchDefaults).status==RBSearchInvalid && !f.opened);
    q[0]=0xd800;
    assert(run(&f,q,1,RBSearchDefaults).status==RBSearchInvalid);
    q[0]=32;
    assert(run(&f,q,1,RBSearchDefaults).status==RBSearchInvalid);
    f.stop=6;
    q[0]='z';
    r = run(&f,q,1,RBSearchDefaults);
    assert(r.status==RBSearchCancelled && r.bytes==strlen(doc) && !r.rows);
    free(doc);
}
int main(void) {
    extraction(); failures(); limits(); normalizedText(); longChapter();
    puts("book search tests passed");
    return 0;
}
