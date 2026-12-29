/* Compile the emitted registry, managed allocator and stack walk together.
   Supply only the host allocation and candidate observation primitives. */
#include <assert.h>
#include <stddef.h>
#include <setjmp.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include "lispect-core.h"

static jmp_buf failed;
static void reject(void) { longjmp(failed, 1); }
#define emacs_abort() reject()
#define REJECT(expr) do { if (!setjmp(failed)) { expr; assert(false); } } while (0)
#define TEST_STACK
#include "port-host.h"
void memory_full(size_t n) { abort(); }
void lp_host_probe(size_t n) {}
uint64_t lp_host_dumped(void *p) { return 0; }
ptrdiff_t lp_host_end(void *p) { abort(); }
void mark_memory(const void *, const void *);
void lp_host_invalid(void) { reject(); }
#define MALLOC_PROBE(n) ((void) 0)
struct Lisp_Finalizer {
  uintptr_t header, function;
  struct Lisp_Finalizer *prev, *next;
};
static struct Lisp_Finalizer finalizers, doomed_finalizers, dumped;
enum { PVEC_FINALIZER = 5, Lisp_Vectorlike = 7 };
#define pdumper_object_p(p) ((void *)(p) == (void *)&dumped)
#define pdumper_find_object_type(p) Lisp_Vectorlike
#define PSEUDOVECTOR_TYPEP(ptr, kind) (*(ptr) == (kind))
#define pseudovector_nbytes(ptr) sizeof(struct Lisp_Finalizer)
#define vroundup(n) (n)
#define xmalloc malloc
#define xfree free
#define USE_LSB_TAG 1
#define GC_POINTER_ALIGNMENT alignof(void *)
#define ckd_add(out, a, b) __builtin_add_overflow(a, b, out)
static char lispsym[8];
static uintptr_t words[] = {0, 7, UINTPTR_MAX, INT64_MAX};
static unsigned seen;
uintptr_t lp_host_symbols(void) { return (uintptr_t)lispsym; }
void lp_host_mark(uintptr_t p, uintptr_t symbol) {
  assert(seen < 8 && symbol == (seen % 2));
  assert((uintptr_t)p == words[seen / 2] + (symbol ? (uintptr_t)lispsym : 0));
  ++seen;
}
extern void mark_stack_push_value(uintptr_t);
extern void mark_stack_push_values(uintptr_t *, ptrdiff_t);
extern uintptr_t mark_stack_pop(void);
extern bool mark_stack_empty_p(void);
extern void mark_objects(uintptr_t *, ptrdiff_t);
extern void mark_object(uintptr_t);
static uintptr_t visited[32];
static int visits;
void lp_host_skip(void *entry) { (void)entry; }
void lp_host_visit(uintptr_t word) {
  assert(visits < 32);
  visited[visits++] = word;
  if (word == 5) mark_object(99);
}
static void check_mark_stack(void) {
  uintptr_t values[20];
  for (int i = 0; i < 20; i++) values[i] = i;
  assert(mark_stack_empty_p());
  REJECT(mark_stack_pop());
  REJECT(mark_stack_push_values(NULL, 1));
  REJECT(mark_stack_push_values(values, -1));
  REJECT(mark_stack_push_values(values, PTRDIFF_MAX));
  mark_stack_push_values(NULL, 0);
  for (int i = 0; i < 20000; i++) mark_stack_push_value(i);
  mark_objects(values, 20);
  assert(visits == 21 && visited[6] == 99);
  for (int i = 0; i < 20; i++) assert(visited[i + (i > 5)] == i);
  for (int i = 20000; i-- > 0;) assert(mark_stack_pop() == (uintptr_t)i);
  assert(mark_stack_empty_p());
  puts("20000 mark stack entries, nested visitors and invalid ranges passed");
}
static ptrdiff_t charged;
extern ptrdiff_t rt_lp_rb_usage_for_gc(void);
#define hash_table_allocated_bytes (rt_lp_rb_usage_for_gc())
extern void *hash_table_alloc_bytes(ptrdiff_t);
extern void hash_table_free_bytes(void *, ptrdiff_t);
extern struct mem_node *rt_lp_rb_storage_valid(void *, ptrdiff_t);
#define lp_storage_valid rt_lp_rb_storage_valid
void lp_host_tally(ptrdiff_t n) { charged += n; }
struct Lisp_Vector;
#include "registry-under-test.inc"
extern struct mem_node *rt_lp_rb_root_for_audit(void);
#define mem_root (rt_lp_rb_root_for_audit())
#define mem_z lp_mem_z

