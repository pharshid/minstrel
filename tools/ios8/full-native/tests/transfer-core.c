#include "../RBTransferCore.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    const char *tag="\"edition\"";
    assert(RBTransferStrongTag(tag));
    assert(!RBTransferStrongTag("W/\"weak\""));
    assert(!RBTransferStrongTag("invalid"));
    assert(!RBTransferStrongTag("\"multi\", \"tag\""));
    assert(!RBTransferStrongTag("\"bad\nvalue\""));
    assert(!RBTransferStrongTag(NULL));
    assert(RBTransferMatchesRange("bytes 5-9/10",5,10,5,tag,tag));
    assert(RBTransferMatchesRange("bytes 5-9/10",5,10,-1,tag,tag));
    assert(!RBTransferMatchesRange("bytes 5-9/10",5,10,5,tag,"\"new\""));
    assert(!RBTransferMatchesRange("bytes 5-9/10",5,10,5,tag,NULL));
    assert(!RBTransferMatchesRange("bytes 5-9/10",5,10,5,NULL,tag));
    assert(!RBTransferMatchesRange("bytes 5-9/10",5,10,6,tag,tag));
    assert(!RBTransferMatchesRange("bytes 0-9/10",0,10,10,tag,tag));
    const char *bad[]={"","bytes ","bytes 5","bytes */10","bytes 0-9/10","bytes 5-8/10",
        "bytes 5-9/11","bytes 5-9/*","bytes 5-9/10x","bytes 5-9/10,1-2/10","bytes +5-9/10",
        "bytes 18446744073709551621-9/10", "bytes 5-9/18446744073709551626", NULL};
    for(size_t i=0;i<sizeof bad/sizeof bad[0];i++)assert(!RBTransferMatchesRange(bad[i],5,10,5,tag,tag));
    assert(RBTransferMatchesRange("bytes 2147483647-2147483647/2147483648",2147483647,2147483648ULL,1,tag,tag));
    assert(RBTransferCheckDelay(0,NULL)==1);
    assert(RBTransferCheckDelay(1,NULL)==2);
    assert(RBTransferCheckDelay(2,NULL)==0);
    assert(RBTransferCheckDelay(1,"0")==2);
    assert(RBTransferCheckDelay(0,"60")==60);
    assert(!RBTransferCheckDelay(0,"61"));
    assert(!RBTransferCheckDelay(0,""));
    assert(!RBTransferCheckDelay(0,"3x"));
    assert(!RBTransferCheckDelay(0,"-1"));
    assert(!RBTransferCheckDelay(0,"Sat, 12 Dec 2026 12:00:00 GMT"));
    uint64_t size=0;
    assert(RBTransferProbeSize("bytes 0-0/1234",1,&size)&&size==1234);
    assert(RBTransferProbeSize("bytes 0-0/4294967296",1,&size)&&size==4294967296ULL);
    assert(!RBTransferProbeSize(NULL,1,&size));
    assert(!RBTransferProbeSize("bytes 0-0/0",1,&size));
    assert(!RBTransferProbeSize("bytes 0-0/10",0,&size));
    assert(!RBTransferProbeSize("bytes 0-1/10",1,&size));
    assert(!RBTransferProbeSize("bytes 0-0/10x",1,&size));
    assert(!RBTransferProbeSize("bytes 0-0/9223372036854775808",1,&size));
    assert(!RBTransferProbeSize("bytes 0-0/18446744073709551616",1,&size));
    for(unsigned total=2;total<=128;total++){
        char range[80];
        for(unsigned offset=1;offset<total;offset++){
            snprintf(range,sizeof range,"bytes %u-%u/%u",offset,total-1,total);
            assert(RBTransferMatchesRange(range,offset,total,total-offset,tag,tag));
            assert(!RBTransferMatchesRange(range,offset+1,total,total-offset,tag,tag));
            assert(!RBTransferMatchesRange(range,offset,total+1,total-offset,tag,tag));
            assert(!RBTransferMatchesRange(range,offset,total,total-offset+1,tag,tag));
        }
    }
    puts("Transfer validators, exact Content-Range and one-byte media probe checks passed");
    return 0;
}
