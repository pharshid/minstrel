#ifndef RB_PACKAGE_INSPECTION_H
#define RB_PACKAGE_INSPECTION_H

#include "RBPackageProperties.h"
#include <libxml/hash.h>
#include <libxml/parser.h>

/* This checks header compatibility, never the contents of every chapter.
 * An inconclusive result must not be presented as a verified import. */
typedef enum {
    RBPackageSupported, RBPackageUnsupported, RBPackageCorrupt, RBPackageNeedsInspection
} RBPackageStatus;
typedef struct { RBPackageStatus status; const char *reason; } RBPackageInspection;
enum { RBPackageXMLLimit = 4 * 1024 * 1024, RBPackageItemLimit = 20000 };

static inline RBPackageInspection RBPackageResult(RBPackageStatus status, const char *reason) {
    RBPackageInspection r = {status, reason};
    return r;
}

static inline xmlDocPtr RBParsePackageXML(const void *bytes, size_t length) {
    if (!bytes || !length || length > RBPackageXMLLimit) return NULL;
    xmlDocPtr doc = xmlReadMemory(bytes, (int)length, NULL, NULL,
        XML_PARSE_NONET | XML_PARSE_NOERROR | XML_PARSE_NOWARNING | XML_PARSE_NOBLANKS);
    if (doc && (doc->intSubset || doc->extSubset || !xmlDocGetRootElement(doc))) {
        xmlFreeDoc(doc);
        return NULL;
    }
    return doc;
}

// Distinguish standard font obfuscation from unknown protection schemes.
// This is diagnostic only. It never authorizes decrypting a resource.
static inline bool RBPackageOnlyObfuscatedFonts(xmlDocPtr doc) {
    xmlNodePtr root = doc ? xmlDocGetRootElement(doc) : NULL;
    if (!root || doc->intSubset || doc->extSubset || !xmlStrEqual(root->name, BAD_CAST "encryption")) return false;
    unsigned count = 0;
    const xmlChar *ns = BAD_CAST "http://www.w3.org/2001/04/xmlenc#";
    for (xmlNodePtr e = root->children; e; e = e->next) {
        if (e->type != XML_ELEMENT_NODE) continue;
        if (++count > 512 || !xmlStrEqual(e->name, BAD_CAST "EncryptedData") || !xmlStrEqual(RBPackageNamespace(e), ns)) return false;
        bool method = false, font = false;
        for (xmlNodePtr n = e->children; n; n = n->next) {
            if (n->type != XML_ELEMENT_NODE || !xmlStrEqual(RBPackageNamespace(n), ns)) continue;
            if (xmlStrEqual(n->name, BAD_CAST "EncryptionMethod")) {
                if (method) return false;
                xmlChar *a = xmlGetNoNsProp(n, BAD_CAST "Algorithm");
                method = xmlStrEqual(a, BAD_CAST "http://www.idpf.org/2008/embedding") ||
                         xmlStrEqual(a, BAD_CAST "http://ns.adobe.com/pdf/enc#RC");
                xmlFree(a);
                if (!method) return false;
            }
            if (!xmlStrEqual(n->name, BAD_CAST "CipherData")) continue;
            for (xmlNodePtr c = n->children; c; c = c->next) {
                if (c->type != XML_ELEMENT_NODE) continue;
                if (font || !xmlStrEqual(c->name, BAD_CAST "CipherReference") || !xmlStrEqual(RBPackageNamespace(c), ns)) return false;
                xmlChar *uri = xmlGetNoNsProp(c, BAD_CAST "URI");
                const char *suffix = uri ? strrchr((const char *)uri,'.') : NULL;
                font = suffix && (!xmlStrcasecmp(BAD_CAST suffix,BAD_CAST ".otf") ||
                       !xmlStrcasecmp(BAD_CAST suffix,BAD_CAST ".ttf") || !xmlStrcasecmp(BAD_CAST suffix,BAD_CAST ".woff"));
                xmlFree(uri);
                if (!font) return false;
            }
        }
        if (!method || !font) return false;
    }
    return count > 0;
}

