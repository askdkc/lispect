/* Exercise the generated allocator itself with a small, observable registry.
   Real Emacs runs independently with its own registry and root scanner. */
#include <assert.h>
#include <stddef.h>
#include <limits.h>
#include <setjmp.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "lispect-core.h"
#include "port-host.h"
#define BLOCK_ALIGN (1 << 15)
#define BLOCK_PADDING 0
#define BLOCK_BYTES (BLOCK_ALIGN - sizeof (struct ablocks *))
#define HAVE_ALIGNED_ALLOC 1
#define SYSTEM_MALLOC 1
#if __has_feature(address_sanitizer)
# include <sanitizer/asan_interface.h>
# define GC_ASAN_POISON_OBJECTS 1
#else
# define GC_ASAN_POISON_OBJECTS 0
#endif
#define MALLOC_PROBE(size) ((void) 0)
#define MEM_NIL NULL
enum mem_type { MEM_TYPE_NON_LISP, MEM_TYPE_CONS, MEM_TYPE_FLOAT, MEM_TYPE_SPARE };
struct mem_node { void *start; enum mem_type type; enum lp_owner { LP_ARENA = 1 } owner; struct ablocks *arena; };
static struct mem_node registry[512];
static size_t tracked;
static struct mem_node *mem_find(void *p) {
  for (size_t i = 0; i < tracked; ++i)
    if (registry[i].start == p) return &registry[i];
  return MEM_NIL;
}
static struct mem_node *mem_insert(void *p, void *end, enum mem_type type, enum lp_owner owner) {
  assert(tracked < 512 && end == (char *)p + BLOCK_BYTES && !mem_find(p));
  registry[tracked] = (struct mem_node){p, type, owner, NULL};
  return &registry[tracked++];
}
static void mem_delete(struct mem_node *p) {
  assert(p && tracked);
  *p = registry[--tracked];
}
static jmp_buf failure;
static int expected;
static void reject(int code) {
  assert(expected == code);
  longjmp(failure, code);
}
#define emacs_abort() reject(1)
void memory_full(size_t n) { reject(2); }
void lp_host_probe(size_t n) {}
uint64_t lp_host_dumped(void *p) { return 0; }
ptrdiff_t lp_host_end(void *p) { return *(ptrdiff_t *)p; }
extern void *xmalloc(size_t);
extern void *xzalloc(size_t);
extern void *xrealloc(void *, size_t);
extern void *xnmalloc(ptrdiff_t, ptrdiff_t);
extern void *xnrealloc(void *, ptrdiff_t, ptrdiff_t);
extern void *xpalloc(void *, ptrdiff_t *, ptrdiff_t, ptrdiff_t, ptrdiff_t);
extern void xfree(void *);
extern char *xstrdup(const char *);
extern char *xlispstrdup(struct test_text *);
extern void dupstring(char **, const char *);
#define pdumper_object_p(p) false
#define REJECTS(code, call) do { expected = code; if (!setjmp(failure)) { call; assert(0); } expected = 0; } while (0)
#include "heap-under-test.inc"

/* Use a short last word and an intentionally wrapping debug ring. */
typedef uintptr_t Lisp_Object;
typedef uint64_t bits_word;
#define USE_LSB_TAG 1
#define GC_CHECK_MARKED_OBJECTS 0
#define GC_REMEMBER_LAST_MARKED 1
#define BITS_PER_BITS_WORD 64
#define BITS_WORD_MAX UINT64_MAX
#define CONS_BLOCK_SIZE 129
#define LAST_MARKED_SIZE 512
#define XCONS(x) ((struct Lisp_Cons *) ((x) & ~(uintptr_t)7))
#define CONS_BLOCK(p) cons_block
#define CONS_INDEX(p) ((p) - cons_block->conses)
#define FIXNUMP(x) (((x) & 3) == 2)
#define EQ(a,b) ((a) == (b))
#define make_lisp_ptr(p,t) ((uintptr_t)(p) | 3)
struct Lisp_Cons { struct { struct { Lisp_Object car; struct { Lisp_Object cdr; } u; } s; } u; };
struct cons_block { struct Lisp_Cons conses[CONS_BLOCK_SIZE]; bits_word gcmarkbits[3]; };
static struct cons_block storage, *cons_block = &storage;
static int cons_block_index, last_marked_index;
static Lisp_Object last_marked[LAST_MARKED_SIZE];
static inline bool
#include "mark-under-test.inc"

