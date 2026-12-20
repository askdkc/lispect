#define LISPECT_PARALLEL
#define main unused_main
#include "lispect.h"
#undef main
static V entry(V s, V *a) { return s; }
int main(void){
 for(int i=0;i<1048576;++i){
    int d=w_root20(w_num(i)).n;
    if(d<0 || d>1023 || d*d>i || (d+1)*(d+1)<=i || p_root20(num(i)).n!=d) return 1;
 }
 puts("1048576 exact roots");
}
