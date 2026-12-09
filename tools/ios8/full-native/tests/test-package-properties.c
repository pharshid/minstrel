#include "../RBPackageProperties.h"
#include <assert.h>

int main(void) {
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
