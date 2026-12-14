#ifndef RBOnlineCachePolicy_h
#define RBOnlineCachePolicy_h

#include <stddef.h>
#include <stdint.h>

// Return up to three distinct neighboring chapter indices in likely-use order.
// direction < 0 prioritizes backward reading; zero or positive prioritizes forward.
size_t RBOnlineCacheNeighborOrder(size_t current,size_t count,int direction,size_t output[3]);

// Speculative narration is limited by measured range width and free space.
// Keep 128 MiB for user data/active transfers and at most two 64 MiB slots.
size_t RBOnlineCacheAudioPrefetchCount(uint64_t freeBytes,unsigned measuredLanes);

#endif
