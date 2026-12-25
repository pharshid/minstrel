#include "../RBSMILTree.h"
#include <libxml/parser.h>
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

static unsigned passed;
#define CHECK(x) do { assert(x); ++passed; } while(0)
static void clockOK(const char *s,double expected){
    double value=-1;
    CHECK(RBSMILParseClock(s,strlen(s),&value)&&fabs(value-expected)<=fmax(1e-12,fabs(expected)*1e-14));
}
static void clockBad(const char *s){
    double value=-1;
    CHECK(!RBSMILParseClock(s,strlen(s),&value)&&value==-1);
}
static bool printPar(const RBSMILPar *p,void *context){
    (void)context;
    printf("%s\t%s\t%.17g\t",p->text,p->audio,p->begin);
    if(p->hasEnd)printf("%.17g",p->end);else printf("missing");
    printf("\t%s\n",p->role?(const char *)p->role:"");
    return true;
}
typedef struct {unsigned count;double begin[8],end[8];bool hasEnd[8];} Capture;
static bool collect(const RBSMILPar *p,void *context){
    Capture *c=context;
    if(c->count>=8)return false;
    unsigned i=c->count++;c->begin[i]=p->begin;c->end[i]=p->end;c->hasEnd[i]=p->hasEnd;
    return true;
}
static RBSMILStatus parse(const char *source,Capture *capture,size_t limit){
    xmlDocPtr d=xmlReadMemory(source,(int)strlen(source),NULL,NULL,XML_PARSE_NONET|XML_PARSE_NOERROR|XML_PARSE_NOWARNING);
    RBSMILStatus result=RBSMILVisitDocument(d,limit,collect,capture,NULL);
    if(d)xmlFreeDoc(d);
    return result;
}
#define ROOT "<smil xmlns=\"http://www.w3.org/ns/SMIL\" xmlns:epub=\"http://www.idpf.org/2007/ops\"><body>"
#define END "</body></smil>"
#define CLIP "<par><text src=\"a.xhtml#one\"/><audio src=\"a.m4a\" clipBegin=\"00:01.5\" clipEnd=\"2s\"/></par>"
int main(int argc,char **argv){
    if(argc==2){
        xmlDocPtr doc=xmlReadFile(argv[1],NULL,XML_PARSE_NONET|XML_PARSE_NOERROR|XML_PARSE_NOWARNING);
        RBSMILStatus status=RBSMILVisitDocument(doc,100000,printPar,NULL,NULL);
        if(doc)xmlFreeDoc(doc);
        if(status!=RBSMILOK){fprintf(stderr,"%s\n",RBSMILStatusText(status));return 1;}
        return 0;
    }
    clockOK("0",0);clockOK("0s",0);clockOK("00.5s",.5);clockOK("5ms",.005);
    clockOK("12.467",12.467);clockOK("3.2h",11520);clockOK("45min",2700);clockOK("30s",30);
    clockOK("02:30:03",9003);clockOK("50:00:10.25",180010.25);clockOK("02:33",153);
    clockOK("00:10.5",10.5);clockOK("00:00.005",.005);clockOK("1:00:00",3600);
    clockOK(" \t02:33.25\r\n",153.25);clockOK("0:00:00.0",0);clockOK("00023s",23);
    clockOK("59:59.999",3599.999);clockOK("1000000000000ms",1e9);
    const char *bad[]={""," ","-1","+1s",".5s","1.","1e3","1,5s","1 s","1:2","1:02","60:00",
        "01:60","00:00:60","1.5:02:03","01:2:03","00:00:00:01","00:00s","00:00.","01:02.3:04",
        "0x10","NaN","Inf","indefinite","5S","5m","5sec","5msx","1: 02:03","10:00 min",
        "1000000001s","1000000000001ms","999999999999999999999999999999h","\v1s","\xc2\xa0\x31s"};
    for(size_t i=0;i<sizeof(bad)/sizeof(*bad);i++)clockBad(bad[i]);
    char longValue[258];memset(longValue,'0',sizeof(longValue));longValue[257]=0;clockBad(longValue);
    double x=-1;
    CHECK(!RBSMILParseClock("1\0s",3,&x)&&x==-1);
    CHECK(!RBSMILParseClock(NULL,1,&x));
    CHECK(!RBSMILParseClock("1",1,NULL));
    CHECK(RBSMILResolveClip(0,true,2,false,0,&x)&&x==2);
    CHECK(RBSMILResolveClip(1,false,0,true,10,&x)&&x==10);
    CHECK(RBSMILResolveClip(1,true,12,true,10,&x)&&x==10);
    CHECK(RBSMILResolveClip(1,true,5,true,10,&x)&&x==5);
    CHECK(!RBSMILResolveClip(0,false,0,false,0,&x));
    CHECK(!RBSMILResolveClip(2,true,2,true,10,&x));
    CHECK(!RBSMILResolveClip(11,false,0,true,10,&x));
    CHECK(!RBSMILResolveClip(NAN,true,5,true,10,&x));
    CHECK(!RBSMILResolveClip(0,true,INFINITY,false,0,&x));
    CHECK(!RBSMILResolveClip(0,false,0,true,NAN,&x));
    CHECK(RBSMILPlayerSeek(1,2,.25,3,&x)&&x==1.25);
    CHECK(RBSMILPlayerSeek(1,2,-1,3,&x)&&x==1);
    CHECK(RBSMILPlayerSeek(1,2,1,1.005,&x)&&x==1);
    CHECK(RBSMILPlayerSeek(1,2,1,1.5,&x)&&fabs(x-1.49)<1e-12);
    CHECK(!RBSMILPlayerSeek(1,2,0,1,&x));
    CHECK(!RBSMILPlayerSeek(1,2,0,.95,&x));
    CHECK(!RBSMILPlayerSeek(1,2,NAN,3,&x));
    Capture capture={0};
    CHECK(parse(ROOT "<seq>" CLIP "<seq><par><text src=\"b.xhtml#two\"/><audio src=\"a.m4a\" clipEnd=\"3s\"/></par></seq></seq><par><text src=\"a.xhtml#three\"/><audio src=\"b.m4a\" clipBegin=\"2s\"/></par>" END,&capture,8)==RBSMILOK);
    CHECK(capture.count==3&&capture.begin[0]==1.5&&capture.end[0]==2&&capture.begin[1]==0&&capture.end[1]==3&&capture.begin[2]==2&&!capture.hasEnd[2]);
    capture.count=0;CHECK(parse(ROOT CLIP CLIP END,&capture,1)==RBSMILLimit);
    capture.count=0;CHECK(parse(ROOT END,&capture,8)==RBSMILInvalidSequence);
    CHECK(parse("<smil><body>" CLIP "</body></smil>",&capture,8)==RBSMILInvalidDocument);
    CHECK(parse(ROOT "<other>" CLIP "</other>" END,&capture,8)==RBSMILInvalidSequence);
    CHECK(parse(ROOT "<par><text src=\"a.xhtml#one\"/></par>" END,&capture,8)==RBSMILUnsupportedPar);
    CHECK(parse(ROOT "<par><text src=\"a.xhtml#one\"/><audio src=\"a.m4a\"/><audio src=\"b.m4a\"/></par>" END,&capture,8)==RBSMILUnsupportedPar);
    // Unusable times skip one passage; the rest of the document is kept.
#define BAD(clocks) "<par><text src=\"a.xhtml#bad\"/><audio src=\"a.m4a\" " clocks "/></par>"
    static const char *skipped[]={ROOT CLIP BAD("clipEnd=\"1e3\"") CLIP END,ROOT CLIP BAD("clipEnd=\"0\"") CLIP END,
        ROOT CLIP BAD("clipEnd=\"\"") CLIP END,ROOT CLIP BAD("clipBegin=\"-1s\" clipEnd=\"2s\"") CLIP END,
        ROOT CLIP BAD("clipBegin=\"2s\" clipEnd=\"1s\"") CLIP END,ROOT CLIP BAD("clipBegin=\"2s\" clipEnd=\"2s\"") CLIP END};
    for(size_t i=0;i<sizeof(skipped)/sizeof(*skipped);i++){
        capture.count=0;CHECK(parse(skipped[i],&capture,8)==RBSMILOK&&capture.count==2);
        CHECK(capture.begin[0]==1.5&&capture.begin[1]==1.5);
    }
    // They still count toward the budget, and alone leave no timed passage.
    capture.count=0;CHECK(parse(ROOT BAD("clipEnd=\"0\"") CLIP END,&capture,1)==RBSMILLimit&&!capture.count);
    capture.count=0;CHECK(parse(ROOT BAD("clipEnd=\"0\"") END,&capture,8)==RBSMILOK&&!capture.count);
    CHECK(parse(ROOT "<par><text src=\"a.xhtml#one\"/><audio clipEnd=\"1s\"/></par>" END,&capture,8)==RBSMILInvalidReference);
    CHECK(parse(ROOT "<par><text src=\"a.xhtml#one\"/><audio src=\"a.m4a\"/><seq/></par>" END,&capture,8)==RBSMILUnsupportedPar);
    CHECK(parse("<!DOCTYPE smil [<!ENTITY x 'test'>]>" ROOT CLIP END,&capture,8)==RBSMILInvalidDocument);
    printf("SMIL timing and tree: %u checks passed\n",passed);
    return 0;
}