static void check_finalizers(void) {
  static struct Lisp_Finalizer node = {.header = PVEC_FINALIZER};
  finalizers.next = finalizers.prev = &finalizers;
  dumped.header = PVEC_FINALIZER;
  lp_check_link(&dumped);
  REJECT(lp_check_link(&node));
  struct mem_node *m = mem_insert(&node, &node + 1, MEM_TYPE_VECTOR_BLOCK, LP_VECTOR);
  finalizer_insert(&finalizers, &node);
  REJECT(finalizer_insert(&finalizers, &node));
  assert(finalizers.next == &node && finalizers.prev == &node);
  finalizers.prev = &finalizers;
  REJECT(unchain_finalizer(&node));
  assert(node.prev == &finalizers && node.next == &finalizers);
  finalizers.prev = &node;
  unchain_finalizer(&node);
  assert(!node.prev && !node.next && finalizers.next == &finalizers);
  node.header = 0;
  REJECT(lp_check_link(&node));
  mem_delete(m);
  puts("Finalizer membership, duplicate insertion and broken backlinks passed");
}

static void check_storage(void) {
  assert(!hash_table_alloc_bytes(0));
  void *p = hash_table_alloc_bytes(96);
  assert(charged == 96 && hash_table_allocated_bytes == 96);
  REJECT(lisp_free(p));
  REJECT(hash_table_free_bytes(p, 95));
  REJECT(hash_table_free_bytes((char *)p + 8, 88));
  REJECT(hash_table_free_bytes(p, -1));
  REJECT(hash_table_free_bytes(NULL, 96));
  assert(charged == 96 && hash_table_allocated_bytes == 96);
  assert(lp_storage_valid(p, 96) == mem_find(p));
  hash_table_free_bytes(p, 96);
  assert(!charged && !hash_table_allocated_bytes);
  void *other = lisp_malloc(32, true, MEM_TYPE_NON_LISP);
  REJECT(hash_table_free_bytes(other, 32));
  lisp_free(other);

  alignas(8) static unsigned char buf[64];
  struct mem_node *m = mem_insert(buf, buf + sizeof buf, MEM_TYPE_VECTOR_BLOCK, LP_VECTOR);
  struct Lisp_Vector *v = (void *)(buf + 16);
  assert((void *)ADVANCE(v, 48) == buf + sizeof buf);
  REJECT(ADVANCE(v, 56));
  REJECT(ADVANCE(v, 0));
  REJECT(ADVANCE(v, INT64_MAX));
  REJECT(ADVANCE((void *)(buf + 1), 8));
  mem_delete(m);
  REJECT(ADVANCE(v, 8));
  for (int bits = -1; bits <= 64; ++bits)
    for (int width = 0; width <= 9; ++width) {
      int64_t expected = bits >= 0 && bits <= 31 && (width == 4 || width == 8)
        ? (int64_t)width << bits : -1;
      assert((int64_t)lp_bucket_bytes(bits, width) == expected);
    }
  puts("Storage ownership, size, accounting and vector bounds passed");
}

/* Exercise the generated shortcut independently of the upstream sweep.
   Force all keys into a single bucket, then corrupt its links. */
