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
             (cat3 (hp-emit ops (at x 2)) " else " (hp-emit ops (at x 3)))))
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
    (cat4 "/* Lispect: " name " */\n" (hp-seq ops d 4))))
(defun hp-program () node
  (let* ((src (hp-source)) (forms (read-all src)) (defs (node "")))
    (compile-file src forms "check" (compiler-options false))
    (each forms (lambda ((d node)) unit
      (require (= (head d) "defun") "heap: definitions only")
      (push! defs (one (get d 1) d))))
    defs))

; The allocation result stays local until the failure and registration
; checks have run. Reallocation never publishes a failed replacement.
(defun hp-allocate ((defs node) (zero str) (raw str) (tracked str) (record str)) str
  (let ((ops (node "")))
    (hp-test ops "zero" zero)
    (hp-action ops "clear" "val = calloc (1, storage);")
    (hp-action ops "raw" raw)
    (hp-test ops "failed" "!val")
    (hp-action ops "oom" "memory_full (size);")
    (hp-test ops "tracked" tracked)
    (hp-action ops "register" record)
    (hp-action ops "probe" "MALLOC_PROBE (size);")
    (cat3 "  void *val;\n  size_t storage = lp_storage_bytes (size);\n" (hp-code defs "heap-allocate" ops) "\n  return val;")))
(defun hp-release ((defs node) (managed bool)) str
  (let ((ops (node "")))
    (hp-test ops "owned" "block && !pdumper_object_p (block)")
    (hp-action ops "lookup-block" (if managed "m = mem_find (block);" ""))
    (hp-action ops "release" "free (block);")
    (hp-action ops "forget" (if managed "mem_delete (m);" ""))
    (cat (if managed "  struct mem_node *m;\n" "") (hp-code defs "heap-release" ops))))
