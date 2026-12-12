#include "RBCustomCSS.h"
#include <string.h>

// The editor accepts a small, non-executable language. Do not pass user
// declarations through to an HTML engine or a publisher stylesheet.
static int space(char c) { return c==' ' || c=='\t' || c=='\r' || c=='\n' || c=='\f'; }
static int digit(char c) { return c>='0' && c<='9'; }
static int alpha(char c) { return (c>='a'&&c<='z') || (c>='A'&&c<='Z'); }
static char lower(char c) { return c>='A'&&c<='Z' ? (char)(c+'a'-'A') : c; }
static char *skip(char *p) { while(space(*p)) p++; return p; }
static void truncateAt(char *start,char *end) {
    while(end>start && space(end[-1])) end--;
    *end=0;
}
static int keyword(const char *text, const char *const *choices) {
    for(int i=0;choices[i];i++) if(!strcmp(text,choices[i])) return i;
    return -1;
}

static int selector(char *p,RBCSSRule *rule) {
    static const char *const tags[]={"body","section","article","aside","div","p","blockquote",
        "span","em","strong","i","b","a","li","ol","ul","h1","h2","h3","h4","h5","h6",
        "pre","code","figcaption","dt","dd","small","sup","sub","td","th",NULL};
    size_t i=0;
    while(alpha(*p)||digit(*p)){
        if(i+1>=sizeof(rule->element))return 0;
        rule->element[i++]=lower(*p++);
    }
    rule->element[i]=0;
    if(i&&keyword(rule->element,tags)<0)return 0;
    rule->className[0]=0;
    if(*p!='.')return i&&!*p;
    p++;i=0;
    if(!alpha(*p)&&*p!='_')return 0;
    while(alpha(*p)||digit(*p)||*p=='-'||*p=='_'){
        if(i+1>=sizeof(rule->className))return 0;
        rule->className[i++]=*p++;
    }
    rule->className[i]=0;
    return !*p;
}

static int color(const char *p,double *out) {
    if(*p++!='#')return 0;
    int n=0,v=0;
    while(*p){
        if(n==6||(!digit(*p)&&(*p<'a'||*p>'f')))return 0;
        v=v*16+(digit(*p)?*p-'0':*p-'a'+10);p++;n++;
    }
    if(n==3)v=((v&0xf00)<<8 | (v&0xf0)<<4 | (v&15))*17;
    else if(n!=6)return 0;
    *out=v;
    return 1;
}

// No locale-sensitive conversion, exponent, signs or unbounded numbers.
static int lengthValue(char *p,int key,double *out,int *relative) {
    double v=0;
    int digits=0;
    *relative=0;
    while(digit(*p)){
        if(++digits>4)return 0;
        v=v*10+(*p++-'0');
    }
    if(*p=='.'){
        double f=0.1;
        if(!digit(*++p))return 0;
        while(digit(*p)){
            if(++digits>7)return 0;
            v+=(*p++-'0')*f;f*=0.1;
        }
    }
    if(!digits)return 0;
    if(key==RBCSSLineHeight){
        if(!strcmp(p,"%"))v/=100;
        else if(*p)return 0;
        if(v<1||v>2.5)return 0;
    }else{
        if(!strcmp(p,"em"))*relative=1;
        else if(key==RBCSSSize&&!strcmp(p,"%")){*relative=1;v/=100;}
        else if(!strcmp(p,"px"))v*=.75;
        else if(strcmp(p,"pt")&&(*p||v!=0))return 0;
        if(key==RBCSSSize){
            if(*relative?(v<.75||v>2.5):(v<12||v>64))return 0;
        }else if(v>(*relative?4:96))return 0;
    }
    *out=v;
    return 1;
}

static void set(RBCSSStyle *style,int key,double v,int relative) {
    unsigned mask=1u<<key;
    style->specified|=mask;
    style->relative=(style->relative&~mask)|(relative?mask:0);
    style->values[key]=v;
}

static int value(char *p,int key,RBCSSStyle *style) {
    for(char *s=p;*s;s++)*s=lower(*s);
    if(key==RBCSSCount){ // margin shorthand in CSS order
        double v[4];int rel[4],n=0;
        while(*p){
            char *start=p;
            while(*p&&!space(*p))p++;
            if(*p)*p++=0;
            if(n>=4||!lengthValue(start,RBCSSMarginTop,&v[n],&rel[n]))return 0;
            n++;p=skip(p);
        }
        if(!n)return 0;
        for(int i=0;i<4;i++){
            int index=i<n?i:(n==1?0:i%2);
            set(style,RBCSSMarginTop+i,v[index],rel[index]);
        }
        return 1;
    }
    double v=0;
    int relative=0;
    if(key==RBCSSFamily || key==RBCSSWeight || key==RBCSSItalic || key==RBCSSAlign){
        static const char *const families[]={"libron","georgia","palatino","helvetica","serif","sans-serif",NULL};
        static const char *const weights[]={"normal","bold","400","700",NULL};
        static const char *const italic[]={"normal","italic",NULL};
        static const char *const alignment[]={"left","center","right","justify",NULL};
        int index=keyword(p,key==RBCSSFamily?families:key==RBCSSWeight?weights:key==RBCSSItalic?italic:alignment);
        if(index<0)return 0;
        if(key==RBCSSWeight)index%=2;
        if(key==RBCSSFamily&&index>=4)index=index==4?1:3;
        v=index;
    }else if(key==RBCSSColor){
        if(!color(p,&v))return 0;
    }else if(!lengthValue(p,key,&v,&relative))return 0;
    set(style,key,v,relative);return 1;
}

