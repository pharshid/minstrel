#ifndef RB_TRANSFER_CORE_H
#define RB_TRANSFER_CORE_H
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

// Only a strong HTTP entity tag can authorize combining bytes from two GETs.
// Deliberately use the ASCII subset so request header serialization is lossless.
static inline bool RBTransferStrongTag(const char *tag) {
    if (!tag || *tag!='"') return false;
    size_t n=strlen(tag);
    if(n<2||n>256||tag[n-1]!='"')return false;
    for(size_t i=1;i+1<n;i++)
        if(tag[i]<0x21||tag[i]>0x7e||tag[i]=='"')return false;
    return true;
}
static inline bool RBTransferNumber(const char **cursor,uint64_t *number) {
    const char *p=*cursor;
    if(*p<'0'||*p>'9')return false;
    uint64_t value=0;
    while(*p>='0'&&*p<='9'){
        unsigned digit=(unsigned)(*p++-'0');
        if(value>(UINT64_MAX-digit)/10)return false;
        value=value*10+digit;
    }
    *cursor=p;*number=value;return true;
}
// Only retry an idempotent edition check twice. An unsupported or long
// Retry-After must never produce an earlier automatic request.
static inline unsigned RBTransferCheckDelay(unsigned retries,const char *after) {
    if(retries>=2)return 0;
    unsigned seconds=1u<<retries;
    if(!after)return seconds;
    uint64_t requested=0;
    if(strlen(after)>2||!RBTransferNumber(&after,&requested)||*after||requested>60)return 0;
    return requested>seconds?(unsigned)requested:seconds;
}
static inline bool RBTransferProbeSize(const char *header,int64_t length,uint64_t *size) {
    if(!header||!size||length!=1||strncmp(header,"bytes 0-0/",10))return false;
    const char *p=header+10;
    uint64_t value=0;
    if(!RBTransferNumber(&p,&value)||*p||!value||value>INT64_MAX)return false;
    *size=value;return true;
}
static inline bool RBTransferMatchesRange(const char *header,uint64_t offset,uint64_t size,
                                          int64_t length,const char *saved,const char *current) {
    if(!offset||offset>=size||length< -1||!header||strncmp(header,"bytes ",6)||
       !RBTransferStrongTag(saved)||!current||strcmp(saved,current))return false;
    uint64_t from,to,total;const char *p=header+6;
    if(!RBTransferNumber(&p,&from)||*p++!='-'||!RBTransferNumber(&p,&to)||*p++!='/'||
       !RBTransferNumber(&p,&total)||*p)return false;
    return from==offset&&total==size&&to==size-1&&(length==-1||(uint64_t)length==size-offset);
}
#endif