static inline bool RBPackagePathIsValid(const xmlChar *value) {
    if (!value || !*value || strlen((const char *)value) > 4096) return false;
    const xmlChar *part = value;
    for (const xmlChar *p = value; ; ++p) {
        if (!*p || *p == '/') {
            if (part == p || (p - part == 1 && part[0] == '.') ||
                (p - part == 2 && part[0] == '.' && part[1] == '.')) return false;
            if (!*p) return true;
            part = p + 1;
        } else if (*p < 32 || *p == 127 || *p == ':' || *p == '\\') return false;
    }
}

/* The caller owns *firstPath (xmlFree), including on multiple renditions.
 * Use the same first matching OPF as the 0.36 reader. */
static inline RBPackageInspection RBInspectContainerDocument(xmlDocPtr doc, xmlChar **firstPath) {
    if (firstPath) *firstPath = NULL;
    xmlNodePtr root = doc ? xmlDocGetRootElement(doc) : NULL;
    xmlChar *first = NULL;
    unsigned count = 0;
    for (xmlNodePtr group = root ? root->children : NULL; group; group = group->next) {
        if (group->type != XML_ELEMENT_NODE) continue;
        for (xmlNodePtr n = group->children; n; n = n->next) {
            if (!RBContainerRootfile(n)) continue;
            xmlChar *type = xmlGetNoNsProp(n, BAD_CAST "media-type");
            bool opf = xmlStrEqual(type, BAD_CAST "application/oebps-package+xml");
            xmlFree(type);
            if (!opf) continue;
            xmlChar *path = xmlGetNoNsProp(n, BAD_CAST "full-path");
            if (!RBPackagePathIsValid(path)) {
                xmlFree(path);
                xmlFree(first);
                return RBPackageResult(RBPackageCorrupt, "Invalid EPUB package path in container.xml.");
            }
            if (!count++) first = path;
            else xmlFree(path);
        }
    }
    if (!first) return RBPackageResult(RBPackageCorrupt, "Missing or invalid EPUB rootfile in container.xml.");
    if (firstPath) *firstPath = first;
    else xmlFree(first);
    if (count > 1) return RBPackageResult(RBPackageNeedsInspection,
        "This EPUB has multiple renditions. Only the first package can be checked.");
    return RBPackageResult(RBPackageSupported, NULL);
}

static inline bool RBPackageFixedMetadata(xmlNodePtr node) {
    if (!RBPackageChild(node, "metadata") || !xmlStrEqual(node->name, BAD_CAST "meta")) return false;
    xmlChar *property = xmlGetNoNsProp(node, BAD_CAST "property");
    xmlChar *refines = xmlGetNoNsProp(node, BAD_CAST "refines");
    bool fixed = false;
    if ((!refines || !*refines) && xmlStrEqual(property, BAD_CAST "rendition:layout")) {
        xmlChar *value = xmlNodeGetContent(node);
        const char *p = value ? (const char *)value : "";
        p += strspn(p, " \t\r\n");
        size_t length = strcspn(p, " \t\r\n");
        fixed = length == sizeof("pre-paginated") - 1 &&
            !xmlStrncmp(BAD_CAST p, BAD_CAST "pre-paginated", (int)length) && !p[length + strspn(p + length, " \t\r\n")];
        xmlFree(value);
    }
    xmlFree(property);
    xmlFree(refines);
    return fixed;
}

