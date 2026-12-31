#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#ifdef MIX_NEON
#include <arm_neon.h>
#endif

int main(int argc, char **argv) {
    int64_t n = argc > 1 ? strtoll(argv[1], 0, 10) : 0;
    if (n < 0 || n >= 536870912) return 0;
    int64_t total = 0;
    int64_t i = 0;
#ifdef MIX_NEON
    // Advance four mixed counters modulo 2^32. Widen before adding pairs.
    const uint32x4_t lanes = {0, 1, 2, 3};
    uint32x4_t x = vmlaq_n_u32(vdupq_n_u32(1013904223), lanes, 1664525);
    uint64x2_t sums = vdupq_n_u64(0);
    for (; i + 4 <= n; i += 4) {
        sums = vpadalq_u32(sums, veorq_u32(x, vshrq_n_u32(x, 16)));
        x = vaddq_u32(x, vdupq_n_u32(4 * 1664525));
    }
    total = vaddvq_u64(sums);
#endif
    for (; i < n; ++i) {
        int64_t x = (i * 1664525 + 1013904223) & 4294967295LL;
        total += x ^ (x >> 16);
    }
    printf("%lld\n", (long long)total);
}
