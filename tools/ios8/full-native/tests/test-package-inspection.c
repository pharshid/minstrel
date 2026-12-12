#include "../RBPackageInspection.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

#define ROOT "<container xmlns='urn:oasis:names:tc:opendocument:xmlns:container' xmlns:x='urn:other'><rootfiles>"
#define PATH(p) "<rootfile media-type='application/oebps-package+xml' full-path='" p "'/>"
#define END "</rootfiles></container>"
#define OPF "<package xmlns='http://www.idpf.org/2007/opf' xmlns:x='urn:other' version='3.0'>"
#define HEAD OPF "<metadata/><manifest>"
#define CHAPTER "<item id='c' href='a.xhtml' media-type='application/xhtml+xml'/>"
#define TIMED "<item id='c' href='a.xhtml' media-type='application/xhtml+xml' media-overlay='o'/>"
#define REF "<itemref idref='c'/>"
#define TAIL "</manifest><spine>" REF "</spine></package>"
#define VALID HEAD CHAPTER TAIL

static xmlDocPtr parse(const char *text) {
    return RBParsePackageXML(text,strlen(text));
}

static void expect(RBPackageInspection result,RBPackageStatus status) {
    if(result.status!=status)
        fprintf(stderr,"expected %d, got %d: %s\n",(int)status,(int)result.status,
                result.reason?result.reason:"supported");
    assert(result.status==status);
    if(status==RBPackageSupported)assert(!result.reason);
    else assert(result.reason&&*result.reason);
}

static void container(const char *source,RBPackageStatus status,const char *path) {
    xmlDocPtr doc=parse(source);
    xmlChar *first=NULL;
    expect(RBInspectContainerDocument(doc,&first),status);
    assert(path?(first&&!strcmp((const char *)first,path)):!first);
    xmlFree(first);
    expect(RBInspectContainerDocument(doc,NULL),status);
    xmlFreeDoc(doc);
}

static void package(const char *source,RBPackageStatus status) {
    xmlDocPtr doc=parse(source);
    expect(RBInspectPackageDocument(doc,false),status);
    xmlFreeDoc(doc);
}

static RBPackageInspection checkMissing(xmlNodePtr item,void *context) {
    ++*(int *)context;
    xmlChar *href=xmlGetNoNsProp(item,BAD_CAST "href");
    bool missing=xmlStrEqual(href,BAD_CAST "missing.smil");
    xmlFree(href);
    return missing?RBPackageResult(RBPackageCorrupt,"Missing resource."):
        RBPackageResult(RBPackageSupported,NULL);
}

static void checkLimits(void) {
    assert(!RBParsePackageXML(NULL,10));
    assert(!RBParsePackageXML("",0));
    assert(!RBParsePackageXML("",RBPackageXMLLimit+1));
    assert(!parse("<!DOCTYPE package><package version='3.0'/>"));
    assert(!parse("<broken>"));
    char *source=malloc(RBPackageXMLLimit);
    assert(source);
    size_t i=(size_t)sprintf(source,"%s",HEAD CHAPTER);
    for(int n=0;n<RBPackageItemLimit;n++)
        i+=(size_t)sprintf(source+i,"<item id='id%d' href='a%d.png' media-type='image/png'/>",n,n);
    assert(i+sizeof(TAIL)<RBPackageXMLLimit);
    strcpy(source+i,TAIL);
    package(source,RBPackageUnsupported);
    free(source);
}

