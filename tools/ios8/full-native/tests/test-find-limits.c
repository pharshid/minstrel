#include "../RBFindLimits.h"
#include <assert.h>

int main(void) {
    /* The 145-section reference book must not stop at an arbitrary 64-section cap. */
    uint32_t used = 0;
    for (unsigned chapter = 0; chapter < 145; ++chapter) {
        assert(chapter < RBFindChapterLimit);
        assert(RBFindSourceFits(32 * 1024, used));
        used += 32 * 1024;
    }
    assert(RBFindSourceFits(RBFindSourceLimit, 0));
    assert(!RBFindSourceFits(RBFindSourceLimit + 1, 0));
    assert(!RBFindSourceFits(UINT64_C(1) << 32, 0));
    assert(RBFindSourceFits(1, RBFindTotalSourceLimit - 1));
    assert(!RBFindSourceFits(2, RBFindTotalSourceLimit - 1));
    assert(!RBFindSourceFits(1, RBFindTotalSourceLimit));
    assert(!RBFindSourceFits(0, UINT32_MAX));
    return 0;
}
