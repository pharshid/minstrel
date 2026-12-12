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
// Repeat a whole window at a controlled aggregate rate. Monotonic time
// advances only for this simulated interval, even when resuming a file.
static unsigned sample(RBParallelTuner *t,uint64_t total,double rate) {
    assert(t->window&&t->start+t->window<=total);
    assert(!RBParallelTuneDue(t,t->start+t->window-1));
    assert(RBParallelTuneDue(t,t->start+t->window));
    return RBParallelTuneSample(t,total,t->start+t->window,t->time+t->window*8e-6/rate);
}

static void testTuning(void) {
    // Measured iPad runs and links on which each extra stream pays off.
    assert(RBParallelTarget(39.5,38,30.4)==1);
    assert(RBParallelTarget(39.4,39.2,37.4)==1);
    assert(RBParallelTarget(25,26,26)==1);
    assert(RBParallelTarget(25,25.9,26.8)==2);
    assert(RBParallelTarget(20,25,26)==2);
    assert(RBParallelTarget(20,25,26.1)==3);
    assert(RBParallelTarget(20,18,30)==3);

    const uint64_t window=3ULL*RBParallelSpan,total=1235991820ULL;
    RBParallelTuner t;
    for(unsigned width=1;width<=RBParallelWidth;width++){
        assert(RBParallelTuneBegin(&t,total,total-4*window+1,RBParallelSpan,0,width)==width);
        assert(!RBParallelTuneDue(&t,total)&&!t.rounds&&!t.sampling);
    }
    uint64_t resume=total-4*window;
    assert(RBParallelTuneBegin(&t,total,resume,RBParallelSpan,10,3)==1);
    assert(!RBParallelTuneDue(&t,0));
    assert(RBParallelTuneSample(&t,total,resume+window-1,12)==1);
    assert(RBParallelTuneSample(&t,total,resume+window,10)==1);
    assert(RBParallelTuneSample(&t,total,total+1,12)==1);
    assert(t.start==resume&&t.time==10);
    assert(sample(&t,total,39.5)==2&&sample(&t,total,38)==3&&sample(&t,total,30.4)==1);
    assert(t.rounds==1&&!t.window&&!t.sampling);
    assert(t.mbps[0]>39.49&&t.mbps[0]<39.51&&t.mbps[1]>37.99&&t.mbps[1]<38.01);
    assert(t.mbps[2]>30.39&&t.mbps[2]<30.41&&t.start==total-window);

    assert(RBParallelTuneBegin(&t,total,0,RBParallelSpan,0,3)==1);
    assert(sample(&t,total,12)==2&&sample(&t,total,18)==3&&sample(&t,total,24)==3);
    assert(t.rounds==1&&!t.sampling);
    // One bad window and a recovery must not trigger extra trials.
    assert(sample(&t,total,12)==3&&sample(&t,total,23)==3);
    assert(!t.slowWindows);
    // A sustained drop drains the old width before measuring one lane.
    assert(sample(&t,total,12)==3&&sample(&t,total,12)==1);
    assert(t.sampling&&t.settling&&sample(&t,total,100)==1);
    assert(sample(&t,total,11)==2&&sample(&t,total,15)==3&&sample(&t,total,15)==2);
    assert(t.rounds==2&&!t.sampling&&t.settling);
    assert(sample(&t,total,1)==2&&!t.slowWindows);
    assert(sample(&t,total,7)==2&&sample(&t,total,7)==1&&sample(&t,total,100)==1);
    assert(sample(&t,total,8)==2&&sample(&t,total,7)==3&&sample(&t,total,7)==1);
    assert(t.rounds==3&&!t.sampling&&!t.window&&!RBParallelTuneDue(&t,total));
}

int main(void) {
    testTuning();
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
    puts("Bounded parallel range scheduling and adaptive 1/2/3-lane trials passed.");
    return 0;
}
