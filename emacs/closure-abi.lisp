(linkage "; Darwin ABI boundary for Lispect closure dispatch. Lisp objects use the
; same eight-byte representation as the primitive module. Never cache a
; Lisp pointer in a C global across GC, pdump, or a process boundary.
declare i64 @intern_c_string_1(ptr, i64)
declare i64 @Fboundp(i64)
declare i64 @Fsymbol_value(i64)
declare i64 @Fgethash(i64, i64, i64)
declare i64 @Fnative_comp_function_p(i64)
declare i64 @Ffuncall(i64, ptr)
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1 immarg)

@lp_rest_marker = private unnamed_addr constant [6 x i8] c\"&rest\\00\"
define internal i64 @dp_rest_marker() alwaysinline {
")
(native ("@dp_rest_marker") i64 0 ((i64 "%sym"))
  (block "entry" ()
    (bind 0 (invoke "" "" "" "@intern_c_string_1" "" (ptr "" "@lp_rest_marker") (i64 "" "5")))
    (return 0)))

(linkage "}

@lp_quote_marker = private unnamed_addr constant [6 x i8] c\"quote\\00\"
define internal i64 @dp_quote_marker() alwaysinline {
")
(native ("@dp_quote_marker") i64 0 ((i64 "%sym"))
  (block "entry" ()
    (bind 0 (invoke "" "" "" "@intern_c_string_1" "" (ptr "" "@lp_quote_marker") (i64 "" "5")))
    (return 0)))

(linkage "}

@lp_invoke_marker = private unnamed_addr constant [23 x i8] c\"lispect--invoke-native\\00\"
define internal i64 @dp_invoke_marker() alwaysinline {
")
(native ("@dp_invoke_marker") i64 0 ((i64 "%sym"))
  (block "entry" ()
    (bind 0 (invoke "" "" "" "@intern_c_string_1" "" (ptr "" "@lp_invoke_marker") (i64 "" "22")))
    (return 0)))

(linkage "}

@lp_args_marker = private unnamed_addr constant [14 x i8] c\"lispect--args\\00\"
define internal i64 @dp_args_marker() alwaysinline {
")
(native ("@dp_args_marker") i64 0 ((i64 "%sym"))
  (block "entry" ()
    (bind 0 (invoke "" "" "" "@intern_c_string_1" "" (ptr "" "@lp_args_marker") (i64 "" "13")))
    (return 0)))

(linkage "}

@lp_registry = private unnamed_addr constant [25 x i8] c\"lispect--inner-functions\\00\"
define internal i64 @dp_registry() alwaysinline {
")
(native ("@dp_registry") i64 0 ((i64 "%sym"))
  (block "entry" ()
    (bind 0 (invoke "" "" "" "@intern_c_string_1" "" (ptr "" "@lp_registry") (i64 "" "24")))
    (return 0)))

(linkage "}

define internal i64 @dp_inner_table() alwaysinline {
")
(native ("@dp_inner_table") i64 0 ((i64 "%sym") (i64 "%bound") (i1 "%present") (i64 "%table"))
  (block "entry" ()
    (bind 0 (invoke "" "" "" "@dp_registry" ""))
    (bind 1 (invoke "" "" "" "@Fboundp" "" (i64 "" 0)))
    (bind 2 (compare icmp "ne" i64 1 "0"))
    (branch 2 (1) (2)))
  (block "read" ()
    (bind 3 (invoke "" "" "" "@Fsymbol_value" "" (i64 "" 0)))
    (return 3))
  (block "missing" ()
    (return "0")))

(linkage "}
define internal i64 @dp_inner_lookup(i64 %table, i64 %key) alwaysinline {
")
(native ("@dp_inner_lookup") i64 2 ((i64 "%table") (i64 "%key") (i64 "%value"))
  (block "entry" ()
    (bind 2 (invoke "" "" "" "@Fgethash" "" (i64 "" 1) (i64 "" 0) (i64 "" "0")))
    (return 2)))

(linkage "}
define internal i64 @dp_native_p(i64 %value) alwaysinline {
")
(native ("@dp_native_p") i64 1 ((i64 "%value") (i64 "%native"))
  (block "entry" ()
    (bind 1 (invoke "" "" "" "@Fnative_comp_function_p" "" (i64 "" 0)))
    (return 1)))

(linkage "}

; The prefix vector contains the serializable key followed by captures.
; The argument borrow is valid only for the duration of funcall_lambda.
; Return the hit flag separately: nil is a valid result.
define { ptr, i64 } @lp_try_closure(i64 %params, i64 %body, i64 %env, i64 %argc, ptr %argv) {
")
(native ("@lp_try_closure") "{ ptr, i64 }" 5 ((i64 "%params") (i64 "%body") (i64 "%env") (i64 "%argc") (ptr "%argv") (i64 "%state") (i64 "%width") (i64 "%w") (i1 "%prefix_ok") (i1 "%count_ok") (i1 "%fits") (ptr "%vector") (ptr "%key_slot") (i64 "%key") (i64 "%target") (i1 "%found") (i64 "%n") (ptr "%frame") (ptr "%capture") (ptr "%dst") (i64 "%bytes") (ptr "%tail") (i64 "%size") (i64 "%answer") (ptr "%result") ("{ ptr, i64 }" "%hit") ("{ ptr, i64 }" "%pair"))
  (block "entry" ()
    (bind 5 (invoke "" "" "" "@ml_lp_dp_closure_state" "" (i64 "" 0) (i64 "" 1) (i64 "" 2)))
    (bind 6 (invoke "" "" "" "@ml_lp_dp_closure_width" "" (i64 "" 5) (i64 "" 3)))
    (bind 7 (binary add "" 6 "-1"))
    (bind 8 (compare icmp "ule" i64 7 "128"))
    (bind 9 (compare icmp "ule" i64 3 "128"))
    (bind 10 (binary and "" 8 9))
    (branch 10 (1) (3)))
  (block "lookup" ()
    (bind 11 (invoke "" "" "" "@dp_base" "" (i64 "" 5) (i64 "" "5")))
    (bind 12 (offset "" "i64" ptr 11 (i64 "1")))
    (bind 13 (read "" 12 8))
    (bind 14 (invoke "" "" "" "@ml_lp_dp_closure_target" "" (i64 "" 13)))
    (bind 15 (compare icmp "ne" i64 14 "0"))
    (branch 15 (2) (3)))
  (block "invoke" ()
    (bind 16 (binary add "nuw " 6 3))
    (bind 17 (stack "i64" 16 i64 16))
    (write "" i64 14 17 8)
    (bind 18 (offset "" "i64" ptr 12 (i64 "1")))
    (bind 19 (offset "" "i64" ptr 17 (i64 "1")))
    (bind 20 (binary shl "nuw " 7 "3"))
    (do (invoke "" "" "" "@llvm.memcpy.p0.p0.i64" "" (ptr "" 19) (ptr "" 18) (i64 "" 20) (i1 "" "false")))
    (bind 21 (offset "" "i64" ptr 17 (i64 6)))
    (bind 22 (binary shl "nuw " 3 "3"))
    (do (invoke "" "" "" "@llvm.memcpy.p0.p0.i64" "" (ptr "" 21) (ptr "" 4) (i64 "" 22) (i1 "" "false")))
    (bind 23 (invoke "" "" "" "@Ffuncall" "" (i64 "" 16) (ptr "" 17)))
    (bind 24 (cast inttoptr "" i64 23))
    (bind 25 (insertvalue "{ ptr, i64 }" "zeroinitializer" (i64 "1") 1))
    (bind 26 (insertvalue "{ ptr, i64 }" 25 (ptr 24) 0))
    (return 26))
  (block "miss" ()
    (return "zeroinitializer")))

(linkage "}
")
