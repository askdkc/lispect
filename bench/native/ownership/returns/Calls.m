#import "Token.h"

// The +0 case immediately claims a non-tagged, newly allocated receiver.
__attribute__((noinline))
uint64_t loopZero(uint64_t count) {
    uint64_t total = 0;
    for (uint64_t i = 0; i < count; ++i) total += LPRead([LPToken issue:i]);
    return total;
}

__attribute__((noinline))
uint64_t loopOwned(uint64_t count) {
    uint64_t total = 0;
    for (uint64_t i = 0; i < count; ++i) total += LPRead([LPToken newItem:i]);
    return total;
}

__attribute__((noinline,ns_returns_retained))
LPToken *claimOther(LPToken *old) { return [LPToken different:old]; }