static void check_mark_word(int direction) {
  struct Lisp_Cons *p = &storage.conses[direction == 1 ? 64 : 127];
  Lisp_Object root = make_lisp_ptr(p,Lisp_Cons);
  bits_word *marks = storage.gcmarkbits;
  memset(&storage, 0, sizeof storage);
  for (int j = 0; j < 64; ++j) {
    p[j*direction].u.s.car = j*4 + 2;
    p[j*direction].u.s.u.cdr = j < 63 ? make_lisp_ptr(&p[(j+1)*direction],Lisp_Cons) : root;
  }
  cons_block_index = 127;
  assert(!lp_mark_run(&root));
  cons_block_index = 128;
  last_marked_index = 499;
  for (int j = 0; j < 64; ++j) {
    struct Lisp_Cons *cell = &p[j*direction];
    marks[1] = UINT64_C(1) << j;
    assert(!lp_no_live_cells(marks, CONS_BLOCK_SIZE));
    assert(!lp_mark_run(&root) && marks[1] == (UINT64_C(1) << j));
    marks[1] = 0;
    cell->u.s.car = root;
    assert(!lp_mark_run(&root));
    cell->u.s.car = j*4 + 2;
    if (j < 63) {
      Lisp_Object saved = cell->u.s.u.cdr;
      cell->u.s.u.cdr = 0;
      assert(!lp_mark_run(&root));
      cell->u.s.u.cdr = saved;
    }
    assert(!marks[1] && XCONS(root) == p && last_marked_index == 499);
  }
  marks[2] = 1;
  assert(lp_no_live_cells(marks, 128) && !lp_no_live_cells(marks, 129));
  assert(lp_mark_run(&root));
  assert(XCONS(root) == &p[63*direction] && marks[1] == UINT64_MAX);
  assert(!marks[0] && marks[2] == 1 && last_marked_index == (499+127)%512);
  for (int j = 0; j < 64; ++j) {
    assert(last_marked[(499+2*j)%512] == p[j*direction].u.s.car);
    if (j < 63) assert(last_marked[(500+2*j)%512] == p[j*direction].u.s.u.cdr);
  }
}

extern uint64_t rt_lp_claim(uint64_t, uint64_t);
extern uint64_t rt_lp_drop(uint64_t, uint64_t);
extern uint64_t rt_lp_capacity(uint64_t, uint64_t, uint64_t, uint64_t);
extern uint64_t rt_lp_array_bytes(uint64_t, uint64_t);
extern uint64_t rt_lp_vector_bytes(uint64_t, uint64_t, uint64_t, uint64_t);

static void sizes(void) {
  const int64_t inputs[] = {INT64_MIN,-2,-1,0,1,2,3,7,8,16,127,128,129,1024,
                            INT64_MAX/16,INT64_MAX/8+1,INT64_MAX/2,INT64_MAX-1,INT64_MAX};
  const int count = sizeof inputs / sizeof inputs[0];
  for (int a = 0; a < count; ++a)
    for (int b = 0; b < count; ++b) {
      int64_t old = inputs[a], width = inputs[b];
      __int128 product = (__int128)old * width;
      int64_t bytes = old >= 0 && width > 0 && product <= INT64_MAX ? product : -1;
      assert((int64_t)lp_array_bytes(old,width) == bytes);
      assert((int64_t)rt_lp_array_bytes(old,width) == bytes);
      int64_t vec = old > 0 && width > 0 && product + 8 <= INT64_MAX ? product + 8 : -1;
      assert((int64_t)lp_vector_bytes(old,INT64_MAX,8,width) == vec);
      assert((int64_t)rt_lp_vector_bytes(old,INT64_MAX,8,width) == vec);
      for (int c = 0; c < count; ++c)
        for (int d = 0; d < count; ++d) {
          int64_t inc = inputs[c], cap = inputs[d];
          int64_t limit = cap == -1 ? INT64_MAX : cap;
          int64_t n = lp_capacity(old,inc,cap,width);
          assert((int64_t)rt_lp_capacity(old,inc,cap,width) == n);
          __int128 min = (__int128)old + inc;
          if (old < 0 || inc <= 0 || width <= 0 || min > limit || min * width > INT64_MAX)
            assert(n == -1);
          else
            assert(n >= min && n <= limit && (__int128)n * width <= INT64_MAX);
        }
    }
  unsigned char *p = xzalloc(32);
  for (int i = 0; i < 32; ++i) assert(!p[i]);
  p[0] = 17;
  REJECTS(2, xnrealloc(p, INT64_MAX, 2));
  assert(p[0] == 17);
  p = xrealloc(p, 0);
  assert(p);
  xfree(p);
  static ptrdiff_t n;
  n = 100;
  REJECTS(2, xpalloc(NULL, &n, INT64_MAX, -1, 16));
  assert(n == 0);
  p = xpalloc(NULL, &n, 1, 3, 1);
  assert(n == 3 && p);
  REJECTS(2, xpalloc(p, &n, 1, 3, 1));
  assert(n == 3);
  xfree(p);
}

static uintptr_t handles[2];
static int released;
static void release_one(void *p) {
  assert(!handles[0] && !handles[1]);
  assert((uintptr_t)p == (uintptr_t)++released);
}
static void release_null(void *p) {
  assert(!handles[0] && !handles[1] && !p);
  ++released;
}

