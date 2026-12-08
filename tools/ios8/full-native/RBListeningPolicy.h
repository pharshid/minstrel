#ifndef RB_LISTENING_POLICY_H
#define RB_LISTENING_POLICY_H
// Foundation-free, deterministic main-thread policy. No timers, audio
// objects or I/O. The reader supplies both wall and monotonic clocks.
#include <stdbool.h>
#include <math.h>

typedef enum {
    RBSleepOff=0, RBSleepCountdown=1, RBSleepSectionEnd=2
} RBSleepMode;

typedef struct {
    RBSleepMode mode;
    double wallDeadline, uptimeDeadline, duration;
    unsigned rewindSeconds;
    bool rewindPending, stoppedAtBoundary;
    double pauseWall, pauseUptime, pausePosition;
} RBListeningPolicy;

static inline bool RBValidPolicyClocks(double wall,double uptime) {
    return isfinite(wall)&&isfinite(uptime)&&uptime>=0;
}
static inline void RBSleepCancel(RBListeningPolicy *p) {
    p->mode=RBSleepOff;p->wallDeadline=0;p->uptimeDeadline=0;p->duration=0;
}
static inline bool RBSleepArm(RBListeningPolicy *p,RBSleepMode mode,double seconds,double wall,double uptime) {
    if(mode==RBSleepOff){RBSleepCancel(p);return true;}
    if(mode==RBSleepSectionEnd){RBSleepCancel(p);p->mode=mode;return true;}
    if(mode!=RBSleepCountdown||!RBValidPolicyClocks(wall,uptime)||!isfinite(seconds)||seconds<1||seconds>7200)return false;
    double wd=wall+seconds,ud=uptime+seconds;
    if(!isfinite(wd)||!isfinite(ud)||wd<=wall||ud<=uptime)return false;
    p->mode=mode;p->duration=seconds;p->wallDeadline=wd;p->uptimeDeadline=ud;return true;
}
static inline double RBSleepRemaining(const RBListeningPolicy *p,double wall,double uptime) {
    if(p->mode!=RBSleepCountdown)return 0;
    if(!RBValidPolicyClocks(wall,uptime))return p->duration;
    // The monotonic deadline protects against backward wall-clock changes;
    // wall time catches suspension on old devices whose uptime stops asleep.
    return fmax(0,fmin(p->duration,fmin(p->wallDeadline-wall,p->uptimeDeadline-uptime)));
}
static inline bool RBSleepConsume(RBListeningPolicy *p,double wall,double uptime,bool sectionEnded) {
    bool expired=(p->mode==RBSleepSectionEnd&&sectionEnded)||
        (p->mode==RBSleepCountdown&&RBSleepRemaining(p,wall,uptime)<=0);
    if(expired){RBSleepCancel(p);if(sectionEnded)p->stoppedAtBoundary=true;}
    return expired;
}
static inline void RBRewindSet(RBListeningPolicy *p,unsigned seconds) {
    p->rewindSeconds=(seconds==5||seconds==10||seconds==15||seconds==30)?seconds:0;
}
static inline void RBRewindCancel(RBListeningPolicy *p) {
    p->rewindPending=false;p->pauseWall=0;p->pauseUptime=0;p->pausePosition=0;
}
static inline void RBListeningBookChanged(RBListeningPolicy *p) {
    RBSleepCancel(p);RBRewindCancel(p);p->stoppedAtBoundary=false;
}
static inline void RBListeningSeeked(RBListeningPolicy *p) {
    RBRewindCancel(p);p->stoppedAtBoundary=false;
}
static inline void RBRewindNotePause(RBListeningPolicy *p,double wall,double uptime,double position) {
    RBRewindCancel(p);
    if(!RBValidPolicyClocks(wall,uptime)||!isfinite(position)||position<0)return;
    p->rewindPending=true;p->pauseWall=wall;p->pauseUptime=uptime;p->pausePosition=position;
}
static inline double RBRewindConsume(RBListeningPolicy *p,double wall,double uptime,double position) {
    double amount=0;
    // Only an explicit pause at the same source position is eligible.
    // Wait five elapsed seconds; a short play/pause gesture does not jump.
    if(p->rewindPending&&RBValidPolicyClocks(wall,uptime)&&isfinite(position)&&position>=0&&
       fabs(position-p->pausePosition)<=.25&&
       fmax(wall-p->pauseWall,uptime-p->pauseUptime)>=5)
        amount=fmin(position,p->rewindSeconds);
    RBRewindCancel(p);return amount;
}
#endif
