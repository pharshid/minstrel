#pragma once
#include <stddef.h>
#include <stdint.h>

// Caller allocates three bytes per four input characters, rounded up.
static inline int RBClassicDecode(const uint8_t *input,size_t length,int wrapped,
                                   uint8_t *out,size_t *written) {
    unsigned group=0,bits=0,padding=0;
    size_t n=0;
    for(size_t i=0;i<length;i++){
        unsigned ch=input[i],v;
        if(wrapped && (ch==' '||ch=='\t'||ch=='\r'||ch=='\n'))continue;
        if(ch=='='){
            if(group<2||++padding>2)return 0;
            continue;
        }
        if(padding)return 0;
        if(ch>='A'&&ch<='Z')v=ch-'A';
        else if(ch>='a'&&ch<='z')v=ch-'a'+26;
        else if(ch>='0'&&ch<='9')v=ch-'0'+52;
        else if(ch=='+')v=62;
        else if(ch=='/')v=63;
        else return 0;
        bits=(bits<<6)|v;
        if(group)out[n++]=(uint8_t)(bits>>(6-2*group));
        group=(group+1)%4;
    }
    if(group+padding!=0&&group+padding!=4)return 0;
    *written=n;
    return 1;
}
