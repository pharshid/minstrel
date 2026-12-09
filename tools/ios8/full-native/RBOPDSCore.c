#include "RBOPDSCore.h"
#include <libxml/parser.h>
#include <libxml/uri.h>
#include <string.h>
#include <strings.h>
#include <ctype.h>
#include <errno.h>
#include <unistd.h>

bool RBOPDSBytesFit(uint64_t used,uint64_t incoming,uint64_t maximum) {
    return used<=maximum&&incoming<=maximum-used;
}
bool RBOPDSJSONWithinDepth(const void *data,size_t length) {
    if(!data||!length||length>RBOPDSFeedLimit)return false;
    const unsigned char *p=data;
    unsigned depth=0;bool quoted=false,escaped=false;
    for(size_t i=0;i<length;i++){
        unsigned char c=p[i];if(!c)return false;
        if(quoted){
            if(escaped)escaped=false;
            else if(c=='\\')escaped=true;
            else if(c=='"')quoted=false;
        }else if(c=='"')quoted=true;
        else if(c=='{'||c=='['){if(++depth>RBOPDSDepthLimit)return false;}
        else if(c=='}'||c==']'){if(!depth)return false;depth--;}
    }
    return !quoted&&!escaped&&!depth;
}
static bool XMLDepth(xmlNodePtr node,unsigned depth,unsigned *count) {
    for(;node;node=node->next){
        if(++*count>10000||depth>RBOPDSDepthLimit)return false;
        if(node->children&&!XMLDepth(node->children,depth+1,count))return false;
    }
    return true;
}
xmlDocPtr RBOPDSReadXML(const void *data,size_t length,const char *base) {
    if(!data||!length||length>RBOPDSFeedLimit)return NULL;
    const char *p=data;
    for(size_t i=0;i<length;i++){
        if(!p[i])return NULL;
        if(p[i]=='<'&&((length-i>=9&&!strncasecmp(p+i,"<!DOCTYPE",9))||
                       (length-i>=8&&!strncasecmp(p+i,"<!ENTITY",8))))return NULL;
    }
    xmlDocPtr doc=xmlReadMemory(data,(int)length,base,"UTF-8",
        XML_PARSE_NONET|XML_PARSE_NOBLANKS|XML_PARSE_NOERROR|XML_PARSE_NOWARNING);
    if(!doc)return NULL;
    xmlNodePtr root=xmlDocGetRootElement(doc);unsigned count=0;
    bool ok=root&&!doc->intSubset&&!doc->extSubset&&XMLDepth(root,1,&count);
    if(!ok){xmlFreeDoc(doc);return NULL;}
    return doc;
}
xmlDocPtr RBOPDSReadAtom(const void *data,size_t length,const char *base) {
    xmlDocPtr doc=RBOPDSReadXML(data,length,base);if(!doc)return NULL;
    xmlNodePtr root=xmlDocGetRootElement(doc);
    bool ok=root->ns&&xmlStrEqual(root->ns->href,BAD_CAST "http://www.w3.org/2005/Atom")&&
        (xmlStrEqual(root->name,BAD_CAST "feed")||xmlStrEqual(root->name,BAD_CAST "entry"));
    if(!ok){xmlFreeDoc(doc);return NULL;}
    return doc;
}
static bool URLCharacters(const char *text) {
    if(!text||strlen(text)>RBOPDSStringLimit)return false;
    for(const unsigned char *p=(const unsigned char *)text;*p;p++)
        if(*p<=32||*p==127||*p=='\\')return false;
    return true;
}
xmlChar *RBOPDSResolveURL(const char *base,const char *reference) {
    if(!URLCharacters(reference)||!reference[0]||(base&&!URLCharacters(base)))return NULL;
    xmlChar *absolute=xmlBuildURI(BAD_CAST reference,base?BAD_CAST base:NULL);
    if(!absolute||xmlStrlen(absolute)>RBOPDSStringLimit){xmlFree(absolute);return NULL;}
    xmlURIPtr uri=xmlParseURI((const char *)absolute);xmlFree(absolute);
    if(!uri)return NULL;
    bool ok=uri->scheme&&(!strcasecmp(uri->scheme,"https")||!strcasecmp(uri->scheme,"http"))&&
        uri->server&&uri->server[0]&&!uri->user&&uri->port>=0&&uri->port<=65535;
    if(!ok){xmlFreeURI(uri);return NULL;}
    xmlFree(uri->fragment);uri->fragment=NULL;
    xmlChar *result=xmlSaveUri(uri);xmlFreeURI(uri);
    if(result&&xmlStrlen(result)>RBOPDSStringLimit){xmlFree(result);return NULL;}
    return result;
}
bool RBOPDSRedirectAllowed(const char *from,const char *to,unsigned followed) {
    if(followed>=RBOPDSRedirectLimit)return false;
    xmlChar *a=RBOPDSResolveURL(NULL,from),*b=RBOPDSResolveURL(NULL,to);
    bool ok=a&&b&&!(strncasecmp((const char *)a,"https:",6)==0&&strncasecmp((const char *)b,"http:",5)==0);
    xmlFree(a);xmlFree(b);return ok;
}
RBOPDSKind RBOPDSKindForType(const char *type) {
    if(!type)return RBOPDSUnsupported;
    char value[96];size_t n=strcspn(type,";");
    while(n&&isspace((unsigned char)type[n-1]))n--;
    if(!n||n>=sizeof(value))return RBOPDSUnsupported;
    memcpy(value,type,n);value[n]=0;
    if(!strcasecmp(value,"application/atom+xml")||!strcasecmp(value,"application/opds+json")||
       !strcasecmp(value,"application/opds-publication+json"))return RBOPDSCatalog;
    if(!strcasecmp(value,"application/epub+zip"))return RBOPDSEPUB;
    if(!strcasecmp(value,"audio/mpeg")||!strcasecmp(value,"audio/mp3"))return RBOPDSMP3;
    if(!strcasecmp(value,"audio/mp4")||!strcasecmp(value,"audio/x-m4b")||!strcasecmp(value,"audio/x-m4a")||!strcasecmp(value,"audio/m4b"))return RBOPDSM4B;
    return RBOPDSUnsupported;
}
bool RBOPDSDirectRelation(const char *relation) {
    return relation&&(!strcmp(relation,"download")||!strcmp(relation,"acquisition")||
        !strcmp(relation,"http://opds-spec.org/acquisition")||
        !strcmp(relation,"http://opds-spec.org/acquisition/open-access"));
}
int RBOPDSPublish(const char *temporary,const char *destination) {
    if(link(temporary,destination)!=0)return errno;
    /* An interrupted cleanup can leave only a hidden completed temporary file. */
    unlink(temporary);return 0;
}
