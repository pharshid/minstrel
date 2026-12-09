#ifndef RB_SMIL_TIMING_H
#define RB_SMIL_TIMING_H

// Portable, locale-independent subset of SMIL 3.0 Clock-value grammar.
// Neither a signed offset nor an event/indefinite time is a media clock.
// Application limits bound parsing and integer-frame conversion later.
#include <stdbool.h>
#include <stddef.h>
#include <math.h>
#include <string.h>

#define RB_SMIL_CLOCK_MAX_BYTES 256
#define RB_SMIL_CLOCK_MAX_SECONDS 1000000000.0

static inline bool RBSMILValidSeconds(double value) {
    return isfinite(value)&&value>=0&&value<=RB_SMIL_CLOCK_MAX_SECONDS;
}
static inline bool RBSMILDigit(unsigned char c) {return c>='0'&&c<='9';}
static inline bool RBSMILSpace(unsigned char c) {return c==' '||c=='\t'||c=='\r'||c=='\n';}
static inline bool RBSMILUnsigned(const char **p,const char *end,long double *number,size_t *digits) {
    const char *start=*p;long double value=0;
    while(*p<end&&RBSMILDigit((unsigned char)**p)){value=value*10+(**p-'0');++*p;}
    if(*p==start||!isfinite(value))return false;
    *number=value;if(digits)*digits=(size_t)(*p-start);return true;
}
static inline bool RBSMILFraction(const char **p,const char *end,long double *number) {
    if(*p==end||**p!='.')return true;
    ++*p;const char *start=*p;long double fraction=0,place=.1L;
    while(*p<end&&RBSMILDigit((unsigned char)**p)){
        fraction+=(**p-'0')*place;place*=.1L;++*p;
    }
    if(*p==start)return false;
    *number+=fraction;return true;
}
static inline bool RBSMILParseClock(const char *text,size_t bytes,double *seconds) {
    if(!text||!seconds||!bytes||bytes>RB_SMIL_CLOCK_MAX_BYTES)return false;
    const char *p=text,*end=text+bytes;
    while(p<end&&RBSMILSpace((unsigned char)*p))p++;
    while(p<end&&RBSMILSpace((unsigned char)end[-1]))end--;
    long double first=0,value=0,scale=1;size_t firstDigits=0;
    if(!RBSMILUnsigned(&p,end,&first,&firstDigits))return false;
    if(p<end&&*p==':'){
        ++p;long double second=0,third=0;size_t digits=0;
        if(!RBSMILUnsigned(&p,end,&second,&digits)||digits!=2||second>=60)return false;
        if(p<end&&*p==':'){
            ++p;
            if(!RBSMILUnsigned(&p,end,&third,&digits)||digits!=2||third>=60||!RBSMILFraction(&p,end,&third))return false;
            value=first*3600+second*60+third;
        }else{
            if(firstDigits!=2||first>=60||!RBSMILFraction(&p,end,&second))return false;
            value=first*60+second;
        }
        if(p!=end)return false;
    }else{
        value=first;
        if(!RBSMILFraction(&p,end,&value))return false;
        size_t remaining=(size_t)(end-p);
        if(remaining==0||(remaining==1&&*p=='s'))scale=1;
        else if(remaining==1&&*p=='h')scale=3600;
        else if(remaining==3&&p[0]=='m'&&p[1]=='i'&&p[2]=='n')scale=60;
        else if(remaining==2&&p[0]=='m'&&p[1]=='s')scale=.001L;
        else return false;
    }
    long double exact=value*scale;
    if(!isfinite(exact)||exact<0||exact>RB_SMIL_CLOCK_MAX_SECONDS)return false;
    double result=(double)exact;
    if(!RBSMILValidSeconds(result))return false;
    *seconds=result;return true;
}

// The decoder's source duration is authoritative when available. An
// omitted end requires it; an explicit end may be clamped to it. An
// empty or backwards clip never becomes a positive interval by guessing.
static inline bool RBSMILResolveClip(double begin,bool hasEnd,double end,
                                   bool hasDuration,double duration,double *resolvedEnd) {
    if(!resolvedEnd||!RBSMILValidSeconds(begin))return false;
    if(hasEnd&&(!RBSMILValidSeconds(end)||end<=begin))return false;
    if(hasDuration&&(!RBSMILValidSeconds(duration)||duration<=begin))return false;
    if(!hasEnd&&!hasDuration)return false;
    double resolved=hasEnd?(hasDuration?fmin(end,duration):end):duration;
    if(!RBSMILValidSeconds(resolved)||resolved<=begin)return false;
    *resolvedEnd=resolved;return true;
}
// Keep the fallback player seek inside the cue even for a sub-10ms tail.
static inline bool RBSMILPlayerSeek(double begin,double end,double offset,
                                    double duration,double *target) {
    double resolved;
    if(!target||!isfinite(offset)||
       !RBSMILResolveClip(begin,true,end,true,duration,&resolved))return false;
    *target=fmax(begin,fmin(begin+fmax(0,offset),resolved-0.01));
    return true;
}
#endif
