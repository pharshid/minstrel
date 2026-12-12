/* Inspect the actual container or OPF bytes extracted by test-reliability-fixtures.py. */
#include "../RBPackageInspection.h"
#include <stdio.h>

/* These fixtures deliberately use simple sibling hrefs. The app's Objective-C
 * resolver also handles nested folders, escaping and normalized names. */
static RBPackageInspection check_member(xmlNodePtr item, void *context) {
    char **names = context;
    xmlChar *href = xmlGetNoNsProp(item, BAD_CAST "href");
    bool found = false;
    for (; *names; names++)
        if (xmlStrEqual(href, BAD_CAST *names)) found = true;
    xmlFree(href);
    if (!found) return RBPackageResult(RBPackageCorrupt, "Missing sibling resource");
    return RBPackageResult(RBPackageSupported, NULL);
}

int main(int argc, char **argv) {
    static unsigned char buffer[RBPackageXMLLimit + 1];
    if (argc < 2) return 2;
    size_t size = fread(buffer, 1, sizeof(buffer), stdin);
    if (ferror(stdin)) return 2;
    xmlDocPtr doc = RBParsePackageXML(buffer, size);
    xmlChar *path = NULL;
    RBPackageInspection inspection;
    if (!strcmp(argv[1], "container"))
        inspection = RBInspectContainerDocument(doc, &path);
    else if (!strcmp(argv[1], "workspace"))
        inspection = RBInspectPackageProfile(doc, false, true, check_member, argv + 2);
    else if (!strcmp(argv[1], "package") || !strcmp(argv[1], "encrypted"))
        inspection = RBInspectPackageResources(doc, !strcmp(argv[1], "encrypted"), check_member, argv + 2);
    else {
        xmlFreeDoc(doc);
        return 2;
    }
    const char *status = NULL;
    switch (inspection.status) {
        case RBPackageSupported: status = "supported"; break;
        case RBPackageUnsupported: status = "unsupported"; break;
        case RBPackageCorrupt: status = "corrupt"; break;
        case RBPackageNeedsInspection: status = "needs-inspection"; break;
    }
    if (status) printf("%s\n%s\n%s\n", status, path ? (const char *)path : "",
                       inspection.reason ? inspection.reason : "");
    xmlFree(path);
    xmlFreeDoc(doc);
    return status ? 0 : 1;
}
