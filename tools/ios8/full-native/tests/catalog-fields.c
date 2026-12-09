#include "../RBCatalogFields.h"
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

int main(int argc, char **argv) {
    assert(argc == 2);
    xmlDocPtr doc = xmlReadFile(argv[1], NULL, XML_PARSE_NONET | XML_PARSE_NOBLANKS);
    assert(doc);
    unsigned count = 0;
    RBCatalogReadFields(xmlDocGetRootElement(doc)->children, check, &count);
    assert(count == 4);
    xmlFreeDoc(doc);
    return 0;
}
