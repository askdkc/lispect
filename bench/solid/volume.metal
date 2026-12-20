#include <metal_stdlib>
using namespace metal;
kernel void volume(constant uint4 &params [[buffer(0)]],
                   device uint *partials [[buffer(1)]],
                   uint i [[thread_position_in_grid]],
                   uint lane [[thread_index_in_simdgroup]],
                   uint width [[threads_per_simdgroup]]) {
    uint bits=params.x, mask=(1u<<bits)-1;
    int mid=1<<(bits-1), r=int(params.y), h=int(params.z);
    int x=int(i&mask)-mid, y=int((i>>bits)&mask)-mid, z=int(i>>(2*bits))-mid;
    int a=x+3, b=y-5, c=z+7;
    uint inSolid = x*x+y*y+z*z<=r*r && a*a+b*b>h*h && b*b+c*c>h*h && c*c+a*a>h*h;
    uint count=simd_sum(inSolid);
    if (!lane) partials[i/width] = count;
}
