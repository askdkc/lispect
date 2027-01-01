// Standalone index oracle for the exact host mask consumed by MLX.
#include "lispect-window.h"
#include <cassert>
#include <cstdio>
#include <limits>

static void verify(bool contiguous) {
    uint64_t count=0, positions=0;
    size_t variants=1;
    for (size_t n=1; n<=(contiguous ? 12 : 9); ++n) {
        if (!contiguous) variants*=3;
        std::vector<int64_t> ids(n);
        std::vector<uint8_t> data(n*n+2, 0x99);
        std::vector<uint32_t> packed(n*2+2, UINT32_MAX);
        for (size_t c=0; c<variants; ++c) {
            size_t code=c;
            for (size_t p=0; p<n; ++p) {
                if (contiguous) {
                    ids[p]=p ? ids[p-1]+(code&1) : 0;
                    if (p) code>>=1;
                } else {
                    ids[p]=code%3;
                    code/=3;
                }
            }
            for (size_t w=1; w<=n+(contiguous ? 0 : 2); ++w) {
                ++count;
                auto m=data.data()+1;
                auto p=packed.data()+1;
                lispect_window::fill(ids,w,m);
                lispect_window::pack(ids,w,p);
                assert(data.front()==0x99 && data.back()==0x99);
                assert(packed.front()==UINT32_MAX && packed.back()==UINT32_MAX);
                for (size_t i=0; i<n; ++i) {
                    assert(p[2*i] <= i && p[2*i+1] < n);
                    for (size_t j=0; j<n; ++j) {
                        ++positions;
                        assert(m[i*n+j]==(j<=i && i-j<w && ids[j]==ids[i]));
                        assert(m[i*n+j]==(p[2*i]<=j && j<=i && p[2*j+1]==p[2*i+1]));
                    }
                }
            }
        }
        if (contiguous) variants*=2;
    }
    assert(count==(contiguous ? 45057 : 310005));
    assert(positions==(contiguous ? 5697549 : 22962681));
    std::printf("%llu cases %llu ordered positions\n",
                (unsigned long long)count,(unsigned long long)positions);
}

int main() {
    verify(true);
    verify(false);
    auto max=std::numeric_limits<int64_t>::max();
    assert(lispect_window::elements(1,16384,max)==268435456);
    for (auto args:std::vector<std::vector<int64_t>>{
                {1,3,0},{1,3,-1},{0,3,1},{1,0,1},{1,16385,2},{max,max,max},{max,1,1}}) {
        try {
            lispect_window::elements(args[0],args[1],args[2]);
            return 1;
        } catch (const std::invalid_argument&) {}
    }
}
