#include <math.h>
// Persisted and requested positions use source seconds regardless of playback rate.
static inline double RBAudiobookPosition(double seconds,double duration,int restoring) {
    if(!isfinite(seconds)||!isfinite(duration)||duration<=0||seconds<=0)return 0;
    if(seconds>=duration)return restoring?0:duration;
    return seconds;
}
