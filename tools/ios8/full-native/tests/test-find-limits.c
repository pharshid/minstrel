#include "../RBFindLimits.h"
#include <assert.h>

int main(void) {
    assert(RBFindSourceFits(RBFindSourceLimit, 0));
    assert(!RBFindSourceFits(RBFindSourceLimit + 1, 0));
    assert(!RBFindSourceFits(UINT64_C(1) << 32, 0));
    assert(RBFindSourceFits(1, RBFindTotalSourceLimit - 1));
    assert(!RBFindSourceFits(2, RBFindTotalSourceLimit - 1));
    assert(!RBFindSourceFits(1, RBFindTotalSourceLimit));
    assert(!RBFindSourceFits(0, UINT32_MAX));
    return 0;
}
