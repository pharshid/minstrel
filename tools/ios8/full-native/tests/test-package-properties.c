#include "../RBPackageProperties.h"
#include <assert.h>
#include <libxml/parser.h>

int main(void) {
    const char package[] =
        "<package xmlns='http://www.idpf.org/2007/opf' xmlns:e='urn:extension'>"
        "<manifest><item/><e:item/><e:group><item/></e:group></manifest>"
        "<spine><itemref/></spine></package>";
    xmlDocPtr doc = xmlReadMemory(package, sizeof(package)-1, NULL, NULL, XML_PARSE_NONET);
    assert(doc);
    xmlNodePtr manifest = xmlDocGetRootElement(doc)->children;
    assert(RBPackageChild(manifest->children, "manifest"));
    assert(!RBPackageChild(manifest->children->next, "manifest"));
    assert(!RBPackageChild(manifest->last->children, "manifest"));
    assert(RBPackageChild(manifest->next->children, "spine"));
    xmlFreeDoc(doc);

    xmlNodePtr itemref = xmlNewNode(NULL, BAD_CAST "itemref");
    assert(itemref);
    assert(!RBItemrefIsPrePaginated(itemref));
    const struct { const char *properties; bool fixed; } cases[] = {
        {"", false},
        {"myrendition:layout-pre-paginated", false},
        {"rendition:layout-pre-paginated-extra ", false},
        {"rendition:layout-pre-paginated", true},
        {" page-spread-left\trendition:layout-pre-paginated\r\nother:term", true},
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(*cases); ++i) {
        assert(xmlSetProp(itemref, BAD_CAST "properties", BAD_CAST cases[i].properties));
        assert(RBItemrefIsPrePaginated(itemref) == cases[i].fixed);
    }
    xmlFreeNode(itemref);
    return 0;
}
