#ifndef RB_LOCALIZATION_PO_H
#define RB_LOCALIZATION_PO_H

// A bounded, UTF-8 gettext subset shared by the device importer and host
// tests. No expressions are evaluated from a supplied catalog.
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

enum { RBPOFileLimit=1024*1024, RBPOEntryLimit=4096, RBPOTextLimit=8192, RBPOForms=6 };

typedef struct {
    char language[33];
    unsigned rule,forms,line,entries;
} RBPOInfo;

typedef struct {
    char idText[RBPOTextLimit+1], plural[RBPOTextLimit+1];
    char value[RBPOForms][RBPOTextLimit+1];
    unsigned count;
    int hasPlural,fuzzy;
} RBPOEntry;

typedef int (*RBPOVisit)(void *context,const RBPOEntry *entry);

typedef enum {
    RBPOGood, RBPOSize, RBPOEncoding, RBPOSyntax, RBPOHeader, RBPOPlural,
    RBPOFormat, RBPOCallback, RBPOMemory
} RBPOResult;

static inline int RBPOUTF8(const unsigned char *p,size_t length){
    const unsigned char *end=p+length;
    while(p<end){
        unsigned c=*p++;
        if(c<128){
            if((c<32&&c!='\n'&&c!='\t'&&c!='\r')||c==127)return 0;
            continue;
        }
        if(c<194||c>244)return 0;
        unsigned n=c<224?1:c<240?2:3;
        if((size_t)(end-p)<n)return 0;
        if((c==224&&*p<160)||(c==237&&*p>=160)||(c==240&&*p<144)||(c==244&&*p>=144))return 0;
        for(unsigned i=0;i<n;i++)if((*p++&192)!=128)return 0;
    }
    return 1;
}

// Do not hand a translator-controlled printf program to Foundation. Every
// argument, width, precision and literal %% must match the source, in order.
static inline int RBPOFormats(const char *source,const char *translation){
    for(;;){
        source=strchr(source,'%');
        translation=strchr(translation,'%');
        if(!source||!translation)return source==translation;
        const char *end=source+1;
        if(!*end)return translation[1]==0;
        if(*end=='%')end++;
        else {
            end+=strspn(end,"+- #0");
            end+=strspn(end,"0123456789");
            if(*end=='.'){end++;end+=strspn(end,"0123456789");}
            end+=strspn(end,"hlqztjL");
            if(!*end||!strchr("@diuoxXfFeEgGaAcCsSp",*end))return 0;
            end++;
        }
        size_t length=(size_t)(end-source);
        if(strncmp(source,translation,length))return 0;
        source=end;translation+=length;
    }
}

static inline unsigned RBPOIndex(unsigned rule,unsigned long n){
    switch(rule){
        case 1:return 0;
        case 2:return n!=1;
        case 3:return n>1;
        case 4:return n==1?0:n>=2&&n<=4?1:2;
        case 5:return n%10==1&&n%100!=11?0:n%10>=2&&n%10<=4&&(n%100<10||n%100>=20)?1:2;
        case 6:return n==0?0:n==1?1:n==2?2:n%100>=3&&n%100<=10?3:n%100>=11?4:5;
        default:return n!=1;
    }
}

static inline int RBPORule(RBPOInfo *info,const char *value){
    static const char *const formulas[]={
        "nplurals=1;plural=0;",
        "nplurals=2;plural=n!=1;",
        "nplurals=2;plural=n>1;",
        "nplurals=3;plural=n==1?0:n>=2&&n<=4?1:2;",
        "nplurals=3;plural=n%10==1&&n%100!=11?0:n%10>=2&&n%10<=4&&(n%100<10||n%100>=20)?1:2;",
        "nplurals=6;plural=n==0?0:n==1?1:n==2?2:n%100>=3&&n%100<=10?3:n%100>=11?4:5;"
    };
    char normalized[240];size_t j=0;
    for(const char *v=value;*v;v++){
        if(*v==' '||*v=='\t'||*v=='\r')continue;
        if(j>=sizeof(normalized)-1)return 0;
        normalized[j++]=*v;
    }
    normalized[j]=0;
    // Allow one conventional outer pair around the whole expression.
    const size_t start=sizeof("nplurals=2;plural=")-1;
    if(j>start+3&&normalized[start]=='('&&normalized[j-2]==')'&&normalized[j-1]==';'){
        memmove(normalized+start,normalized+start+1,j-start-3);
        normalized[j-3]=';';normalized[j-2]=0;
    }
    for(unsigned i=0;i<sizeof(formulas)/sizeof(*formulas);i++)if(!strcmp(formulas[i],normalized)){
        info->rule=i+1;info->forms=(unsigned)(formulas[i][9]-'0');return 1;
    }
    return 0;
}

static inline int RBPOLanguage(char *out,const char *input){
    unsigned segment=0,first=1;
    size_t i=0;
    for(;input[i];i++){
        if(i>=32)return 0;
        unsigned char c=(unsigned char)input[i];
        if(c=='_'||c=='-'){
            if(!segment||(first&&(segment<2||segment>3)))return 0;
            first=0;segment=0;out[i]='-';continue;
        }
        if(c>='A'&&c<='Z')c+='a'-'A';
        if((c<'a'||c>'z')&&(first||c<'0'||c>'9'))return 0;
        if(++segment>8)return 0;
        out[i]=(char)c;
    }
    out[i]=0;return segment&&(!first||(segment>=2&&segment<=3));
}

