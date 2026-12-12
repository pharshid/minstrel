#include "../RBClassicBase64.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static void accepts(const char *input,const char *expected,int wrapped) {
    uint8_t bytes[64]={0};
    size_t count=0;
    assert(RBClassicDecode((const uint8_t *)input,strlen(input),wrapped,bytes,&count));
    assert(count==strlen(expected) && !memcmp(bytes,expected,count));
}

int main(void) {
    accepts("","",0);
    accepts("Zg==","f",0);
    accepts("Zm8=","fo",0);
    accepts("Zm9v","foo",0);
    accepts(" Zm9v\nYmFy\r\n","foobar",1);
    accepts("+/8=","\xfb\xff",0);
    const char *invalid[]={"=","Z===","Zg=","Zm8==","Zg==Zm8=","Zm 8=","Zm8!","Zm8=\n","Z"};
    for(size_t i=0;i<sizeof(invalid)/sizeof(*invalid);i++){
        uint8_t bytes[64];size_t n=0;
        assert(!RBClassicDecode((const uint8_t *)invalid[i],strlen(invalid[i]),0,bytes,&n));
    }
    puts("Classic reader embedded image and validation archive decoding passed.");
    return 0;
}
