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
static inline bool RBParallelRetryStatus(int status) {
    return status==408||status==429||status==500||status==502||status==503||status==504;
}
#endif