static inline RBPackageInspection RBPackageCheckResource(xmlNodePtr item, xmlHashTablePtr used, bool overlay, bool workspace) {
    if (!item) return RBPackageResult(RBPackageCorrupt, overlay ?
        "The EPUB media overlay refers to an unknown manifest ID." :
        "The EPUB spine refers to an unknown manifest ID.");
    xmlChar *type = xmlGetNoNsProp(item, BAD_CAST "media-type");
    bool validType = xmlStrEqual(type, BAD_CAST (overlay ? "application/smil+xml" : "application/xhtml+xml"));
    bool missing = !type || !*type;
    xmlFree(type);
    if (missing) return RBPackageResult(RBPackageCorrupt, "An EPUB reading resource has no media type.");
    // The workspace maintains occurrence identity. Unsupported media remain
    // explicit placeholders there and are never handed to the text renderer.
    if (workspace && (!overlay || validType)) return RBPackageResult(RBPackageSupported, NULL);
    if (!validType) return RBPackageResult(RBPackageUnsupported, overlay ?
        "Only SMIL media overlays are supported." : "Only XHTML reading sections are supported.");
    xmlChar *href = xmlGetNoNsProp(item, BAD_CAST "href");
    bool repeated = xmlHashLookup(used, href) != NULL;
    int result = repeated ? -1 : xmlHashAddEntry(used, href, item);
    xmlFree(href);
    if (repeated) return RBPackageResult(RBPackageUnsupported, overlay ?
        "Shared EPUB media overlays are not supported." : "Repeated EPUB reading sections are not supported.");
    if (result != 0) return RBPackageResult(RBPackageNeedsInspection, "Could not finish checking EPUB resources.");
    return RBPackageResult(RBPackageSupported, NULL);
}

/* No archive I/O here. The native adapter also resolves paths against actual
 * members before the downloader publishes a file or the reader reuses an index. */
typedef RBPackageInspection (*RBPackageMemberCheck)(xmlNodePtr item, void *context);
static inline RBPackageInspection RBInspectPackageProfile(xmlDocPtr doc, bool encrypted, bool workspace,
                                                        RBPackageMemberCheck check, void *context) {
    if (encrypted) return RBPackageResult(RBPackageUnsupported,
        "Encrypted or obfuscated EPUB resources are not supported.");
    xmlNodePtr root = doc ? xmlDocGetRootElement(doc) : NULL;
    if (!RBPackageRootIsValid(root) || doc->intSubset || doc->extSubset)
        return RBPackageResult(RBPackageCorrupt, "Invalid EPUB package document or namespace.");
    xmlChar *version = xmlGetNoNsProp(root, BAD_CAST "version");
    const char *text = version ? (const char *)version : "";
    size_t digits = strspn(text, "0123456789");
    bool validVersion = digits && text[digits] == '.' && text[digits+1] &&
        !text[digits + 1 + strspn(text + digits + 1, "0123456789")];
    bool supported = digits == 1 && (text[0] == '2' || text[0] == '3');
    xmlFree(version);
    if (!validVersion) return RBPackageResult(RBPackageCorrupt, "Missing or invalid EPUB version.");
    if (!supported) return RBPackageResult(RBPackageUnsupported, "Only EPUB 2 and EPUB 3 are supported.");
    xmlNodePtr metadata = NULL, manifest = NULL, spine = NULL;
    for (xmlNodePtr n = root->children; n; n = n->next) {
        xmlNodePtr *slot = RBPackageSection(n, "metadata") ? &metadata :
            RBPackageSection(n, "manifest") ? &manifest : RBPackageSection(n, "spine") ? &spine : NULL;
        if (!slot) continue;
        if (*slot) return RBPackageResult(RBPackageCorrupt, "Duplicate EPUB package section.");
        *slot = n;
    }
    if (!metadata || !manifest || !spine)
        return RBPackageResult(RBPackageCorrupt, "The EPUB is missing metadata, a manifest or a spine.");
    for (xmlNodePtr n = metadata->children; n; n = n->next) {
        if (!workspace && RBPackageFixedMetadata(n))
            return RBPackageResult(RBPackageUnsupported, "Fixed-layout EPUB is not supported.");
    }
    xmlHashTablePtr ids = xmlHashCreate(64), used = xmlHashCreate(64);
    RBPackageInspection result = RBPackageResult(RBPackageSupported, NULL);
    unsigned items = 0, sections = 0;
    if (!ids || !used) {
        result = RBPackageResult(RBPackageNeedsInspection, "Could not allocate the EPUB index.");
        goto done;
    }
    for (xmlNodePtr n = manifest->children; n; n = n->next) {
        if (!RBPackageChild(n, "manifest") || !xmlStrEqual(n->name, BAD_CAST "item")) continue;
        if (++items > RBPackageItemLimit) {
            result = RBPackageResult(RBPackageUnsupported, "Too many EPUB manifest entries.");
            goto done;
        }
        xmlChar *id = xmlGetNoNsProp(n, BAD_CAST "id"), *href = xmlGetNoNsProp(n, BAD_CAST "href");
        if (!id || !*id || !href || !*href || strpbrk((const char *)id, " \t\r\n"))
            result = RBPackageResult(RBPackageCorrupt, "Missing or invalid EPUB manifest ID or path.");
        else if (xmlHashLookup(ids, id))
            result = RBPackageResult(RBPackageCorrupt, "Duplicate EPUB manifest ID.");
        else if (xmlHashAddEntry(ids, id, n) != 0)
            result = RBPackageResult(RBPackageNeedsInspection, "Could not finish indexing the EPUB manifest.");
        xmlFree(id);
        xmlFree(href);
        if (result.status != RBPackageSupported) goto done;
    }
    for (xmlNodePtr n = spine->children; n; n = n->next) {
        if (!RBPackageChild(n, "spine") || !xmlStrEqual(n->name, BAD_CAST "itemref")) continue;
        if (sections >= RBPackageItemLimit) {
            result = RBPackageResult(RBPackageUnsupported, "Too many EPUB spine entries.");
            goto done;
        }
        if (!workspace && RBItemrefIsPrePaginated(n)) {
            result = RBPackageResult(RBPackageUnsupported, "Fixed-layout EPUB sections are not supported.");
            goto done;
        }
        xmlChar *id = xmlGetNoNsProp(n, BAD_CAST "idref");
        xmlNodePtr item = id ? (xmlNodePtr)xmlHashLookup(ids, id) : NULL;
        xmlFree(id);
        result = RBPackageCheckResource(item, used, false, workspace);
        if (result.status == RBPackageSupported && check) result = check(item, context);
        if (result.status != RBPackageSupported) goto done;
        xmlChar *overlay = xmlGetNoNsProp(item, BAD_CAST "media-overlay");
        if (overlay) {
            xmlNodePtr resource = (xmlNodePtr)xmlHashLookup(ids, overlay);
            result = RBPackageCheckResource(resource, used, true, workspace);
            if (result.status == RBPackageSupported && check) result = check(resource, context);
        }
        xmlFree(overlay);
        if (result.status != RBPackageSupported) goto done;
        ++sections;
    }
    if (!sections) result = RBPackageResult(RBPackageCorrupt, "The EPUB has no reading sections.");
done:
    if (ids) xmlHashFree(ids, NULL);
    if (used) xmlHashFree(used, NULL);
    return result;
}

