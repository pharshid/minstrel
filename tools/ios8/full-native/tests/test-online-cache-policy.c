#include "../RBOnlineCachePolicy.h"
#include <assert.h>
#include <stdio.h>
#include <stddef.h>
#include <stdint.h>

static void expect(size_t current,size_t count,int direction,const size_t *want,size_t wanted) {
    size_t actual[3]={SIZE_MAX,SIZE_MAX,SIZE_MAX};
    size_t found=RBOnlineCacheNeighborOrder(current,count,direction,actual);
    assert(found==wanted);
    for(size_t i=0;i<found;i++)assert(actual[i]==want[i]);
    for(size_t i=0;i<found;i++)for(size_t j=i+1;j<found;j++)assert(actual[i]!=actual[j]);
}

int main(void) {
    const size_t forward[]={5,6,3};
    const size_t backward[]={3,2,5};
    const size_t start[]={1,2};
    const size_t end[]={1,0};
    expect(4,8,1,forward,3);
    expect(4,8,0,forward,3);
    expect(4,8,-1,backward,3);
    expect(0,3,-1,start,2);
    expect(2,3,1,end,2);
    expect(0,1,-1,NULL,0);
    expect(0,0,1,NULL,0);
    size_t output[3];
    assert(RBOnlineCacheNeighborOrder(0,1,1,NULL)==0);
    assert(RBOnlineCacheNeighborOrder(8,8,1,output)==0);
    const uint64_t MiB=1024ULL*1024;
    assert(RBOnlineCacheAudioPrefetchCount(128*MiB,3)==0);
    assert(RBOnlineCacheAudioPrefetchCount(128*MiB+64*MiB-1,3)==0);
    assert(RBOnlineCacheAudioPrefetchCount(128*MiB+64*MiB,3)==1);
    assert(RBOnlineCacheAudioPrefetchCount(128*MiB+128*MiB,3)==2);
    assert(RBOnlineCacheAudioPrefetchCount(128*MiB+192*MiB,3)==2);
    assert(RBOnlineCacheAudioPrefetchCount(128*MiB+512*MiB,1)==1);
    assert(RBOnlineCacheAudioPrefetchCount(128*MiB+512*MiB,2)==2);
    assert(RBOnlineCacheAudioPrefetchCount(128*MiB+512*MiB,9)==2);
    assert(RBOnlineCacheAudioPrefetchCount(128*MiB+512*MiB,0)==0);
    puts("direction-aware storage/bandwidth-bounded online cache policy passed");
    return 0;
}
