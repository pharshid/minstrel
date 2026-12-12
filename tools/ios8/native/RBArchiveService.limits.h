#ifndef RB_ARCHIVE_LIMITS_H
#define RB_ARCHIVE_LIMITS_H
#include <stdint.h>
#include <stdbool.h>
static const uint64_t RBMaxBatchBytes=2ULL*1024*1024*1024;
static const uint64_t RBFreeReserve=64ULL*1024*1024;

// Available is free space with the current generation and active audio still
// present. Never count future reclamation as space available for staging.
static inline bool RBArchiveSpaceAvailable(uint64_t available,uint64_t remaining) {
    return remaining<=RBMaxBatchBytes && available>=RBFreeReserve &&
           remaining<=available-RBFreeReserve;
}
#endif
