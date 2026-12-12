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
    assert(RBFindPlan(1, RBFindTotalSourceLimit, 2, 0) == RBFindDefer);
    assert(RBFindPlan(UINT64_MAX, 0, 0, 0) == RBFindSkip);
    assert(RBFindRemotePlan(RBFindSourceLimit, RBFindRecordLimit, 0) == RBFindScan);
    assert(RBFindRemotePlan(RBFindSourceLimit+1, 100, 0) == RBFindSkip);
    assert(RBFindRemotePlan(100, RBFindRecordLimit+1, 0) == RBFindSkip);
    assert(RBFindRemotePlan(UINT64_MAX, 1, 0) == RBFindSkip);
    assert(RBFindRemotePlan(1, UINT64_MAX, 0) == RBFindSkip);
    assert(RBFindRemotePlan(0, 100, 0) == RBFindSkip);
    assert(RBFindRemotePlan(100, 0, 0) == RBFindSkip);
    assert(RBFindRemotePlan(100, 200, RBFindTotalSourceLimit-200) == RBFindScan);
    assert(RBFindRemotePlan(100, 201, RBFindTotalSourceLimit-200) == RBFindDefer);
    assert(RBFindRemotePlan(201, 100, RBFindTotalSourceLimit-200) == RBFindDefer);
    assert(RBFindRemotePlan(100, 100, UINT32_MAX) == RBFindDefer);
    assert(RBFindWindowEnd(5, 6) == 6);
    assert(RBFindWindowEnd(UINT32_MAX-1, UINT32_MAX) == UINT32_MAX);
    assert(RBFindWindowEnd(33, RBFindUnitLimit) == RBFindWindow+33);
    uint32_t chapters=0, hits=0, batches=1;
    for (unsigned index=0; index<301; index++) {
        if (RBFindPlan(1, chapters, chapters, hits) == RBFindDefer) {
            assert(index == 256);
            ++batches;
            chapters=hits=0;
        }
        ++chapters;
        if(index==300)for(unsigned i=0; i<201; ++i) {
            if(RBFindPlan(1, chapters, chapters, hits) == RBFindDefer) {
                assert(i==100 || i==200);
                ++batches;
                chapters=hits=0;
            }
            ++hits;
        }
    }
    assert(batches==4 && hits==1);
    return 0;
}
