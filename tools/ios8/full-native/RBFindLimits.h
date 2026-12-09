#ifndef RB_FIND_LIMITS_H
#define RB_FIND_LIMITS_H

#include <stdint.h>
#include <stdbool.h>

enum {
    RBFindChapterLimit = 256,
    RBFindSourceLimit = 512 * 1024,
    RBFindTotalSourceLimit = 8 * 1024 * 1024,
    RBFindUnitLimit = 256 * 1024,
    RBFindRowLimit = 100
};

// Compare the full file size before converting it to the ARMv7 counter type.
static inline bool RBFindSourceFits(uint64_t size, uint32_t used) {
    return used <= RBFindTotalSourceLimit && size <= RBFindSourceLimit &&
           size <= RBFindTotalSourceLimit - used;
}
#endif
