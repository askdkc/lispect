/* Verify rounding and flags separately from the performance driver. */
#pragma STDC FENV_ACCESS ON
#include <assert.h>
#include <fenv.h>
#include <stdint.h>
#include <string.h>

extern void float_map(double *,const double *,size_t);
extern void float_map_ctl(double *,const double *,size_t);
extern unsigned fp_effect_count(void);
static double reference(double x) {
    volatile double sum=x+1.0;
    return sum*2.0;
}
int main(void) {
    double src[4099],dst[4099],expected[4099];
    uint64_t state=443;
    int saved=fegetround();
    int modes[]={FE_TONEAREST, FE_UPWARD, FE_DOWNWARD, FE_TOWARDZERO};
    for (int k=0; k<4; ++k) {
        assert(fesetround(modes[k])==0);
        for (int c=0; c<16; ++c) {
            for (int i=0; i<4099; ++i) {
                state=state*UINT64_C(6364136223846793005)+1;
                memcpy(src+i,&state,8);
            }
            src[c]=0.0;
            src[c+16]=-0.;
            feclearexcept(FE_ALL_EXCEPT);
            for (int i=0; i<4099; ++i) expected[i]=reference(src[i]);
            int raised=fetestexcept(FE_ALL_EXCEPT);
            feclearexcept(FE_ALL_EXCEPT);
            float_map(dst,src,4099);
            assert(fegetround()==modes[k] && raised==fetestexcept(FE_ALL_EXCEPT));
            assert(!memcmp(dst,expected,sizeof(dst)));
        }
    }
    unsigned old=fp_effect_count();
    float_map_ctl(dst,src,4099);
    assert(fp_effect_count()==old+4099);
    return fesetround(saved);
}
