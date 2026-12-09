#include "../RBPackageProperties.h"
#include <assert.h>
#include <libxml/parser.h>

static xmlDocPtr parse(const char *source) {
    xmlDocPtr doc = xmlReadMemory(source, (int)strlen(source), NULL, NULL, XML_PARSE_NONET);
    assert(doc);
    return doc;
}

static void check_metadata(void) {
    xmlDocPtr doc = parse("<package xmlns='http://www.idpf.org/2007/opf' xmlns:dc='http://purl.org/dc/elements/1.1/' xmlns:e='urn:extension'>"
        "<e:metadata><dc:title>Foreign parent</dc:title></e:metadata>"
        "<metadata><e:title>Foreign title</e:title><title>Wrong namespace</title>"
        "<dc:title>Real title</dc:title><dc:creator>Real author</dc:creator><meta/><e:meta/>"
        "<e:group><dc:title>Nested title</dc:title></e:group></metadata></package>");
    xmlNodePtr root = xmlDocGetRootElement(doc), foreign = root->children, metadata = foreign->next;
    assert(RBPackageRootIsValid(root));
    assert(!RBPackageSection(foreign, "metadata"));
    assert(!RBPackageDCMetadata(foreign->children, "title"));
    assert(RBPackageSection(metadata, "metadata"));
    xmlNodePtr node = metadata->children;
    assert(!RBPackageDCMetadata(node, "title"));
    assert(!RBPackageDCMetadata(node->next, "title"));
    node = node->next->next;
    assert(RBPackageDCMetadata(node, "title"));
    assert(!RBPackageDCMetadata(node, "creator"));
    assert(RBPackageDCMetadata(node->next, "creator"));
    assert(RBPackageChild(node->next->next, "metadata"));
    assert(!RBPackageChild(node->next->next->next, "metadata"));
    assert(!RBPackageDCMetadata(metadata->last->children, "title"));
    xmlFreeDoc(doc);

    doc = parse("<package><metadata><title>Legacy</title><creator>Legacy author</creator><meta/></metadata></package>");
    node = xmlDocGetRootElement(doc)->children->children;
    assert(RBPackageDCMetadata(node, "title"));
    assert(RBPackageDCMetadata(node->next, "creator"));
    assert(RBPackageChild(node->next->next, "metadata"));
    xmlFreeDoc(doc);

    doc = parse("<package xmlns='urn:other'><metadata><meta/></metadata></package>");
    assert(!RBPackageRootIsValid(xmlDocGetRootElement(doc)));
    assert(!RBPackageChild(xmlDocGetRootElement(doc)->children->children, "metadata"));
    xmlFreeDoc(doc);
    assert(!RBPackageRootIsValid(NULL));
    assert(!RBPackageSection(NULL, "metadata"));
    assert(!RBPackageChild(NULL, "manifest"));
    assert(!RBPackageDCMetadata(NULL, "title"));
}

static void check_container(void) {
    xmlDocPtr doc = parse("<container xmlns='urn:oasis:names:tc:opendocument:xmlns:container' xmlns:e='urn:extension'>"
        "<e:rootfiles><rootfile/></e:rootfiles><rootfiles><e:rootfile/><rootfile/><e:group><rootfile/></e:group></rootfiles></container>");
    xmlNodePtr root = xmlDocGetRootElement(doc), files = root->children->next;
    assert(!RBContainerRootfile(root->children->children));
    assert(!RBContainerRootfile(files->children));
    assert(RBContainerRootfile(files->children->next));
    assert(!RBContainerRootfile(files->last->children));
    xmlFreeDoc(doc);
    doc = parse("<container><rootfiles><rootfile/></rootfiles></container>");
    assert(RBContainerRootfile(xmlDocGetRootElement(doc)->children->children));
    xmlFreeDoc(doc);
    doc = parse("<container xmlns='urn:other'><rootfiles><rootfile/></rootfiles></container>");
    assert(!RBContainerRootfile(xmlDocGetRootElement(doc)->children->children));
    xmlFreeDoc(doc);
    assert(!RBContainerRootfile(NULL));
}

int main(void) {
    check_metadata();
    check_container();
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
