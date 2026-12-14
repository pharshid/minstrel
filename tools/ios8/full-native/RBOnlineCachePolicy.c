#include "RBOnlineCachePolicy.h"

size_t RBOnlineCacheNeighborOrder(size_t current,size_t count,int direction,size_t output[3]) {
    if(!output||!count||current>=count)return 0;
    size_t result=0;
    if(direction<0) {
        if(current>0)output[result++]=current-1;
        if(current>1)output[result++]=current-2;
        if(result<3&&count-current>1)output[result++]=current+1;
        if(result<3&&count-current>2)output[result++]=current+2;
    } else {
        if(count-current>1)output[result++]=current+1;
        if(count-current>2)output[result++]=current+2;
        if(result<3&&current>0)output[result++]=current-1;
        if(result<3&&current>1)output[result++]=current-2;
    }
    return result;
}

size_t RBOnlineCacheAudioPrefetchCount(uint64_t freeBytes,unsigned measuredLanes) {
    const uint64_t reserve=128ULL*1024*1024;
    const uint64_t maximumTrack=64ULL*1024*1024;
    if(freeBytes<=reserve||!measuredLanes)return 0;
    if(measuredLanes>2)measuredLanes=2;
    uint64_t slots=(freeBytes-reserve)/maximumTrack;
    if(slots>measuredLanes)slots=measuredLanes;
    return (size_t)slots;
}
