// Benchmark only. Use the private f0 ABI of Lispect 0.7 on one thread.
#define main lispect_main
#include "lispect.h"
#ifdef LOCAL_SLOTS
// Only for this leaf function. No closures, GC, calls or escaping objects.
#define enter(n) ((V[n]){0})
#define leave(slots, value) (value)
#endif
#include "counts.c"
#undef main

// Astrally has already materialized both arrays. Neither is modified.
// At most UINT32_MAX pixels, so the low count cannot carry into the high count.
uint64_t counts(const unsigned char *frame, const unsigned char *half, uint32_t n) {
    uint64_t total = 0;
    for (uint32_t i = 0; i < n; i++) {
        uint32_t rgb[3];
        uint16_t alpha;
        memcpy(rgb, frame + (size_t)i * 16, sizeof(rgb));
        memcpy(&alpha, half + (size_t)i * 8 + 6, sizeof(alpha));
        total += (uint64_t)f0(num(0), (V[]){num(rgb[0]), num(rgb[1]), num(rgb[2]), num(alpha)}).n;
    }
    return total;
}
