#include "../RBCatalogFields.h"
#include "../RBPackageProperties.h"
#include <libxml/parser.h>
#include <assert.h>
#include <string.h>

static void check(void *context, const char *field, const xmlChar *value) {
    const char *expected[][2] = {
        {"tags", "History, local"}, {"languages", "pt-BR"},
        {"series", "Coastal walks"}, {"series", "Field guides"}
    };
    unsigned *index = context;
    assert(*index < sizeof(expected)/sizeof(expected[0]));
    assert(!strcmp(field, expected[*index][0]));
    assert(xmlStrEqual(value, BAD_CAST expected[*index][1]));
    (*index)++;
}

static void legacy(void *context, const char *field, const xmlChar *value) {
    const char *expected[][2] = {{ "tags", "Legacy" }, { "languages", "en" }, { "series", "Older books" }};
    unsigned *index = context;
    assert(*index < sizeof(expected)/sizeof(expected[0]));
    assert(!strcmp(field, expected[*index][0]));
    assert(xmlStrEqual(value, BAD_CAST expected[*index][1]));
    (*index)++;
}

int main(int argc, char **argv) {
    assert(argc == 2);
    xmlDocPtr doc = xmlReadFile(argv[1], NULL, XML_PARSE_NONET | XML_PARSE_NOBLANKS);
    assert(doc);
    unsigned count = 0;
    xmlNodePtr root = xmlDocGetRootElement(doc), metadata = NULL;
    for (xmlNodePtr n = root->children; n; n = n->next)
        if (RBPackageSection(n, "metadata")) metadata = n;
    assert(metadata);
    RBCatalogReadFields(root->children, check, &count); /* Foreign section. */
    assert(count == 0);
    RBCatalogReadFields(NULL, check, &count);
    RBCatalogReadFields(metadata, NULL, &count);
    assert(count == 0);
    RBCatalogReadFields(metadata, check, &count);
    assert(count == 4);
    xmlFreeDoc(doc);

    const char *old = "<package><metadata><subject>Legacy</subject><language>en</language>"
        "<meta name=\"calibre:series\" content=\"Older books\"/></metadata></package>";
    doc = xmlReadMemory(old, (int)strlen(old), NULL, NULL, XML_PARSE_NONET);
    assert(doc);
    count = 0;
    RBCatalogReadFields(xmlDocGetRootElement(doc)->children, legacy, &count);
    assert(count == 3);
    xmlFreeDoc(doc);
    return 0;
}
