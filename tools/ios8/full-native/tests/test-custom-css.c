#include "../RBCustomCSS.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static RBCSSSheet sheet;
static void check(const char *source,RBCSSError expected,unsigned line) {
    unsigned actual=0;
    assert(RBCSSParse(source,strlen(source),&sheet,&actual)==expected);
    assert(actual==line);
    if(expected)assert(!sheet.count);
}

int main(void) {
    check("",RBCSSValid,1);
    check("p.lead{font-family:Georgia; margin:4pt 8px 1em;color:#39a}"
          ".lead{font-weight:bold;font-style:italic; color:#123456; line-height:140%;}"
          "/* draft */P {text-align: justify;font-size:125%;color:#ee0000} p {margin-left: 0}",RBCSSValid,1);
    RBCSSStyle style=RBCSSMatch(&sheet,"p","one lead two");
    assert(style.specified==(1u<<RBCSSCount)-1);
    assert(style.values[RBCSSFamily]==1&&style.values[RBCSSWeight]==1&&style.values[RBCSSItalic]==1);
    assert(style.values[RBCSSSize]==1.25&&style.values[RBCSSAlign]==3&&style.values[RBCSSLineHeight]==1.4);
    assert(style.values[RBCSSColor]==0x3399aa&&style.values[RBCSSMarginTop]==4);
    assert(style.values[RBCSSMarginLeft]==6&&style.values[RBCSSMarginRight]==6);
    assert(style.values[RBCSSMarginBottom]==1&&style.relative==((1u<<RBCSSMarginBottom)|(1u<<RBCSSSize)));
    assert(RBCSSMatch(&sheet,"span","lead").values[RBCSSColor]==0x123456);
    assert(RBCSSMatch(&sheet,"p","leading Lead").values[RBCSSColor]==0xee0000);
    assert(!RBCSSMatch(&sheet,"span",NULL).specified);
    check("p {margin:1pt 2pt 3pt 4pt; margin-top: 0; font-size: 16px; font-weight: 400}",RBCSSValid,1);
    RBCSSStyle child=RBCSSMatch(&sheet,"p",NULL);
    RBCSSMerge(&style,&child);
    assert(!style.relative&&style.values[RBCSSMarginLeft]==4&&style.values[RBCSSMarginTop]==0);
    assert(style.values[RBCSSWeight]==0&&style.values[RBCSSSize]==12);
    check("p {color:#000}\nspan {\n display:none;}",RBCSSPropertyError,3);
    check("p {color:\nurl(https://server)}",RBCSSValueError,2);
    check("p {content:'x'}",RBCSSPropertyError,1);
    check("@import url(x);p { color:#fff; }",RBCSSSelectorError,1);
    check("span:hover{color:#fff}",RBCSSSelectorError,1);
    check("p {} ",RBCSSSyntaxError,1);
    check("p {font-size:0}",RBCSSValueError,1);
    check("p {margin:1pt 2pt 3pt 4pt 5pt}",RBCSSValueError,1);
    check("p {margin:-1pt}",RBCSSValueError,1);
    check("p {font-size: 3em}",RBCSSValueError,1);
    check("p {line-height: .1}",RBCSSValueError,1);
    check("p {font-size: 100%;",RBCSSSyntaxError,1);
    check("p {font-size: 100%;\n/* unfinished",RBCSSCommentError,2);
    check("p { font-size: 100%;\r\nvisibility:hidden; }",RBCSSPropertyError,2);
    char source[RBCSSMaxBytes+2]="";
    for(unsigned i=0;i<RBCSSMaxRules;i++)strcat(source,"p { margin: 0; }\n");
    check(source,RBCSSValid,1);
    strcat(source,"p {margin:0}");
    check(source,RBCSSRuleLimit,RBCSSMaxRules+1);
    memset(source,' ',sizeof(source));
    source[sizeof(source)-1]=0;
    check(source,RBCSSSizeLimit,1);
    assert(RBCSSParse(source,RBCSSMaxBytes,&sheet,NULL)==RBCSSValid);
    assert(RBCSSParse("p{}\0x",5,&sheet,NULL)==RBCSSSyntaxError);
    puts("Custom CSS parser, precedence and rejection tests passed.");
    return 0;
}
