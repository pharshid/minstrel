#ifndef RBOnlineCachePolicy_h
#define RBOnlineCachePolicy_h

#include <stddef.h>

// Return up to three distinct neighboring chapter indices in likely-use order.
// direction < 0 prioritizes backward reading; zero or positive prioritizes forward.
size_t RBOnlineCacheNeighborOrder(size_t current,size_t count,int direction,size_t output[3]);

#endif
