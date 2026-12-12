#include "../RBReadingProgress.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    const uint64_t single[] = {96};
    RBReadingProgress p = RBMeasureReading(single, 1, 0, 0, false);
    assert(p.known && !p.complete && p.percent == 0 && p.fraction == 0);
    p = RBMeasureReading(single, 1, 0, 0, true);
    assert(p.known && p.complete && p.percent == 100 && p.fraction == 1);
    p = RBMeasureReading(single, 1, 0, 48, false);
    assert(p.known && p.percent == 50 && p.fraction == .5);
    p = RBMeasureReading(single, 1, 0, UINT64_MAX, false);
    assert(p.known && !p.complete && p.percent == 99 && (float)p.fraction < 1);

    const uint64_t chapters[] = {20, 180, 600};
    p = RBMeasureReading(chapters, 3, 0, 0, true);
    assert(!p.complete && p.percent == 0);
    p = RBMeasureReading(chapters, 3, 0, 21, false);
    assert(p.known && p.fraction == .025 && p.percent == 2);
    p = RBMeasureReading(chapters, 3, 1, 80, false);
    assert(p.known && p.percent == 12 && p.fraction == .125);
    p = RBMeasureReading(chapters, 3, 2, 0, false);
    assert(!p.complete && p.percent == 25 && p.fraction == .25);
    p = RBMeasureReading(chapters, 3, 2, 300, true);
    assert(p.complete && p.percent == 100);

    const uint64_t unknown[] = {50, UINT64_MAX}, empty[] = {0, 0};
    assert(!RBMeasureReading(unknown, 2, 0, 12, false).known);
    assert(!RBMeasureReading(empty, 2, 1, 0, false).known);
    assert(!RBMeasureReading(NULL, 2, 1, 0, false).known);
    assert(!RBMeasureReading(single, 1, 1, 0, true).known);
    assert(!RBMeasureReading(single, 0, 0, 0, true).known);
    assert(!RBMeasureReading(single, 20001, 0, 0, false).known);

    const uint64_t large[] = {UINT32_MAX, UINT32_MAX, UINT32_MAX, UINT32_MAX};
    p = RBMeasureReading(large, 4, 3, 0, false);
    assert(p.known && p.percent == 75 && p.fraction == .75);
    p = RBMeasureReading(large, 4, 3, UINT32_MAX - 1, false);
    assert(p.known && !p.complete && p.percent == 99 && (float)p.fraction < 1);
    puts("Manual reading progress tests passed");
    return 0;
}
