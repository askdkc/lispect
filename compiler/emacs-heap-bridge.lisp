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
    (hp-action ops "clear" "val = (void *) rt_lp_os_alloc (size, 1);")
    (hp-action ops "raw" raw)
    (hp-test ops "failed" "!val")
    (hp-action ops "oom" "memory_full (size);")
    (hp-test ops "tracked" tracked)
    (hp-action ops "register" record)
    (hp-action ops "probe" "MALLOC_PROBE (size);")
    (cat3 "  void *val;\n\n" (hp-code defs "heap-allocate" ops) "\n  return val;")))
(defun hp-release ((defs node) (managed bool)) str
  (let ((ops (node "")))
    (hp-test ops "owned" "block && !pdumper_object_p (block)")
    (hp-action ops "lookup-block" (if managed "m = mem_find (block); if (m == MEM_NIL || !lp_can_release ((uintptr_t) block, (uintptr_t) m->start, m->owner, LP_MALLOC)) emacs_abort ();" ""))
    (hp-action ops "release" "rt_lp_os_free ((uintptr_t) block);")
    (hp-action ops "forget" (if managed "mem_delete (m);" ""))
    (cat (if managed "  struct mem_node *m;\n" "") (hp-code defs "heap-release" ops))))
(defun hp-allocators ((s str) (defs node)) str
  (let* ((s (cc-replace s "void *p = malloc (SPARE_MEMORY);" "void *p = (void *) rt_lp_os_alloc (SPARE_MEMORY, 0);"))
         (s (cc-replace s "  free (p);" "  rt_lp_os_free ((uintptr_t) p);"))
         (s (cc-replace s "  free (spare_memory[i]);" "  rt_lp_os_free ((uintptr_t) spare_memory[i]);"))
         (s (cc-replace s "spare_memory[0] = malloc (SPARE_MEMORY);" "spare_memory[0] = (void *) rt_lp_os_alloc (SPARE_MEMORY, 0);"))
         (s (cc-edit-body s "\nxmalloc (size_t size)" (hp-allocate defs "false" "val = (void *) rt_lp_os_alloc (size, 0);" "false" "")))
         (s (cc-edit-body s "\nxzalloc (size_t size)" (hp-allocate defs "true" "val = (void *) rt_lp_os_alloc (size, 0);" "false" "")))
         (s (cc-edit-body s "\nxrealloc (void *block," (hp-allocate defs "false" "val = (void *) rt_lp_os_resize ((uintptr_t) block, size);" "false" "")))
         (s (cc-edit-body s "\nxfree (void *block)" (hp-release defs false)))
         (s (cc-edit-body s "\nlisp_malloc (size_t nbytes," (cat
"#if !USE_LSB_TAG || defined GC_MALLOC_CHECK
# error unsupported Lispect heap configuration
#endif
  static_assert (SIZE_MAX == UINT64_MAX && PTRDIFF_MAX == INT64_MAX);
  size_t size = nbytes;
" (hp-allocate defs "clearit" "val = (void *) rt_lp_os_alloc (size, 0);" "true"
                "mem_insert (val, (char *) val + lp_storage_bytes (size), type, LP_MALLOC);"))))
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
if (e->n >= 16 && FIXNUMP (e->u.values[0])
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
         (s (hp-pool (hp-allocators s defs) defs))
         (s (hp-slot s defs "cons" "CONS_BLOCK_SIZE" "  XSETCAR (val, car);"))
         (s (hp-slot s defs "float" "FLOAT_BLOCK_SIZE" "  XFLOAT_INIT (val, float_value);"))
         (s (hp-slot s defs "symbol" "SYMBOL_BLOCK_SIZE" "  init_symbol (val, name);"))
         (s (hp-slot s defs "interval" "INTERVAL_BLOCK_SIZE" "  tally_consing (sizeof (struct interval));"))
         (s (hp-fill s defs))
         (s (hp-stack s defs))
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

(defun hp-find-region ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "outside" "key < min_heap_address || key >= max_heap_address")
    (hp-action ops "miss" "return MEM_NIL;")
    (hp-test ops "present" "p != MEM_NIL")
    (hp-test ops "before" "key < (uintptr_t) p->start")
    (hp-action ops "left" "p = p->left;")
    (hp-test ops "after" "key >= (uintptr_t) p->end")
    (hp-action ops "right" "p = p->right;")
    (hp-action ops "hit" "return p;")
    (cat3 "  uintptr_t key = (uintptr_t) start;\n  struct mem_node *p = mem_root;\n" (hp-code defs "heap-find-region" ops) "")))

(defun hp-insert-region ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "invalid" "!lo || hi <= lo || hi > INT64_MAX")
    (hp-action ops "reject" "emacs_abort ();")
    (hp-test ops "present" "p != MEM_NIL")
    (hp-action ops "remember" "parent = p; side = (int64_t) lp_region_side (lo, hi, (uintptr_t) p->start, (uintptr_t) p->end);")
    (hp-test ops "before" "side < 0")
    (hp-test ops "after" "side > 0")
    (hp-action ops "left" "p = p->left;")
    (hp-action ops "right" "p = p->right;")
    (hp-action ops "create" "x = xmalloc (sizeof *x);\nx->start = start; x->end = end; x->type = type; x->owner = owner; x->arena = NULL;\nx->left = x->right = MEM_NIL; x->parent = parent; x->color = MEM_RED;")
    (hp-test ops "below" "!min_heap_address || lo < min_heap_address")
    (hp-action ops "lower" "min_heap_address = lo;")
    (hp-test ops "higher" "hi > max_heap_address")
    (hp-action ops "raise" "max_heap_address = hi;")
    (hp-test ops "child" "parent != NULL")
    (hp-test ops "first" "lo < (uintptr_t) parent->start")
    (hp-action ops "link-left" "parent->left = x;")
    (hp-action ops "link-right" "parent->right = x;")
    (hp-action ops "root" "mem_root = x;")
    (hp-action ops "balance" "mem_insert_fixup (x);")
    (cat3 "  uintptr_t lo = (uintptr_t) start, hi = (uintptr_t) end;\n  int64_t side;\n  struct mem_node *p = mem_root, *parent = NULL, *x;\n" (hp-code defs "heap-insert-region" ops) "\n  return x;")))

