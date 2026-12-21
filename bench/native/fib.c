#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
static int64_t fib(int64_t n) {
    return n < 2 ? n : fib(n - 1) + fib(n - 2);
}
int main(int argc, char **argv) {
    if (argc != 2) return 1;
    int64_t n = strtoll(argv[1], 0, 10);
    if (n < 0 || n > 92) return 1;
    printf("%lld\n", (long long)fib(n));
}
