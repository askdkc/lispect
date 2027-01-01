#import "Token.h"
#include <inttypes.h>
#include <time.h>

extern uint64_t loopZero(uint64_t n);
extern uint64_t loopOwned(uint64_t n);
extern LPToken *claimOther(LPToken *) __attribute__((ns_returns_retained));

static uint64_t now(void) {
    struct timespec t;
    clock_gettime(CLOCK_UPTIME_RAW, &t);
    return (uint64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

static int check(void) {
    LPReset();
    for (uint64_t i = 0; i < 1000; ++i) {
        __weak LPToken *outer;
        __weak LPToken *inner;
        @autoreleasepool {
            __attribute__((objc_precise_lifetime)) LPToken *x = [LPToken newItem:1];
            outer = x;
            @autoreleasepool {
                LPToken *y = claimOther(x);
                inner = y;
                if (!y || x == y || y.number != 2 || inner != y) return 1;
                if ((LPAddress(x) | LPAddress(y)) & (UINT64_C(1) << 63)) return 2;
            }
            if (inner || outer != x || LPDestroyed() != 2*i + 1) return 3;
        }
        if (outer || LPDestroyed() != 2*i + 2) return 4;
    }
    printf("%" PRIu64 " %" PRIu64 " %" PRIu64 "\n", LPCreated(), LPDestroyed(), LPOrder());
    return 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 1) return check();
        uint64_t n = strtoull(argv[1], 0, 10);
        LPReset();
        uint64_t ns, s, before;
        @autoreleasepool {
            uint64_t start = now();
            s = argc == 3 ? loopOwned(n) : loopZero(n);
            ns = now() - start;
            before = LPDestroyed();
        }
        if (s != n*(n-1)/2 || LPCreated() != n || LPDestroyed() != n) return 5;
        printf("%" PRIu64 " %" PRIu64 " %" PRIu64 " %" PRIu64 "\n", s, before, LPOrder(), ns);
    }
    return 0;
}
