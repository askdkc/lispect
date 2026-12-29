; Specialize checked Lispect control flow over a closed set of nullary
; callbacks. The caller supplies the C expressions, never the input program.
; Blocks stay at their original call sites, with no GC-time closure allocation.
(defun hp-action ((ops node) (name str) (body str)) unit
  (push! ops (two name (node "unit") (node body))))
(defun hp-test ((ops node) (name str) (test str)) unit
  (push! ops (two name (node "bool") (node test))))
(defun hp-call ((ops node) (x node) (kind str)) str
  (require (iv-arity x "funcall" 1) "heap: expected direct nullary capability")
  (let ((b (lookup ops (get x 1))))
    (require (and (found b) (= (get b 0) kind)) (cat "heap: wrong capability " (get x 1)))
    (get b 1)))
(defun hp-seq ((ops node) (x node) (start i64)) str
  (let ((out (node "")))
    (fold (i start (size x)) (n 0) (put out (hp-emit ops (at x i))) 0)
    (cat3 "{\n" (join out "\n") "\n}")))
(defun hp-emit ((ops node) (x node)) str
  (let ((op (head x)))
    (cond ((= op "funcall") (cat3 "{\n" (hp-call ops x "unit") "\n}"))
          ((= op "progn") (hp-seq ops x 1))
          ((= op "if")
           (cat4 "if (" (hp-call ops (at x 1) "bool") ") "
             ; An unbraced nested when/unless would capture the outer else.
             (cat3 (cat3 "{\n" (hp-emit ops (at x 2)) "\n}") " else "
                   (cat3 "{\n" (hp-emit ops (at x 3)) "\n}"))))
          ((or (= op "when") (= op "unless") (= op "while"))
           (cat4 (if (= op "while") "while (" (if (= op "unless") "if (!(" "if ("))
                 (hp-call ops (at x 1) "bool") (if (= op "unless") ")) " ") ")
                 (hp-seq ops x 2)))
          (else (error (cat "heap: unsupported form " op)) ""))))
(defun hp-code ((defs node) (name str) (ops node)) str
  (let* ((d (at (lookup defs name) 0)) (ps (at d 2)))
    (require (and (= (get d 3) "unit") (= (size ps) (size ops))) (cat "heap: signature " name))
    (each ps (lambda ((p node)) unit
      (let ((b (lookup ops (head p))) (sig (at p 1)))
        (require (and (found b) (iv-arity sig "fn" 2) (group? (at sig 1))
                      (= (size (at sig 1)) 0) (= (get sig 2) (get b 0)))
                 (cat "heap: missing or invalid capability " (head p))))))
    (cat4 "/* Lispect: " name " */\n"
      (if (= (arg 0) "heap-ir") (flow-program d ops) (hp-seq ops d 4)))))
(defun hp-program () node
  (let* ((src (hp-source)) (forms (read-all src)) (defs (node "")))
    (compile-file src forms "check" (compiler-options false))
    (each forms (lambda ((d node)) unit
      (require (= (head d) "defun") "heap: definitions only")
      (push! defs (one (get d 1) d))))
    defs))

