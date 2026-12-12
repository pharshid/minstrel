#include "../RBParallelRanges.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static void simulate(uint64_t total,uint64_t resume) {
    uint64_t scheduled=resume,committed=resume;
    RBParallelSlice slots[RBParallelWidth];
    unsigned count=0;
    while(committed<total){
        RBParallelSlice next;
        while(RBParallelPlan(total,scheduled,RBParallelSpan,count,&next)){
            assert(next.start==scheduled&&next.next==scheduled&&next.limit>scheduled&&
                   next.limit<=total&&next.limit-next.start<=RBParallelSpan);
            scheduled=next.limit;
            slots[count++]=next;
        }
        assert(count&&count<=RBParallelWidth);
        assert(scheduled-committed<=(uint64_t)RBParallelWidth*RBParallelSpan);
        // Deliver later requests first. A blocked head cannot expand the window.
        uint64_t waiting=0;
        for(unsigned j=count-1;j;j--){
            assert(RBParallelReceive(&slots[j],slots[j].limit-slots[j].next));
            waiting+=slots[j].limit-slots[j].start;
        }
        assert(waiting<=(uint64_t)(RBParallelWidth-1)*RBParallelSpan);
        assert(slots[0].start==committed);
        assert(RBParallelReceive(&slots[0],slots[0].limit-slots[0].next));
        assert(!RBParallelReceive(&slots[0],1));
        committed=slots[0].next;
        count--;
        memmove(slots,slots+1,count*sizeof *slots);
    }
    assert(scheduled==total&&committed==total&&!count);
}
int main(void) {
    assert(RBParallelBest(40,39)==2&&RBParallelBest(40,41)==2&&RBParallelBest(32,40)==3);
    simulate(1,0);simulate(1235991820ULL,0);simulate(1235991820ULL,1998848);
    simulate(2147483648ULL,0);simulate(2147483648ULL,2147483647ULL);
    simulate(RBParallelWidth*RBParallelSpan,0);
    RBParallelSlice part;
    assert(!RBParallelPlan(0,0,1,0,&part));
    assert(!RBParallelPlan(2147483649ULL,0,1,0,&part));
    assert(!RBParallelPlan(12,0,RBParallelSpan+1,0,&part));
    assert(!RBParallelPlan(12,0,0,0,&part));
    assert(!RBParallelPlan(12,0,4,RBParallelWidth,&part));
    assert(RBParallelPlan(12,0,4,0,&part));
    assert(RBParallelReceive(&part,2)&&part.next==2);
    assert(!RBParallelReceive(&part,UINT64_MAX)&&part.next==2);
    assert(RBParallelRetry(&part)==1&&RBParallelRetry(&part)==2&&
           RBParallelRetry(&part)==4&&!RBParallelRetry(&part));
    assert(part.next==2&&part.limit==4&&RBParallelReceive(&part,2));
    assert(!RBParallelRetry(&part));
    assert(RBParallelRetryStatus(503)&&RBParallelRetryStatus(408)&&RBParallelRetryStatus(429));
    assert(!RBParallelRetryStatus(401)&&!RBParallelRetryStatus(416)&&!RBParallelRetryStatus(404));
    puts("Bounded parallel range scheduling passed.");
    return 0;
}
