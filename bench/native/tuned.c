#include <math.h>
#include <stdio.h>
#include <stdlib.h>
static inline int min(int a, int b){return a < b ? a : b;}
static inline int max(int a, int b){return a > b ? a : b;}
#include <stdint.h>
__attribute__((noinline)) static int count_columns(int bits, int r, int h, int end){
    int mid=1<<(bits-1), mask=(1<<bits)-1, total=0;
    for(int i=0;i<end;i++) {
        int x=(i&mask)-mid, y=(i>>bits)-mid, a=x+3, b=y-5;
        int sphere=r*r-x*x-y*y, hole=h*h-min(a*a,b*b);
        int z=(int)sqrtf((float)max(0,sphere)), d=(int)sqrtf((float)max(0,hole));
        int lo=max(-z,-mid), hi=min(z,mid-1);
        int cut=hole<0 ? 0 : max(0,min(hi,d-7)-max(lo,-d-7)+1);
        total += ((sphere<0) | (a*a+b*b<=h*h)) ? 0 : hi-lo+1-cut;
    }
    return total;
}
int64_t tuned(int64_t bits, int64_t r, int64_t h){
    if(bits<1 || bits>9 || r<0 || r>256 || h<0 || h>256) return 1;
    return count_columns(bits,r,h,1<<(2*bits));
}
