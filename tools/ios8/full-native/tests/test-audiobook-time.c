#include "../RBAudiobookTime.h"
#include <assert.h>
int main(void) {
    assert(RBAudiobookPosition(61.125,120,1)==61.125);
    assert(RBAudiobookPosition(NAN,120,1)==0);
    assert(RBAudiobookPosition(10,INFINITY,1)==0);
    assert(RBAudiobookPosition(120,120,1)==0);
    assert(RBAudiobookPosition(125,120,0)==120);
    assert(RBAudiobookPosition(-2,120,0)==0);
    assert(RBAudiobookFraction(30,120)==0.25);
    assert(RBAudiobookFraction(121,120)==1);
    assert(RBAudiobookFraction(30,0)==0);
    assert(RBAudiobookTimeForFraction(0.25,120)==30);
    assert(RBAudiobookTimeForFraction(2,120)==120);
    assert(RBAudiobookTimeForFraction(-1,120)==0);
    assert(RBAudiobookTimeForFraction(NAN,120)==0);
    assert(RBAudiobookTimeForFraction(0.5,INFINITY)==0);
}
