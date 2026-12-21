#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
int main(int argc, char **argv) {
    if (argc != 4) return 1;
    int64_t bits = strtoll(argv[1],0,10), radius = strtoll(argv[2],0,10), bore = strtoll(argv[3],0,10);
    if (bits < 1 || bits > 9 || radius < 0 || radius > 256 || bore < 0 || bore > 256) return 1;
    int64_t side = 1LL << bits, mid = side >> 1, mask = side-1;
    int64_t r2 = radius*radius, h2 = bore*bore, total = 0;
    for (int64_t i = 0; i < (1LL << (3*bits)); ++i) {
        int64_t x = (i&mask)-mid, y = ((i>>bits)&mask)-mid, z = (i>>(2*bits))-mid;
        int64_t a = x+3, b = y-5, c = z+7;
        total += x*x+y*y+z*z <= r2 && a*a+b*b > h2 && b*b+c*c > h2 && c*c+a*a > h2;
    }
    printf("%lld\n", (long long)total);
}
