#ifndef RB_SMIL_TREE_H
#define RB_SMIL_TREE_H
// Document-order traversal of the audio+text EPUB media-overlay subset.
// No external resolution, audio extraction, UI, or Objective-C dependency.
// A par whose clip times are malformed, empty or backwards counts toward the
// document total but is not visited: its text stays readable without audio.
// Structural and reference errors still reject the document.
#include <libxml/tree.h>
#include "RBSMILTiming.h"

typedef struct {
    xmlNodePtr par;
    const xmlChar *text;
    const xmlChar *audio;
    const xmlChar *role;
    double begin,end;
    bool hasEnd;
} RBSMILPar;

typedef bool (*RBSMILVisitor)(const RBSMILPar *,void *);

typedef enum {
    RBSMILOK=0,RBSMILInvalidDocument,RBSMILInvalidSequence,RBSMILUnsupportedPar,
    RBSMILInvalidReference,RBSMILLimit,RBSMILVisitorRejected
} RBSMILStatus;

static inline const char *RBSMILStatusText(RBSMILStatus status) {
    switch(status){
        case RBSMILOK:return "OK";
        case RBSMILInvalidDocument:return "Invalid SMIL root or body";
        case RBSMILInvalidSequence:return "Unsupported SMIL sequence structure";
        case RBSMILUnsupportedPar:return "Expected one text and one audio child; TTS and embedded media are not supported";
        case RBSMILInvalidReference:return "SMIL text or audio source is missing";
        case RBSMILLimit:return "SMIL depth or cue budget exceeded";
        case RBSMILVisitorRejected:return "SMIL reference rejected by publication";
    }
    return "Invalid SMIL";
}
static inline bool RBSMILIs(xmlNodePtr node,const char *name) {
    return node&&node->type==XML_ELEMENT_NODE&&node->ns&&
        xmlStrEqual(node->ns->href,(const xmlChar *)"http://www.w3.org/ns/SMIL")&&
        xmlStrEqual(node->name,(const xmlChar *)name);
}
static inline bool RBSMILOnlyTextOrComment(xmlNodePtr node) {
    if(node->type==XML_COMMENT_NODE||node->type==XML_PI_NODE)return true;
    if(node->type!=XML_TEXT_NODE&&node->type!=XML_CDATA_SECTION_NODE)return false;
    for(const xmlChar *s=node->content;s&&*s;s++)if(!RBSMILSpace(*s))return false;
    return true;
}
static inline bool RBSMILLeaf(xmlNodePtr node) {
    for(xmlNodePtr n=node->children;n;n=n->next)if(!RBSMILOnlyTextOrComment(n))return false;
    return true;
}
static inline bool RBSMILClockAttribute(const xmlChar *value,double *seconds) {
    return value&&RBSMILParseClock((const char *)value,(size_t)xmlStrlen(value),seconds);
}
static inline RBSMILStatus RBSMILVisitPar(xmlNodePtr par,RBSMILVisitor visit,void *context) {
    xmlNodePtr text=NULL,audio=NULL;
    for(xmlNodePtr n=par->children;n;n=n->next){
        if(RBSMILIs(n,"text")&&!text&&RBSMILLeaf(n))text=n;
        else if(RBSMILIs(n,"audio")&&!audio&&RBSMILLeaf(n))audio=n;
        else if(!RBSMILOnlyTextOrComment(n))return RBSMILUnsupportedPar;
    }
    if(!text||!audio)return RBSMILUnsupportedPar;
    xmlChar *t=xmlGetNoNsProp(text,(const xmlChar *)"src"),*a=xmlGetNoNsProp(audio,(const xmlChar *)"src");
    xmlChar *b=xmlGetNoNsProp(audio,(const xmlChar *)"clipBegin"),*e=xmlGetNoNsProp(audio,(const xmlChar *)"clipEnd");
    xmlChar *role=xmlGetNsProp(par,(const xmlChar *)"type",(const xmlChar *)"http://www.idpf.org/2007/ops");
    RBSMILPar item={par,t,a,role,0,0,e!=NULL};
    RBSMILStatus status=RBSMILOK;
    if(!t||!*t||!a||!*a)status=RBSMILInvalidReference;
    else if((b&&!RBSMILClockAttribute(b,&item.begin))||
            (e&&(!RBSMILClockAttribute(e,&item.end)||item.end<=item.begin))){} // Unusable clip.
    else if(!visit(&item,context))status=RBSMILVisitorRejected;
    if(t)xmlFree(t);
    if(a)xmlFree(a);
    if(b)xmlFree(b);
    if(e)xmlFree(e);
    if(role)xmlFree(role);
    return status;
}
static inline RBSMILStatus RBSMILVisitSequence(xmlNodePtr container,unsigned depth,
        size_t *count,size_t limit,RBSMILVisitor visit,void *context) {
    if(depth>64)return RBSMILLimit;
    for(xmlNodePtr n=container->children;n;n=n->next){
        RBSMILStatus status=RBSMILOK;
        if(RBSMILIs(n,"seq"))status=RBSMILVisitSequence(n,depth+1,count,limit,visit,context);
        else if(RBSMILIs(n,"par")){
            if(*count>=limit)return RBSMILLimit;
            ++*count;status=RBSMILVisitPar(n,visit,context);
        }else if(!RBSMILOnlyTextOrComment(n))return RBSMILInvalidSequence;
        if(status!=RBSMILOK)return status;
    }
    return RBSMILOK;
}
static inline RBSMILStatus RBSMILVisitDocument(xmlDocPtr doc,size_t limit,RBSMILVisitor visit,void *context,size_t *count) {
    if(count)*count=0;
    if(!doc||!visit||!limit||doc->intSubset||doc->extSubset)return RBSMILInvalidDocument;
    xmlNodePtr root=xmlDocGetRootElement(doc),body=NULL;bool head=false;
    if(!RBSMILIs(root,"smil"))return RBSMILInvalidDocument;
    for(xmlNodePtr n=root->children;n;n=n->next){
        if(RBSMILIs(n,"head")&&!head&&!body)head=true;
        else if(RBSMILIs(n,"body")&&!body)body=n;
        else if(!RBSMILOnlyTextOrComment(n))return RBSMILInvalidDocument;
    }
    if(!body)return RBSMILInvalidDocument;
    size_t visited=0;RBSMILStatus status=RBSMILVisitSequence(body,0,&visited,limit,visit,context);
    if(count)*count=visited;
    return status==RBSMILOK&&!visited?RBSMILInvalidSequence:status;
}
#endif
