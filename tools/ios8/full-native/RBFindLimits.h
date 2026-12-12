#ifndef RB_FIND_LIMITS_H
#define RB_FIND_LIMITS_H

#include <stdint.h>
#include <stdbool.h>

enum {
    RBFindChapterLimit = 256,
    RBFindSourceLimit = 512 * 1024,
    RBFindTotalSourceLimit = 8 * 1024 * 1024,
    RBFindUnitLimit = 256 * 1024,
    RBFindWindow = 16 * 1024,
    RBFindRowLimit = 100
};

// Compare the full file size before converting it to the ARMv7 counter type.
static inline bool RBFindSourceFits(uint64_t size, uint32_t used) {
    return used <= RBFindTotalSourceLimit && size <= RBFindSourceLimit &&
           size <= RBFindTotalSourceLimit - used;
}
// Defer work that fits a fresh batch. A file beyond the per-render
// ceiling cannot be made safe by resetting the cumulative counter.
enum RBFindDisposition { RBFindScan, RBFindDefer, RBFindSkip };
static inline enum RBFindDisposition RBFindPlan(uint64_t bytes, uint32_t used,
                                               uint32_t chapters, uint32_t hits) {
    if (chapters >= RBFindChapterLimit || hits >= RBFindRowLimit) return RBFindDefer;
    if (bytes > RBFindSourceLimit) return RBFindSkip;
    return RBFindSourceFits(bytes, used) ? RBFindScan : RBFindDefer;
}
static inline uint32_t RBFindWindowEnd(uint32_t pos, uint32_t length) {
    return pos >= length || length-pos <= RBFindWindow ? length : pos+RBFindWindow;
}
#endif
