#include "../RBAudiobookTime.h"
#include <assert.h>
int main(void) {
    assert(RBAudiobookPosition(61.125,120,1)==61.125);
    assert(RBAudiobookPosition(NAN,120,1)==0);
    assert(RBAudiobookPosition(10,INFINITY,1)==0);
    assert(RBAudiobookPosition(120,120,1)==0);
    assert(RBAudiobookPosition(125,120,0)==120);
    assert(RBAudiobookPosition(-2,120,0)==0);
}
