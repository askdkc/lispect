/* Check every load width at a protected page, and both ends of the
   half-open interval with an independent, high-bit-first oracle. */
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/mman.h>
#include <unistd.h>

typedef uint64_t (*cycle)(const uint8_t *,uint64_t);
extern uint64_t table1(const uint8_t *,uint64_t);
extern uint64_t table4(const uint8_t *,uint64_t);
extern uint64_t table8(const uint8_t *,uint64_t);
extern uint64_t table16(const uint8_t *,uint64_t);
extern uint64_t table32(const uint8_t *,uint64_t);
extern uint64_t table256(const uint8_t *,uint64_t);
extern uint64_t required(uint64_t,uint64_t,uint64_t);
extern uint32_t capped(const uint8_t *);
extern uint32_t partial(const uint8_t *);
extern uint32_t maximum(const uint8_t *);

static uint64_t rank(uint64_t n,uint64_t mask) {
    uint64_t result=0;
    for (int i=63; i>=0; --i) {
        uint64_t bit=UINT64_C(1)<<i;
        if (n&bit) {
            if (!(mask&bit)) {
                unsigned free_bits=(unsigned)i-__builtin_popcountll(mask&(bit-1));
                result+=UINT64_C(1)<<free_bits;
            }
        } else if (mask&bit) break;
    }
    return result;
}

int main(void) {
    const size_t page=sysconf(_SC_PAGESIZE);
    assert(page >= 8192);
    uint8_t *ptr=mmap(NULL,2*page,PROT_READ|PROT_WRITE,MAP_ANON|MAP_PRIVATE,-1,0);
    assert(ptr!=MAP_FAILED && !mprotect(ptr+page,page,PROT_NONE));
    cycle functions[]={table1, table4, table8, table16, table32, table256};
    size_t widths[]={1,4,8,16,32,256};
    for (size_t i=0; i<page; ++i) ptr[i]=(i*75+3) & 255;
    for (size_t i=0; i<6; ++i) {
        assert(functions[i](NULL,0)==0);
        for (uint64_t j=0; j<1024; ++j) {
            uint64_t n=j<512 ? j : UINT64_MAX-(j-512);
            size_t active=n<widths[i] ? (size_t)n : widths[i];
            const uint8_t *array=ptr+page-active;
            __uint128_t expected=0;
            for (size_t k=0; k<active; ++k)
                expected+=(__uint128_t)array[k]*((n-1-k)/widths[i]+1);
            assert(functions[i](array,n)==(uint64_t)expected);
        }
    }
    for (unsigned v=0; v<256; ++v) {
        for (size_t i=0; i<8192; ++i) ptr[page-i-1]=(uint8_t)v;
        assert(capped(ptr+page-64)==(v*64>3001 ? 3001 : v*64));
        assert(partial(ptr+page-129)==(v*129>16387 ? 16387 : v*129));
        assert(maximum(ptr+page-8192)==v*8192);
    }
    munmap(ptr,2*page);
    unsigned cases=0;
    for (int j=0; j<64; j++) for (int k=0; k<64; k++) {
        uint64_t p=UINT64_C(1)<<j,q=UINT64_C(1)<<k;
        uint64_t masks[]={p,~p,p|q,~(p|q),p-1,~(p-1),0,UINT64_MAX};
        uint64_t ends[]={0,1,p-1,p,p+1,q-1,q,q+1,UINT64_MAX-1,UINT64_MAX};
        for (int i=0; i<8; ++i) for (int a=0; a<10; ++a) for (int b=0; b<10; ++b) {
            uint64_t l=ends[a],h=ends[b];
            uint64_t expected=l<h ? rank(h,masks[i])-rank(l,masks[i]) : 0;
            assert(required(l,h,masks[i])==expected);
            ++cases;
        }
    }
    printf("%u exact bit boundaries, six periodic tables and three saturating lengths\n",cases);
}