(defun hp-remove-region ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "invalid" "!z || z == MEM_NIL")
    (hp-action ops "reject" "emacs_abort ();")
    (hp-test ops "fork" "z->left != MEM_NIL && z->right != MEM_NIL")
    (hp-action ops "right" "y = z->right;")
    (hp-test ops "smaller" "y->left != MEM_NIL")
    (hp-action ops "left" "y = y->left;")
    (hp-action ops "take-left" "x = y->left;")
    (hp-action ops "take-right" "x = y->right;")
    (hp-action ops "parent" "x->parent = y->parent;")
    (hp-test ops "child" "y->parent != NULL")
    (hp-test ops "first" "y == y->parent->left")
    (hp-action ops "link-left" "y->parent->left = x;")
    (hp-action ops "link-right" "y->parent->right = x;")
    (hp-action ops "root" "mem_root = x;")
    (hp-test ops "moved" "y != z")
    (hp-action ops "move" "z->start = y->start; z->end = y->end; z->type = y->type; z->owner = y->owner; z->arena = y->arena;")
    (hp-test ops "black" "y->color == MEM_BLACK")
    (hp-action ops "balance" "mem_delete_fixup (x);")
    (hp-action ops "release" "mem_z.parent = NULL; xfree (y);")
    (cat3 "  struct mem_node *x, *y = z;\n" (hp-code defs "heap-remove-region" ops) "")))

(defun hp-repair-insert ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "conflict" "x != mem_root && x->parent->color == MEM_RED")
    (hp-action ops "orient" "grand = x->parent->parent;\nleft = x->parent == grand->left;\nuncle = left ? grand->right : grand->left;")
    (hp-test ops "red" "uncle->color == MEM_RED")
    (hp-action ops "recolor" "x->parent->color = uncle->color = MEM_BLACK;\ngrand->color = MEM_RED;")
    (hp-action ops "ascend" "x = grand;")
    (hp-test ops "inside" "x == (left ? x->parent->right : x->parent->left)")
    (hp-action ops "straighten" "x = x->parent; (left ? mem_rotate_left : mem_rotate_right) (x);")
    (hp-action ops "paint" "x->parent->color = MEM_BLACK; grand->color = MEM_RED;")
    (hp-action ops "rotate" "(left ? mem_rotate_right : mem_rotate_left) (grand);")
    (hp-action ops "finish" "mem_root->color = MEM_BLACK;")
    (cat3 "  bool left;\n  struct mem_node *uncle, *grand;\n" (hp-code defs "heap-repair-insert" ops) "")))