static RBCSSError fail(RBCSSSheet *sheet,const char *source,size_t position,unsigned *line,RBCSSError reason) {
    sheet->count=0;
    if(line)for(size_t i=0;i<position;i++)if(source[i]=='\n'||(source[i]=='\r'&&(i+1==position||source[i+1]!='\n')))(*line)++;
    return reason;
}

RBCSSError RBCSSParse(const char *source,size_t length,RBCSSSheet *sheet,unsigned *line) {
    static const char *const properties[]={"font-family","font-weight","font-style","font-size","color",
        "text-align","line-height","margin-top","margin-right","margin-bottom","margin-left","margin",NULL};
    char input[RBCSSMaxBytes+1];
    if(line)*line=1;
    sheet->count=0;
    if(length>RBCSSMaxBytes)return RBCSSSizeLimit;
    for(size_t i=0;i<length;i++){
        if(!source[i])return fail(sheet,source,i,line,RBCSSSyntaxError);
        if(source[i]=='/'&&i+1<length&&source[i+1]=='*'){
            size_t start=i;
            input[i]=input[i+1]=' ';i+=2;
            while(i+1<length&&!(source[i]=='*'&&source[i+1]=='/'))input[i++]=' ';
            if(i+1>=length)return fail(sheet,source,start,line,RBCSSCommentError);
            input[i]=input[i+1]=' ';i++;
        }else input[i]=source[i];
    }
    input[length]=0;
    char *p=skip(input);
#define ERROR(at,reason) return fail(sheet,source,(size_t)((at)-input),line,reason)
    while(*p){
        if(sheet->count==RBCSSMaxRules)ERROR(p,RBCSSRuleLimit);
        RBCSSRule *rule=&sheet->rules[sheet->count++];
        rule->style=(RBCSSStyle){0};
        char *start=p;
        while(*p&&*p!='{')p++;
        if(!*p)ERROR(start,RBCSSSyntaxError);
        truncateAt(start,p);
        if(!selector(start,rule))ERROR(start,RBCSSSelectorError);
        p=skip(p+1);
        while(*p&&*p!='}'){
            char *key=p;
            while(alpha(*p)||*p=='-'){*p=lower(*p);p++;}
            char *end=p;p=skip(p);
            if(*p!=':')ERROR(key,RBCSSSyntaxError);
            *end=0;
            int k=keyword(key,properties);
            if(k<0)ERROR(key,RBCSSPropertyError);
            p=skip(p+1);
            char *v=p;
            while(*p&&*p!=';'&&*p!='}')p++;
            char terminator=*p;
            if(!terminator)ERROR(v,RBCSSSyntaxError);
            truncateAt(v,p);
            if(!value(v,k,&rule->style))ERROR(v,RBCSSValueError);
            if(terminator=='}'){*p='}';break;}
            p=skip(p+1);
        }
        if(*p!='}'||!rule->style.specified)ERROR(start,RBCSSSyntaxError);
        p=skip(p+1);
    }
#undef ERROR
    return RBCSSValid;
}

void RBCSSMerge(RBCSSStyle *base,const RBCSSStyle *overlay) {
    for(int i=0;i<RBCSSCount;i++)if(overlay->specified&(1u<<i))
        set(base,i,overlay->values[i],!!(overlay->relative&(1u<<i)));
}

static int hasClass(const char *classes,const char *name) {
    while(classes&&*classes){
        while(space(*classes))classes++;
        const char *n=name;
        while(*n&&*classes==*n){n++;classes++;}
        if(!*n&&(!*classes||space(*classes)))return 1;
        while(*classes&&!space(*classes))classes++;
    }
    return 0;
}

RBCSSStyle RBCSSMatch(const RBCSSSheet *sheet,const char *tag,const char *classes) {
    RBCSSStyle style={0};
    // Element, class, then element.class, in source order within each group.
    for(int specificity=1;specificity<=3;specificity++)for(unsigned i=0;i<sheet->count;i++){
        const RBCSSRule *rule=&sheet->rules[i];
        if(!!rule->element[0]+2*!!rule->className[0]!=specificity)continue;
        if(rule->element[0]&&strcmp(tag,rule->element))continue;
        if(!rule->className[0]||hasClass(classes,rule->className))RBCSSMerge(&style,&rule->style);
    }
    return style;
}