int main(void) {
    checkLimits();
    container(ROOT PATH("Text/package.opf") END,RBPackageSupported,"Text/package.opf");
    container("<container><rootfiles>" PATH("legacy.opf") END,RBPackageSupported,"legacy.opf");
    container(ROOT "<rootfile media-type='other' full-path='skip.pdf'/>" PATH("book.opf") END,RBPackageSupported,"book.opf");
    container(ROOT PATH("en.opf") PATH("fr.opf") END,RBPackageNeedsInspection,"en.opf");
    container(ROOT PATH("en.opf") PATH("../bad.opf") END,RBPackageCorrupt,NULL);
    container(ROOT "<x:rootfile media-type='application/oebps-package+xml' full-path='fake.opf'/>" END,RBPackageCorrupt,NULL);
    container(ROOT "<rootfile x:media-type='application/oebps-package+xml' full-path='fake.opf'/>" END,RBPackageCorrupt,NULL);
    container(ROOT END,RBPackageCorrupt,NULL);
    container("<container>",RBPackageCorrupt,NULL);
    const char *invalid[]={"",".","..","/a.opf","a/../b.opf","./book.opf","a//b.opf","a/","a\\b","a:b","a\nb"};
    for(size_t i=0;i<sizeof(invalid)/sizeof(*invalid);i++)assert(!RBPackagePathIsValid(BAD_CAST invalid[i]));
    package(VALID,RBPackageSupported);
    package("<package version='2.0'><metadata/><manifest>" CHAPTER TAIL,RBPackageSupported);
    package("<package version='3.1'><metadata/><manifest>" CHAPTER TAIL,RBPackageSupported);
    package("<package version='4.0'><metadata/><manifest>" CHAPTER TAIL,RBPackageUnsupported);
    package("<package><metadata/><manifest>" CHAPTER TAIL,RBPackageCorrupt);
    package("<package version='3.'><metadata/><manifest>" CHAPTER TAIL,RBPackageCorrupt);
    package("<package version='2.not-a-number'><metadata/><manifest>" CHAPTER TAIL,RBPackageCorrupt);
    package("<package xmlns='urn:foreign' version='3.0'><metadata/><manifest>" CHAPTER TAIL,RBPackageCorrupt);
    package(OPF "<metadata/><metadata/><manifest>" CHAPTER TAIL,RBPackageCorrupt);
    package(OPF "<metadata/><manifest/><spine/></package>",RBPackageCorrupt);
    package(OPF "<metadata/><x:manifest>" CHAPTER "</x:manifest><spine>" REF "</spine></package>",RBPackageCorrupt);
    package(HEAD CHAPTER CHAPTER TAIL,RBPackageCorrupt);
    package(HEAD "<item x:id='c' href='a.xhtml' media-type='application/xhtml+xml'/>" TAIL,RBPackageCorrupt);
    package(HEAD "<item id='c' href='a.xhtml'/>" TAIL,RBPackageCorrupt);
    package(HEAD "<item id='c' media-type='application/xhtml+xml'/>" TAIL,RBPackageCorrupt);
    package(HEAD "<item id='c' href='a.svg' media-type='image/svg+xml'/>" TAIL,RBPackageUnsupported);
    package(HEAD CHAPTER "</manifest><spine><itemref idref='absent'/></spine></package>",RBPackageCorrupt);
    package(HEAD CHAPTER "</manifest><spine><itemref x:idref='c'/></spine></package>",RBPackageCorrupt);
    package(HEAD CHAPTER "</manifest><spine>" REF REF "</spine></package>",RBPackageUnsupported);
    package(HEAD TIMED TAIL,RBPackageCorrupt);
    package(HEAD TIMED "<item id='o' href='a.smil' media-type='application/smil+xml'/>" TAIL,RBPackageSupported);
    package(HEAD TIMED "<item id='o' href='a.mp3' media-type='audio/mpeg'/>" TAIL,RBPackageUnsupported);
    package(HEAD TIMED "<item id='o' href='a.smil' media-type='application/smil+xml'/>"
            "<item id='d' href='b.xhtml' media-type='application/xhtml+xml' media-overlay='o'/>"
            "</manifest><spine>" REF "<itemref idref='d'/></spine></package>",RBPackageUnsupported);
    package(OPF "<metadata><meta property='rendition:layout'> \n pre-paginated\t</meta></metadata><manifest>" CHAPTER TAIL,RBPackageUnsupported);
    package(OPF "<metadata><meta refines='#other' property='rendition:layout'>pre-paginated</meta></metadata><manifest>" CHAPTER TAIL,RBPackageSupported);
    package(OPF "<metadata><x:meta property='rendition:layout'>pre-paginated</x:meta></metadata><manifest>" CHAPTER TAIL,RBPackageSupported);
    package(HEAD CHAPTER "</manifest><spine><itemref idref='c' properties='side rendition:layout-pre-paginated more'/></spine></package>",RBPackageUnsupported);
    package(HEAD CHAPTER "</manifest><spine><itemref idref='c' properties='rendition:layout-pre-paginated-extra'/></spine></package>",RBPackageSupported);
    xmlDocPtr doc=parse(VALID);
    expect(RBInspectPackageDocument(doc,true),RBPackageUnsupported);
    xmlFreeDoc(doc);
    doc=parse(HEAD TIMED "<item id='o' href='missing.smil' media-type='application/smil+xml'/>" TAIL);
    int visits=0;
    expect(RBInspectPackageResources(doc,false,checkMissing,&visits),RBPackageCorrupt);
    assert(visits==2);
    xmlFreeDoc(doc);
    puts("EPUB package inspection checks passed.");
    return 0;
}