static inline RBPOResult RBPOReadHeader(char *p,RBPOInfo *info){
    int encoding=0;
    while(p&&*p){
        char *end=strchr(p,'\n');if(end)*end++=0;
        char *value=strchr(p,':');
        if(!value)return RBPOHeader;
        *value++=0;value+=strspn(value," \t");
        size_t n=strlen(value);
        while(n&&strchr(" \t\r",value[n-1]))value[--n]=0;
        if(!strcasecmp(p,"Language")){
            if(info->language[0]||!RBPOLanguage(info->language,value))return RBPOHeader;
        }else if(!strcasecmp(p,"Content-Type")){
            if(encoding||(strcasecmp(value,"text/plain; charset=UTF-8")&&
                          strcasecmp(value,"text/plain;charset=UTF-8")))return RBPOEncoding;
            encoding=1;
        }else if(!strcasecmp(p,"Plural-Forms")){
            if(info->forms||!RBPORule(info,value))return RBPOPlural;
        }
        p=end;
    }
    if(!encoding||!info->language[0])return RBPOHeader;
    return RBPOGood;
}

static inline RBPOResult RBPOCommit(RBPOEntry *entry,RBPOInfo *info,RBPOVisit visit,void *context){
    if(!entry->count)return RBPOSyntax;
    if(!info->language[0]){
        if(entry->idText[0]||entry->hasPlural||entry->fuzzy)return RBPOHeader;
        return RBPOReadHeader(entry->value[0],info);
    }
    if(!entry->idText[0])return RBPOHeader;
    if(++info->entries>RBPOEntryLimit)return RBPOSize;
    if(entry->hasPlural&&(!entry->plural[0]||entry->count!=info->forms))return RBPOPlural;
    if(entry->fuzzy)return RBPOGood;
    unsigned filled=0;
    for(unsigned i=0;i<entry->count;i++)if(entry->value[i][0]){
        if(!RBPOFormats(i?entry->plural:entry->idText,entry->value[i]))return RBPOFormat;
        filled++;
    }
    if(filled&&filled!=entry->count)return RBPOPlural;
    if(visit&&!visit(context,entry))return RBPOCallback;
    return RBPOGood;
}

static inline RBPOResult RBPORead(const unsigned char *input,size_t length,RBPOVisit visit,void *context,RBPOInfo *info){
    memset(info,0,sizeof(*info));
    if(!input||!length||length>RBPOFileLimit)return RBPOSize;
    if(!RBPOUTF8(input,length))return RBPOEncoding;
    if(length>=3&&!memcmp(input,"\xef\xbb\xbf",3)){input+=3;length-=3;}
    char *data=(char *)malloc(length+1);
    RBPOEntry *entry=(RBPOEntry *)calloc(1,sizeof(*entry));
    if(!data||!entry){free(entry);free(data);return RBPOMemory;}
    memcpy(data,input,length);data[length]=0;
    char *line=data,*field=NULL;size_t used=0;int pendingFuzzy=0;
    RBPOResult result=RBPOGood;
    while(line){
        info->line++;
        char *p=line;line=strchr(line,'\n');if(line)*line++=0;
        p+=strspn(p," \t\r");
        if(!*p)continue;
        if(*p=='#'){
            if(p[1]==','&&strstr(p+2,"fuzzy"))pendingFuzzy=1;
            continue;
        }
        if(*p!='"'){
            if(!strncmp(p,"msgid",5)&&(p[5]==' '||p[5]=='\t')){
                if(field){
                    result=RBPOCommit(entry,info,visit,context);if(result!=RBPOGood)break;
                    entry->count=0;entry->plural[0]=0;entry->hasPlural=0;
                }
                field=entry->idText;entry->fuzzy=pendingFuzzy;pendingFuzzy=0;p+=5;
            }else if(!strncmp(p,"msgid_plural",12)&&field==entry->idText){
                field=entry->plural;entry->hasPlural=1;p+=12;
            }else if(!strncmp(p,"msgstr",6)&&field){
                p+=6;
                if(*p=='['){
                    if(!entry->hasPlural||entry->count>=RBPOForms||p[1]!=(char)('0'+entry->count)||p[2]!=']'){
                        result=RBPOPlural;break;
                    }
                    p+=3;
                }else if(entry->hasPlural||entry->count){result=RBPOPlural;break;}
                field=entry->value[entry->count++];
            }else{result=RBPOSyntax;break;}
            if(*p!=' '&&*p!='\t'){result=RBPOSyntax;break;}
            p+=strspn(p," \t");used=0;
        }
        if(!field||*p++!='"'){result=RBPOSyntax;break;}
        while(*p&&*p!='"'){
            char c=*p++;
            if(c=='\\'){
                c=*p++;
                if(c=='n')c='\n';else if(c=='t')c='\t';else if(c=='r')c='\r';
                else if(c!='"'&&c!='\\'){result=RBPOSyntax;break;}
            }
            if(used>=RBPOTextLimit){result=RBPOSize;break;}
            field[used++]=c;
        }
        if(result!=RBPOGood)break;
        field[used]=0;
        if(*p++!='"'||p[strspn(p," \t\r")]){result=RBPOSyntax;break;}
    }
    if(result==RBPOGood)result=field?RBPOCommit(entry,info,visit,context):RBPOHeader;
    free(entry);free(data);return result;
}
#endif
