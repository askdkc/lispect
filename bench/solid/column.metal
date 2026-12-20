#include <metal_stdlib>
using namespace metal;
inline int root(int v) {
    int n=0;
    for(int step=512;step;step>>=1) {
        int j=n+step;
        if(j*j<=v)n=j;
    }
    return n;
}
kernel void lp_main(constant uint4 &p [[buffer(0)]], device uint *output [[buffer(1)]],
                    uint i [[thread_position_in_grid]], uint lane [[thread_index_in_simdgroup]],
                    uint width [[threads_per_simdgroup]]) {
    int halfSide=1<<(p.x-1);
    int x=int(i&((1<<p.x)-1))-halfSide, y=int(i>>p.x)-halfSide;
    int a=x+3,b=y-5, r=int(p.y), h=int(p.z);
    int dz2=r*r-x*x-y*y, hole=h*h-min(a*a,b*b);
    int z=root(max(0,dz2)), d=root(max(0,hole));
    int start=max(-z,-halfSide), end=min(z,halfSide-1);
    int removed=hole<0?0:max(0,min(end,-7+d)-max(start,-7-d)+1);
    uint v=dz2<0||a*a+b*b<=h*h ? 0 : end-start+1-removed;
    uint total=simd_sum(v);
    if(!lane)output[i/width]=total;
}
