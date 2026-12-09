#include "RBCatalogFields.h"
#include <string.h>

static int named(xmlNodePtr n, const char *uri, const char *name) {
    return n->type == XML_ELEMENT_NODE && n->ns &&
        xmlStrEqual(n->ns->href, BAD_CAST uri) && xmlStrEqual(n->name, BAD_CAST name);
}

static const xmlChar *RBFieldAttribute(xmlNodePtr n, const char *name) {
    xmlAttrPtr a = xmlHasNsProp(n, BAD_CAST name, NULL);
    return a && a->children && !a->children->next ? a->children->content : NULL;
}

static int equals(const xmlChar *value, const char *literal) {
    return xmlStrEqual(value, BAD_CAST literal);
}

void RBCatalogReadFields(xmlNodePtr metadata, RBCatalogFieldSink sink, void *context) {
    const char *opf = "http://www.idpf.org/2007/opf";
    const char *dc = "http://purl.org/dc/elements/1.1/";
    const xmlChar *seriesIDs[32];
    size_t count = 0;
    for (xmlNodePtr n = metadata->children; n && count < 32; n = n->next) {
        if (!named(n, opf, "meta") || !equals(RBFieldAttribute(n, "property"), "collection-type")) continue;
        const xmlChar *ref = RBFieldAttribute(n, "refines");
        xmlChar *value = xmlNodeGetContent(n);
        if (ref && ref[0] == '#' && ref[1] && equals(value, "series")) seriesIDs[count++] = ref + 1;
        xmlFree(value);
    }
    for (xmlNodePtr n = metadata->children; n; n = n->next) {
        const char *field = NULL;
        if (named(n, dc, "subject")) field = "tags";
        else if (named(n, dc, "language")) field = "languages";
        else if (named(n, opf, "meta") && !RBFieldAttribute(n, "refines")) {
            if (equals(RBFieldAttribute(n, "name"), "calibre:series")) {
                const xmlChar *value = RBFieldAttribute(n, "content");
                if (value) sink(context, "series", value);
            } else if (equals(RBFieldAttribute(n, "property"), "belongs-to-collection")) {
                for (size_t i = 0; i < count; i++)
                    if (xmlStrEqual(RBFieldAttribute(n, "id"), seriesIDs[i])) { field = "series"; break; }
            }
        }
        if (field) {
            xmlChar *value = xmlNodeGetContent(n);
            if (value) sink(context, field, value);
            xmlFree(value);
        }
    }
}
