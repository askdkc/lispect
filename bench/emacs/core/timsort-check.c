/* Run the actual LLVM object with deterministic keys and callbacks.
   The oracle orders equal keys by the original sequence index. */
#include <string.h>
extern void tim_sort(uint64_t, uint64_t, uint64_t *, ptrdiff_t, bool);
static void *ts_block;
static ptrdiff_t ts_roots, ts_keys, ts_comparisons;
static bool ts_descending;
enum { TS_AUTOLOAD = 1, TS_IDENTITY, TS_DEFAULT, TS_CUSTOM, TS_KEY };
void lp_sort_abi(uint64_t *a) {
  a[0] = TS_AUTOLOAD; a[1] = TS_IDENTITY; a[2] = TS_DEFAULT; a[3] = 123;
}
void record_unwind_protect_array(void *p, ptrdiff_t count) {
  assert (!ts_block && p);
  ts_block = p;
  ts_roots = count;
}
uint64_t unbind_to(uint64_t depth, uint64_t nil) {
  assert (depth == 123 && !nil && ts_block);
  free(ts_block);
  ts_block = NULL;
  return 0;
}
uint64_t Fsymbolp(uint64_t fn) { return fn != 0; }
uint64_t Fcar_safe(uint64_t fn) { return 0; }
uint64_t indirect_function(uint64_t fn) { return fn; }
/* Distinct entry points for the two built-in numeric comparisons. */
void *Flss(ptrdiff_t n, void *args) { return args; }
void *Fgtr(ptrdiff_t n, void *args) { return NULL; }
uint64_t Fvaluelt(uint64_t x, uint64_t y) { return x < y ? 7 : 0; }
uint64_t Ffuncall(ptrdiff_t n, uint64_t *args) {
  if (n == 2) {
    assert (args[0] == TS_KEY && ts_block && ts_keys < ts_roots);
    ++ts_keys;
    return args[1] >> 32;
  }
  assert (n == 3 && args[0] == TS_CUSTOM);
  ++ts_comparisons;
  return args[1] < args[2] ? (ts_comparisons | 1) : 0;
}
static int ts_compare(const void *a, const void *b) {
  uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
  if ((x >> 32) == (y >> 32)) return (x > y) - (x < y);
  return ((x > y) - (x < y)) * (ts_descending ? -1 : 1);
}
static int ts_numeric(const void *a, const void *b) {
  int64_t x = *(const int64_t *)a, y = *(const int64_t *)b;
  return ((x > y) - (x < y)) * (ts_descending ? -1 : 1);
}
static void check_integers(void) {
  struct { uint64_t header; void *(*entry)(ptrdiff_t, void *); } subr =
    { (UINT64_C(1) << 62) | (UINT64_C(18) << 24), Flss };
  uint64_t pred = (uintptr_t)&subr + 5;
  uint64_t seed = 93;
  for (unsigned bits = 1; bits <= 62; ++bits) {
    uint64_t mask = (UINT64_C(1) << bits) - 1;
    for (unsigned reverse = 0; reverse < 2; ++reverse) {
      ts_descending = reverse;
      for (unsigned kind = 0; kind < 3; ++kind) {
        uint64_t data[4099], ref[4097], *v = data + 1;
        data[0] = data[4098] = UINT64_MAX;
        for (unsigned i = 0; i < 4097; ++i) {
          seed = seed * 6364136223846793005ULL + 1;
          uint64_t x = (seed >> 2) & mask;
          v[i] = ref[i] = ((x - (mask >> 1)) << 2) | 2;
        }
        if (bits == 62) {
          v[0] = ref[0] = UINT64_C(0x8000000000000002);
          v[1] = ref[1] = UINT64_C(0x7ffffffffffffffe);
        }
        qsort(ref, 4097, 8, ts_numeric);
        if (kind)
          for (unsigned i = 0; i < 4097; ++i)
            v[i] = ref[kind == 1 ? i : 4096-i];
        subr.entry = kind == 2 ? Fgtr : Flss;
        tim_sort(kind ? pred : TS_DEFAULT, TS_IDENTITY, v, 4097, reverse ^ (kind == 2));
        assert (!ts_block && !memcmp(v, ref, sizeof ref));
        assert (data[0] == UINT64_MAX && data[4098] == UINT64_MAX);
      }
    }
  }
  puts("372 fixnum order and boundary cases passed");
}
static void check_timsort(void) {
  check_integers();
  uint64_t seed = 42;
  unsigned cases = 0;
  for (unsigned t = 0; t < 600; ++t) {
    unsigned n = t < 513 ? t : (t - 512) * 113;
    uint64_t *storage = malloc((n + 2) * 8), *seq = storage + 1;
    uint64_t *ref = malloc((n + 1) * 8);
    storage[0] = storage[n+1] = UINT64_MAX;
    for (unsigned kind = 0; kind < 6; ++kind) {
      for (unsigned reverse = 0; reverse < 2; ++reverse) {
        ts_descending = reverse;
        ts_keys = ts_comparisons = 0;
        for (unsigned i = 0; i < n; ++i) {
          seed = seed * 6364136223846793005ULL + 1;
          uint64_t key = kind == 0 ? i : kind == 1 ? n-i : kind == 2 ? i%5 :
                          kind == 3 ? (i+57)%94 : kind == 4 ? 0 : (seed >> 44);
          seq[i] = ref[i] = (key << 32) | i;
        }
        qsort(ref, n, 8, ts_compare);
        tim_sort((kind & 1) ? TS_CUSTOM : TS_DEFAULT, TS_KEY, seq, n, reverse);
        assert (!ts_block && ts_keys == (n < 2 ? 0 : n));
        assert (!memcmp(ref, seq, n*8));
        assert (storage[0] == UINT64_MAX && storage[n+1] == UINT64_MAX);
        tim_sort(0, TS_IDENTITY, seq, n, false);
        assert (!ts_block && ts_keys == (n < 2 ? 0 : n));
        for (unsigned i = 1; i < n; i++) assert (seq[i-1] <= seq[i]);
        cases += 2;
      }
    }
    free(ref);
    free(storage);
  }
  printf("%u stable sort, callback, key count and scratch cleanup cases passed\n", cases);
}
