#ifndef RB_CATALOG_FIELDS_H
#define RB_CATALOG_FIELDS_H
#include <libxml/tree.h>

// Values are borrowed UTF-8 strings valid during the callback.
typedef void (*RBCatalogFieldSink)(void *, const char *, const xmlChar *);
void RBCatalogReadFields(xmlNodePtr metadata, RBCatalogFieldSink sink, void *context);
#endif