enum { Weak_Key = 1 };
typedef int Lisp_Object;
static bool alive[65];
static int hashtest_eq, other_test;
struct links_table {
  int count, weakness, index_bits, *test, *index, *next, *key_and_value;
};
#define HASH_TABLE_SIZE(h) 64
#define HASH_KEY(h,i) ((h)->key_and_value[2*(i)])
#define HASH_VALUE(h,i) ((h)->key_and_value[2*(i)+1])
#define EQ(x,y) ((x) == (y))
#define hash_unused_entry_key_p(x) ((x) < 0)
#define survives_gc_p(x) alive[x]
#define mark_object(x) (alive[x] = true)
#define hash_from_key(h,key) 0
#define knuth_hash(hash,bits) 0
#define hash_table_index_size(h) 1
static void follow(struct links_table *h) {
  if (true) {
#include "links-under-test.inc"
}
static void check_links(void) {
  static int bucket, next[64], pairs[128];
  static struct links_table h = {64, Weak_Key, 0, &hashtest_eq, &bucket, next, pairs};
  for (int i = 0; i < 64; ++i) {
    pairs[2*i] = i;
    pairs[2*i+1] = (i + 63) % 64;
    next[i] = i == 63 ? -1 : i+1;
  }
  alive[0] = true;
  follow(&h);
  for (int i = 0; i < 64; ++i) assert(alive[i]);
  bucket = 64;
  alive[63] = false;
  h.test = &other_test;
  follow(&h);
  assert(!alive[63]);
  h.test = &hashtest_eq;
  REJECT(follow(&h));
  alive[63] = false;
  bucket = -2;
  REJECT(follow(&h));
  alive[63] = false;
  bucket = 0;
  next[62] = 0;
  REJECT(follow(&h));
  h.index_bits = 33;
  REJECT(follow(&h));
  puts("Weak link collisions, cycles, custom test bypass and invalid indices passed");
}

enum { N = 512 };
static unsigned char space[N * 16];
static unsigned count;
static int audit(struct mem_node *p, struct mem_node *parent,
                 unsigned char *lo, unsigned char *hi) {
  if (p == MEM_NIL) return 1;
  assert(++count <= N && p->parent == parent);
  unsigned char *a = p->start, *b = p->end;
  assert(lo <= a && a < b && b <= hi);
  assert((int)p->owner == ((a - space) / 16) % 3);
  assert((void *)p->arena == (void *)a);
  if (p->color == MEM_RED)
    assert(p->left->color == MEM_BLACK && p->right->color == MEM_BLACK);
  int l = audit(p->left, p, lo, a);
  int r = audit(p->right, p, b, hi);
  assert(l == r);
  return l + (p->color == MEM_BLACK);
}
static void check(unsigned n) {
  count = 0;
  assert(mem_root->color == MEM_BLACK && mem_z.color == MEM_BLACK);
  audit(mem_root, NULL, space, space + sizeof space);
  assert(count == n && !mem_z.parent && !mem_z.start && !mem_z.end);
}
#include "sort-check.c"
#include "timsort-check.c"
int main(void) {
  check_sort();
  check_timsort();
  check_links();
  check_mark_stack();
  for (int width = 8; width <= 64; width += 8)
    for (int used = -1; used <= 33; ++used)
      for (int d = -1; d <= 32 * width; ++d) {
        int want = d >= 0 && used <= 32 && d < used * width ? d / width : -1;
        assert((int64_t)lp_cell_index(d, width, 32, used) == want);
      }
  assert((int64_t)lp_cell_index(0, 0, 1, 1) == -1);
  assert((int64_t)lp_cell_index(INT64_MAX, 8, 32, 32) == -1);
  mem_init();
  check_finalizers();
  check_storage();
  check(0);
  void *p = lisp_malloc(32, true, MEM_TYPE_NON_LISP);
  REJECT(lisp_free((char *)p + 1));
  REJECT(lisp_free(space));
  assert(mem_find(p)->owner == LP_MALLOC);
  lisp_free(p);
  lisp_free(lisp_malloc(0, false, MEM_TYPE_STRING));
  check(0);
  REJECT(mem_delete(NULL));
  REJECT(mem_delete(MEM_NIL));
  assert(mem_find((void *)UINTPTR_MAX) == MEM_NIL);
  REJECT(mem_insert(space, space, MEM_TYPE_STRING, LP_VECTOR));
  REJECT(mem_insert(space + 1, space, MEM_TYPE_STRING, LP_VECTOR));
  for (unsigned round = 0; round < 16; ++round) {
    for (unsigned i = 0; i < N; ++i) {
      unsigned j = (i * (1 + 34 * round) + round) % N;
      unsigned char *a = space + j * 16;
      struct mem_node *m = mem_insert(a, a + 16, MEM_TYPE_STRING, j % 3);
      m->arena = (void *)a;  /* Track payload identity across successor replacement. */
      assert(mem_find(a) == m && mem_find(a + 15) == m && mem_find(a + 16) != m);
      check(i + 1);
    }
    REJECT(mem_insert(space, space + 16, MEM_TYPE_STRING, LP_VECTOR));
    REJECT(mem_insert(space + 15, space + 17, MEM_TYPE_STRING, LP_VECTOR));
    REJECT(mem_insert(space + 3, space + 5, MEM_TYPE_STRING, LP_VECTOR));
    REJECT(lisp_free(space + 16));
    REJECT(lisp_free(space + 32));
    check(N);
    for (unsigned i = 0; i < N; ++i) {
      unsigned j = (i * (511 - 22 * round) + round) % N;
      unsigned char *a = space + j * 16;
      mem_delete(mem_find(a));
      assert(mem_find(a) == MEM_NIL && mem_find(a + 15) == MEM_NIL);
      check(N - i - 1);
    }
  }
  for (unsigned n = 0; n <= sizeof words; ++n) {
    char *end = (char *)words + n;
    seen = 0;
    mark_memory(words, end);
    assert(seen == 2 * (n / 8));
    seen = 0;
    mark_memory(end, words);
    assert(seen == 2 * (n / 8));
  }
  REJECT(mark_memory((char *)words + 1, words + 1));
  puts("16384 registry mutations, ownership, overlap and stack walks passed");
}
