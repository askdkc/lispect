(linkage "; Darwin arm64 Emacs ABI for the checked sort module. Each invocation owns
; its frame. Slot 0 is length, 1..4 point to input, keys, order and scratch.
; 5..6 hold predicate and key, 7..10 come from the configured host headers.
; 16..223 are the only cells addressable by the run scheduler.
declare void @lp_sort_abi(ptr)
declare ptr @xzalloc(i64)
declare void @record_unwind_protect_array(ptr, i64)
declare i64 @unbind_to(i64, i64)
declare i64 @Fsymbolp(i64)
declare i64 @Fcar_safe(i64)
declare i64 @indirect_function(i64)
declare i64 @Ffuncall(i64, ptr)
declare i64 @Fvaluelt(i64, i64)
declare void @abort() noreturn
declare void @memory_full(i64) noreturn
declare void @llvm.memmove.p0.p0.i64(ptr, ptr, i64, i1 immarg)
declare void @llvm.memset.p0.i64(ptr, i8, i64, i1 immarg)
declare i64 @rt_lp_sort_reverse(ptr, i64)
declare i64 @rt_lp_sort_minrun(i64)
declare i64 @rt_lp_sort_power(i64, i64, i64, i64)

define internal i64 @ts_minrun(i64 %n) alwaysinline {
")
(native ("@ts_minrun") i64 1 ((i64 "%n") (i64 "%r"))
  (block "0" ()
    (bind 1 (invoke "" "" "" "@rt_lp_sort_minrun" "" (i64 "" 0)))
    (return 1)))

(linkage "}
define internal i64 @ts_power(i64 %a, i64 %b, i64 %c, i64 %n) alwaysinline {
")
(native ("@ts_power") i64 4 ((i64 "%a") (i64 "%b") (i64 "%c") (i64 "%n") (i64 "%r"))
  (block "0" ()
    (bind 4 (invoke "" "" "" "@rt_lp_sort_power" "" (i64 "" 0) (i64 "" 1) (i64 "" 2) (i64 "" 3)))
    (return 4)))

(linkage "}
define internal i64 @ts_symbol(i64 %x) alwaysinline {
")
(native ("@ts_symbol") i64 1 ((i64 "%x") (i64 "%r"))
  (block "0" ()
    (bind 1 (invoke "" "" "" "@Fsymbolp" "" (i64 "" 0)))
    (return 1)))

(linkage "}
define internal i64 @ts_head(i64 %x) alwaysinline {
")
(native ("@ts_head") i64 1 ((i64 "%x") (i64 "%r"))
  (block "0" ()
    (bind 1 (invoke "" "" "" "@Fcar_safe" "" (i64 "" 0)))
    (return 1)))

(linkage "}
define internal i64 @ts_indirect(i64 %x) alwaysinline {
")
(native ("@ts_indirect") i64 1 ((i64 "%x") (i64 "%r"))
  (block "0" ()
    (bind 1 (invoke "" "" "" "@indirect_function" "" (i64 "" 0)))
    (return 1)))

(linkage "}
define internal i64 @ts_value_lt(i64 %x, i64 %y) alwaysinline {
")
(native ("@ts_value_lt") i64 2 ((i64 "%x") (i64 "%y") (i64 "%r") (i1 "%v") (i64 "%b"))
  (block "0" ()
    (bind 2 (invoke "" "" "" "@Fvaluelt" "" (i64 "" 0) (i64 "" 1)))
    (bind 3 (compare icmp "ne" i64 2 "0"))
    (bind 4 (cast zext "" i1 3))
    (return 4)))

(linkage "}
define internal i64 @ts_call1(i64 %fn, i64 %x) alwaysinline {
")
(native ("@ts_call1") i64 2 ((i64 "%fn") (i64 "%x") (ptr "%argv") (ptr "%a") (i64 "%r"))
  (block "0" ()
    (bind 2 (stack "[2 x i64]" 16))
    (bind 3 (offset "" "i64" ptr 2 (i64 "1")))
    (write "" i64 0 2 8)
    (write "" i64 1 3 8)
    (bind 4 (invoke "" "" "" "@Ffuncall" "" (i64 "" "2") (ptr "" 2)))
    (return 4)))

(linkage "}
define internal i64 @ts_call2(i64 %fn, i64 %x, i64 %y) alwaysinline {
")
(native ("@ts_call2") i64 3 ((i64 "%fn") (i64 "%x") (i64 "%y") (ptr "%argv") (ptr "%a") (ptr "%b") (i64 "%r") (i1 "%v") (i64 "%z"))
  (block "0" ()
    (bind 3 (stack "[3 x i64]" 16))
    (bind 4 (offset "" "i64" ptr 3 (i64 "1")))
    (bind 5 (offset "" "i64" ptr 3 (i64 "2")))
    (write "" i64 0 3 8)
    (write "" i64 1 4 8)
    (write "" i64 2 5 8)
    (bind 6 (invoke "" "" "" "@Ffuncall" "" (i64 "" "3") (ptr "" 3)))
    (bind 7 (compare icmp "ne" i64 6 "0"))
    (bind 8 (cast zext "" i1 7))
    (return 8)))

(linkage "}
define internal i64 @ts_field(i64 %s, i64 %slot) alwaysinline {
")
(native ("@ts_field") i64 2 ((i64 "%s") (i64 "%slot") (ptr "%ctx") (ptr "%p") (i64 "%v"))
  (block "0" ()
    (bind 2 (cast inttoptr "" i64 0))
    (bind 3 (offset "" "i64" ptr 2 (i64 1)))
    (bind 4 (read "" 3 8))
    (return 4)))

(linkage "}
define internal i64 @ts_size(i64 %s) alwaysinline {
")
(native ("@ts_size") i64 1 ((i64 "%s") (i64 "%r"))
  (block "0" ()
    (bind 1 (invoke "" "" "" "@ts_field" "" (i64 "" 0) (i64 "" "0")))
    (return 1)))

(linkage "}
define internal i64 @ts_pred(i64 %s) alwaysinline {
")
(native ("@ts_pred") i64 1 ((i64 "%s") (i64 "%r"))
  (block "0" ()
    (bind 1 (invoke "" "" "" "@ts_field" "" (i64 "" 0) (i64 "" "5")))
    (return 1)))

(linkage "}
define internal i64 @ts_keyfn(i64 %s) alwaysinline {
")
(native ("@ts_keyfn") i64 1 ((i64 "%s") (i64 "%r"))
  (block "0" ()
    (bind 1 (invoke "" "" "" "@ts_field" "" (i64 "" 0) (i64 "" "6")))
    (return 1)))

(linkage "}
define internal i64 @ts_autoload(i64 %s) alwaysinline {
")
(native ("@ts_autoload") i64 1 ((i64 "%s") (i64 "%r"))
  (block "0" ()
    (bind 1 (invoke "" "" "" "@ts_field" "" (i64 "" 0) (i64 "" "7")))
    (return 1)))

(linkage "}
define internal i64 @ts_set_pred(i64 %s, i64 %v) alwaysinline {
")
(native ("@ts_set_pred") i64 2 ((i64 "%s") (i64 "%v") (ptr "%ctx") (ptr "%p"))
  (block "0" ()
    (bind 2 (cast inttoptr "" i64 0))
    (bind 3 (offset "" "i64" ptr 2 (i64 "5")))
    (write "" i64 1 3 8)
    (return "0")))

(linkage "}

; All array selection is static. Verify the full interval before forming
; an address. Unsigned comparisons reject negative offsets and lengths.
define internal ptr @ts_range(i64 %s, i64 %slot, i64 %i, i64 %count) alwaysinline {
")
(native ("@ts_range") ptr 4 ((i64 "%s") (i64 "%slot") (i64 "%i") (i64 "%count") (ptr "%ctx") (i64 "%n") (i64 "%half") (i1 "%scratch") (i64 "%len") (i1 "%cells") (i64 "%cap") (i1 "%valid") (i64 "%left") (i1 "%fits") (i1 "%ok") (ptr "%bank") (ptr "%field") (ptr "%array") (ptr "%base") (ptr "%p"))
  (block "0" ()
    (bind 4 (cast inttoptr "" i64 0))
    (bind 5 (read "" 4 8))
    (bind 6 (binary lshr "" 5 "1"))
    (bind 7 (compare icmp "eq" i64 1 "4"))
    (bind 8 (choose i1 7 6 5))
    (bind 9 (compare icmp "eq" i64 1 "0"))
    (bind 10 (choose i1 9 "208" 8))
    (bind 11 (compare icmp "ule" i64 2 10))
    (bind 12 (binary sub "" 10 2))
    (bind 13 (compare icmp "ule" i64 3 12))
    (bind 14 (binary and "" 11 13))
    (branch 14 (2) (1)))
  (block "invalid" ()
    (do (invoke "" "" "" "@abort" ""))
    (unreachable))
  (block "access" ()
    (bind 15 (offset "" "i64" ptr 4 (i64 "16")))
    (bind 16 (offset "" "i64" ptr 4 (i64 1)))
    (bind 17 (read "" 16 8))
    (bind 18 (choose i1 9 15 17))
    (bind 19 (offset "" "i64" ptr 18 (i64 2)))
    (return 19)))

(linkage "}

define internal i64 @ts_move(i64 %s, i64 %dest, i64 %i, i64 %src, i64 %j, i64 %len) alwaysinline {
")
(native ("@ts_move") i64 6 ((i64 "%s") (i64 "%dest") (i64 "%i") (i64 "%src") (i64 "%j") (i64 "%len") (ptr "%a") (ptr "%b") (i64 "%bytes"))
  (block "0" ()
    (bind 6 (invoke "" "" "" "@ts_range" "" (i64 "" 0) (i64 "" 1) (i64 "" 2) (i64 "" 5)))
    (bind 7 (invoke "" "" "" "@ts_range" "" (i64 "" 0) (i64 "" 3) (i64 "" 4) (i64 "" 5)))
    (bind 8 (binary shl "" 5 "3"))
    (do (invoke "" "" "" "@llvm.memmove.p0.p0.i64" "" (ptr "" 6) (ptr "" 7) (i64 "" 8) (i1 "" "false")))
    (return "0")))

(linkage "}
define internal i64 @ts_shift(i64 %s, i64 %i, i64 %j, i64 %len) alwaysinline {
")
(native ("@ts_shift") i64 4 ((i64 "%s") (i64 "%i") (i64 "%j") (i64 "%len") (i64 "%r"))
  (block "0" ()
    (bind 4 (invoke "" "" "" "@ts_move" "" (i64 "" 0) (i64 "" "3") (i64 "" 1) (i64 "" "3") (i64 "" 2) (i64 "" 3)))
    (return 4)))

(linkage "}
define internal i64 @ts_restore(i64 %s, i64 %i, i64 %j, i64 %len) alwaysinline {
")
(native ("@ts_restore") i64 4 ((i64 "%s") (i64 "%i") (i64 "%j") (i64 "%len") (i64 "%r"))
  (block "0" ()
    (bind 4 (invoke "" "" "" "@ts_move" "" (i64 "" 0) (i64 "" "3") (i64 "" 1) (i64 "" "4") (i64 "" 2) (i64 "" 3)))
    (return 4)))

(linkage "}
define internal i64 @ts_save(i64 %s, i64 %j, i64 %len) alwaysinline {
")
(native ("@ts_save") i64 3 ((i64 "%s") (i64 "%j") (i64 "%len") (i64 "%r"))
  (block "0" ()
    (bind 3 (invoke "" "" "" "@ts_move" "" (i64 "" 0) (i64 "" "4") (i64 "" "0") (i64 "" "3") (i64 "" 1) (i64 "" 2)))
    (return 3)))

(linkage "}
define internal i64 @ts_reverse(i64 %s, i64 %i, i64 %len) alwaysinline {
")
(native ("@ts_reverse") i64 3 ((i64 "%s") (i64 "%i") (i64 "%len") (ptr "%p") (i64 "%bytes") (i64 "%r"))
  (block "0" ()
    (bind 3 (invoke "" "" "" "@ts_range" "" (i64 "" 0) (i64 "" "3") (i64 "" 1) (i64 "" 2)))
    (bind 4 (binary shl "" 2 "3"))
    (bind 5 (invoke "" "" "" "@rt_lp_sort_reverse" "" (ptr "" 3) (i64 "" 4)))
    (return 5)))

(linkage "}

; Zeroed keys are the only Lisp values in the workspace. Register the
; whole allocation for unwinding, but trace just its key prefix. Raw
; indices are never scanned as if they were Lisp objects.
define void @tim_sort(i64 %predicate, i64 %keyfn, ptr %seq, i64 %n, i1 zeroext %reverse) {
")
(native ("@tim_sort") void 5 ((i64 "%predicate") (i64 "%keyfn") (ptr "%seq") (i64 "%n") (i1 "%reverse") (ptr "%frame") (ptr "%local") (i1 "%short") (i1 "%too_big") (i64 "%s") (ptr "%input") (ptr "%keys") (ptr "%data") (ptr "%aux") (ptr "%pred") (ptr "%key") (ptr "%abi") (i64 "%identity") (i64 "%valuelt") (i1 "%defaultpred") (i1 "%defaultkey") (i64 "%fn") (i64 "%map") (i1 "%keyed") (i64 "%roots") (i64 "%half") (i64 "%indices") (i64 "%slots") (i64 "%bytes") (i1 "%large") (i1 "%heap") (ptr "%block") (ptr "%buffer") (ptr "%k") (ptr "%order") (ptr "%tmp") (i64 "%rev") (i64 "%result") (i64 "%depth") (i64 "%ignored"))
  (block "0" ()
    (bind 5 (stack "[224 x i64]" 16))
    (do (invoke "" "" "" "@llvm.memset.p0.i64" "" (ptr "" 5) (i8 "" "0") (i64 "" "1792") (i1 "" "false")))
    (bind 6 (stack "[256 x i64]" 16))
    (bind 7 (compare icmp "ult" i64 3 "2"))
    (branch 7 (8) (1)))
  (block "check" ()
    (bind 8 (compare icmp "ugt" i64 3 "461168601842738790"))
    (branch 8 (2) (3)))
  (block "oom" ()
    (do (invoke "" "" "" "@memory_full" "" (i64 "" "-1")))
    (unreachable))
  (block "init" ()
    (bind 9 (cast ptrtoint "" ptr 5))
    (bind 10 (offset "" "i64" ptr 5 (i64 "1")))
    (bind 11 (offset "" "i64" ptr 5 (i64 "2")))
    (bind 12 (offset "" "i64" ptr 5 (i64 "3")))
    (bind 13 (offset "" "i64" ptr 5 (i64 "4")))
    (bind 14 (offset "" "i64" ptr 5 (i64 "5")))
    (bind 15 (offset "" "i64" ptr 5 (i64 "6")))
    (bind 16 (offset "" "i64" ptr 5 (i64 "7")))
    (do (invoke "" "" "" "@lp_sort_abi" "" (ptr "" 16)))
    (bind 17 (invoke "" "" "" "@ts_field" "" (i64 "" 9) (i64 "" "8")))
    (bind 18 (invoke "" "" "" "@ts_field" "" (i64 "" 9) (i64 "" "9")))
    (bind 19 (compare icmp "eq" i64 0 18))
    (bind 20 (compare icmp "eq" i64 1 17))
    (bind 21 (choose i1 19 "0" 0))
    (bind 22 (choose i1 20 "0" 1))
    (bind 23 (compare icmp "ne" i64 22 "0"))
    (write "" i64 21 14 8)
    (write "" i64 22 15 8)
    (write "" i64 3 5 8)
    (write "" ptr 2 10 8)
    (bind 24 (choose i1 23 3 "0"))
    (bind 25 (binary lshr "" 3 "1"))
    (bind 26 (binary add "" 3 25))
    (bind 27 (binary add "" 26 24))
    (bind 28 (binary shl "" 27 "3"))
    (bind 29 (compare icmp "ugt" i64 27 "256"))
    (bind 30 (binary or "" 23 29))
    (branch 30 (4) (5)))
  (block "allocate" ()
    (bind 31 (invoke "" "" "" "@xzalloc" "" (i64 "" 28)))
    (do (invoke "" "" "" "@record_unwind_protect_array" "" (ptr "" 31) (i64 "" 24)))
    (jump (6 31)))
  (block "stack" ()
    (do (invoke "" "" "" "@llvm.memset.p0.i64" "" (ptr "" 6) (i8 "" "0") (i64 "" 28) (i1 "" "false")))
    (jump (6 6)))
  (block "run" (32)
    (bind 33 (choose i1 23 32 2))
    (bind 34 (offset "" "i64" ptr 32 (i64 24)))
    (bind 35 (offset "" "i64" ptr 34 (i64 3)))
    (write "" ptr 33 11 8)
    (write "" ptr 34 12 8)
    (write "" ptr 35 13 8)
    (bind 36 (cast zext "" i1 4))
    (bind 37 (invoke "" "" "" "@ml_lp_ts_main" "" (i64 "" 9) (i64 "" 36)))
    (branch 30 (7) (8)))
  (block "release" ()
    (bind 38 (invoke "" "" "" "@ts_field" "" (i64 "" 9) (i64 "" "10")))
    (bind 39 (invoke "" "" "" "@unbind_to" "" (i64 "" 38) (i64 "" "0")))
    (jump (8)))
  (block "done" ()
    (return)))

(linkage "}

; Only called by the checked immediate-integer path. ts_fix always
; returns a tagged fixnum, never a pointer derived from an index.
define internal i64 @ts_is_int(i64 %v) alwaysinline {
")
(native ("@ts_is_int") i64 1 ((i64 "%v") (i64 "%tag") (i1 "%ok") (i64 "%r"))
  (block "0" ()
    (bind 1 (binary and "" 0 "3"))
    (bind 2 (compare icmp "eq" i64 1 "2"))
    (bind 3 (cast zext "" i1 2))
    (return 3)))

(linkage "}
define internal i64 @ts_int(i64 %v) alwaysinline {
")
(native ("@ts_int") i64 1 ((i64 "%v") (i64 "%tag") (i1 "%valid") (i64 "%x") (i64 "%r"))
  (block "0" ()
    (bind 1 (binary and "" 0 "3"))
    (bind 2 (compare icmp "eq" i64 1 "2"))
    (bind 3 (binary ashr "" 0 "2"))
    (bind 4 (choose i1 2 3 "0"))
    (return 4)))

(linkage "}
define internal i64 @ts_fix(i64 %v) alwaysinline {
")
(native ("@ts_fix") i64 1 ((i64 "%v") (i64 "%x") (i64 "%r"))
  (block "0" ()
    (bind 1 (binary shl "" 0 "2"))
    (bind 2 (binary or "" 1 "2"))
    (return 2)))

(linkage "}
define internal i64 @ts_digit(i64 %v, i64 %shift) alwaysinline {
")
(native ("@ts_digit") i64 2 ((i64 "%v") (i64 "%shift") (i64 "%bits") (i64 "%x") (i64 "%r"))
  (block "0" ()
    (bind 2 (binary and "" 1 "63"))
    (bind 3 (binary lshr "" 0 2))
    (bind 4 (binary and "" 3 "127"))
    (return 4)))

(linkage "}
define internal i64 @ts_flip(i64 %s, i64 %len) alwaysinline {
")
(native ("@ts_flip") i64 2 ((i64 "%s") (i64 "%len") (ptr "%p") (i64 "%bytes") (i64 "%r"))
  (block "0" ()
    (bind 2 (invoke "" "" "" "@ts_range" "" (i64 "" 0) (i64 "" "1") (i64 "" "0") (i64 "" 1)))
    (bind 3 (binary shl "" 1 "3"))
    (bind 4 (invoke "" "" "" "@rt_lp_sort_reverse" "" (ptr "" 2) (i64 "" 3)))
    (return 4)))

(linkage "}
")
