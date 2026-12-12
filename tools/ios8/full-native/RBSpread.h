#ifndef RB_SPREAD_H
#define RB_SPREAD_H
#include <stdbool.h>
#include <stddef.h>

typedef enum { RBPageAutomatic, RBPageLeft, RBPageRight, RBPageCenter } RBPageSide;
typedef struct { bool fixed, linear, pairable; RBPageSide side; } RBPageSpec;
typedef struct { size_t begin, end; RBPageSide first; } RBSpread;

// Partition from the start to make forward, backward and direct jumps agree.
// [begin,end) is in reading order. A lone forced side has an implicit blank.
static inline RBSpread RBSpreadContaining(const RBPageSpec *pages, size_t count,
                                          size_t focus, bool rtl, bool facing) {
    RBPageSide leading = rtl ? RBPageRight : RBPageLeft;
    RBPageSide trailing = rtl ? RBPageLeft : RBPageRight;
    if (!pages || focus >= count) return (RBSpread){0,0,RBPageCenter};
    if (!facing) return (RBSpread){focus,focus+1,RBPageCenter};
    for (size_t i = 0; i < count; ) {
        RBPageSpec a = pages[i];
        RBSpread s = {i,i+1,RBPageCenter};
        if (a.fixed && a.linear && a.pairable && a.side != RBPageCenter) {
            if (a.side == trailing) s.first = trailing;
            else if (i || a.side == leading) {
                if (a.side == leading) s.first = leading;
                if (i+1 < count) {
                    RBPageSpec b = pages[i+1];
                    if (b.fixed && b.linear && b.pairable &&
                        (b.side == RBPageAutomatic || b.side == trailing)) {
                        s.first = leading;
                        ++s.end;
                    }
                }
            }
        }
        if (focus < s.end) return s;
        i = s.end;
    }
    return (RBSpread){0,0,RBPageCenter};
}
#endif
