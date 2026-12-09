#ifndef RB_PACKAGE_PROPERTIES_H
#define RB_PACKAGE_PROPERTIES_H

#include <libxml/tree.h>
#include <stdbool.h>
#include <string.h>

/* Accept legacy unqualified OPF only when its package is also unqualified. */
static inline bool RBPackageChild(xmlNodePtr node, const char *section) {
    xmlNodePtr root = xmlDocGetRootElement(node->doc);
    xmlNodePtr parent = node->parent;
    if (!parent || parent->parent != root || !xmlStrEqual(parent->name, BAD_CAST section))
        return false;
    const xmlChar *ns = root->ns ? root->ns->href : NULL;
    return xmlStrEqual(parent->ns ? parent->ns->href : NULL, ns)
        && xmlStrEqual(node->ns ? node->ns->href : NULL, ns);
}

static inline bool RBItemrefIsPrePaginated(xmlNodePtr itemref) {
    xmlChar *properties = xmlGetNoNsProp(itemref, BAD_CAST "properties");
    if (!properties) return false;

    const char *token = (const char *)properties;
    const char spaces[] = " \t\r\n";
    const char fixedLayout[] = "rendition:layout-pre-paginated";
    bool found = false;
    while (*token) {
        token += strspn(token, spaces);
        size_t length = strcspn(token, spaces);
        if (length == sizeof(fixedLayout) - 1 && xmlStrncmp(BAD_CAST token, BAD_CAST fixedLayout, (int)length) == 0) {
            found = true;
            break;
        }
        token += length;
    }
    xmlFree(properties);
    return found;
}

#endif
