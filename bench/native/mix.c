#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
int main(int argc, char **argv) {
    int64_t n = argc > 1 ? strtoll(argv[1], 0, 10) : 0;
    if (n < 0 || n >= 536870912) return 0;
    int64_t total = 0;
    for (int64_t i = 0; i < n; ++i) {
        int64_t x = (i * 1664525 + 1013904223) & 4294967295LL;
        total += x ^ (x >> 16);
    }
    printf("%lld\n", (long long)total);
}
