// Link the identical client to either producer. Only the loop is timed.
#import <Foundation/Foundation.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

extern unsigned long probe(id);
extern unsigned long matches(id, id);
extern unsigned long barrier(id, id __weak *);
extern id give(id) __attribute__((ns_returns_retained));

static unsigned int dropped;
@interface Account : NSObject
@property(nonatomic, assign) int key;
@end
@implementation Account
- (void)dealloc { dropped = 10 * dropped + _key; }
@end

static void lifetime(void) {
    __weak id weakA = nil, weakB = nil;
    __attribute__((objc_precise_lifetime)) id owned;
    @autoreleasepool {
        __attribute__((objc_precise_lifetime)) Account *x = [Account new];
        x.key = 1;
        weakA = x;
        @autoreleasepool {
            __attribute__((objc_precise_lifetime)) Account *y = [Account new];
            y.key = 2;
            weakB = y;
            if (!matches(x, x) || matches(x, y) || !barrier(x, &weakA) || barrier(x, &weakB)) abort();
            owned = give(x);
            if (owned != weakA || dropped) abort();
        }
        if (dropped != 2 || weakB || !weakA || barrier(x, &weakB)) abort();
    }
    if (dropped != 2 || !weakA || !owned) abort();
    owned = nil;
    if (dropped != 21 || weakA || weakB) abort();
}

int main(int argc, char **argv) {
    @autoreleasepool {
        lifetime();
        int n = argc > 1 ? atoi(argv[1]) : 1000000;
        NSObject *a = [NSObject new], *b = [NSObject new];
        unsigned long sum = 0;
        uint64_t t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        for (int i = 0; i < n; ++i) {
            NSObject *v = (i & 1) ? a : b;
            sum += (probe(v) == (uintptr_t)(__bridge void *)v) + matches(a, v);
        }
        t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t;
        if (sum != n + n / 2) abort();
        printf("%u %lu %llu\n", dropped, sum, (unsigned long long)t);
    }
}