(defun hp-allocators ((s str) (defs node)) str
  (let* ((s (cc-edit-body s "\nxmalloc (size_t size)" (hp-allocate defs "false" "val = malloc (storage);" "false" "")))
         (s (cc-edit-body s "\nxzalloc (size_t size)" (hp-allocate defs "true" "val = malloc (storage);" "false" "")))
         (s (cc-edit-body s "\nxrealloc (void *block," (hp-allocate defs "false" "val = realloc (block, storage);" "false" "")))
         (s (cc-edit-body s "\nxfree (void *block)" (hp-release defs false)))
         (s (cc-edit-body s "\nlisp_malloc (size_t nbytes," (cat
"#if !USE_LSB_TAG || defined GC_MALLOC_CHECK
# error unsupported Lispect heap configuration
#endif
  static_assert (SIZE_MAX == UINT64_MAX && PTRDIFF_MAX == INT64_MAX);
  size_t size = nbytes;
" (hp-allocate defs "clearit" "val = malloc (storage);" "type != MEM_TYPE_NON_LISP"
                "mem_insert (val, (char *) val + size, type);"))))
         (s (cc-edit-body s "\nlisp_free (void *block)" (hp-release defs true)))
         (s (cc-replace s "  eassert (0 < len && len <= VECTOR_ELTS_MAX);\n  ptrdiff_t nbytes = header_size + len * word_size;"
             "  ptrdiff_t nbytes = (int64_t) lp_vector_bytes (len, VECTOR_ELTS_MAX, header_size, word_size);
  if (nbytes < 0) memory_full (SIZE_MAX);"))
         (array "  ptrdiff_t nbytes = (int64_t) lp_array_bytes (nitems, item_size);
  if (nbytes < 0) memory_full (SIZE_MAX);
  return ")
         (s (cc-edit-body s "\nxnmalloc (" (cat array "xmalloc (nbytes);")))
         (s (cc-edit-body s "\nxnrealloc (" (cat array "xrealloc (pa, nbytes);"))))
    (cc-edit-body s "\nxpalloc (void *pa,"
"  ptrdiff_t old = *nitems;
  if (!pa) *nitems = 0;
  ptrdiff_t n = (int64_t) lp_capacity (old, nitems_incr_min, nitems_max, item_size);
  if (n < 0) memory_full (SIZE_MAX);
  void *next = xnrealloc (pa, n, item_size);
  *nitems = n;
  return next;")))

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

(defun hp-push ((defs node) (many bool)) str
  (let ((ops (node "")))
    (hp-test ops "full" "mark_stk.sp == mark_stk.size")
    (hp-action ops "grow" "grow_mark_stack ();")
    (hp-test ops "room" "mark_stk.stack && mark_stk.sp >= 0 && mark_stk.sp < mark_stk.size")
    (hp-action ops "bad" "emacs_abort ();")
    (hp-action ops "publish" (if many
      "mark_stk.stack[mark_stk.sp++] = (struct mark_entry){.n = n, .u.values = values};"
      "mark_stk.stack[mark_stk.sp++] = (struct mark_entry){.n = 0, .u.value = value};"))
    (cat (if many "  if (!n) return;\n  if (!values || n < 0 || n > PTRDIFF_MAX / sizeof *values) emacs_abort ();\n" "")
         (hp-code defs "heap-push" ops))))
(defun hp-stack ((s str) (defs node)) str
  (let* ((ops (node ""))
         (s (cc-edit-body s "\nmark_stack_push_value (" (hp-push defs false)))
         (s (cc-edit-body s "\nmark_stack_push_values (" (hp-push defs true))))
    (hp-test ops "single" "e->n == 0")
    (hp-action ops "pop-one" "obj = e->u.value; --mark_stk.sp;")
    (hp-action ops "skip"
"if (e->n < 0 || !e->u.values) emacs_abort ();
if (e->n >= 64 && (e->n & 3) == 0
    && lp_fixnums (XLI (e->u.values[0]), XLI (e->u.values[1]),
                   XLI (e->u.values[2]), XLI (e->u.values[3])))
  lp_skip_immediates (e);")
    (hp-test ops "valid" "e->n > 0")
    (hp-action ops "bad" "emacs_abort ();")
    (hp-action ops "take" "obj = *e->u.values++; --e->n;")
    (hp-test ops "empty" "e->n == 0")
    (hp-action ops "drop" "--mark_stk.sp;")
    (cc-edit-body s "\nmark_stack_pop (void)"
      (cat3 "  if (mark_stk.sp <= 0 || mark_stk.sp > mark_stk.size) emacs_abort ();
  struct mark_entry *e = &mark_stk.stack[mark_stk.sp - 1];
  Lisp_Object obj;
" (hp-code defs "heap-pop" ops) "\n  return obj;"))))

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
    (hp-test ops "pending" "mark_stk.sp > base_sp")
    (hp-action ops "pop" "obj = mark_stack_pop (); done = false;")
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
    (cc-edit-body (cc-replace s "/* Traverse and mark objects on the mark stack"
                    (cat (hp-run-helper) "/* Traverse and mark objects on the mark stack"))
                  "\nprocess_mark_stack (ptrdiff_t base_sp)"
      (cat3 "  static_assert (!GC_CDR_COUNT);
  if (base_sp < 0 || base_sp > mark_stk.sp) emacs_abort ();
  Lisp_Object obj;
  bool done;
  void *po;
" (hp-code defs "heap-mark" ops)
"\n  if (mark_stk.sp != base_sp) emacs_abort ();"))))

(defun hp-weak ((s str) (defs node)) str
  (let ((ops (node "")))
    (hp-action ops "restart" "marked = false; first = h = weak_hash_tables; stop = NULL;")
    (hp-test ops "next" "h != stop")
    (hp-action ops "propagate" "marked |= sweep_weak_table (h, false); h = h->next_weak;")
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
         (s (hp-pool (hp-allocators s defs) defs))
         (s (hp-slot s defs "cons" "CONS_BLOCK_SIZE" "  XSETCAR (val, car);"))
         (s (hp-slot s defs "float" "FLOAT_BLOCK_SIZE" "  XFLOAT_INIT (val, float_value);"))
         (s (hp-slot s defs "symbol" "SYMBOL_BLOCK_SIZE" "  init_symbol (val, name);"))
         (s (hp-slot s defs "interval" "INTERVAL_BLOCK_SIZE" "  tally_consing (sizeof (struct interval));"))
         (s (hp-fill s defs))
         (s (hp-stack s defs))
         (s (hp-mark s defs))
         (s (hp-vector-sweep (hp-vector s defs) defs))
         (s (hp-string-sweep (hp-string s defs) defs))
         (s (hp-compact (hp-string-bytes s defs) defs))
         (s (hp-fixed-cells (hp-fixed-cells s defs false) defs true))
         (s (hp-weak s defs))
         (s (hp-blocks (hp-blocks s defs true) defs false)))
    (hp-sweep (hp-collect s defs) defs)))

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
  size_t bytes = LP_SLOTS * BLOCK_ALIGN;
  struct ablocks *arena = malloc (sizeof *arena);
  if (!arena) memory_full (sizeof *arena);
  *arena = (struct ablocks) { .slots = aligned_alloc (BLOCK_ALIGN, bytes) };
  if (!arena->slots)
    {
      free (arena);
      memory_full (bytes);
    }
  for (unsigned i = 0; i < LP_SLOTS; ++i)
    {
      arena->slots[i].owner = arena;
#if GC_ASAN_POISON_OBJECTS
      __asan_poison_memory_region (arena->slots[i].payload, BLOCK_BYTES);
#endif
    }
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
if (type != MEM_TYPE_NON_LISP)
  mem_insert (val, (char *) val + nbytes, type);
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
    (hp-action ops "destroy" "free (arena->slots); free (arena);")
    (cat3 "static void
lisp_align_free (void *block)
{
  if (!block || (uintptr_t) block % BLOCK_ALIGN) emacs_abort ();
  struct mem_node *entry = mem_find (block);
  if (entry == MEM_NIL || entry->start != block
      || (entry->type != MEM_TYPE_CONS && entry->type != MEM_TYPE_FLOAT
          && entry->type != MEM_TYPE_SPARE)) emacs_abort ();
  struct ablock *slot = block;
  struct ablocks *arena = slot->owner;
  if (!arena) emacs_abort ();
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
ASAN_UNPOISON_VECTOR_CONTENTS (vector, nbytes - header_size);
vector_free_lists[index] = next_vector (vector);")
    (hp-action ops "start" "index = max (VINDEX (nbytes + VBLOCK_BYTES_MIN), last_inserted_vector_free_idx);")
    (hp-test ops "vacant" "index < VECTOR_FREE_LIST_ARRAY_SIZE && !vector_free_lists[index]")
    (hp-action ops "advance" "++index;")
    (hp-test ops "found" "index < VECTOR_FREE_LIST_ARRAY_SIZE")
    (hp-action ops "split"
"vector = vector_free_lists[index];
ptrdiff_t bytes = pseudovector_nbytes (&vector->header);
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
ptrdiff_t bytes = lp_checked_extent (block, vector);
++gcstat.total_vectors;
gcstat.total_vector_slots += bytes / word_size;
vector = ADVANCE (vector, bytes);")
    (hp-action ops "start-run" "first = vector; total = 0;")
    (hp-test ops "dead" "VECTOR_IN_BLOCK (vector, block) && !vector_marked_p (vector)")
    (hp-action ops "cleanup"
"ptrdiff_t bytes = lp_checked_extent (block, vector);
cleanup_vector (vector);
total += bytes;
vector = ADVANCE (vector, bytes);
whole = first == (struct Lisp_Vector *) block->data && !VECTOR_IN_BLOCK (vector, block);")
    (hp-test ops "whole" "whole")
    (hp-action ops "publish"
"setup_on_free_list (first, total);
gcstat.total_free_vector_slots += total / word_size;")
    (hp-action ops "discard" "*bprev = block->next; mem_delete (mem_find (block->data)); xfree (block);")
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
"static inline ptrdiff_t
lp_checked_extent (struct vector_block *block, struct Lisp_Vector *v)
{
  ptrdiff_t bytes = vector_nbytes (v);
  uintptr_t offset = (uintptr_t) v - (uintptr_t) block->data;
  if (bytes < header_size || bytes % roundup_size
      || !lp_extent (offset, bytes, VECTOR_BLOCK_BYTES))
    emacs_abort ();
  return bytes;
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
    (hp-action ops "zero" "memset (SDATA_DATA (data), 0, nbytes);")
    (hp-action ops "commit"
"ASAN_PREPARE_LIVE_SDATA (data, nbytes);
data->string = s;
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
owner = from->string;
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
memmove (to, from, extent);")
    (hp-action ops "relink" "owner->u.s.data = SDATA_DATA (to);")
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
