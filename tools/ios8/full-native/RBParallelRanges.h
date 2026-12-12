#ifndef RB_PARALLEL_RANGES_H
#define RB_PARALLEL_RANGES_H
#include <stdbool.h>
#include <stdint.h>

// All ranges are half-open in memory. HTTP Range and Content-Range end
// positions are inclusive. Limit the window even if the first GET stalls.
enum { RBParallelWidth=3, RBParallelSpan=4*1024*1024, RBParallelRetries=3 };
typedef struct {
    uint64_t start, next, limit;
    unsigned retries;
} RBParallelSlice;

static inline bool RBParallelPlan(uint64_t total,uint64_t cursor,uint32_t span,
                                  unsigned pending,RBParallelSlice *out) {
    if(!out||total>2147483648ULL||cursor>=total||!span||span>RBParallelSpan||
       pending>=RBParallelWidth)return false;
    uint64_t count=total-cursor;
    if(count>span)count=span;
    *out=(RBParallelSlice){cursor,cursor,cursor+count,0};
    return true;
}
static inline bool RBParallelReceive(RBParallelSlice *part,uint64_t length) {
    if(!part||part->next<part->start||part->next>part->limit||
       length>part->limit-part->next)return false;
    part->next+=length;
    return true;
}
// Return a backoff in seconds, or zero when the slice cannot be retried.
static inline unsigned RBParallelRetry(RBParallelSlice *part) {
    if(!part||part->next>=part->limit||part->retries>=RBParallelRetries)return 0;
    return 1u<<part->retries++;
}
// Compare equivalent windows on the current connection. Favor fewer
// requests when the extra stream does not improve aggregate goodput.
static inline unsigned RBParallelBest(double two,double three) {
    return three>two*1.04?3:2;
}
static inline unsigned RBParallelTarget(double one,double two,double three) {
    // Compare with the global peak. Pairwise tie breaking can otherwise
    // prefer one lane even if three measurably outperforms it.
    if(two<=one*1.04&&three<=one*1.04)return 1;
    return RBParallelBest(two,three);
}

// Samples count useful bytes of the actual download. No separate probe
// requests, no discarded data. Measure ascending widths so a larger window
// can start immediately, without cancelling any outstanding ranges.
typedef struct {
    uint64_t start,window;
    double time,mbps[RBParallelWidth];
    unsigned lanes,rounds,slowWindows;
    bool sampling,settling;
} RBParallelTuner;

static inline unsigned RBParallelTuneBegin(RBParallelTuner *t,uint64_t total,uint64_t received,
                                           uint32_t span,double now,unsigned initial) {
    *t=(RBParallelTuner){.lanes=initial};
    // Three 12 MiB trials plus at least one window at the selected width.
    // Consider only the remaining suffix when resuming.
    if(!span||span>RBParallelSpan||received>=total||total-received<12ULL*span)return initial;
    t->start=received;t->time=now;t->window=3ULL*span;
    t->sampling=true;t->lanes=1;
    return t->lanes;
}
static inline bool RBParallelTuneDue(const RBParallelTuner *t,uint64_t received) {
    return t->window&&received>=t->start&&received-t->start>=t->window;
}
static inline unsigned RBParallelTuneSample(RBParallelTuner *t,uint64_t total,uint64_t received,double now) {
    if(!RBParallelTuneDue(t,received)||received>total||!(now>t->time))return t->lanes;
    double mbps=(received-t->start)*8e-6/(now-t->time);
    t->time=now;t->start=received;
    if(t->settling){
        // A downgrade drains the old window in order. Don't attribute its
        // overlap to the new width or mistake it for a sustained slowdown.
        t->settling=false;
    }else if(t->sampling){
        t->mbps[t->lanes-1]=mbps;
        if(t->lanes<RBParallelWidth)return ++t->lanes;
        t->lanes=RBParallelTarget(t->mbps[0],t->mbps[1],t->mbps[2]);
        t->sampling=false;t->rounds++;t->settling=t->lanes<RBParallelWidth;
    }else{
        // A busy Wi-Fi link can change during a long book. Require two
        // consecutive drops, then remeasure at most twice per transfer.
        t->slowWindows=mbps<t->mbps[t->lanes-1]*.75?t->slowWindows+1:0;
        if(t->slowWindows==2&&total-received>=5*t->window){
            t->slowWindows=0;t->sampling=true;t->settling=t->lanes>1;t->lanes=1;
        }
    }
    if(!t->sampling&&(t->rounds>=3||total-received<5*t->window))t->window=0;
    return t->lanes;
}
static inline bool RBParallelRetryStatus(int status) {
    return status==408||status==429||status==500||status==502||status==503||status==504;
}
#endif
