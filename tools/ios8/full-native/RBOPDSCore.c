#include "RBOPDSCore.h"
#include <libxml/parser.h>
#include <libxml/uri.h>
#include <string.h>
#include <strings.h>
#include <ctype.h>
#include <errno.h>
#include <unistd.h>
#include <fcntl.h>
#include <limits.h>
#include <sys/stat.h>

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
static int ParentDirectory(const char *path) {
    if(!path||!*path){errno=EINVAL;return -1;}
    size_t length=strlen(path),slash=0;bool found=false;
    if(length>=PATH_MAX){errno=ENAMETOOLONG;return -1;}
    char parent[PATH_MAX];
    for(size_t i=0;i<length;i++)if(path[i]=='/'){slash=i;found=true;}
    if(!found){parent[0]='.';parent[1]=0;}
    else{size_t count=slash?slash:1;memcpy(parent,path,count);parent[count]=0;}
    return open(parent,O_RDONLY|O_DIRECTORY|O_NOFOLLOW);
}
static int RollbackPublished(const char *destination,const struct stat *owned,int directory,int reason) {
    struct stat status;
    if(lstat(destination,&status)==0){
        if(status.st_dev!=owned->st_dev||status.st_ino!=owned->st_ino)return EBUSY;
        if(unlink(destination)!=0)return errno;
        if(fsync(directory)!=0)return errno;
    }else if(errno!=ENOENT)return errno;
    return reason;
}
int RBOPDSPublishChecked(const char *temporary,const char *destination,RBOPDSPublishCommit commit,void *context) {
    struct stat owned;
    if(!temporary||!destination){return EINVAL;}
    if(lstat(temporary,&owned)!=0)return errno;
    if(!S_ISREG(owned.st_mode))return EINVAL;
    int sourceDirectory=ParentDirectory(temporary);if(sourceDirectory<0)return errno;
    int destinationDirectory=ParentDirectory(destination);
    if(destinationDirectory<0){int result=errno;close(sourceDirectory);return result;}
    int result=0;
    if(link(temporary,destination)!=0)result=errno;
    else{
        if(fsync(destinationDirectory)!=0)result=errno;
        else if(unlink(temporary)!=0)result=errno;
        else if(fsync(sourceDirectory)!=0)result=errno;
        else if(commit&&!commit(context))result=ECANCELED;
        if(result)result=RollbackPublished(destination,&owned,destinationDirectory,result);
    }
    close(sourceDirectory);close(destinationDirectory);return result;
}
int RBOPDSPublish(const char *temporary,const char *destination) {
    return RBOPDSPublishChecked(temporary,destination,NULL,NULL);
}
