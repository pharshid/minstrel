#include "../RBListeningPolicy.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static unsigned passed;
#define CHECK(x) do { assert(x); ++passed; } while(0)

int main(void) {
    RBListeningPolicy p={0};
    CHECK(p.mode==RBSleepOff&&p.rewindSeconds==0);
    CHECK(!RBSleepConsume(&p,100,10,false));
    CHECK(RBSleepArm(&p,RBSleepCountdown,900,100,10));
    CHECK(RBSleepRemaining(&p,101,11)==899);
    CHECK(RBSleepRemaining(&p,550,460)==450);
    CHECK(!RBSleepConsume(&p,999,909,false));
    CHECK(RBSleepConsume(&p,1000,910,false));
    CHECK(p.mode==RBSleepOff&&!p.stoppedAtBoundary);
    CHECK(!RBSleepConsume(&p,1001,911,false));
    // Clock jumps and sleep. No rewind if an input clock is invalid.
    CHECK(RBSleepArm(&p,RBSleepCountdown,60,100,100));
    CHECK(RBSleepRemaining(&p,1,120)==40);
    CHECK(RBSleepConsume(&p,1,160,false));
    CHECK(RBSleepArm(&p,RBSleepCountdown,60,100,100));
    CHECK(RBSleepConsume(&p,160,100,false));
    CHECK(RBSleepArm(&p,RBSleepCountdown,60,100,100));
    CHECK(!RBSleepConsume(&p,NAN,100,false));
    CHECK(!RBSleepArm(&p,RBSleepCountdown,-1,100,100));
    CHECK(!RBSleepArm(&p,RBSleepCountdown,NAN,100,100));
    CHECK(!RBSleepArm(&p,RBSleepCountdown,7201,100,100));
    CHECK(!RBSleepArm(&p,RBSleepCountdown,30,100,-1));
    CHECK(p.mode==RBSleepCountdown&&p.duration==60);
    RBSleepCancel(&p);
    CHECK(!RBSleepConsume(&p,10000,10000,true));
    // A replacement timer replaces its old deadline; crossing a normal
    // chapter boundary does not expire a non-due countdown.
    CHECK(RBSleepArm(&p,RBSleepCountdown,15,100,100));
    CHECK(RBSleepArm(&p,RBSleepCountdown,30,102,102));
    CHECK(!RBSleepConsume(&p,115,115,true));
    CHECK(RBSleepConsume(&p,132,132,true));
    CHECK(p.stoppedAtBoundary&&p.mode==RBSleepOff);
    // Re-arming a countdown while parked at an earlier section end must
    // not lose the special resume/advance intent if it expires paused.
    CHECK(RBSleepArm(&p,RBSleepCountdown,10,140,140));
    CHECK(RBSleepConsume(&p,150,150,false)&&p.stoppedAtBoundary);

    RBListeningSeeked(&p);
    CHECK(!p.stoppedAtBoundary);
    CHECK(RBSleepArm(&p,RBSleepSectionEnd,0,100,100));
    CHECK(!RBSleepConsume(&p,99999,99999,false));
    CHECK(RBSleepConsume(&p,100000,100000,true));
    CHECK(!RBSleepConsume(&p,100001,100001,true));
    // Rewind is an explicit, one-use source-position ticket.
    RBRewindSet(&p,15);
    RBRewindNotePause(&p,100,10,40);
    CHECK(RBRewindConsume(&p,104,14,40)==0);
    CHECK(!p.rewindPending);
    RBRewindNotePause(&p,100,10,40);
    CHECK(RBRewindConsume(&p,105,15,40)==15);
    CHECK(RBRewindConsume(&p,106,16,40)==0);
    RBRewindNotePause(&p,100,10,3);
    CHECK(RBRewindConsume(&p,110,20,3)==3);
    RBRewindNotePause(&p,100,10,40);
    CHECK(RBRewindConsume(&p,110,20,41)==0);
    RBRewindNotePause(&p,100,10,40);RBListeningSeeked(&p);
    CHECK(RBRewindConsume(&p,110,20,40)==0);
    RBRewindNotePause(&p,100,10,40);
    CHECK(RBRewindConsume(&p,1,16,40)==15);
    RBRewindNotePause(&p,100,10,40);
    CHECK(RBRewindConsume(&p,110,10,40)==15);
    RBRewindNotePause(&p,100,10,40);
    CHECK(RBRewindConsume(&p,NAN,20,40)==0);
    RBRewindNotePause(&p,100,10,40);
    CHECK(RBRewindConsume(&p,110,20,NAN)==0);
    RBRewindSet(&p,999);
    CHECK(p.rewindSeconds==0);
    RBRewindNotePause(&p,100,10,40);
    CHECK(RBRewindConsume(&p,110,20,40)==0);
    RBRewindSet(&p,30);RBRewindNotePause(&p,100,10,40);
    CHECK(RBSleepArm(&p,RBSleepCountdown,90,100,10));
    RBListeningBookChanged(&p);
    CHECK(p.mode==RBSleepOff&&!p.rewindPending&&!p.stoppedAtBoundary&&p.rewindSeconds==30);
    CHECK(RBRewindConsume(&p,110,20,40)==0);
    CHECK(RBSleepArm(&p,RBSleepSectionEnd,0,100,10));
    CHECK(RBSleepArm(&p,RBSleepOff,0,100,10));
    CHECK(!RBSleepConsume(&p,110,20,true));
    printf("Listening policy: %u checks passed\n",passed);
    return 0;
}
