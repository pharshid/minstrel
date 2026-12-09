#define _POSIX_C_SOURCE 200809L
#include "../RBOPDSCore.h"
#include <assert.h>
#include <string.h>
#include <stdlib.h>
#include <stdio.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>

static void url(const char *base,const char *ref,const char *expected) {
    xmlChar *actual=RBOPDSResolveURL(base,ref);
    assert(expected?(actual&&!strcmp((const char *)actual,expected)):!actual);
    xmlFree(actual);
}
int main(void) {
    url("https://catalog.example/a/feed","../book.epub","https://catalog.example/book.epub");
    url("https://catalog.example/a/feed","/next?page=2#top","https://catalog.example/next?page=2");
    url(NULL,"https://catalog.example:8443/feed","https://catalog.example:8443/feed");
    url(NULL,"https://user:secret@catalog.example/feed",NULL);
    url(NULL,"file:///tmp/books",NULL);url(NULL,"https:///missing-host",NULL);
    url(NULL,"https://catalog.example:70000/feed",NULL);
    url(NULL,"https://catalog.example\\evil/feed",NULL);
    assert(RBOPDSRedirectAllowed("http://a.example","https://b.example/book",4));
    assert(!RBOPDSRedirectAllowed("https://a.example","http://b.example/book",0));
    assert(!RBOPDSRedirectAllowed("https://a.example","https://b.example/book",5));
    assert(!RBOPDSRedirectAllowed("https://a.example","https://user@b.example/book",0));
    assert(RBOPDSKindForType("application/atom+xml;profile=opds-catalog")==RBOPDSCatalog);
    assert(RBOPDSKindForType("application/epub+zip")==RBOPDSEPUB);
    assert(RBOPDSKindForType("audio/mp4")==RBOPDSM4B);
    assert(RBOPDSKindForType("text/html")==RBOPDSUnsupported);
    assert(RBOPDSDirectRelation("download"));
    assert(RBOPDSDirectRelation("http://opds-spec.org/acquisition/open-access"));
    assert(!RBOPDSDirectRelation("http://opds-spec.org/acquisition/buy"));
    assert(RBOPDSDownloadLimit==2147483648ULL);
    assert(RBOPDSBytesFit(2147483647ULL,1,RBOPDSDownloadLimit));
    assert(!RBOPDSBytesFit(2147483647ULL,2,RBOPDSDownloadLimit));
    assert(RBOPDSBytesFit(RBOPDSDownloadLimit-1,1,RBOPDSDownloadLimit));
    assert(!RBOPDSBytesFit(RBOPDSDownloadLimit-1,2,RBOPDSDownloadLimit));
    assert(!RBOPDSBytesFit(UINT64_MAX,2,RBOPDSDownloadLimit));
    const char *json="{\"title\":\"literal [{ and escaped \\\" quote\",\"navigation\":[]}";
    assert(RBOPDSJSONWithinDepth(json,strlen(json)));
    char deep[100];memset(deep,'[',33);memset(deep+33,']',33);
    assert(!RBOPDSJSONWithinDepth(deep,66));
    assert(!RBOPDSJSONWithinDepth("{",1));
    const char *atom="<feed xmlns='http://www.w3.org/2005/Atom' xml:base='https://catalog.example/root/'><title>Catalog</title><entry xml:base='books/'><title>Book</title><link href='../book.epub'/></entry></feed>";
    xmlDocPtr doc=RBOPDSReadAtom(atom,strlen(atom),"https://catalog.example/feed");
    assert(doc);
    xmlNodePtr entry=xmlDocGetRootElement(doc)->children->next;
    xmlNodePtr link=entry->children->next;
    xmlChar *base=xmlNodeGetBase(doc,link),*href=xmlGetProp(link,BAD_CAST "href");
    url((const char *)base,(const char *)href,"https://catalog.example/root/book.epub");
    xmlFree(base);xmlFree(href);xmlFreeDoc(doc);
    const char *dtd="<!DOCTYPE feed [<!ENTITY title 'Book'>]><feed xmlns='http://www.w3.org/2005/Atom'><title>&title;</title></feed>";
    assert(!RBOPDSReadAtom(dtd,strlen(dtd),"https://catalog.example"));
    const char *foreign="<feed xmlns='https://other.example'><title>Other</title></feed>";
    assert(!RBOPDSReadAtom(foreign,strlen(foreign),"https://catalog.example"));
    char nested[1024]="<feed xmlns='http://www.w3.org/2005/Atom'>";
    for(int i=0;i<33;i++)strcat(nested,"<x>");
    for(int i=0;i<33;i++)strcat(nested,"</x>");
    strcat(nested,"</feed>");
    assert(!RBOPDSReadAtom(nested,strlen(nested),"https://catalog.example"));
    assert(!RBOPDSReadAtom(atom,RBOPDSFeedLimit+1,"https://catalog.example"));
    char directory[]="/tmp/minstrel-opds-core.XXXXXX";assert(mkdtemp(directory));
    char temporary[128],destination[128];snprintf(temporary,sizeof(temporary),"%s/part",directory);
    snprintf(destination,sizeof(destination),"%s/book.epub",directory);
    int fd=open(temporary,O_WRONLY|O_CREAT|O_EXCL,0600);assert(fd>=0);
    assert(write(fd,"complete",8)==8);assert(fsync(fd)==0);close(fd);
    assert(RBOPDSPublish(temporary,destination)==0&&access(temporary,F_OK)!=0);
    fd=open(temporary,O_WRONLY|O_CREAT|O_EXCL,0600);assert(fd>=0);
    assert(write(fd,"replacement",11)==11);close(fd);
    assert(RBOPDSPublish(temporary,destination)==EEXIST);
    fd=open(destination,O_RDONLY);char data[9]={0};assert(read(fd,data,8)==8);close(fd);
    assert(!strcmp(data,"complete"));unlink(temporary);unlink(destination);rmdir(directory);
    puts("OPDS URL, feed bounds, format, redirects and atomic publication checks passed");
    return 0;
}
