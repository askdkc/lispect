#include <setjmp.h>
#include <stdint.h>
#include <stdio.h>
static jmp_buf target;
__attribute__((noinline)) static void visit(int fail) {
    if (fail) longjmp(target, 3);
}
__attribute__((noinline)) static uint64_t run(int n, uint64_t seed) {
    uint64_t value = seed, old = 0;
    for (int i = 0; i < n; ++i) {
        unsigned k = (unsigned)(i + n) & 31U;
        uint64_t x = value, y = old;
        old = value;
        value = ((x << k) ^ (y >> k)) + (i & 1 ? 257U : 19U);
        if ((value & 127U) == 0) value ^= 0x8000000000000001ULL;
    }
    int status = setjmp(target);
    if (!status) visit(n & 1);
    return (value & ~7ULL) ^ (old + status) ^ seed;
}
int main(void) {
    for (int n = 0; n != 128; ++n)
        printf("%llu\n", (unsigned long long)run(n, UINT64_MAX - 31U * n));
    return 0;
}