(defun hp-allocators ((s str)) str
  (let* ((s (cc-replace s "void *p = malloc (SPARE_MEMORY);" "void *p = (void *) rt_lp_os_alloc (SPARE_MEMORY, 0);"))
         (s (cc-replace s "  free (p);" "  rt_lp_os_free ((uintptr_t) p);"))
         (s (cc-replace s "  free (spare_memory[i]);" "  rt_lp_os_free ((uintptr_t) spare_memory[i]);"))
         (s (cc-replace s "spare_memory[0] = malloc (SPARE_MEMORY);" "spare_memory[0] = (void *) rt_lp_os_alloc (SPARE_MEMORY, 0);"))
         (s (cc-edit s "/* Like malloc but check for no memory" "/* Return a newly allocated memory block of SIZE bytes, remembering"
"/* Emacs ABI accessors for the native Lispect implementation. */
void lp_host_probe (size_t);
uint64_t lp_host_dumped (void *);
ptrdiff_t lp_host_end (struct buffer *);
ptrdiff_t lp_host_sbytes (Lisp_Object);
const char *lp_host_sdata (Lisp_Object);
ptrdiff_t lp_host_sbytes (Lisp_Object s) { return SBYTES (s); }
const char *lp_host_sdata (Lisp_Object s) { return SSDATA (s); }

void lp_host_probe (size_t size) { MALLOC_PROBE (size); }
uint64_t lp_host_dumped (void *p) { return pdumper_object_p (p); }
ptrdiff_t lp_host_end (struct buffer *buf) { return BUF_Z (buf); }

"))
         (s (cc-edit s "static void *\nlisp_malloc (size_t nbytes," "/*****  Allocation of aligned blocks"
"#if !USE_LSB_TAG || defined GC_MALLOC_CHECK
# error unsupported Lispect heap configuration
#endif
static_assert (SIZE_MAX == UINT64_MAX && PTRDIFF_MAX == INT64_MAX);
extern void *lisp_malloc (size_t, bool, enum mem_type);
extern void lisp_free (void *);
static_assert (LP_MALLOC == 0 && LP_TABLE == 3 && MEM_TYPE_NON_LISP == 0);

")))
    (cc-replace s "  eassert (0 < len && len <= VECTOR_ELTS_MAX);\n  ptrdiff_t nbytes = header_size + len * word_size;"
             "  ptrdiff_t nbytes = (int64_t) lp_vector_bytes (len, VECTOR_ELTS_MAX, header_size, word_size);
  if (nbytes < 0) memory_full (SIZE_MAX);")))

; Keep the target's ASAN hooks, tag construction, block initialization
; and field writes. Lispect chooses reuse, refill and checked bump allocation.
(defun hp-slot ((s str) (defs node) (kind str) (cap str) (end str)) str
  (let* ((ops (node ""))
         (first (cat3 "  if (" kind "_free_list)"))
         (body (cc-between s first end))
         (index (cat kind "_block_index")))
    (hp-test ops "reusable" (cat kind "_free_list != NULL"))
    (hp-action ops "take" (cc-between body "    {" "\n    }\n  else"))
    (hp-test ops "full" (cat3 index " == " cap))
    (hp-action ops "refill" (cc-between body "\t{" "\n\t}"))
    (hp-test ops "valid" (cat4 kind "_block && (unsigned) " index (cat " < " cap)))
    (hp-action ops "abort-slot" "emacs_abort ();")
    (hp-action ops "claim" (cc-between body "\n\t}\n" "\n    }\n\n"))
    (cc-edit s first end (cat (hp-code defs "heap-slot" ops) "\n"))))

(defun hp-stack ((s str)) str
  (let* ((s (cc-replace s "static inline bool mark_stack_empty_p (void);"
                         "extern bool mark_stack_empty_p (void);"))
         (s (cc-edit s "/* This stack is used during marking for traversing"
                       "#if USE_LSB_TAG\nvoid lp_host_skip"
"static_assert (sizeof (struct mark_entry) == 16 && offsetof (struct mark_entry, u) == 8);
extern void mark_stack_push_value (Lisp_Object);
extern void mark_stack_push_values (Lisp_Object *, ptrdiff_t);

")))
    (cc-edit s "/* Pop and return a value from the mark stack"
               "/* When GC_CHECK_MARKED_OBJECTS is set" "")))

; Commit only after proving the entire word is one connected chain.
; Inspect each cell only after checking the edge to it. No speculative
; reads of free cells, unrelated objects or uninitialized block tails.
(defun hp-run-helper () str
  "static inline bool
lp_mark_run (Lisp_Object *obj)
{
#if USE_LSB_TAG && !GC_CHECK_MARKED_OBJECTS
  static_assert (BITS_PER_BITS_WORD == 64);
  struct Lisp_Cons *p = XCONS (*obj);
  unsigned index = CONS_INDEX (p);
  if ((index & 63) != 0 && (index & 63) != 63) return false;
  if (pdumper_object_p (p)) return false;
  struct cons_block *block = CONS_BLOCK (p);
  int limit = block == cons_block ? cons_block_index : CONS_BLOCK_SIZE;
  int step = (int64_t) lp_cons_step (index, limit);
  if (!step || limit > CONS_BLOCK_SIZE) return false;
  bits_word *word = &block->gcmarkbits[index / 64];
  if (*word) return false;
  for (int j = 0; j < 63; ++j)
    if (!FIXNUMP (p[j*step].u.s.car)
        || !EQ (p[j*step].u.s.u.cdr, make_lisp_ptr (&p[(j+1)*step], Lisp_Cons)))
      return false;
  if (!FIXNUMP (p[63*step].u.s.car)) return false;
  *word = BITS_WORD_MAX;
#if GC_REMEMBER_LAST_MARKED
  /* The first cons is already recorded. Preserve the exact scalar order. */
  for (int j = 0; j < 64; ++j)
    {
      last_marked[last_marked_index++] = p[j*step].u.s.car;
      last_marked_index &= LAST_MARKED_SIZE - 1;
      if (j != 63)
        {
          last_marked[last_marked_index++] = p[j*step].u.s.u.cdr;
          last_marked_index &= LAST_MARKED_SIZE - 1;
        }
    }
#endif
  *obj = make_lisp_ptr (&p[63*step], Lisp_Cons);
  return true;
#else
  return false;
#endif
}

static inline bool
lp_no_live_cells (const bits_word *marks, int capacity)
{
  int words = capacity / 64;
  for (int i = 0; i < words; ++i)
    if (marks[i]) return false;
  return !(capacity % 64) || !(marks[words] & lp_valid_bits (capacity % 64));
}

")

(defun hp-fill ((s str) (defs node)) str
  (let ((ops (node "")))
    (hp-test ops "more" "left > 0")
    (hp-test ops "fresh" "!cons_free_list && (n = lp_list_batch (left, cons_block_index, CONS_BLOCK_SIZE)) > 0")
    (hp-action ops "one" "val = Fcons (init, val); rarely_quit (left); --left;")
    (hp-action ops "fill"
"if (!cons_block || n > CONS_BLOCK_SIZE - cons_block_index) emacs_abort ();
struct Lisp_Cons *first = &cons_block->conses[cons_block_index];
for (int j = 0; j < n; ++j)
  {
    ASAN_UNPOISON_CONS (&first[j]);
    first[j].u.s.car = init;
    first[j].u.s.u.cdr = j ? make_lisp_ptr (&first[j-1], Lisp_Cons) : val;
    eassert (!XCONS_MARKED_P (&first[j]));
  }
val = make_lisp_ptr (&first[n-1], Lisp_Cons);
cons_block_index += n;
consing_until_gc -= n * sizeof *first;
cons_cells_consed += n;
left -= n;")
    (cc-edit s "  for (EMACS_INT size = XFIXNAT (length)" "  return val;"
      (cat3 "  static_assert (USHRT_MAX == 65535);
  EMACS_INT left = XFIXNAT (length);
  int n;
" (hp-code defs "heap-fill" ops) "\n"))))

(defun hp-mark ((s str) (defs node)) str
  (let* ((ops (node "")) (body (cc-routine s "\nprocess_mark_stack (ptrdiff_t base_sp)"))
         (visit (cc-between body "    mark_obj: ;" "      switch (XTYPE (obj))"))
         (record (cc-replace visit "void *po = XPNTR" "po = XPNTR"))
         (visitor (cc-between (cat body "\n") "      switch (XTYPE (obj))" "\n    }\n"))
         (other (cc-edit visitor "\tcase Lisp_Cons:" "\tcase Lisp_Float:" "")))
    (hp-action ops "visit" record)
    (hp-test ops "cons-cell" "!done && CONSP (obj)")
    (hp-test ops "group" "lp_mark_run (&obj)")
    (hp-test ops "marked" "cons_marked_p (XCONS (obj))")
    (hp-action ops "mark" "check_allocated_and_live (live_cons_p, MEM_TYPE_CONS, po);
set_cons_marked (XCONS (obj));")
    (hp-test ops "immediate" "FIXNUMP (XCAR (obj))")
    (hp-action ops "remember"
"#if GC_REMEMBER_LAST_MARKED
last_marked[last_marked_index++] = XCAR (obj);
last_marked_index &= LAST_MARKED_SIZE - 1;
#endif")
    (hp-test ops "has-tail" "!NILP (XCDR (obj))")
    (hp-action ops "push-tail" "mark_stack_push_value (XCDR (obj));")
    (hp-action ops "tail" (cat "obj = XCDR (obj);" record))
    (hp-action ops "head" (cat "obj = XCAR (obj);" record))
    (hp-action ops "finish" "done = true;")
    (hp-action ops "other" (cat "if (!done) switch (XTYPE (obj))" other))
    (cc-edit (cc-replace s "/* Traverse and mark objects on the mark stack"
               (cat (hp-run-helper) "/* Traverse and mark objects on the mark stack"))
             "static void\nprocess_mark_stack (ptrdiff_t base_sp)"
             "/* Mark the Lisp pointers in the terminal objects."
             (cat3 "void lp_host_visit (Lisp_Object);
void
lp_host_visit (Lisp_Object obj)
{
  static_assert (!GC_CDR_COUNT);
  bool done = false;
  void *po;
" (hp-code defs "heap-mark" ops) "\n}\n\n"))))

(defun hp-weak ((s str) (defs node)) str
  (let ((ops (node "")))
    (hp-action ops "restart" "marked = false; first = h = weak_hash_tables; stop = NULL;")
    (hp-test ops "next" "h != stop")
    (hp-action ops "propagate" (cat3 "if (sweep_weak_table (h, false)) {\n  marked = true;\n"
            (hp-follow-links defs) "\n}\nh = h->next_weak;"))
    (hp-test ops "changed" "marked")
    (hp-test ops "discovered" "first != weak_hash_tables")
    ; Keep marked set until all new tables are visited. Leave every link
    ; intact for the full rescan and the original final removal order.
    (hp-action ops "extend" "stop = first; first = h = weak_hash_tables;")
    (hp-test ops "more" "weak_hash_tables != NULL")
    (hp-action ops "unlink" "h = weak_hash_tables; weak_hash_tables = h->next_weak; h->next_weak = NULL;")
    (hp-action ops "prune" "sweep_weak_table (h, true);")
    (cc-edit-body s "\nmark_and_sweep_weak_table_contents (void)"
      (cat "  struct Lisp_Hash_Table *h, *first, *stop;\n  bool marked;\n" (hp-code defs "heap-weak" ops)))))

(defun hp-collect ((s str) (defs node)) str
  (let* ((ops (node "")) (start "  /* Mark all the special slots that serve")
         (end "  gc_in_progress = 0;")
         (roots (cc-between s start "  /* Everything is now marked"))
         (undo (cc-between s "  compact_font_caches ();" "  /* Now pre-sweep finalizers.")))
    (hp-action ops "roots" (cat3 "struct gc_root_visitor visitor" (cc-between roots "struct gc_root_visitor visitor" "  mark_fns ();") "mark_fns ();"))
    (hp-action ops "fonts" "compact_font_caches ();")
    (hp-action ops "undo" undo)
    (hp-action ops "queue" "queue_doomed_finalizers (&doomed_finalizers, &finalizers);")
    (hp-action ops "finalizers" "mark_finalizer_list (&doomed_finalizers);")
    (hp-action ops "weak" "mark_and_sweep_weak_table_contents ();")
    (hp-test ops "drained" "!weak_hash_tables && mark_stack_empty_p ()")
    (hp-action ops "bad" "emacs_abort ();")
    (hp-action ops "sweep" "gc_sweep ();")
    (hp-action ops "unmark" "unmark_main_thread ();")
    (cc-edit s start end (cat (hp-code defs "heap-collect" ops) "\n\n"))))

(defun hp-sweep ((s str) (defs node)) str
  (let ((ops (node "")))
    (each (read-all "strings conses floats intervals symbols buffers vectors")
      (lambda ((kind node)) unit (hp-action ops (tag kind) (cat3 "sweep_" (tag kind) " ();"))))
    (hp-action ops "dump" "pdumper_clear_marks ();")
    (hp-action ops "check" "check_string_bytes (!noninteractive);")
    (cc-edit-body s "\ngc_sweep (void)" (hp-code defs "heap-sweep" ops))))

; Keep the first two blocks worth of space, then release whole dead
; blocks without rebuilding links that would be immediately discarded.
(defun hp-blocks ((s str) (defs node) (cons bool)) str
  (let* ((ops (node "")) (kind (if cons "cons" "float"))
         (plural (if cons "conses" "floats"))
         (cap (if cons "CONS_BLOCK_SIZE" "FLOAT_BLOCK_SIZE"))
         (free (cat kind "_free_list"))
         (out (node "")))
    (put out (cat4 "  struct " kind "_block *block, **link = &" (cat kind "_block;")))
    (put out (cat4 "  int capacity = " cap ", limit = " (cat kind "_block_index;")))
    (put out "  static_assert (BITS_PER_BITS_WORD == 64);
  object_ct used = 0, unused = 0;
  int start, offset, released;
  uint64_t dead;")
    (hp-action ops "reset" (cat free " = NULL;"))
    (hp-test ops "block" "(block = *link) != NULL")
    (hp-action ops "begin" (cat "if (limit < 0 || limit > capacity) emacs_abort ();
start = released = 0;" (if cons "" "\nASAN_UNPOISON_FLOAT_BLOCK (block);")))
    (hp-test ops "more" "start < limit")
    (hp-action ops "read-marks"
"offset = start;
int count = lp_sweep_end (limit, offset, 64) - offset;
bits_word *marks = &block->gcmarkbits[offset / 64];
dead = lp_dead (*marks, count);
*marks &= ~lp_valid_bits (count);
used += count - __builtin_popcountll (dead);
start += count;")
    (hp-test ops "dead" "dead != 0")
    (hp-action ops "reclaim" (cat
"int i = offset + __builtin_ctzll (dead);
dead &= dead - 1;
if (i >= limit) emacs_abort ();
++released;
" (if cons
"ASAN_UNPOISON_CONS (&block->conses[i]);
block->conses[i].u.s.u.chain = cons_free_list;
block->conses[i].u.s.car = dead_object ();
cons_free_list = &block->conses[i];
ASAN_POISON_CONS (cons_free_list);"
"block->floats[i].u.chain = float_free_list;
float_free_list = &block->floats[i];
ASAN_POISON_FLOAT (float_free_list);")))
    (hp-test ops "discard" "limit == capacity && unused > capacity && lp_no_live_cells (block->gcmarkbits, capacity)")
    (hp-action ops "detach" "*link = block->next;")
    (hp-action ops "release" "lisp_align_free (block);")
    (hp-action ops "retain" "unused += released; link = &block->next; limit = capacity;")
    (hp-action ops "stats" (cat4 "gcstat.total_" plural " = used; gcstat.total_free_" (cat plural " = unused;")))
    (put out (hp-code defs "heap-sweep-blocks" ops))
    (cc-edit-body s (cat3 "\nsweep_" plural " (void)") (join out "\n"))))

(defun hp-adapt ((s str)) str
  (let* ((defs (hp-program))
         (s (hp-pool (hp-allocators s) defs))
         (s (hp-slot s defs "cons" "CONS_BLOCK_SIZE" "  XSETCAR (val, car);"))
         (s (hp-slot s defs "float" "FLOAT_BLOCK_SIZE" "  XFLOAT_INIT (val, float_value);"))
         (s (hp-slot s defs "symbol" "SYMBOL_BLOCK_SIZE" "  init_symbol (val, name);"))
         (s (hp-slot s defs "interval" "INTERVAL_BLOCK_SIZE" "  tally_consing (sizeof (struct interval));"))
         (s (hp-fill s defs))
         (s (hp-stack s))
         (s (hp-mark s defs))
         (s (hp-vector-addresses (hp-vector-sweep (hp-vector s defs) defs)))
         (s (hp-recycle-cons s defs))
         (s (hp-string-sweep (hp-string s defs) defs))
         (s (hp-compact (hp-string-bytes s defs) defs))
         (s (hp-fixed-cells (hp-fixed-cells s defs false) defs true))
         (s (hp-weak s defs))
         (s (hp-blocks (hp-blocks s defs true) defs false)))
    (hp-retire (hp-cells (hp-registry-and-roots (hp-sweep (hp-collect s defs) defs) defs) defs) defs)))

; Layout for the pinned aligned_alloc build. Never store links or counters
; in dead payloads. Each slot has a permanent owner outside its poison area.
(defun hp-pool-layout () str
  "#if !HAVE_ALIGNED_ALLOC || !SYSTEM_MALLOC || defined DOUG_LEA_MALLOC
# error Lispect arenas require aligned_alloc and system malloc
#endif
enum { LP_SLOTS = 16, LP_FULL = 65535 };
struct ablock {
  unsigned char payload[BLOCK_BYTES];
  struct ablocks *owner;
};
struct ablocks {
  struct ablock *slots;
  struct ablocks *next, **prev;
  uint64_t occupied;
};
static_assert (sizeof (struct ablock) == BLOCK_ALIGN && BLOCK_PADDING == 0);
static struct ablocks *lp_available;

static void
lp_attach (struct ablocks *arena)
{
  if (arena->prev) emacs_abort ();
  arena->next = lp_available;
  arena->prev = &lp_available;
  if (lp_available) lp_available->prev = &arena->next;
  lp_available = arena;
}

static void
lp_detach (struct ablocks *arena)
{
  if (!arena->prev || *arena->prev != arena) emacs_abort ();
  *arena->prev = arena->next;
  if (arena->next) arena->next->prev = arena->prev;
  arena->prev = NULL;
  arena->next = NULL;
}

static void
lp_new_arena (void)
{
  static_assert (BLOCK_ALIGN == 32768 && LP_SLOTS == 16 && sizeof (struct ablocks) == 32);
  static_assert (offsetof (struct ablock, owner) == 32760 && offsetof (struct ablocks, slots) == 0);
  struct ablocks *arena = (struct ablocks *) rt_lp_os_arena ();
  if (!arena) memory_full (LP_SLOTS * BLOCK_ALIGN);
#if GC_ASAN_POISON_OBJECTS
  for (unsigned i = 0; i < LP_SLOTS; ++i)
    __asan_poison_memory_region (arena->slots[i].payload, BLOCK_BYTES);
#endif
  lp_attach (arena);
}
")
(defun hp-pool-take ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "empty" "!lp_available")
    (hp-action ops "create" "lp_new_arena ();")
    (hp-action ops "select"
"arena = lp_available;
if (!arena || arena->occupied >= LP_FULL) emacs_abort ();
index = __builtin_ctz ((unsigned) (LP_FULL ^ arena->occupied));
next = lp_claim (arena->occupied, index);")
    (hp-test ops "claimable" "next <= LP_FULL")
    (hp-action ops "bad" "emacs_abort ();")
    (hp-action ops "claim" "arena->occupied = next;")
    (hp-test ops "full" "next == LP_FULL")
    (hp-action ops "detach" "lp_detach (arena);")
    (hp-action ops "expose"
"val = &arena->slots[index];
#if GC_ASAN_POISON_OBJECTS
__asan_unpoison_memory_region (val->payload, BLOCK_BYTES);
#endif
mem_insert (val, (char *) val + nbytes, type, LP_ARENA)->arena = arena;
MALLOC_PROBE (nbytes);")
    (cat3 "static void *
lisp_align_malloc (size_t nbytes, enum mem_type type)
{
  if (!nbytes || nbytes > BLOCK_BYTES) emacs_abort ();
  struct ablocks *arena;
  struct ablock *val;
  unsigned index;
  uint64_t next;
" (hp-code defs "heap-pool-take" ops) "\n  return val;\n}\n")))
(defun hp-pool-return ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "owned" "next <= LP_FULL && &arena->slots[index] == slot")
    (hp-action ops "bad" "emacs_abort ();")
    (hp-action ops "retire"
"mem_delete (entry);
#if GC_ASAN_POISON_OBJECTS
__asan_poison_memory_region (slot->payload, BLOCK_BYTES);
#endif")
    (hp-test ops "full" "arena->occupied == LP_FULL")
    (hp-action ops "attach" "lp_attach (arena);")
    (hp-action ops "drop" "arena->occupied = next;")
    (hp-test ops "empty" "next == 0")
    (hp-action ops "detach" "lp_detach (arena);")
    (hp-action ops "destroy" "rt_lp_os_retire ((uintptr_t) arena);")
    (cat3 "static void
lisp_align_free (void *block)
{
  if (!block || (uintptr_t) block % BLOCK_ALIGN) emacs_abort ();
  struct mem_node *entry = mem_find (block);
  if (entry == MEM_NIL || !lp_can_release ((uintptr_t) block, (uintptr_t) entry->start, entry->owner, LP_ARENA)
      || (entry->type != MEM_TYPE_CONS && entry->type != MEM_TYPE_FLOAT
          && entry->type != MEM_TYPE_SPARE)) emacs_abort ();
  struct ablock *slot = block;
  struct ablocks *arena = (struct ablocks *) rt_lp_mem_read
    ((uintptr_t) slot, sizeof *slot, offsetof (struct ablock, owner));
  if (!arena || arena != entry->arena) emacs_abort ();
  uintptr_t delta = (uintptr_t) slot - (uintptr_t) arena->slots;
  if (delta >= LP_SLOTS * BLOCK_ALIGN || delta % BLOCK_ALIGN) emacs_abort ();
  unsigned index = delta / BLOCK_ALIGN;
  uint64_t next = lp_drop (arena->occupied, index);
" (hp-code defs "heap-pool-return" ops) "\n}\n")))
(defun hp-pool ((s str) (defs node)) str
  (cc-edit s "#define ABLOCKS_SIZE 16" "/* Number of intervals allocated in an interval_block"
    (cat4 (hp-pool-layout) (hp-pool-take defs) (hp-pool-return defs) "\n")))

(defun hp-vector ((s str) (defs node)) str
  (let ((ops (node "")))
    (hp-test ops "valid" "nbytes >= VBLOCK_BYTES_MIN && nbytes <= VBLOCK_BYTES_MAX && nbytes % roundup_size == 0")
    (hp-action ops "bad" "emacs_abort ();")
    (hp-test ops "exact" "vector_free_lists[index = VINDEX (nbytes)] != NULL")
    (hp-action ops "take"
"vector = vector_free_lists[index];
if (lp_free_vector_extent (vector) != nbytes) emacs_abort ();
ASAN_UNPOISON_VECTOR_CONTENTS (vector, nbytes - header_size);
vector_free_lists[index] = next_vector (vector);")
    (hp-action ops "start" "index = max (VINDEX (nbytes + VBLOCK_BYTES_MIN), last_inserted_vector_free_idx);")
    (hp-test ops "vacant" "index < VECTOR_FREE_LIST_ARRAY_SIZE && !vector_free_lists[index]")
    (hp-action ops "advance" "++index;")
    (hp-test ops "found" "index < VECTOR_FREE_LIST_ARRAY_SIZE")
    (hp-action ops "split"
"vector = vector_free_lists[index];
ptrdiff_t bytes = lp_free_vector_extent (vector);
if (bytes < nbytes + VBLOCK_BYTES_MIN || bytes > VECTOR_BLOCK_BYTES
    || bytes % roundup_size) emacs_abort ();
ASAN_UNPOISON_VECTOR_CONTENTS (vector, nbytes - header_size);
vector_free_lists[index] = next_vector (vector);
rest = bytes - nbytes;
#if GC_ASAN_POISON_OBJECTS
__asan_unpoison_memory_region (ADVANCE (vector, nbytes), rest);
#endif")
    (hp-action ops "create"
"vector = (struct Lisp_Vector *) allocate_vector_block ()->data;
rest = VECTOR_BLOCK_BYTES - nbytes;")
    (hp-test ops "fits" "rest >= VBLOCK_BYTES_MIN")
    (hp-action ops "publish" "setup_on_free_list (ADVANCE (vector, nbytes), rest);")
    (cc-edit-body s "\nallocate_vector_from_block (ptrdiff_t nbytes)\n{"
      (cat3 "  struct Lisp_Vector *vector;
  ptrdiff_t index, rest;
" (hp-code defs "heap-vector" ops) "\n  return vector;"))))

(defun hp-vector-sweep ((s str) (defs node)) str
  (let* ((ops (node "")) (sig "\nsweep_vectors (void)")
         (init (cc-replace (cc-between s "\nsweep_vectors (void)\n{" "  /* Looking through vector blocks.")
                           "*vector, *next;" "*vector;")))
    (hp-test ops "block" "(block = *bprev) != NULL")
    (hp-action ops "begin" "ASAN_UNPOISON_VECTOR_BLOCK (block);
vector = (struct Lisp_Vector *) block->data; whole = false;")
    (hp-test ops "inside" "VECTOR_IN_BLOCK (vector, block)")
    (hp-test ops "live" "XVECTOR_MARKED_P (vector)")
    (hp-action ops "retain"
"XUNMARK_VECTOR (vector);
ptrdiff_t bytes;
struct Lisp_Vector *after = lp_checked_next (block, vector, &bytes);
++gcstat.total_vectors;
gcstat.total_vector_slots += bytes / word_size;
vector = after;")
    (hp-action ops "start-run" "first = vector; total = 0;")
    (hp-test ops "dead" "VECTOR_IN_BLOCK (vector, block) && !vector_marked_p (vector)")
    (hp-action ops "cleanup"
"ptrdiff_t bytes;
struct Lisp_Vector *after = lp_checked_next (block, vector, &bytes);
cleanup_vector (vector, bytes);
total += bytes;
vector = after;
whole = first == (struct Lisp_Vector *) block->data && !VECTOR_IN_BLOCK (vector, block);")
    (hp-test ops "whole" "whole")
    (hp-action ops "publish"
"setup_on_free_list (first, total);
gcstat.total_free_vector_slots += total / word_size;")
    (hp-action ops "discard" "struct mem_node *m = mem_find (block->data);
if (m == MEM_NIL || !lp_can_release ((uintptr_t) block->data, (uintptr_t) m->start,
                                    m->owner, LP_VECTOR)) emacs_abort ();
*bprev = block->next; mem_delete (m); xfree (block);")
    (hp-action ops "advance" "bprev = &block->next;")
    (hp-test ops "large" "(lv = *lvprev) != NULL && (vector = large_vector_vec (lv)) != NULL")
    (hp-action ops "keep-large"
"XUNMARK_VECTOR (vector);
++gcstat.total_vectors;
gcstat.total_vector_slots += (vector->header.size & PSEUDOVECTOR_FLAG
  ? vector_nbytes (vector) / word_size : header_size / word_size + vector->header.size);
lvprev = &lv->next;")
    (hp-action ops "drop-large" "*lvprev = lv->next; lisp_free (lv);")
    (cc-edit-body
      (cc-replace s "/* Reclaim space used by unmarked vectors.  */"
"static inline struct Lisp_Vector *
lp_checked_next (struct vector_block *block, struct Lisp_Vector *v, ptrdiff_t *width)
{
  static_assert (roundup_size == 8 && header_size == 8);
  uintptr_t offset = (uintptr_t) v - (uintptr_t) block->data;
  if ((offset & 7) || !lp_extent (offset, header_size, VECTOR_BLOCK_BYTES))
    emacs_abort ();
  ptrdiff_t size = v->header.size & ~ARRAY_MARK_FLAG;
  if (!(size & PSEUDOVECTOR_FLAG)) {
    if ((uintptr_t) size > VECTOR_BLOCK_BYTES / word_size) emacs_abort ();
  } else if (PSEUDOVECTOR_TYPEP (&v->header, PVEC_BOOL_VECTOR)) {
    if (!lp_extent (offset, bool_header_size, VECTOR_BLOCK_BYTES)) emacs_abort ();
    EMACS_INT bits = ((struct Lisp_Bool_Vector *) v)->size;
    if (bits < 0 || bits > VECTOR_BLOCK_BYTES * CHAR_BIT) emacs_abort ();
  }
  ptrdiff_t bytes = vector_nbytes (v);
  int64_t end = (int64_t) lp_block_end (offset, bytes, VECTOR_BLOCK_BYTES);
  if (end < 0) emacs_abort ();
  if (width) *width = bytes;
  return (struct Lisp_Vector *) (block->data + end);
}")
      sig
      (cat4 init "
  bool whole;
  ptrdiff_t total;
  struct Lisp_Vector *first;
" (hp-code defs "heap-sweep-vectors" ops)
"\n  gcstat.total_hash_table_bytes = hash_table_allocated_bytes;"))))

(defun hp-string ((s str) (defs node)) str
  (let ((ops (node "")))
    (hp-test ops "empty" "string_free_list == NULL")
    (hp-action ops "new-block"
"b = lisp_malloc (sizeof *b, false, MEM_TYPE_STRING);
b->next = string_blocks; string_blocks = b; i = STRING_BLOCK_SIZE;")
    (hp-test ops "more" "i > 0")
    (hp-action ops "link"
"s = &b->strings[--i]; s->u.s.data = NULL;
NEXT_FREE_LISP_STRING (s) = string_free_list; string_free_list = s;")
    (hp-action ops "seal" "ASAN_POISON_STRING_BLOCK (b);")
    (hp-action ops "take"
"check_string_free_list ();
s = string_free_list;
if (!s) emacs_abort ();
ASAN_UNPOISON_STRING (s);
if (s->u.s.data) emacs_abort ();
string_free_list = NEXT_FREE_LISP_STRING (s);")
    (cc-edit s "  /* If the free-list is empty, allocate a new string_block," "  ++strings_consed;"
      (cat3 "  struct string_block *b; int i;\n" (hp-code defs "heap-string" ops) "\n"))))
(defun hp-string-sweep ((s str) (defs node)) str
  (let ((ops (node "")))
    (hp-test ops "block" "b != NULL")
    (hp-action ops "begin"
"nfree = i = 0; checkpoint = string_free_list;
ASAN_UNPOISON_STRING_BLOCK (b); next = b->next;")
    (hp-test ops "inside" "i < STRING_BLOCK_SIZE")
    (hp-action ops "load-cell" "cell = &b->strings[i++]; ASAN_UNPOISON_STRING (cell);")
    (hp-test ops "live" "cell->u.s.data && XSTRING_MARKED_P (cell)")
    (hp-action ops "retain"
"XUNMARK_STRING (cell);
cell->u.s.intervals = balance_intervals (cell->u.s.intervals);
++gcstat.total_strings;
gcstat.total_string_bytes += STRING_BYTES (cell);")
    (hp-action ops "cleanup"
"if (cell->u.s.data)
  {
    sdata *data = SDATA_OF_STRING (cell);
    if (data->string != cell) emacs_abort ();
#ifdef GC_CHECK_STRING_BYTES
    if (string_bytes (cell) != SDATA_NBYTES (data)) emacs_abort ();
#else
    data->n.nbytes = STRING_BYTES (cell);
#endif
    data->string = NULL;
    cell->u.s.data = NULL;
    ASAN_PREPARE_DEAD_SDATA (data, SDATA_NBYTES (data));
  }")
    (hp-action ops "recycle"
"NEXT_FREE_LISP_STRING (cell) = string_free_list;
ASAN_POISON_STRING (cell); string_free_list = cell; ++nfree;")
    (hp-test ops "empty" "nfree == STRING_BLOCK_SIZE && gcstat.total_free_strings > STRING_BLOCK_SIZE")
    (hp-action ops "discard" "string_free_list = checkpoint; lisp_free (b); b = next;")
    (hp-action ops "advance"
"gcstat.total_free_strings += nfree;
b->next = live_blocks; live_blocks = b; b = next;")
    (cc-edit s "  /* Scan strings_blocks," "  check_string_free_list ();"
      (cat3 "  int i, nfree;
  struct Lisp_String *cell, *checkpoint;
  b = string_blocks;
" (hp-code defs "heap-sweep-cells" ops) "\n"))))

(defun hp-fixed-cells ((s str) (defs node) (symbol bool)) str
  (let* ((ops (node "")) (kind (if symbol "symbol" "interval"))
         (cells (cat kind "s")) (free (cat kind "_free_list"))
         (cap (if symbol "SYMBOL_BLOCK_SIZE" "INTERVAL_BLOCK_SIZE")) (out (node "")))
    (put out (cat4 "  struct " kind "_block *block, **link = &" (cat kind "_block;")))
    (put out (cat4 "  int i, recycled, capacity = " cap ", limit = " (cat kind "_block_index;")))
    (put out (cat4 "  __typeof__ (" free ") cell, checkpoint;\n  " (cat free " = NULL;")))
    (put out "  object_ct used = 0, unused = 0;")
    (when symbol (put out "  used = ARRAYELTS (lispsym);
  for (int j = 0; j < ARRAYELTS (lispsym); ++j) lispsym[j].u.s.gcmarkbit = 0;"))
    (hp-test ops "block" "(block = *link) != NULL")
    (hp-action ops "begin" (cat4 "if (limit < 0 || limit > capacity) emacs_abort ();
i = recycled = 0; checkpoint = " free ";\n"
      (if symbol "ASAN_UNPOISON_SYMBOL_BLOCK (block);" "ASAN_UNPOISON_INTERVAL_BLOCK (block);")))
    (hp-test ops "inside" "i < limit")
    (hp-action ops "load-cell" (cat3 "cell = &block->" cells "[i++];"))
    (hp-test ops "live" (if symbol "cell->u.s.gcmarkbit" "cell->gcmarkbit"))
    (hp-action ops "retain" (if symbol
      "++used; cell->u.s.gcmarkbit = 0; eassert (valid_lisp_object_p (cell->u.s.function));"
      "++used; cell->gcmarkbit = 0;"))
    (hp-action ops "cleanup" (if symbol
"if (cell->u.s.redirect == SYMBOL_LOCALIZED)
  { xfree (SYMBOL_BLV (cell)); cell->u.s.redirect = SYMBOL_PLAINVAL; }" ""))
    (hp-action ops "recycle" (if symbol
"cell->u.s.next = symbol_free_list; cell->u.s.function = dead_object ();
symbol_free_list = cell; ASAN_POISON_SYMBOL (cell); ++recycled;"
"set_interval_parent (cell, interval_free_list);
interval_free_list = cell; ASAN_POISON_INTERVAL (cell); ++recycled;"))
    (hp-test ops "empty" "recycled == capacity && unused > capacity")
    (hp-action ops "discard" (cat free " = checkpoint; *link = block->next; lisp_free (block);"))
    (hp-action ops "advance" "unused += recycled; link = &block->next; limit = capacity;")
    (put out (hp-code defs "heap-sweep-cells" ops))
    (put out (cat4 "gcstat.total_" cells " = used; gcstat.total_free_" (cat cells " = unused;")))
    (cc-edit-body s (cat3 "\nsweep_" cells " (void)") (join out "\n"))))

(defun hp-string-bytes ((s str) (defs node)) str
  (let ((ops (node "")))
    (hp-test ops "large" "nbytes > LARGE_STRING_BYTES || immovable")
    (hp-action ops "dedicated"
"size_t size = FLEXSIZEOF (struct sblock, data, needed);
if (size > SIZE_MAX - GC_STRING_EXTRA) string_overflow ();
b = lisp_malloc (size + GC_STRING_EXTRA, clearit, MEM_TYPE_NON_LISP);
ASAN_POISON_SBLOCK_DATA (b, size - offsetof (struct sblock, data));
data = b->data;
b->next = large_sblocks; large_sblocks = b;")
    (hp-test ops "need-block"
"!b || !lp_extent ((uintptr_t)b->next_free - (uintptr_t)b, needed + GC_STRING_EXTRA, SBLOCK_SIZE)")
    (hp-action ops "refill"
"b = lisp_malloc (SBLOCK_SIZE, false, MEM_TYPE_NON_LISP);
ASAN_POISON_SBLOCK_DATA (b, SBLOCK_SIZE - offsetof (struct sblock, data));
b->next_free = b->data; b->next = NULL;
if (current_sblock) current_sblock->next = b;
else oldest_sblock = b;
current_sblock = b;")
    (hp-action ops "reserve"
"data = b->next_free;
if ((uintptr_t) data < (uintptr_t) b->data
    || !lp_extent ((uintptr_t)data - (uintptr_t)b, needed + GC_STRING_EXTRA, SBLOCK_SIZE))
  emacs_abort ();
ASAN_PREPARE_LIVE_SDATA (data, nbytes);")
    (hp-test ops "clear" "clearit")
    (hp-action ops "zero" "if (!rt_lp_mem_zero ((uintptr_t) data, needed, SDATA_DATA_OFFSET, nbytes)) emacs_abort ();")
    (hp-action ops "commit"
"ASAN_PREPARE_LIVE_SDATA (data, nbytes);
rt_lp_mem_write ((uintptr_t) data, needed, offsetof (struct sdata, string), (uintptr_t) s);
b->next_free = (sdata *) ((char *) data + needed + GC_STRING_EXTRA);")
    (cc-edit s "  if (STRING_BYTES_MAX < nbytes)" "  eassert ((uintptr_t) b->next_free"
      (cat3 "  if (nbytes < 0 || nbytes > STRING_BYTES_MAX) string_overflow ();
  ptrdiff_t needed = sdata_size (nbytes);
  b = current_sblock;
" (hp-code defs "heap-string-bytes" ops) "\n"))))

(defun hp-compact ((s str) (defs node)) str
  (let ((ops (node "")))
    (hp-test ops "any" "tb != NULL")
    (hp-action ops "init" "to = tb->data; b = tb;")
    (hp-test ops "block" "b != NULL")
    (hp-action ops "begin"
"from = b->data; end = b->next_free;
if ((uintptr_t) end < (uintptr_t) from || (uintptr_t) end - (uintptr_t) b > SBLOCK_SIZE)
  emacs_abort ();")
    (hp-test ops "more" "from != end")
    (hp-action ops "read-size"
"uintptr_t left = (uintptr_t) end - (uintptr_t) from;
if (left < sizeof (sdata)) emacs_abort ();
owner = (struct Lisp_String *) rt_lp_mem_read ((uintptr_t) from, left, offsetof (struct sdata, string));
if (owner && owner->u.s.data != SDATA_DATA (from)) emacs_abort ();
nbytes = owner ? STRING_BYTES (owner) : SDATA_NBYTES (from);
if (nbytes < 0 || nbytes > LARGE_STRING_BYTES) emacs_abort ();
#ifdef GC_CHECK_STRING_BYTES
if (owner && string_bytes (owner) != SDATA_NBYTES (from)) emacs_abort ();
#endif
extent = sdata_size (nbytes) + GC_STRING_EXTRA;
if ((uintptr_t) extent > left) emacs_abort ();
#ifdef GC_CHECK_STRING_OVERRUN
if (memcmp (string_overrun_cookie, (char *) from + extent - GC_STRING_EXTRA,
            GC_STRING_EXTRA)) emacs_abort ();
#endif")
    (hp-test ops "live" "owner != NULL")
    (hp-test ops "fits" "lp_extent ((uintptr_t)to - (uintptr_t)tb, extent, SBLOCK_SIZE)")
    (hp-action ops "rotate"
"tb->next_free = to;
if (tb == b || !tb->next) emacs_abort ();
tb = tb->next; to = tb->data;
if (!lp_extent ((uintptr_t)to - (uintptr_t)tb, extent, SBLOCK_SIZE)) emacs_abort ();")
    (hp-test ops "moving" "from != to")
    (hp-action ops "copy-bytes"
"if (tb == b && (uintptr_t) to > (uintptr_t) from) emacs_abort ();
ASAN_PREPARE_LIVE_SDATA (to, nbytes);
if (!rt_lp_mem_move ((uintptr_t) tb, SBLOCK_SIZE, (uintptr_t) to - (uintptr_t) tb,
                     (uintptr_t) b, (uintptr_t) end - (uintptr_t) b,
                     (uintptr_t) from - (uintptr_t) b, extent)) emacs_abort ();")
    (hp-action ops "relink" "rt_lp_mem_write ((uintptr_t) owner, sizeof *owner, offsetof (struct Lisp_String, u.s.data), (uintptr_t) SDATA_DATA (to));")
    (hp-action ops "advance-to" "to = (sdata *) ((char *) to + extent);")
    (hp-action ops "advance-from" "from = (sdata *) ((char *) from + extent);")
    (hp-action ops "advance-block" "b = b->next;")
    (hp-action ops "trim" "b = tb->next; tb->next_free = to; tb->next = NULL;")
    (hp-action ops "release" "struct sblock *retired = b; b = b->next; lisp_free (retired);")
    (hp-action ops "commit" "current_sblock = tb;")
    (cc-edit-body s "\ncompact_small_strings (void)\n{"
      (cat "  struct sblock *tb = oldest_sblock, *b;
  sdata *to, *from, *end;
  struct Lisp_String *owner;
  ptrdiff_t nbytes, extent;
" (hp-code defs "heap-compact" ops)))))

(defun hp-queue-finalizers ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "more" "p != src")
    (hp-action ops "save" "lp_check_link (p); next = p->next;")
    (hp-test ops "live" "vectorlike_marked_p (&p->header)")
    (hp-test ops "empty" "NILP (p->function)")
    (hp-action ops "unlink" "unchain_finalizer (p);")
    (hp-action ops "enqueue" "finalizer_insert (dest, p);")
    (hp-action ops "advance" "p = next;")
    (cat3 "  struct Lisp_Finalizer *p = src->next, *next;\n" (hp-code defs "heap-queue-finalizers" ops) "")))

(defun hp-mark-finalizers ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "more" "p != head")
    (hp-action ops "mark" "lp_check_link (p); set_vectorlike_marked (&p->header);")
    (hp-action ops "trace" "mark_object (p->function);")
    (hp-action ops "advance" "p = p->next;")
    (cat3 "  struct Lisp_Finalizer *p = head->next;\n" (hp-code defs "heap-mark-finalizers" ops) "")))

(defun hp-run-finalizers ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "more" "finalizers->next != finalizers")
    (hp-action ops "take" "p = finalizers->next; unchain_finalizer (p); fn = p->function;")
    (hp-test ops "empty" "NILP (fn)")
    (hp-action ops "clear" "p->function = Qnil;")
    (hp-action ops "invoke" "run_finalizer_function (fn);")
    (cat3 "  struct Lisp_Finalizer *p;\n  Lisp_Object fn;\n" (hp-code defs "heap-run-finalizers" ops) "")))

(defun hp-sweep-markers ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "more" "(p = *link) != NULL")
    (hp-test ops "live" "vectorlike_marked_p (&p->header)")
    (hp-action ops "keep" "link = &p->next;")
    (hp-action ops "detach" "p->buffer = NULL;")
    (hp-action ops "unlink" "*link = p->next;")
    (cat3 "  struct Lisp_Marker **link = &BUF_MARKERS (buffer), *p;\n" (hp-code defs "heap-sweep-markers" ops) "")))

(defun hp-sweep-large-strings ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "more" "p != NULL")
    (hp-action ops "save" "next = p->next;")
    (hp-test ops "dead" "!p->data[0].string")
    (hp-action ops "release" "lisp_free (p);")
    (hp-action ops "keep" "p->next = live; live = p;")
    (hp-action ops "advance" "p = next;")
    (hp-action ops "finish" "large_sblocks = live;")
    (cat3 "  struct sblock *p = large_sblocks, *next, *live = NULL;\n" (hp-code defs "heap-sweep-large-strings" ops) "")))

(defun hp-registry-and-roots ((s str) (defs node)) str
  (let* ((s (cc-edit s "  enum mem_type type;\n};\n\n/* Root of the tree"
                     "/* Addresses of staticpro'd variables."
"  enum mem_type type;
  enum lp_owner { LP_MALLOC, LP_ARENA, LP_VECTOR, LP_TABLE } owner;
  struct ablocks *arena;
};
static_assert (sizeof (struct mem_node) == 64 && MEM_BLACK == 0 && MEM_RED == 1);
static_assert (offsetof (struct mem_node, left) == 0 && offsetof (struct mem_node, right) == 8
               && offsetof (struct mem_node, parent) == 16 && offsetof (struct mem_node, start) == 24
               && offsetof (struct mem_node, end) == 32 && offsetof (struct mem_node, color) == 40
               && offsetof (struct mem_node, type) == 44 && offsetof (struct mem_node, owner) == 48
               && offsetof (struct mem_node, arena) == 56);
static_assert (sizeof (enum mem_type) == 4 && sizeof (enum lp_owner) == 4);
extern struct mem_node lp_mem_z;
#define MEM_NIL (&lp_mem_z)
extern void mem_init (void);
extern struct mem_node *mem_insert (void *, void *, enum mem_type, enum lp_owner);
extern void mem_delete (struct mem_node *);
extern struct mem_node *mem_find (void *);

"))
         (s (cc-replace s "      MEM_TYPE_VECTOR_BLOCK);" "      MEM_TYPE_VECTOR_BLOCK, LP_VECTOR);"))
         (s (cc-edit s "/* Initialize this part of alloc.c.  */\n\nstatic void\nmem_init (void)"
                     "/* If P is a pointer into a live Lisp string object" ""))
         (s (cc-edit-body s "\nmark_maybe_pointer (void *p," (hp-candidate defs)))
         (s (cc-edit-body s "\nlive_small_vector_holding (struct mem_node *m," (hp-find-vector defs)))
         (s (cc-edit s "void ATTRIBUTE_NO_SANITIZE_ADDRESS\nmark_memory (void const *start,"
                     "#ifndef HAVE___BUILTIN_UNWIND_INIT"
"static_assert (USE_LSB_TAG && GC_POINTER_ALIGNMENT == 8 && sizeof (void *) == 8);
void lp_host_mark (uintptr_t, uintptr_t);
uintptr_t lp_host_symbols (void);
void lp_host_invalid (void);
void lp_host_mark (uintptr_t p, uintptr_t symbol) { mark_maybe_pointer ((void *) p, symbol != 0); }
uintptr_t lp_host_symbols (void) { return (uintptr_t) lispsym; }
void lp_host_invalid (void) { emacs_abort (); }

"))
         (s (cc-edit-body s "\nqueue_doomed_finalizers (struct Lisp_Finalizer *dest," (hp-queue-finalizers defs)))
         (s (cc-edit-body s "\nmark_finalizer_list (struct Lisp_Finalizer *head)" (hp-mark-finalizers defs)))
         (s (cc-edit-body s "\nrun_finalizers (struct Lisp_Finalizer *finalizers)" (hp-run-finalizers defs)))
         (s (cc-edit-body s "\nunchain_dead_markers (struct buffer *buffer)" (hp-sweep-markers defs)))
         (s (cc-edit-body s "\nfree_large_strings (void)" (hp-sweep-large-strings defs))))
    s))

(defun hp-candidate ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "dump" "pdumper_object_p (p)")
    (hp-action ops "decode" "base = (void *) ((uintptr_t) p & VALMASK);\ntype = pdumper_find_object_type (base);")
    (hp-test ops "valid" "pdumper_valid_object_type_p (type) && (p == base || (uintptr_t) p - (uintptr_t) base == (uintptr_t) type)")
    (hp-test ops "symbol-tag" "type == Lisp_Symbol")
    (hp-action ops "dump-symbol" "mark_object (make_lisp_symbol (base));")
    (hp-test ops "only" "symbol_only")
    (hp-action ops "dump-object" "mark_object (make_lisp_ptr (base, type));")
    (hp-action ops "lookup" "m = mem_find (p);")
    (hp-test ops "found" "m != MEM_NIL")
    (hp-test ops "symbol" "m->type == MEM_TYPE_SYMBOL")
    (hp-action ops "resolve" "cell = live_symbol_holding (m, p);")
    (hp-test ops "live" "cell != NULL")
    (hp-action ops "interned" "mark_object (make_lisp_symbol ((struct Lisp_Symbol *) cell));")
    (hp-test ops "cons" "m->type == MEM_TYPE_CONS")
    (hp-action ops "pair" "cell = live_cons_holding (m, p); type = Lisp_Cons;")
    (hp-test ops "string" "m->type == MEM_TYPE_STRING")
    (hp-action ops "text" "cell = live_string_holding (m, p); type = Lisp_String;")
    (hp-test ops "float" "m->type == MEM_TYPE_FLOAT")
    (hp-action ops "number" "cell = live_float_holding (m, p); type = Lisp_Float;")
    (hp-test ops "large" "m->type == MEM_TYPE_VECTORLIKE")
    (hp-action ops "vector" "cell = live_large_vector_holding (m, p); type = Lisp_Vectorlike;")
    (hp-test ops "block" "m->type == MEM_TYPE_VECTOR_BLOCK")
    (hp-action ops "small" "cell = live_small_vector_holding (m, p); type = Lisp_Vectorlike;")
    (hp-test ops "opaque" "m->type == MEM_TYPE_NON_LISP || m->type == MEM_TYPE_SPARE")
    (hp-action ops "skip" "return;")
    (hp-action ops "bad" "emacs_abort ();")
    (hp-action ops "mark" "mark_object (make_lisp_ptr (cell, type));")
    (cat3 "  struct mem_node *m;\n  void *base, *cell;\n  int type;\n#if USE_VALGRIND\n  VALGRIND_MAKE_MEM_DEFINED (&p, sizeof (p));\n#endif\n" (hp-code defs "heap-candidate" ops) "")))

(defun hp-find-vector ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "more" "VECTOR_IN_BLOCK (v, block) && (uintptr_t) v <= (uintptr_t) p")
    (hp-action ops "measure" "next = lp_checked_next (block, v, NULL);")
    (hp-test ops "inside" "(uintptr_t) p < (uintptr_t) next")
    (hp-test ops "free" "PSEUDOVECTOR_TYPEP (&v->header, PVEC_FREE)")
    (hp-action ops "miss" "return NULL;")
    (hp-action ops "check" "return live_vector_pointer (v, p);")
    (hp-action ops "advance" "v = next;")
    (cat3 "  struct vector_block *block = m->start;\n  struct Lisp_Vector *v = (struct Lisp_Vector *) block->data, *next;\n" (hp-code defs "heap-find-vector" ops) "\n  return NULL;")))

; Derive the dereferenced pointer from the registered allocation, never
; from the untrusted stack word. The field list follows the pinned ABI.
(defun hp-cell ((s str) (defs node) (kind str) (array str) (tag str)
                (fields str) (live str)) str
  (let* ((ops (node "")) (out (node ""))
         (cells (cat "b->" array))
         (used (if (= kind "string") "slots"
                   (cat4 "b == " kind "_block ? " (cat kind "_block_index : slots")))))
    (put out (cat3 "  struct " kind "_block *b = m->start;"))
    (put out (cat3 "  struct " tag " *cell;"))
    (put out (cat3 "  uintptr_t delta = (uintptr_t) p - (uintptr_t) " cells ";"))
    (put out (cat3 "  ptrdiff_t slots = ARRAYELTS (" cells ");"))
    (put out (cat3 "  ptrdiff_t index = (int64_t) lp_cell_index (delta, sizeof *cell, slots, " used ");"))
    (put out "  uintptr_t off = delta % sizeof *cell;")
    (put out "  bool readable = true;")
    (hp-test ops "within" "index >= 0")
    (hp-test ops "field" (cat4 "off == 0 || off == " tag fields ""))
    (hp-action ops "locate" (cat3 "cell = &" cells "[index];
#if GC_ASAN_POISON_OBJECTS
readable = !__asan_region_is_poisoned (cell, sizeof *cell);
#endif"))
    (hp-test ops "readable" "readable")
    (hp-test ops "live" live)
    (hp-action ops "accept" "return cell;")
    (put out (hp-code defs "heap-cell" ops))
    (put out "  return NULL;")
    (cc-edit-body s (cat3 "\nlive_" kind "_holding (struct mem_node *m,") (join out "\n"))))

(defun hp-cells ((s str) (defs node)) str
  (let* ((s (hp-cell s defs "cons" "conses" "Lisp_Cons"
              " || off == offsetof (struct Lisp_Cons, u.s.u.cdr)" "!deadp (cell->u.s.car)"))
         (s (hp-cell s defs "string" "strings" "Lisp_String"
              " || off == offsetof (struct Lisp_String, u.s.size_byte)
 || off == offsetof (struct Lisp_String, u.s.intervals)
 || off == offsetof (struct Lisp_String, u.s.data)" "cell->u.s.data != NULL"))
         (s (hp-cell s defs "symbol" "symbols" "Lisp_Symbol"
              " || off == offsetof (struct Lisp_Symbol, u.s.name)
 || off == offsetof (struct Lisp_Symbol, u.s.val)
 || off == offsetof (struct Lisp_Symbol, u.s.function)
 || off == offsetof (struct Lisp_Symbol, u.s.plist)
 || off == offsetof (struct Lisp_Symbol, u.s.next)" "!deadp (cell->u.s.function)")))
    (hp-cell s defs "float" "floats" "Lisp_Float" "" "true")))

(defun hp-follow-links ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "eligible" "h->weakness == Weak_Key && h->test == &hashtest_eq && h->count >= 64")
    (hp-test ops "valid" "h->count <= capacity && h->index_bits <= 32
 && h->index && h->next && h->key_and_value")
    (hp-action ops "bad" "emacs_abort ();")
    (hp-test ops "more" "slot < capacity")
    (hp-action ops "seed" "i = slot; key = HASH_KEY (h, i);")
    (hp-test ops "reachable" "!hash_unused_entry_key_p (key) && survives_gc_p (key)")
    (hp-test ops "pending" "i >= 0 && !survives_gc_p (HASH_VALUE (h, i))")
    (hp-action ops "mark" "if (remaining-- <= 0) emacs_abort ();
key = HASH_VALUE (h, i);
mark_object (key);")
    (hp-action ops "lookup" "ptrdiff_t bucket = knuth_hash (hash_from_key (h, key), h->index_bits);
if (bucket < 0 || bucket >= hash_table_index_size (h)) emacs_abort ();
i = h->index[bucket]; probes = h->count;")
    (hp-test ops "collision" "i != -1 && (!lp_weak_slot (i, capacity, probes) || !EQ (key, HASH_KEY (h, i)))")
    (hp-action ops "advance" "if (!lp_weak_slot (i, capacity, probes)) emacs_abort ();
--probes; i = h->next[i];")
    (hp-action ops "step" "++slot;")
    (cat "  ptrdiff_t capacity = HASH_TABLE_SIZE (h), slot = 0, i, probes, remaining = h->count;
  Lisp_Object key;
" (hp-code defs "heap-follow-links" ops))))

(defun hp-dispose-table ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "empty" "h->table_size == 0")
    (hp-test ops "valid" "n > 0 && h->index_bits > 0 && buckets > 0
 && h->count >= 0 && h->count <= n
 && index != next && index != hashes && index != pairs
 && next != hashes && next != pairs && pairs != hashes
 && lp_storage_valid (index, buckets) && lp_storage_valid (pairs, kv)
 && lp_storage_valid (next, links) && lp_storage_valid (hashes, codes)
 && buckets + kv + links + codes <= hash_table_allocated_bytes")
    (hp-action ops "bad" "emacs_abort ();")
    (hp-action ops "detach" "h->index = h->next = NULL;
h->hash = NULL; h->key_and_value = NULL;
h->table_size = h->count = h->index_bits = 0;")
    (hp-action ops "index" "lp_storage_release (index, buckets);")
    (hp-action ops "pairs" "lp_storage_release (pairs, kv);")
    (hp-action ops "links" "lp_storage_release (next, links);")
    (hp-action ops "hashes" "lp_storage_release (hashes, codes);")
    (cat "struct Lisp_Hash_Table *h = PSEUDOVEC_STRUCT (vector, Lisp_Hash_Table);
static_assert (sizeof (hash_idx_t) == 4 && sizeof (hash_hash_t) == 4);
ptrdiff_t n = h->table_size;
ptrdiff_t buckets = (int64_t) lp_bucket_bytes (h->index_bits, sizeof *h->index);
ptrdiff_t kv = n * (2 * (ptrdiff_t) sizeof *h->key_and_value);
ptrdiff_t links = n * (ptrdiff_t) sizeof *h->next, codes = n * (ptrdiff_t) sizeof *h->hash;
void *index = h->index, *pairs = h->key_and_value, *next = h->next, *hashes = h->hash;
" (hp-code defs "heap-dispose-table" ops))))

(defun hp-resource ((defs node) (init str) (present str) (detach str) (dispose str)) str
  (let ((ops (node "")))
    (hp-test ops "present" present)
    (hp-action ops "detach" detach)
    (hp-action ops "dispose" dispose)
    (cat3 init "\n" (hp-code defs "heap-dispose-resource" ops))))

(defun hp-finalizer-links ((s str) (defs node)) str
  (let ((add (node "")) (drop (node "")))
    (hp-test add "vacant" "!finalizer->prev && !finalizer->next")
    (hp-test add "consistent" "element->prev && element->prev->next == element")
    (hp-action add "bad" "emacs_abort ();")
    (hp-action add "prepare" "if (!rt_lp_set_links ((uintptr_t) finalizer, sizeof *finalizer,
    offsetof (struct Lisp_Finalizer, prev), offsetof (struct Lisp_Finalizer, next),
    (uintptr_t) element->prev, (uintptr_t) element)) emacs_abort ();")
    (hp-action add "publish" "if (!rt_lp_connect ((uintptr_t) element->prev, (uintptr_t) element, sizeof *finalizer,
    offsetof (struct Lisp_Finalizer, prev), offsetof (struct Lisp_Finalizer, next),
    (uintptr_t) finalizer)) emacs_abort ();")
    (hp-test drop "linked" "finalizer->prev != NULL")
    (hp-test drop "consistent" "(!finalizer->prev && !finalizer->next)
 || (finalizer->prev && finalizer->next && finalizer->prev->next == finalizer
     && finalizer->next->prev == finalizer)")
    (hp-action drop "bad" "emacs_abort ();")
    (hp-action drop "splice" "if (!rt_lp_connect ((uintptr_t) finalizer->prev, (uintptr_t) finalizer->next, sizeof *finalizer,
    offsetof (struct Lisp_Finalizer, prev), offsetof (struct Lisp_Finalizer, next), 0)) emacs_abort ();")
    (hp-action drop "clear" "if (!rt_lp_set_links ((uintptr_t) finalizer, sizeof *finalizer,
    offsetof (struct Lisp_Finalizer, prev), offsetof (struct Lisp_Finalizer, next), 0, 0)) emacs_abort ();")
    (cc-edit-body
      (cc-edit-body s "\nfinalizer_insert (struct Lisp_Finalizer *element," (cat "  lp_check_link (finalizer); lp_check_link (element->prev);\n" (hp-code defs "heap-link" add)))
      "\nunchain_finalizer (struct Lisp_Finalizer *finalizer)" (cat "  lp_check_link (finalizer);
  if (finalizer->prev) lp_check_link (finalizer->prev);
  if (finalizer->next) lp_check_link (finalizer->next);\n"
        (hp-code defs "heap-unlink" drop)))))

; Only the host actions cross the C ABI. Guard the concrete layout
; before any cast. Module functions are opaque in alloc.c on this ABI.
(defun hp-destructor ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "invalid" "kind > PVEC_TAG_MAX")
    (hp-action ops "bad" "emacs_abort ();")
    (hp-test ops "is-bignum" "kind == PVEC_BIGNUM")
    (hp-action ops "drop-bignum" "if (bytes < sizeof (struct Lisp_Bignum)) emacs_abort ();
if (!rt_lp_drop_embedded ((uintptr_t) vector, bytes, offsetof (struct Lisp_Bignum, value),
                          sizeof (mpz_t), (uintptr_t) mpz_clear)) emacs_abort ();")
    (hp-test ops "is-overlay" "kind == PVEC_OVERLAY")
    (hp-action ops "drop-overlay" (cat "if (bytes < sizeof (struct Lisp_Overlay)) emacs_abort ();
" (hp-resource defs "struct Lisp_Overlay *o = PSEUDOVEC_STRUCT (vector, Lisp_Overlay);
void *interval = o->interval;" "interval != NULL" "o->interval = NULL;" "xfree (interval);")))
    (hp-test ops "is-finalizer" "kind == PVEC_FINALIZER")
    (hp-action ops "drop-finalizer" "if (bytes < sizeof (struct Lisp_Finalizer)) emacs_abort ();
unchain_finalizer (PSEUDOVEC_STRUCT (vector, Lisp_Finalizer));")
    (hp-test ops "is-font" "kind == PVEC_FONT && (vector->header.size & PSEUDOVECTOR_SIZE_MASK) == FONT_OBJECT_MAX")
    (hp-action ops "drop-font" "if (bytes < sizeof (struct font)) emacs_abort ();
struct font *f = PSEUDOVEC_STRUCT (vector, font);
if (f->driver) {
  eassert (valid_font_driver (f->driver));
  if (!rt_lp_drop_embedded ((uintptr_t) f, bytes, 0, sizeof *f, (uintptr_t) f->driver->close_font)) emacs_abort ();
}")
    (hp-test ops "is-thread" "kind == PVEC_THREAD")
    (hp-action ops "drop-thread" "if (bytes < sizeof (struct thread_state)) emacs_abort ();
finalize_one_thread (PSEUDOVEC_STRUCT (vector, thread_state));")
    (hp-test ops "is-mutex" "kind == PVEC_MUTEX")
    (hp-action ops "drop-mutex" "if (bytes < sizeof (struct Lisp_Mutex)) emacs_abort ();
finalize_one_mutex (PSEUDOVEC_STRUCT (vector, Lisp_Mutex));")
    (hp-test ops "is-condition" "kind == PVEC_CONDVAR")
    (hp-action ops "drop-condition" "if (bytes < sizeof (struct Lisp_CondVar)) emacs_abort ();
finalize_one_condvar (PSEUDOVEC_STRUCT (vector, Lisp_CondVar));")
    (hp-test ops "is-marker" "kind == PVEC_MARKER")
    (hp-action ops "drop-marker" "if (bytes < sizeof (struct Lisp_Marker)) emacs_abort ();
if (PSEUDOVEC_STRUCT (vector, Lisp_Marker)->buffer) emacs_abort ();")
    (hp-test ops "is-user" "kind == PVEC_USER_PTR")
    (hp-action ops "drop-user" "if (bytes < sizeof (struct Lisp_User_Ptr)
    || !rt_lp_drop_user ((uintptr_t) vector, bytes, offsetof (struct Lisp_User_Ptr, finalizer),
                         offsetof (struct Lisp_User_Ptr, p))) emacs_abort ();")
    (hp-test ops "is-parser" "kind == PVEC_TS_PARSER")
    (hp-action ops "drop-parser" "#ifdef HAVE_TREE_SITTER
if (bytes < sizeof (struct Lisp_TS_Parser)) emacs_abort ();
struct Lisp_TS_Parser *parser = PSEUDOVEC_STRUCT (vector, Lisp_TS_Parser);
if (parser->need_to_gc_buffer) {
  parser->need_to_gc_buffer = false;
  Fkill_buffer (parser->buffer);
}
if (!rt_lp_drop_pair ((uintptr_t) parser, bytes, offsetof (struct Lisp_TS_Parser, tree),
                      offsetof (struct Lisp_TS_Parser, parser),
                      (uintptr_t) ts_tree_delete, (uintptr_t) ts_parser_delete)) emacs_abort ();
#else
emacs_abort ();
#endif")
    (hp-test ops "is-query" "kind == PVEC_TS_COMPILED_QUERY")
    (hp-action ops "drop-query" "#ifdef HAVE_TREE_SITTER
if (bytes < sizeof (struct Lisp_TS_Query)
    || !rt_lp_drop_pair ((uintptr_t) vector, bytes, offsetof (struct Lisp_TS_Query, query),
                         offsetof (struct Lisp_TS_Query, cursor),
                         (uintptr_t) ts_query_delete, (uintptr_t) ts_query_cursor_delete)) emacs_abort ();
#else
emacs_abort ();
#endif")
    (hp-test ops "is-module" "kind == PVEC_MODULE_FUNCTION")
    (hp-action ops "drop-module" (cat3 "#ifdef HAVE_MODULES\n" "if (bytes < header_size + 8 * word_size) emacs_abort ();
ATTRIBUTE_MAY_ALIAS struct Lisp_Module_Function *f = (struct Lisp_Module_Function *) vector;
if (!rt_lp_drop_embedded ((uintptr_t) f, bytes, 0, header_size + 8 * word_size,
                         (uintptr_t) module_finalize_function)) emacs_abort ();" "\n#else\nemacs_abort ();\n#endif"))
    (hp-test ops "is-unit" "kind == PVEC_NATIVE_COMP_UNIT")
    (hp-action ops "drop-unit" (cat3 "#ifdef HAVE_NATIVE_COMP\n" "if (bytes < sizeof (struct Lisp_Native_Comp_Unit)) emacs_abort ();
if (!rt_lp_drop_embedded ((uintptr_t) vector, bytes, 0, sizeof (struct Lisp_Native_Comp_Unit),
                         (uintptr_t) unload_comp_unit)) emacs_abort ();" "\n#else\nemacs_abort ();\n#endif"))
    (hp-test ops "is-subr" "kind == PVEC_SUBR")
    (hp-action ops "drop-subr" (cat3 "#ifdef HAVE_NATIVE_COMP\n" (cat "if (bytes < sizeof (struct Lisp_Subr)) emacs_abort ();
" (hp-resource defs "struct Lisp_Subr *f = PSEUDOVEC_STRUCT (vector, Lisp_Subr);
char *name, *native;" "!NILP (f->native_comp_u)"
      "name = (char *) f->symbol_name; native = f->native_c_name;
if (name && name == native) emacs_abort ();
f->symbol_name = NULL; f->native_c_name = NULL; f->native_comp_u = Qnil;"
      "xfree (name); xfree (native);")) "\n#else\nemacs_abort ();\n#endif"))
    (hp-test ops "is-table" "kind == PVEC_HASH_TABLE")
    (hp-action ops "drop-table" (cat "if (bytes < sizeof (struct Lisp_Hash_Table)) emacs_abort ();
" (hp-dispose-table defs)))
    (hp-test ops "is-obarray" "kind == PVEC_OBARRAY")
    (hp-action ops "drop-obarray" (cat "if (bytes < sizeof (struct Lisp_Obarray)) emacs_abort ();
" (hp-resource defs "struct Lisp_Obarray *o = PSEUDOVEC_STRUCT (vector, Lisp_Obarray);
void *buckets = o->buckets;
ptrdiff_t bytes = (int64_t) lp_bucket_bytes (o->size_bits, sizeof *o->buckets);"
      "buckets != NULL" "if (!lp_storage_valid (buckets, bytes)) emacs_abort ();
o->buckets = NULL; o->count = o->size_bits = 0;" "lp_storage_release (buckets, bytes);")))
    (cat "  unsigned kind = PSEUDOVECTOR_TYPE (vector);\n" (hp-code defs "heap-destroy" ops))))

(defun hp-retire ((s str) (defs node)) str
  (let* ((s (hp-check-link (hp-finalizer-links s defs) defs))
         (sig "cleanup_vector (struct Lisp_Vector *vector, ptrdiff_t bytes)")
         (s (cc-replace s "cleanup_vector (struct Lisp_Vector *vector)" sig))
         (s (cc-edit-body s sig (hp-destructor defs)))
         (s (cc-replace s "static ptrdiff_t hash_table_allocated_bytes = 0;"
"extern ptrdiff_t rt_lp_rb_usage_for_gc (void);
#define hash_table_allocated_bytes (rt_lp_rb_usage_for_gc ())"))
         (s (cc-replace s "/* Release extra resources still in use by VECTOR,"
"extern struct mem_node *rt_lp_rb_storage_valid (void *, ptrdiff_t);
extern void rt_lp_rb_storage_release (void *, ptrdiff_t);
#define lp_storage_valid rt_lp_rb_storage_valid
#define lp_storage_release rt_lp_rb_storage_release

/* Release extra resources still in use by VECTOR,")))
    (cc-edit s "/* Like xmalloc, but makes allocation count toward the total consing"
               "/* Put an entry in staticvec,"
"void lp_host_tally (ptrdiff_t);
void lp_host_tally (ptrdiff_t bytes) { tally_consing (bytes); }

")))

(defun hp-recycle-cons ((s str) (defs node)) str
  (let ((ops (node "")))
    (hp-test ops "owned" "m != MEM_NIL && m->owner == LP_ARENA && m->type == MEM_TYPE_CONS")
    (hp-test ops "live" "live_cons_p (m, ptr)")
    (hp-action ops "bad" "emacs_abort ();")
    (hp-action ops "invalidate" "ptr->u.s.car = dead_object (); ptr->u.s.u.chain = cons_free_list;")
    (hp-action ops "publish" "cons_free_list = ptr; tally_consing (- (ptrdiff_t) sizeof *ptr);")
    (hp-action ops "poison" "ASAN_POISON_CONS (ptr);")
    (cc-edit-body
      (cc-replace s "/* Explicitly free a cons cell"
        "static bool live_cons_p (struct mem_node *, void *);\n\n/* Explicitly free a cons cell")
      "\nfree_cons (struct Lisp_Cons *ptr)"
      (cat "  struct mem_node *m = mem_find (ptr);\n" (hp-code defs "heap-recycle-cons" ops)))))

; Return a pointer derived from the registered base, after checking that
; the whole requested span fits. The initial zero vector has only a header.
(defun hp-vector-addresses ((s str)) str
  (let ((s (cc-edit-body s "\nADVANCE (struct Lisp_Vector *v, ptrdiff_t nbytes)"
"  struct mem_node *m = mem_find (v);
  if (m == MEM_NIL || m->owner != LP_VECTOR || m->type != MEM_TYPE_VECTOR_BLOCK)
    emacs_abort ();
  uintptr_t base = (uintptr_t) m->start;
  int64_t end = (int64_t) lp_block_end ((uintptr_t) v - base, nbytes,
                                       (uintptr_t) m->end - base);
  if (end < 0) emacs_abort ();
  return (struct Lisp_Vector *) ((char *) m->start + end);")))
    (cc-replace s "/* Allocate vector from a vector block.  */"
"static inline ptrdiff_t
lp_free_vector_extent (struct Lisp_Vector *v)
{
  ADVANCE (v, header_size);
  if (!PSEUDOVECTOR_TYPEP (&v->header, PVEC_FREE)) emacs_abort ();
  ptrdiff_t bytes = pseudovector_nbytes (&v->header);
  if (bytes < VBLOCK_BYTES_MIN) emacs_abort ();
  ADVANCE (v, bytes);
  return bytes;
}

/* Allocate vector from a vector block.  */")))

(defun hp-check-link ((s str) (defs node)) str
  (let ((ops (node "")))
    (hp-test ops "sentinel" "p == &finalizers || p == &doomed_finalizers")
    (hp-test ops "aligned" "p && (uintptr_t) p % alignof (struct Lisp_Finalizer) == 0")
    (hp-test ops "dump" "pdumper_object_p (p)")
    (hp-test ops "record" "pdumper_find_object_type (p) == Lisp_Vectorlike")
    (hp-action ops "lookup" "m = mem_find (p);")
    (hp-test ops "within" "m != MEM_NIL && m->owner == LP_VECTOR && m->type == MEM_TYPE_VECTOR_BLOCK
 && lp_extent ((uintptr_t) p - (uintptr_t) m->start, sizeof *p,
               (uintptr_t) m->end - (uintptr_t) m->start)")
    (hp-test ops "typed" "PSEUDOVECTOR_TYPEP (&p->header, PVEC_FINALIZER)
 && pseudovector_nbytes (&p->header) == vroundup (sizeof *p)")
    (hp-action ops "bad" "emacs_abort ();")
    (cc-replace s "static void\ninit_finalizer_list ("
      (cat3 "static void
lp_check_link (struct Lisp_Finalizer *p)
{
  struct mem_node *m;
" (hp-code defs "heap-check-link" ops) "
}

static void
init_finalizer_list ("))))

; This exact, checked fold can neither escape its mutable slice nor call
; Lisp. Check the common span once. At each step [x0,x2) contains x1
; remaining bytes. Both 32-byte blocks must fit before either load.
(defun hp-reverse-fold? ((d node)) bool
  (and (= (get d 1) "lp_sort_reverse")
       (iv-same d (at (read-all "
         (defun lp_sort_reverse ((data i64) (cap i64)) i64
           (when (or (< cap 0) (/= (logand cap 7) 0)) (sys_abort))
           (fold (i 0 (shr cap 4)) (ignored 0)
             (let* ((lo (* i 8)) (hi (- (- cap 8) lo))
                    (a (lp_mem_read data cap lo)) (b (lp_mem_read data cap hi)))
               (lp_mem_write data cap lo b)
               (lp_mem_write data cap hi a))))") 0))))
(defun hp-reverse-code () str
  "_rt_lp_sort_reverse:
tbnz x1,#63,5f
tst x1,#7
b.ne 5f
cmp x1,#16
b.lo 4f
cmp x0,#0
b.le 5f
tst x0,#7
b.ne 5f
adds x2,x0,x1
b.vs 5f
cmp x1,#64
b.lo 2f
1:
ldp q0,q1,[x0]
ldp q2,q3,[x2,#-32]!
ext v0.16b,v0.16b,v0.16b,#8
ext v1.16b,v1.16b,v1.16b,#8
ext v2.16b,v2.16b,v2.16b,#8
ext v3.16b,v3.16b,v3.16b,#8
stp q3,q2,[x0],#32
stp q1,q0,[x2]
sub x1,x1,#64
cmp x1,#64
b.hs 1b
2:
cmp x1,#16
b.lo 4f
ldr x3,[x0]
ldr x4,[x2,#-8]!
str x4,[x0],#8
str x3,[x2]
sub x1,x1,#16
b 2b
4:
mov x0,#0
ret
5:
b _abort")

; The fixed imports are only visible to the embedded memory module.
; User-supplied scalar programs never share this instruction table.
(defun hp-memory-native ((labels i64) (source str) (emit bool) (port bool)) unit
  (let* ((bindings (node "")) (decls (node "")) (defs (nm-checked source))
         (pieces (node "")))
    (rt-bindings bindings decls (rt-math) "math")
    (rt-bindings bindings decls
      (read-all "(malloc 1) (calloc 2) (realloc 2) (free 1) (aligned_alloc 2)
                 (abort 0)") "sys")
    ; A failed span calculation returns zero. Keep the guard at the
    ; instruction itself, including when a source-level guard is omitted.
    (rt-bindings bindings decls
      (read-all "(gc_size 0 \"adrp x9,_lp_mark_stk@PAGE\\nadd x9,x9,_lp_mark_stk@PAGEOFF\\nldr x0,[x9,#8]\")
                 (gc_depth 0 \"adrp x9,_lp_mark_stk@PAGE\\nadd x9,x9,_lp_mark_stk@PAGEOFF\\nldr x0,[x9,#16]\")
                 (gc_set_depth 1 \"adrp x9,_lp_mark_stk@PAGE\\nadd x9,x9,_lp_mark_stk@PAGEOFF\\nstr x0,[x9,#16]\")
                 (gc_take_buffer 0 \"adrp x9,_lp_mark_stk@PAGE\\nadd x9,x9,_lp_mark_stk@PAGEOFF\\nldr x0,[x9]\")
                 (gc_install 2 \"adrp x9,_lp_mark_stk@PAGE\\nadd x9,x9,_lp_mark_stk@PAGEOFF\\nstp x0,x1,[x9]\")
                 (gc_slot 1 \"adrp x9,_lp_mark_stk@PAGE\\nadd x9,x9,_lp_mark_stk@PAGEOFF\\nldp x10,x11,[x9]\\ncbz x10,1f\\ncmp x0,x11\\nb.lo 2f\\n1: bl _lp_host_invalid\\n2: add x0,x10,x0,lsl #4\")
                 (gc_finish 2 \"adrp x9,_lp_mark_stk@PAGE\\nadd x9,x9,_lp_mark_stk@PAGEOFF\\nstr x1,[x9,#16]\")
                 (gc_count 1 \"ldr x0,[x0]\")
                 (gc_value 1 \"ldr x0,[x0,#8]\")
                 (gc_set_count 2 \"str x1,[x0]\")
                 (gc_set_value 2 \"str x1,[x0,#8]\")
                 (gc_load_word 1 \"ldr x0,[x0,#8]\\nldr x0,[x0]\")
                 (gc_skip 1 \"bl _lp_host_skip\")
                 (gc_visit 1 \"bl _lp_host_visit\")
                 (rb_nil 0 \"adrp x9,_lp_mem_z@PAGE\\nadd x9,x9,_lp_mem_z@PAGEOFF\\nmov x0,x9\")
                 (rb_null 0 \"mov x0,#0\")
                 (rb_allocate 0 \"mov x0,#64\\nbl _rt_lp_xmalloc\")
                 (rb_retire 1 \"bl _rt_lp_xfree\")
                 (host_bad_registry 0 \"bl _lp_host_invalid\")
                 (rb_left 1 \"ldr x0,[x0,#0]\")
                 (rb_set_left 2 \"str x1,[x0,#0]\")
                 (rb_right 1 \"ldr x0,[x0,#8]\")
                 (rb_set_right 2 \"str x1,[x0,#8]\")
                 (rb_parent 1 \"ldr x0,[x0,#16]\")
                 (rb_set_parent 2 \"str x1,[x0,#16]\")
                 (rb_start 1 \"ldr x0,[x0,#24]\")
                 (rb_set_start 2 \"str x1,[x0,#24]\")
                 (rb_end 1 \"ldr x0,[x0,#32]\")
                 (rb_set_end 2 \"str x1,[x0,#32]\")
                 (rb_color 1 \"ldr w0,[x0,#40]\")
                 (rb_set_color 2 \"str w1,[x0,#40]\")
                 (rb_type 1 \"ldr w0,[x0,#44]\")
                 (rb_set_type 2 \"str w1,[x0,#44]\")
                 (rb_owner 1 \"ldr w0,[x0,#48]\")
                 (rb_set_owner 2 \"str w1,[x0,#48]\")
                 (rb_arena 1 \"ldr x0,[x0,#56]\")
                 (rb_set_arena 2 \"str x1,[x0,#56]\")
                 (rb_root 0 \"adrp x9,_lp_mem_z@PAGE\\nadd x9,x9,_lp_mem_z@PAGEOFF\\nldr x0,[x9,#64]\")
                 (rb_set_root 1 \"adrp x9,_lp_mem_z@PAGE\\nadd x9,x9,_lp_mem_z@PAGEOFF\\nstr x0,[x9,#64]\")
                 (rb_low 0 \"adrp x9,_lp_mem_z@PAGE\\nadd x9,x9,_lp_mem_z@PAGEOFF\\nldr x0,[x9,#72]\")
                 (rb_set_low 1 \"adrp x9,_lp_mem_z@PAGE\\nadd x9,x9,_lp_mem_z@PAGEOFF\\nstr x0,[x9,#72]\")
                 (rb_high 0 \"adrp x9,_lp_mem_z@PAGE\\nadd x9,x9,_lp_mem_z@PAGEOFF\\nldr x0,[x9,#80]\")
                 (rb_set_high 1 \"adrp x9,_lp_mem_z@PAGE\\nadd x9,x9,_lp_mem_z@PAGEOFF\\nstr x0,[x9,#80]\")
                 (host_oom 1 \"bl _memory_full\")
                 (host_mark 2 \"bl _lp_host_mark\")
                 (host_symbols 0 \"bl _lp_host_symbols\")
                 (host_bad_stack 0 \"bl _lp_host_invalid\")
                 (host_strlen 1 \"bl _strlen\")
                 (host_putenv 1 \"bl _putenv\\nsxtw x0,w0\")
                 (host_sbytes 1 \"bl _lp_host_sbytes\")
                 (host_sdata 1 \"bl _lp_host_sdata\")
                 (rb_address 1 \"\")
                 (rb_manage 1 \"\")
                 (rb_unmanage 1 \"\")
                 (rb_table 1 \"\")
                 (rb_untable 1 \"\")
                 (rb_usage 0 \"adrp x9,_lp_mem_z@PAGE\\nadd x9,x9,_lp_mem_z@PAGEOFF\\nldr x0,[x9,#88]\")
                 (rb_set_usage 1 \"adrp x9,_lp_mem_z@PAGE\\nadd x9,x9,_lp_mem_z@PAGEOFF\\nstr x0,[x9,#88]\")
                 (host_tally 1 \"bl _lp_host_tally\")
                 (host_probe 1 \"bl _lp_host_probe\")
                 (host_dumped 1 \"bl _lp_host_dumped\")
                 (host_end 1 \"bl _lp_host_end\")
                 (host_capacity 4 \"bl _rt_lp_capacity\")
                 (host_array_bytes 2 \"bl _rt_lp_array_bytes\")
                 (ld 1 \"cbnz x0,1f\\nbl _abort\\n1: ldr x0,[x0]\")
                 (st 2 \"cbnz x0,1f\\nbl _abort\\n1: str x1,[x0]\")
                 (take_word 1 \"cbnz x0,1f\\nbl _abort\\n1: ldr x1,[x0]\\nstr xzr,[x0]\\nmov x0,x1\")
                 (drop_one 2 \"cbnz x1,1f\\nbl _abort\\n1: blr x1\")
                 (sys_memmove 3 \"cbz x0,1f\\ncbnz x1,2f\\n1: bl _abort\\n2: bl _memmove\")
                 (sys_memset 3 \"cbnz x0,1f\\nbl _abort\\n1: bl _memset\")") "op")
    (rt-bindings bindings decls
      (read-all "(host_dlopen 2 \"bl _dlopen\")
                 (host_dlsym 2 \"bl _dlsym\")
                 (host_dlfunc 2 \"bl _dlsym\")
                 (host_dlerror 0 \"bl _dlerror\")
                 (host_dlclose 1 \"bl _dlclose\\nsxtw x0,w0\")
                 (host_dladdr 2 \"bl _dladdr\\nsxtw x0,w0\")
                 (host_emacs_abort 0 \"bl _emacs_abort\")
                 (host_tparm 5 \"sub sp,sp,#32\\nstp x1,x2,[sp]\\nstp x3,x4,[sp,#16]\\nbl _tparm\\nadd sp,sp,#32\")") "op")
    (each defs (lambda ((d node)) unit (put pieces (iv-text d))))
    (let ((checked (cat3 (join decls "\n") "\n" (join pieces "\n"))))
      (compile-file checked (read-all checked) "check" (compiler-options false)))
    (each defs (lambda ((d node)) unit
      (require (and (= (head d) "defun") (begins (get d 1) "lp_")
                    (= (get d 3) "i64") (<= (size (at d 2)) 8)) "memory ABI")
      (push! bindings (two (get d 1) (iv-num (size (at d 2))) (node (cat "bl _rt_" (get d 1)))))))
    (when emit
      (let ((c (rt-context bindings 0)))
        (move c labels)
        (print ".text\n.p2align 2")
        (let ((first (if port (+ (size (read-all (hp-memory-source))) (if (= (arg 0) "posix-assembly") (size (read-all (hp-emacs-source))) 0)) 0)))
          (fold (i first (size defs)) (k 0)
            (let ((d (at defs i)))
              (unless (and (= (arg 0) "emacs-base") (ml-mark? (get d 1)))
                (print (cat ".private_extern _rt_" (get d 1)))
                (if (hp-reverse-fold? d) (print (hp-reverse-code)) (rt-function c d)))) 0)
          (progn0))))))

(defun hp-emacs-object () unit
  (hp-memory-native 0 (cat3 (hp-memory-source) "\n" (hp-emacs-source)) true true)
  ; One 64-byte black leaf followed by root, low, high and table bytes.
  (print ".private_extern _lp_mem_z\n.zerofill __DATA,__bss,_lp_mem_z,96,3\n.text\n.p2align 2")
  (unless (= (arg 0) "emacs-base") (print ".private_extern _lp_mark_stk\n.zerofill __DATA,__bss,_lp_mark_stk,24,3\n.text\n.p2align 2"))
  (each (read-all "mark_object mark_objects process_mark_stack grow_mark_stack mark_stack_empty_p
                   mark_stack_push_value mark_stack_push_values mark_stack_pop
                   mem_init mem_find mem_insert mem_delete hash_table_alloc_bytes hash_table_free_bytes
                   xmalloc xzalloc xrealloc xfree xnmalloc xnrealloc xpalloc
                   xstrdup xlispstrdup dupstring xputenv mark_memory lisp_malloc lisp_free
                   new_region_cache free_region_cache invalidate_region_cache
                   know_region_cache region_cache_forward region_cache_backward")
    (lambda ((name node)) unit
      (unless (and (= (arg 0) "emacs-base") (ml-mark? (cat "lp_" (tag name))))
        (print (cat4 ".globl _" (tag name) "\n_" (cat3 (tag name) ":\nb _rt_lp_" (tag name))))))))

(defun hp-memory-header () unit
  (each (nm-checked (hp-memory-source)) (lambda ((d node)) unit
    (let ((params (node "")))
      (each (at d 2) (lambda ((p node)) unit
        (require (= (get p 1) "i64") "memory parameter")
        (put params "uint64_t")))
      (print (cat4 "extern uint64_t rt_" (get d 1) "("
        (cat (if (= (size params) 0) "void" (join params ",")) ");")))))))