static inline RBPackageInspection RBInspectPackageResources(xmlDocPtr doc, bool encrypted,
                                                          RBPackageMemberCheck check, void *context) {
    return RBInspectPackageProfile(doc, encrypted, false, check, context);
}

static inline RBPackageInspection RBInspectPackageDocument(xmlDocPtr doc, bool encrypted) {
    return RBInspectPackageResources(doc, encrypted, NULL, NULL);
}

#ifdef __OBJC__
#import <Foundation/Foundation.h>
RBPackageStatus RBInspectEPUBAtPath(NSString *path, NSString **reason);
RBPackageStatus RBInspectEPUBHeaders(NSData *container, NSData *package, NSSet *members, NSString **reason);
RBPackageStatus RBInspectEPUBDownload(NSString *path, NSString **reason);
// On success, the caller owns *document and must call xmlFreeDoc.
RBPackageStatus RBInspectEPUBCache(NSString *folder, NSSet *members, NSString **path, xmlDocPtr *document, NSString **reason);
xmlDocPtr RBReadPublicationXML(NSData *data);
NSString *RBProtectionReason(NSData *encryption);
NSString *RBPackageAttribute(xmlNodePtr node, const char *name);
NSString *RBPackageReference(NSString *packagePath, NSString *href);
#endif
#endif
