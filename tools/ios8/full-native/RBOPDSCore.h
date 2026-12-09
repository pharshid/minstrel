#ifndef RB_OPDS_CORE_H
#define RB_OPDS_CORE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <libxml/tree.h>

enum { RBOPDSFeedLimit=256*1024, RBOPDSRowLimit=256, RBOPDSLinkLimit=32,
       RBOPDSDepthLimit=32, RBOPDSStringLimit=4096, RBOPDSRedirectLimit=5 };
#define RBOPDSDownloadLimit (2ULL*1024*1024*1024)
typedef enum { RBOPDSUnsupported=0, RBOPDSCatalog, RBOPDSEPUB, RBOPDSMP3, RBOPDSM4B } RBOPDSKind;
bool RBOPDSBytesFit(uint64_t used,uint64_t incoming,uint64_t maximum);
bool RBOPDSJSONWithinDepth(const void *data,size_t length);
xmlDocPtr RBOPDSReadXML(const void *data,size_t length,const char *base);
xmlDocPtr RBOPDSReadAtom(const void *data,size_t length,const char *base);
xmlChar *RBOPDSResolveURL(const char *base,const char *reference); /* xmlFree */
bool RBOPDSRedirectAllowed(const char *from,const char *to,unsigned followed);
RBOPDSKind RBOPDSKindForType(const char *type);
bool RBOPDSDirectRelation(const char *relation);
/* Atomic visibility without replacing an existing destination; same filesystem.
   Returns zero on success, otherwise errno. The caller has already fsynced temp. */
int RBOPDSPublish(const char *temporary,const char *destination);
#endif
