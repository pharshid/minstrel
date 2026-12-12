#ifndef RB_READING_PROGRESS_H
#define RB_READING_PROGRESS_H

#include <float.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// The reader and its saved manual anchor count UTF-16 units. The comparable
// lengths are those of the linear spine, in order, for one rendering profile.
// An empty rendered section is distinct from an unmeasured one.
typedef struct {
    bool known, complete;
    unsigned percent;
    double fraction;
} RBReadingProgress;

static inline RBReadingProgress RBMeasureReading(const uint64_t *units, size_t count,
                                                size_t index, uint64_t anchor, bool finished) {
    const RBReadingProgress unknown = {false, false, 0, 0};
    if (!count || count > 20000 || index >= count) return unknown;
    // Explicit completion is meaningful even on a single-screen book whose
    // first and last pages have the same manual anchor.
    if (finished && index == count - 1) return (RBReadingProgress){true, true, 100, 1};
    if (!units) return unknown;

    uint64_t total = 0, read = 0;
    for (size_t i = 0; i < count; ++i) {
        // UINT64_MAX marks a missing measurement. ARMv7 render lengths are
        // bounded by UINT32_MAX, so 20,000 lengths times 100 fit in uint64_t.
        if (units[i] > UINT32_MAX) return unknown;
        if (i == index) read = total + (anchor > units[i] ? units[i] : anchor);
        total += units[i];
    }
    if (!total) return unknown;
    unsigned percent = (unsigned)((read * 100) / total);
    double fraction = (double)read / (double)total;
    // A clamped offset or float rounding alone must never indicate completion.
    if ((float)fraction == 1) fraction = 1.0 - FLT_EPSILON / 2.0;
    return (RBReadingProgress){true, false, percent > 99 ? 99 : percent, fraction};
}
#endif
