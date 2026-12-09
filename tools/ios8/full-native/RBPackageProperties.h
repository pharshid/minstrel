#ifndef RB_PACKAGE_PROPERTIES_H
#define RB_PACKAGE_PROPERTIES_H

#include <libxml/tree.h>
#include <stdbool.h>
#include <string.h>

static inline const xmlChar *RBPackageNamespace(xmlNodePtr node) {
    return node && node->ns ? node->ns->href : NULL;
}

/* Accept legacy unqualified OPF only when its package is also unqualified. */
static inline bool RBPackageRootIsValid(xmlNodePtr root) {
    return root && root->type == XML_ELEMENT_NODE
        && xmlStrEqual(root->name, BAD_CAST "package")
        && (!RBPackageNamespace(root)
            || xmlStrEqual(RBPackageNamespace(root), BAD_CAST "http://www.idpf.org/2007/opf"));
}

static inline bool RBPackageSection(xmlNodePtr node, const char *name) {
    if (!node || !node->doc || node->type != XML_ELEMENT_NODE) return false;
    xmlNodePtr root = xmlDocGetRootElement(node->doc);
    return RBPackageRootIsValid(root) && node->parent == root
        && xmlStrEqual(node->name, BAD_CAST name)
        && xmlStrEqual(RBPackageNamespace(node), RBPackageNamespace(root));
}

static inline bool RBPackageChild(xmlNodePtr node, const char *section) {
    return node && node->type == XML_ELEMENT_NODE
        && RBPackageSection(node->parent, section)
        && xmlStrEqual(RBPackageNamespace(node), RBPackageNamespace(node->parent));
}

static inline bool RBPackageDCMetadata(xmlNodePtr node, const char *name) {
    return node && node->type == XML_ELEMENT_NODE
        && xmlStrEqual(node->name, BAD_CAST name)
        && RBPackageSection(node->parent, "metadata")
        && (xmlStrEqual(RBPackageNamespace(node), BAD_CAST "http://purl.org/dc/elements/1.1/")
            || (!RBPackageNamespace(node) && !RBPackageNamespace(node->parent)));
}

static inline bool RBContainerRootfile(xmlNodePtr node) {
    if (!node || !node->doc || node->type != XML_ELEMENT_NODE) return false;
    xmlNodePtr root = xmlDocGetRootElement(node->doc);
    xmlNodePtr parent = node->parent;
    if (!root || !parent || parent->parent != root) return false;
    const xmlChar *ns = RBPackageNamespace(root);
    return xmlStrEqual(root->name, BAD_CAST "container")
        && (!ns || xmlStrEqual(ns, BAD_CAST "urn:oasis:names:tc:opendocument:xmlns:container"))
        && xmlStrEqual(parent->name, BAD_CAST "rootfiles")
        && xmlStrEqual(node->name, BAD_CAST "rootfile")
        && xmlStrEqual(RBPackageNamespace(parent), ns)
        && xmlStrEqual(RBPackageNamespace(node), ns);
}

static inline bool RBItemrefIsPrePaginated(xmlNodePtr itemref) {
    if (!itemref) return false;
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
