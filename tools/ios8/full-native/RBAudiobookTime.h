#ifndef RB_AUDIOBOOK_TIME_H
#define RB_AUDIOBOOK_TIME_H
#include <math.h>
// Persisted and requested positions use source seconds regardless of playback rate.
static inline double RBAudiobookPosition(double seconds,double duration,int restoring) {
    if(!isfinite(seconds)||!isfinite(duration)||duration<=0||seconds<=0)return 0;
    if(seconds>=duration)return restoring?0:duration;
    return seconds;
}
static inline double RBAudiobookFraction(double seconds,double duration) {
    return isfinite(duration)&&duration>0?RBAudiobookPosition(seconds,duration,0)/duration:0;
}
static inline double RBAudiobookTimeForFraction(double fraction,double duration) {
    if(!isfinite(fraction)||!isfinite(duration)||duration<=0)return 0;
    return RBAudiobookPosition(fmin(1,fmax(0,fraction))*duration,duration,0);
}
#endif
