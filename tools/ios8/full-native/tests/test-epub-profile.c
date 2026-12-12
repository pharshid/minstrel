/* Host adapter only. Use production metadata readers and source scanner.
 * The UIKit/DTCoreText text renderer is not linked into this probe. */
#include "../RBPackageInspection.h"
#include "../RBCatalogFields.h"
#include "../RBSMILTree.h"
#include "../RBBookSearch.h"
#include <stdio.h>
#include <stdlib.h>

static unsigned char bytes[RBPackageXMLLimit+1];
static size_t length;

static void field(void *ctx,const char *name,const xmlChar *value) {
    (void)ctx;
    printf("%s\t%s\n",name,(const char *)value);
}
static bool cue(const RBSMILPar *p,void *ctx) {
    (void)ctx;
    printf("%s\t%s\t%.3f\t%.3f\n",(const char *)p->text,(const char *)p->audio,
           p->begin,p->hasEnd?p->end:-1.0);
    return true;
}
static FILE *open_chapter(void *ctx,size_t index,size_t *size) {
    (void)ctx;
    if(index!=0)return NULL;
    FILE *f=tmpfile();
    if(!f)return NULL;
    if(fwrite(bytes,1,length,f)!=length){fclose(f);return NULL;}
    rewind(f);
    *size=length;
    return f;
}
static void hit(void *ctx,size_t index,const uint16_t *text,size_t units,size_t start,size_t n) {
    (void)ctx;(void)text;
    if(index!=0||start>units||n>units-start)abort();
    printf("hit %zu %zu\n",start,n);
}
static int scan(const char *query) {
    /* Python supplies hex UTF-16BE units so console encodings cannot change
     * the input and supplementary characters occupy two source offsets. */
    size_t n=strlen(query);
    uint16_t units[128];
    if(!n||n%4||n/4>128)return 2;
    for(size_t i=0;i<n;i+=4){
        char digits[5]={0},*end=NULL;
        memcpy(digits,query+i,4);
        units[i/4]=(uint16_t)strtoul(digits,&end,16);
        if(end!=digits+4)return 2;
    }
    RBSearchSource source={NULL,open_chapter,NULL,hit};
    RBSearchReport r=RBSearchBook(source,1,units,n/4,RBSearchDefaults);
    if(r.status!=RBSearchFinished||r.examined!=1)return 2;
    printf("rows %zu skipped %zu excluded %zu\n",r.rows,r.skipped,r.excludedRegions);
    return 0;
}
int main(int argc,char **argv) {
    if(argc<2)return 2;
    length=fread(bytes,1,sizeof(bytes),stdin);
    if(ferror(stdin)||length>RBPackageXMLLimit)return 2;
    if(!strcmp(argv[1],"scan"))return argc==3?scan(argv[2]):2;
    xmlDocPtr xml=RBParsePackageXML(bytes,length);
    if(!strcmp(argv[1],"protection")){
        puts(RBPackageOnlyObfuscatedFonts(xml)?"obfuscated-fonts":"unrecognized-protection");
    }else if(!strcmp(argv[1],"smil")){
        RBSMILStatus result=RBSMILVisitDocument(xml,12000,cue,NULL,NULL);
        puts(result==RBSMILOK?"valid-smil":"invalid-smil");
    }else if(!strcmp(argv[1],"catalog")){
        xmlNodePtr root=xml?xmlDocGetRootElement(xml):NULL;
        for(xmlNodePtr node=root?root->children:NULL;node;node=node->next)
            RBCatalogReadFields(node,field,NULL);
    }else if(!strcmp(argv[1],"xml")){
        puts(xml?"well-formed":"rejected");
    }else {xmlFreeDoc(xml);return 2;}
    xmlFreeDoc(xml);
    return 0;
}
