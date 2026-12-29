(linkage "; Darwin ARM64 primitives for the checked Lispect mark-stack module.
; All slot accesses use a checked 16-byte entry. The caller owns the
; array of Lisp_Object words until the synchronous traversal returns.
@ml_data = internal global ptr null, align 8
@ml_capacity = internal global i64 0, align 8
@ml_sp = internal global i64 0, align 8

define internal i64 @gc_size() alwaysinline {
")
(native ("@gc_size") i64 0 ((i64 "%n"))
  (block "0" ()
    (bind 0 (read "" "@ml_capacity" 8))
    (return 0)))

(linkage "}
define internal i64 @gc_depth() alwaysinline {
")
(native ("@gc_depth") i64 0 ((i64 "%n"))
  (block "0" ()
    (bind 0 (read "" "@ml_sp" 8))
    (return 0)))

(linkage "}
define internal i64 @gc_set_depth(i64 %n) alwaysinline {
")
(native ("@gc_set_depth") i64 1 ((i64 "%n"))
  (block "0" ()
    (write "" i64 0 "@ml_sp" 8)
    (return "0")))

(linkage "}
define internal i64 @gc_finish(i64 %entry, i64 %index) alwaysinline {
")
(native ("@gc_finish") i64 2 ((i64 "%entry") (i64 "%index"))
  (block "0" ()
    (write "" i64 1 "@ml_sp" 8)
    (return "0")))

(linkage "}
define internal i64 @gc_take_buffer() alwaysinline {
")
(native ("@gc_take_buffer") i64 0 ((ptr "%p") (i64 "%v"))
  (block "0" ()
    (bind 0 (read "" "@ml_data" 8))
    (bind 1 (cast ptrtoint "" ptr 0))
    (return 1)))

(linkage "}
define internal i64 @gc_install(i64 %base, i64 %capacity) alwaysinline {
")
(native ("@gc_install") i64 2 ((i64 "%base") (i64 "%capacity") (ptr "%p"))
  (block "0" ()
    (bind 2 (cast inttoptr "" i64 0))
    (write "" ptr 2 "@ml_data" 8)
    (write "" i64 1 "@ml_capacity" 8)
    (return "0")))

(linkage "}
define internal i64 @gc_slot(i64 %index) alwaysinline {
")
(native ("@gc_slot") i64 1 ((i64 "%index") (ptr "%base") (i64 "%cap") (i1 "%valid") (i1 "%live") (i1 "%ok") (ptr "%p") (i64 "%v"))
  (block "0" ()
    (bind 1 (read "" "@ml_data" 8))
    (bind 2 (read "" "@ml_capacity" 8))
    (bind 3 (compare icmp "ult" i64 0 2))
    (bind 4 (compare icmp "ne" ptr 1 "null"))
    (bind 5 (binary and "" 3 4))
    (branch 5 (2) (1)))
  (block "error" ()
    (do (invoke "" "" "" "@lp_host_invalid" ""))
    (unreachable))
  (block "good" ()
    (bind 6 (offset "" "[2 x i64]" ptr 1 (i64 0)))
    (bind 7 (cast ptrtoint "" ptr 6))
    (return 7)))

(linkage "}
define internal i64 @gc_count(i64 %entry) alwaysinline {
")
(native ("@gc_count") i64 1 ((i64 "%entry") (ptr "%p") (i64 "%n"))
  (block "0" ()
    (bind 1 (cast inttoptr "" i64 0))
    (bind 2 (read "" 1 8))
    (return 2)))

(linkage "}
define internal i64 @gc_value(i64 %entry) alwaysinline {
")
(native ("@gc_value") i64 1 ((i64 "%entry") (ptr "%p") (ptr "%q") (i64 "%v"))
  (block "0" ()
    (bind 1 (cast inttoptr "" i64 0))
    (bind 2 (offset "" "i64" ptr 1 (i64 "1")))
    (bind 3 (read "" 2 8))
    (return 3)))

(linkage "}
define internal i64 @gc_set_count(i64 %entry, i64 %n) alwaysinline {
")
(native ("@gc_set_count") i64 2 ((i64 "%entry") (i64 "%n") (ptr "%p"))
  (block "0" ()
    (bind 2 (cast inttoptr "" i64 0))
    (write "" i64 1 2 8)
    (return "0")))

(linkage "}
define internal i64 @gc_set_value(i64 %entry, i64 %v) alwaysinline {
")
(native ("@gc_set_value") i64 2 ((i64 "%entry") (i64 "%v") (ptr "%p") (ptr "%q"))
  (block "0" ()
    (bind 2 (cast inttoptr "" i64 0))
    (bind 3 (offset "" "i64" ptr 2 (i64 "1")))
    (write "" i64 1 3 8)
    (return "0")))

(linkage "}
define internal i64 @gc_load_word(i64 %entry) alwaysinline {
")
(native ("@gc_load_word") i64 1 ((i64 "%entry") (i64 "%v") (ptr "%p") (i64 "%word"))
  (block "0" ()
    (bind 1 (invoke "" "" "" "@gc_value" "" (i64 "" 0)))
    (bind 2 (cast inttoptr "" i64 1))
    (bind 3 (read "" 2 8))
    (return 3)))

(linkage "}
define internal i64 @gc_skip(i64 %entry) alwaysinline {
")
(native ("@gc_skip") i64 1 ((i64 "%entry") (ptr "%p"))
  (block "0" ()
    (bind 1 (cast inttoptr "" i64 0))
    (do (invoke "" "" "" "@lp_host_skip" "" (ptr "" 1)))
    (return "0")))

(linkage "}
define internal i64 @gc_visit(i64 %v) alwaysinline {
")
(native ("@gc_visit") i64 1 ((i64 "%v") (ptr "%p"))
  (block "0" ()
    (bind 1 (cast inttoptr "" i64 0))
    (do (invoke "" "" "" "@lp_host_visit" "" (ptr "" 1)))
    (return "0")))

(linkage "}
define internal i64 @host_bad_stack() alwaysinline {
")
(native ("@host_bad_stack") i64 0 ()
  (block "0" ()
    (do (invoke "" "" "" "@lp_host_invalid" ""))
    (unreachable)))

(linkage "}
define internal i64 @host_oom(i64 %n) alwaysinline {
")
(native ("@host_oom") i64 1 ((i64 "%n"))
  (block "0" ()
    (do (invoke "" "" "" "@memory_full" "" (i64 "" 0)))
    (unreachable)))

(linkage "}
declare i64 @rt_lp_capacity(i64, i64, i64, i64)
define internal i64 @host_capacity(i64 %old, i64 %inc, i64 %limit, i64 %width) alwaysinline {
")
(native ("@host_capacity") i64 4 ((i64 "%old") (i64 "%inc") (i64 "%limit") (i64 "%width") (i64 "%n"))
  (block "0" ()
    (bind 4 (invoke "" "" "" "@rt_lp_capacity" "" (i64 "" 0) (i64 "" 1) (i64 "" 2) (i64 "" 3)))
    (return 4)))

(linkage "}
define internal i64 @ml_lp_xrealloc(i64 %base, i64 %size) alwaysinline {
")
(native ("@ml_lp_xrealloc") i64 2 ((i64 "%base") (i64 "%size") (ptr "%p") (ptr "%q") (i64 "%r"))
  (block "0" ()
    (bind 2 (cast inttoptr "" i64 0))
    (bind 3 (invoke "" "" "" "@xrealloc" "" (ptr "" 2) (i64 "" 1)))
    (bind 4 (cast ptrtoint "" ptr 3))
    (return 4)))

(linkage "}

; Original Emacs entry points. Keep these signatures in sync with lisp.h.
define void @mark_object(ptr %obj) {
")
(native ("@mark_object") void 1 ((ptr "%obj") (i64 "%v") (i64 "%ignored"))
  (block "0" ()
    (bind 1 (cast ptrtoint "" ptr 0))
    (bind 2 (invoke "" "" "" "@ml_lp_mark_object" "" (i64 "" 1)))
    (return)))

(linkage "}
define void @mark_objects(ptr %obj, i64 %n) {
")
(native ("@mark_objects") void 2 ((ptr "%obj") (i64 "%n") (i64 "%v") (i64 "%ignored"))
  (block "0" ()
    (bind 2 (cast ptrtoint "" ptr 0))
    (bind 3 (invoke "" "" "" "@ml_lp_mark_objects" "" (i64 "" 2) (i64 "" 1)))
    (return)))

(linkage "}
define void @process_mark_stack(i64 %base) {
")
(native ("@process_mark_stack") void 1 ((i64 "%base") (i64 "%ignored"))
  (block "0" ()
    (bind 1 (invoke "" "" "" "@ml_lp_process_mark_stack" "" (i64 "" 0)))
    (return)))

(linkage "}
define void @grow_mark_stack() {
")
(native ("@grow_mark_stack") void 0 ((i64 "%ignored"))
  (block "0" ()
    (bind 0 (invoke "" "" "" "@ml_lp_grow_mark_stack" ""))
    (return)))

(linkage "}
define zeroext i1 @mark_stack_empty_p() alwaysinline {
")
(native ("@mark_stack_empty_p") i1 0 ((i64 "%r") (i1 "%empty"))
  (block "0" ()
    (bind 0 (invoke "" "" "" "@ml_lp_mark_stack_empty_p" ""))
    (bind 1 (cast trunc "" i64 0))
    (return 1)))

(linkage "}
define void @mark_stack_push_value(ptr %obj) alwaysinline {
")
(native ("@mark_stack_push_value") void 1 ((ptr "%obj") (i64 "%v") (i64 "%ignored"))
  (block "0" ()
    (bind 1 (cast ptrtoint "" ptr 0))
    (bind 2 (invoke "" "" "" "@ml_lp_mark_stack_push_value" "" (i64 "" 1)))
    (return)))

(linkage "}
define void @mark_stack_push_values(ptr %obj, i64 %n) alwaysinline {
")
(native ("@mark_stack_push_values") void 2 ((ptr "%obj") (i64 "%n") (i64 "%v") (i64 "%ignored"))
  (block "0" ()
    (bind 2 (cast ptrtoint "" ptr 0))
    (bind 3 (invoke "" "" "" "@ml_lp_mark_stack_push_values" "" (i64 "" 2) (i64 "" 1)))
    (return)))

(linkage "}
define ptr @mark_stack_pop() {
")
(native ("@mark_stack_pop") ptr 0 ((i64 "%v") (ptr "%p"))
  (block "0" ()
    (bind 0 (invoke "" "" "" "@ml_lp_mark_stack_pop" ""))
    (bind 1 (cast inttoptr "" i64 0))
    (return 1)))

(linkage "}
")
