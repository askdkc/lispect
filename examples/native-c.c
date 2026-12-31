#include <stdio.h>

static __attribute__((noinline)) long sum(int n) {
    long value = 0;
    for (int i = 0; i < n; ++i)
        value += i;
    return value;
}

int main(int argc, char **argv) {
    (void)argv;
    printf("argc=%d sum=%ld\n", argc, sum(argc));
    return 0;
}