(defun hp-repair-delete ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "deficit" "x != mem_root && x->color == MEM_BLACK")
    (hp-action ops "orient" "left = x == x->parent->left;")
    (hp-action ops "sibling" "w = left ? x->parent->right : x->parent->left;")
    (hp-test ops "missing" "w == MEM_NIL")
    (hp-action ops "reject" "emacs_abort ();")
    (hp-test ops "red" "w->color == MEM_RED")
    (hp-action ops "swap" "w->color = MEM_BLACK; x->parent->color = MEM_RED;")
    (hp-action ops "rotate" "(left ? mem_rotate_left : mem_rotate_right) (x->parent);")
    (hp-test ops "both" "w->left->color == MEM_BLACK && w->right->color == MEM_BLACK")
    (hp-action ops "ascend" "w->color = MEM_RED; x = x->parent;")
    (hp-test ops "far-black" "(left ? w->right : w->left)->color == MEM_BLACK")
    (hp-action ops "paint" "(left ? w->left : w->right)->color = MEM_BLACK; w->color = MEM_RED;")
    (hp-action ops "turn" "(left ? mem_rotate_right : mem_rotate_left) (w);")
    (hp-action ops "restore" "w->color = x->parent->color; x->parent->color = MEM_BLACK;\n(left ? w->right : w->left)->color = MEM_BLACK;")
    (hp-action ops "done" "x = mem_root;")
    (hp-action ops "finish" "x->color = MEM_BLACK;")
    (cat3 "  bool left;\n  struct mem_node *w;\n" (hp-code defs "heap-repair-delete" ops) "")))

(defun hp-rotate ((defs node) (left bool)) str
  (let ((ops (node "")))
    (hp-test ops "invalid" "y == MEM_NIL")
    (hp-action ops "reject" "emacs_abort ();")
    (hp-action ops "transfer" (if left "x->right = y->left;" "x->left = y->right;"))
    (hp-test ops "subtree" (if left "y->left != MEM_NIL" "y->right != MEM_NIL"))
    (hp-action ops "adopt" (if left "y->left->parent = x;" "y->right->parent = x;"))
    (hp-action ops "parent" "y->parent = x->parent;")
    (hp-test ops "child" "x->parent != NULL")
    (hp-test ops "first" "x == x->parent->left")
    (hp-action ops "link-left" "x->parent->left = y;")
    (hp-action ops "link-right" "x->parent->right = y;")
    (hp-action ops "root" "mem_root = y;")
    (hp-action ops "attach" (if left "y->left = x; x->parent = y;" "y->right = x; x->parent = y;"))
    (cat3 (if left "  struct mem_node *y = x->right;\n" "  struct mem_node *y = x->left;\n") (hp-code defs "heap-rotate" ops) "")))

(defun hp-scan-roots ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "reverse" "hi < lo")
    (hp-action ops "swap" "uintptr_t tmp = lo; lo = hi; hi = tmp;")
    (hp-test ops "invalid" "(lo & 7) || hi > INT64_MAX || (!lo && hi)")
    (hp-action ops "reject" "emacs_abort ();")
    (hp-test ops "whole" "lp_extent (lo, 8, hi)")
    (hp-action ops "read" "word = rt_lp_mem_read (lo, hi - lo, 0);")
    (hp-action ops "mark" "mark_maybe_pointer ((void *) word, false);")
    (hp-action ops "unmask" "ckd_add (&symbol, (intptr_t) word, (intptr_t) lispsym);")
    (hp-action ops "mark-symbol" "mark_maybe_pointer ((void *) symbol, true);")
    (hp-action ops "advance" "lo += sizeof word;")
    (cat3 "  static_assert (USE_LSB_TAG && GC_POINTER_ALIGNMENT == sizeof (void *) && sizeof (void *) == 8);\n  uintptr_t lo = (uintptr_t) start, hi = (uintptr_t) end, word;\n  intptr_t symbol;\n" (hp-code defs "heap-scan-roots" ops) "")))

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
  (let* ((s (cc-replace s "static void *min_heap_address, *max_heap_address;"
                          "static uintptr_t min_heap_address, max_heap_address;"))
         (s (cc-replace s "  enum mem_type type;\n};"
                          "  enum mem_type type;\n  enum lp_owner { LP_MALLOC, LP_ARENA, LP_VECTOR, LP_TABLE } owner;\n  struct ablocks *arena;\n};"))
         (s (cc-replace s "mem_insert (void *, void *, enum mem_type);"
                          "mem_insert (void *, void *, enum mem_type, enum lp_owner);"))
         (s (cc-replace s "mem_insert (void *start, void *end, enum mem_type type)"
                          "mem_insert (void *start, void *end, enum mem_type type, enum lp_owner owner)"))
         (s (cc-replace s "      MEM_TYPE_VECTOR_BLOCK);" "      MEM_TYPE_VECTOR_BLOCK, LP_VECTOR);"))
         (s (cc-edit-body s "\nmem_find (void *start)" (hp-find-region defs)))
         (s (cc-edit-body s "\nmem_insert (void *start," (hp-insert-region defs)))
         (s (cc-edit-body s "\nmem_delete (struct mem_node *z)" (hp-remove-region defs)))
         (s (cc-edit-body s "\nmem_insert_fixup (struct mem_node *x)" (hp-repair-insert defs)))
         (s (cc-edit-body s "\nmem_delete_fixup (struct mem_node *x)" (hp-repair-delete defs)))
         (s (cc-edit-body s "\nmem_rotate_left (struct mem_node *x)" (hp-rotate defs true)))
         (s (cc-edit-body s "\nmem_rotate_right (struct mem_node *x)" (hp-rotate defs false)))
         (s (cc-edit-body s "\nmark_maybe_pointer (void *p," (hp-candidate defs)))
         (s (cc-edit-body s "\nlive_small_vector_holding (struct mem_node *m," (hp-find-vector defs)))
         (s (cc-edit-body s "\nmark_memory (void const *start," (hp-scan-roots defs)))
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
    (cat3 "  struct vector_block *block = m->start;\n  struct Lisp_Vector *v = (struct Lisp_Vector *) block->data, *next;\n" (hp-code defs "heap-find-vector" ops) "")))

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

