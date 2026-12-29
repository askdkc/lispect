#define eassume(x) assert(x)
#include "sort-original.inc"
#undef eassume
extern ptrdiff_t rt_lp_sort_minrun(ptrdiff_t);
extern ptrdiff_t rt_lp_sort_power(ptrdiff_t, ptrdiff_t, ptrdiff_t, ptrdiff_t);
extern void rt_lp_sort_reverse(uint64_t *, ptrdiff_t);
static void check_sort(void) {
  for (ptrdiff_t i = 0; i < 65536; i++)
    assert (merge_compute_minrun(i) == rt_lp_sort_minrun(i));
  assert (merge_compute_minrun(PTRDIFF_MAX) == rt_lp_sort_minrun(PTRDIFF_MAX));
  for (ptrdiff_t n = 2; n <= 48; ++n)
    for (ptrdiff_t pos = 0; pos < n - 1; ++pos)
      for (ptrdiff_t a = 1; a < n - pos; ++a)
        for (ptrdiff_t b = 1; b <= n - pos - a; ++b)
          assert (powerloop(pos, a, b, n) == rt_lp_sort_power(pos, a, b, n));
  const ptrdiff_t limit = PTRDIFF_MAX / 8;
  assert (powerloop(limit-2, 1, 1, limit) == rt_lp_sort_power(limit-2, 1, 1, limit));
  uint64_t data[1027];
  for (size_t n = 0; n <= 1025; ++n) {
    for (size_t i = 0; i <= n + 1; ++i) data[i] = UINT64_MAX - i;
    rt_lp_sort_reverse(data + 1, n * 8);
    assert (data[0] == UINT64_MAX && data[n + 1] == UINT64_MAX - n - 1);
    for (size_t i = 1; i <= n; ++i)
      assert (data[i] == UINT64_MAX - (n + 1 - i));
  }
  puts ("Sort run lengths, merge powers, reversals and guard words passed");
}
