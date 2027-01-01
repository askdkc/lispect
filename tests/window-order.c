/* Linked into the test translation unit only. Observe the actual order in
   which the generated loop reaches its positive contribution. */
#define main generated_main
#include "lispect.h"
#undef main

static unsigned visited[12], nvisited;
static unsigned long visits, fallback;

static V observe_shift(V one, V index)
{
    if (nvisited >= 12 || one.n != 1)
        abort();
    visited[nvisited++] = (unsigned)index.n;
    return p_shl(one, index);
}

/* GENERATED */

static int enumerate(int contiguous)
{
    unsigned long conditions = 0, positions = 0, rows = 0, accepted = 0;
    unsigned variants = 1;
    visits = fallback = 0;
    for (unsigned n = 1; n <= (contiguous ? 12 : 9); ++n) {
        if (!contiguous)
            variants *= 3;
        for (unsigned code = 0; code < variants; ++code) {
            unsigned ids[12], v = code;
            uint64_t packed = 0;
            for (unsigned j = 0; j < n; ++j) {
                if (contiguous) {
                    ids[j] = j ? ids[j-1] + (v & 1) : 0;
                    if (j) v >>= 1;
                } else {
                    ids[j] = v % 3;
                    v /= 3;
                }
                packed |= (uint64_t)ids[j] << (4*j);
            }
            for (unsigned w = 1; w <= n + (contiguous ? 0 : 2); ++w) {
                ++conditions;
                for (unsigned i = 0; i < n; ++i) {
                    ++rows;
                    nvisited = 0;
                    V result = f0(num(0), (V[]){num(n),num(i),num(w),num(packed),num(0)});
                    uint64_t expected = 0;
                    unsigned k = 0;
                    for (unsigned j = 0; j < n; ++j) {
                        ++positions;
                        if (j <= i && i-j < w && ids[i] == ids[j]) {
                            if (k >= nvisited || visited[k] != j) {
                                fprintf(stderr, "order mismatch n=%u id=%u w=%u i=%u j=%u\n",
                                        n, code, w, i, j);
                                return 1;
                            }
                            ++k;
                            expected |= UINT64_C(1) << j;
                        }
                    }
                    if (result.n != (int64_t)expected || nvisited != k)
                        return 2;
                    accepted += k;
                }
            }
        }
        if (contiguous)
            variants *= 2;
    }
    printf("%lu %lu %lu %lu %lu %lu\n", conditions, positions, rows, accepted, visits, fallback);
    return fallback != 0 || visits >= positions;
}

int main(void)
{
    return enumerate(1) || enumerate(0);
}