; A table allocation has its own registry family. A resize can drop a
; borrowed pointer into the dump, but must never free or debit that image.
(defun hp-table-storage ((defs node)) str
  (let ((ops (node "")))
    (hp-test ops "present" "p && !pdumper_object_p (p)")
    (hp-test ops "owned" "(entry = lp_storage_valid (p, bytes)) != NULL")
    (hp-action ops "bad" "emacs_abort ();")
    (hp-action ops "forget" "mem_delete (entry);")
    (hp-action ops "debit" "hash_table_allocated_bytes -= bytes;")
    (hp-action ops "release" "xfree (p);")
    (cat3 "static struct mem_node *
lp_storage_valid (void *p, ptrdiff_t bytes)
{
  struct mem_node *m = mem_find (p);
  return m != MEM_NIL && m->owner == LP_TABLE
    && lp_storage_owner ((uintptr_t) p, (uintptr_t) m->start,
                         (uintptr_t) m->end, bytes, hash_table_allocated_bytes) ? m : NULL;
}

static void
lp_storage_release (void *p, ptrdiff_t bytes)
{
  struct mem_node *entry;
" (hp-code defs "heap-release-storage" ops) "
}
")))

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
         (s (cc-replace s "/* Release extra resources still in use by VECTOR,"
                          (cat (hp-table-storage defs) "\n/* Release extra resources still in use by VECTOR,")))
         (s (cc-edit-body s "\nhash_table_alloc_bytes (ptrdiff_t nbytes)"
"  if (!nbytes) return NULL;
  if (!lp_extent (hash_table_allocated_bytes, nbytes, PTRDIFF_MAX)) memory_full (SIZE_MAX);
  void *p = xmalloc (nbytes);
  mem_insert (p, (char *) p + nbytes, MEM_TYPE_NON_LISP, LP_TABLE);
  hash_table_allocated_bytes += nbytes;
  tally_consing (nbytes);
  return p;")))
    (cc-edit-body s "\nhash_table_free_bytes (void *p, ptrdiff_t nbytes)"
"  if (nbytes < 0 || (!p && nbytes)) emacs_abort ();
  lp_storage_release (p, nbytes);
  tally_consing (-nbytes);")))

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

; The fixed imports are only visible to the embedded memory module.
; User-supplied scalar programs never share this instruction table.
(defun hp-memory-native ((labels i64)) unit
  (let* ((bindings (node "")) (decls (node "")) (src (hp-memory-source))
         (defs (read-all src)))
    (rt-bindings bindings decls (rt-math) "math")
    (rt-bindings bindings decls
      (read-all "(malloc 1) (calloc 2) (realloc 2) (free 1) (aligned_alloc 2)
                 (abort 0) (memmove 3) (memset 3)") "sys")
    (rt-bindings bindings decls
      (read-all "(ld 1 \"ldr x0,[x0]\") (st 2 \"str x1,[x0]\")
                 (drop_one 2 \"blr x1\")") "op")
    (let ((checked (cat3 (join decls "\n") "\n" src)))
      (compile-file checked (read-all checked) "check" (compiler-options false)))
    (each defs (lambda ((d node)) unit
      (require (and (= (head d) "defun") (begins (get d 1) "lp_")
                    (= (get d 3) "i64") (<= (size (at d 2)) 8)) "memory ABI")
      (push! bindings (two (get d 1) (iv-num (size (at d 2))) (node (cat "bl _rt_" (get d 1)))))))
    (let ((c (rt-context bindings 0)))
      (move c labels)
      (print ".text\n.p2align 2")
      (each defs (lambda ((d node)) unit
        (print (cat ".private_extern _rt_" (get d 1)))
        (rt-function c d))))))

(defun hp-memory-header () unit
  (each (read-all (hp-memory-source)) (lambda ((d node)) unit
    (let ((params (node "")))
      (each (at d 2) (lambda ((p node)) unit
        (require (= (get p 1) "i64") "memory parameter")
        (put params "uint64_t")))
      (print (cat4 "extern uint64_t rt_" (get d 1) "("
        (cat (if (= (size params) 0) "void" (join params ",")) ");")))))))
