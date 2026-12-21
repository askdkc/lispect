#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
extern int64_t tuned(int64_t,int64_t,int64_t);
int main(int argc, char **argv) {
    int n = atoi(argv[1]);
    int64_t total=0;
    for(int i=0;i<n;i++) total+=tuned(9,209+(i&15),41+(i&15));
    printf("%lld\n", (long long)total);
}