static void native_memory(void) {
  uintptr_t base = rt_lp_os_alloc(64, 1);
  assert(base && !rt_lp_os_alloc(UINT64_MAX, 0));
  for (int i = 0; i < 64; i += 8) {
    assert(!rt_lp_mem_read(base, 64, i));
    rt_lp_mem_write(base, 64, i, i + 1);
  }
  assert(!rt_lp_os_resize(base, UINT64_MAX));
  assert(rt_lp_mem_read(base, 64, 56) == 57);
  assert(!rt_lp_mem_word(base, 64, 1));
  assert(!rt_lp_mem_word(base, 63, 56));
  assert(!rt_lp_mem_word(INT64_MAX - 7, 8, 0));
  assert(!rt_lp_mem_span(base, 64, -1, 1));
  assert(!rt_lp_mem_zero(base, 64, 56, 9));
  assert(!rt_lp_mem_move(base, 64, 0, base, 64, 57, 8));
  assert(!rt_lp_mem_move(base, 64, 57, base, 64, 0, 8));
  assert(rt_lp_mem_read(base, 64, 56) == 57);
  assert(rt_lp_mem_move(base, 64, 8, base, 64, 0, 56) == 1);
  assert(rt_lp_mem_read(base, 64, 56) == 49);
  assert(rt_lp_mem_zero(base, 64, 8, 56) == 1);
  assert(rt_lp_mem_read(base, 64, 0) == 1 && !rt_lp_mem_read(base, 64, 8));
  rt_lp_os_free(base);

  uintptr_t pair = (uintptr_t)handles, fn = (uintptr_t)release_one;
  handles[0] = handles[1] = 1;
  assert(!rt_lp_drop_pair(pair, 16, 0, 8, fn, fn));
  handles[1] = 2;
  assert(!rt_lp_drop_pair(pair, 15, 0, 8, fn, fn));
  assert(!rt_lp_drop_pair(pair, 16, 0, 0, fn, fn));
  assert(!rt_lp_drop_pair(pair, 16, 0, 8, fn, 0));
  assert(handles[0] == 1 && handles[1] == 2 && !released);
  assert(rt_lp_drop_pair(pair, 16, 0, 8, fn, fn));
  assert(rt_lp_drop_pair(pair, 16, 0, 8, fn, fn));
  assert(released == 2);
  handles[0] = (uintptr_t)release_null;
  assert(rt_lp_drop_user(pair, 16, 0, 8));
  assert(rt_lp_drop_user(pair, 16, 0, 8));
  assert(released == 3);
  puts("Native allocation, overlapping moves, word bounds and callback ownership passed");
}

int main(void) {
  native_memory();
  char *copy = xstrdup("abcdef");
  dupstring(&copy, copy + 2);
  assert(strcmp(copy, "cdef") == 0);
  dupstring(&copy, NULL);
  assert(!copy);
  struct test_text text = {3, "a\0b"};
  copy = xlispstrdup(&text);
  assert(!memcmp(copy, text.bytes, 4));
  xfree(copy);
  check_mark_word(1);
  check_mark_word(-1);
  sizes();
  for (unsigned m = 0; m <= LP_FULL; ++m)
    for (int i = -1; i <= 16; ++i) {
      unsigned bit = i >= 0 && i < 16 ? 1u << i : 0;
      uint64_t claim = bit && !(m & bit) ? m | bit : UINT64_MAX;
      uint64_t drop = m & bit ? m ^ bit : UINT64_MAX;
      assert(lp_claim(m,i) == claim && rt_lp_claim(m,i) == claim);
      assert(lp_drop(m,i) == drop && rt_lp_drop(m,i) == drop);
    }
  REJECTS(1, lisp_align_malloc(BLOCK_BYTES+1, MEM_TYPE_CONS));
  void *slots[512];
  for (int pass = 0; pass < 12; ++pass) {
    for (int i = 0; i < 512; ++i) {
      slots[i] = lisp_align_malloc(BLOCK_BYTES, i%2 ? MEM_TYPE_CONS : MEM_TYPE_FLOAT);
      assert((uintptr_t)slots[i] % BLOCK_ALIGN == 0);
      memset(slots[i], i, BLOCK_BYTES);
    }
    assert(tracked == 512 && !lp_available);
    struct ablock *slot = slots[0];
    struct ablocks *owner = slot->owner;
    slot->owner = ((struct ablock *)slots[16])->owner;
    REJECTS(1, lisp_align_free(slot));
    assert(tracked == 512 && !lp_available);
    slot->owner = owner;
    lisp_align_free(slots[0]);
    REJECTS(1, lisp_align_free(slots[0]));
    slots[0] = lisp_align_malloc(BLOCK_BYTES, MEM_TYPE_CONS);
    memset(slots[0], 0, BLOCK_BYTES);
    for (int i = 0; i < 512; ++i) {
      unsigned j = (137*i) % 512;
      assert(((unsigned char *)slots[j])[BLOCK_BYTES-1] == (unsigned char) j);
      lisp_align_free(slots[j]);
    }
    assert(!tracked && !lp_available);
  }
  puts("Heap sizes, failed resize, all 65536 ownership masks and arena retirement passed");
}
