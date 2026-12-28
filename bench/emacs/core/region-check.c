/* Differential test. Only the test executable contains both caches. */
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <assert.h>
#include "port-host.h"
struct buffer { ptrdiff_t z; };
#define BEG 1
#define BUF_BEG(b) 1
#define BUF_Z(b) ((b)->z)
#define eassert assert
void *xmalloc(size_t);
void xfree(void *);
void *xpalloc(void *, ptrdiff_t *, ptrdiff_t, ptrdiff_t, ptrdiff_t);
void memory_full(size_t n) { abort(); }
void lp_host_probe(size_t n) {}
uint64_t lp_host_dumped(void *p) { return 0; }
ptrdiff_t lp_host_end(struct buffer *buf) { return buf->z; }

#define region_cache reference_cache
#define new_region_cache ref_new
#define free_region_cache ref_free
#define know_region_cache ref_know
#define invalidate_region_cache ref_invalidate
#define region_cache_forward ref_forward
#define region_cache_backward ref_backward
#include "region-original.inc"
#undef region_cache
#undef new_region_cache
#undef free_region_cache
#undef know_region_cache
#undef invalidate_region_cache
#undef region_cache_forward
#undef region_cache_backward
#include "region-cache.h"

static uint32_t seed = 27;
static unsigned pick(unsigned n) {
  seed = seed * 1664525u + 1013904223u;
  return (seed >> 4) % n;
}
int main(void) {
  struct buffer b = {8193};
  struct reference_cache *r = ref_new();
  struct region_cache *c = new_region_cache();
  for (int i = 1; i < 8000; i += 3) {
    ref_know(&b, r, i, i+1);
    know_region_cache(&b, c, i, i+1);
  }
  unsigned queries = 0;
  for (int step = 0; step < 100000; ++step) {
    ptrdiff_t start = 1 + pick(b.z);
    ptrdiff_t len = pick(96);
    if (start + len > b.z) len = b.z - start;
    if (pick(3)) {
      ref_know(&b, r, start, start + len);
      know_region_cache(&b, c, start, start + len);
    } else {
      ptrdiff_t tail = b.z - start - len;
      ref_invalidate(&b, r, start - 1, tail);
      invalidate_region_cache(&b, c, start - 1, tail);
      b.z += (ptrdiff_t)pick(96) - len;
      if (pick(4) == 0) continue;
    }
    for (int j = 0; j < 5; ++j) {
      ptrdiff_t p = j == 0 ? start : j == 1 ? 1 : j == 2 ? b.z : 1 + pick(b.z);
      for (int back = 0; back <= 1; ++back) {
        ptrdiff_t a = -1, d = -1;
        int x = (back ? ref_backward : ref_forward)(&b, r, p, &a);
        int y = (back ? region_cache_backward : region_cache_forward)(&b, c, p, &d);
        if (x != y || a != d) {
          fprintf(stderr, "step %d z %td pos %td back %d ref %d %td got %d %td\n",
                  step, b.z, p, back, x, a, y, d);
          return 1;
        }
        assert(y == (back ? region_cache_backward : region_cache_forward)(&b, c, p, NULL));
        ++queries;
      }
    }
  }
  ref_free(r);
  free_region_cache(c);
  printf("%u region queries matched the pinned Emacs C implementation\n", queries);
}
