#include "RBCatalogFields.h"
#include "RBPackageProperties.h"
#include <string.h>

static int meta(xmlNodePtr n) {
    return RBPackageChild(n, "metadata") && xmlStrEqual(n->name, BAD_CAST "meta");
}

static const xmlChar *RBFieldAttribute(xmlNodePtr n, const char *name) {
    for (xmlAttrPtr a = n->properties; a; a = a->next)
        if (!a->ns && xmlStrEqual(a->name, BAD_CAST name))
            return a->children && !a->children->next ? a->children->content : NULL;
    return NULL;
}

static int equals(const xmlChar *value, const char *literal) {
    return xmlStrEqual(value, BAD_CAST literal);
}

static int seriesValue(const xmlChar *value) {
    if (!value) return 0;
    const char *text = (const char *)value;
    text += strspn(text, " \t\r\n");
    if (xmlStrncmp(BAD_CAST text, BAD_CAST "series", 6)) return 0;
    text += 6;
    return text[strspn(text, " \t\r\n")] == 0;
}

void RBCatalogReadFields(xmlNodePtr metadata, RBCatalogFieldSink sink, void *context) {
    if (!sink || !RBPackageSection(metadata, "metadata")) return;
    const xmlChar *seriesIDs[32];
    size_t count = 0;
    for (xmlNodePtr n = metadata->children; n && count < 32; n = n->next) {
        if (!meta(n) || !equals(RBFieldAttribute(n, "property"), "collection-type")) continue;
        const xmlChar *ref = RBFieldAttribute(n, "refines");
        xmlChar *value = xmlNodeGetContent(n);
        if (ref && ref[0] == '#' && ref[1] && seriesValue(value)) seriesIDs[count++] = ref + 1;
        xmlFree(value);
    }
    for (xmlNodePtr n = metadata->children; n; n = n->next) {
        const char *field = NULL;
        if (RBPackageDCMetadata(n, "subject")) field = "tags";
        else if (RBPackageDCMetadata(n, "language")) field = "languages";
        else if (meta(n) && !RBFieldAttribute(n, "refines")) {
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
