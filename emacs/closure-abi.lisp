(linkage "; Darwin ABI boundary for Lispect closure dispatch. Lisp objects use the
; same eight-byte representation as the primitive module. Never cache a
; Lisp pointer in a C global across GC, pdump, or a process boundary.
declare i64 @intern_c_string_1(ptr, i64)
declare i64 @Fboundp(i64)
declare i64 @Fsymbol_value(i64)
declare i64 @Fsymbol_function(i64)
declare i64 @Fgethash(i64, i64, i64)
declare i64 @Fnative_comp_function_p(i64)
declare i64 @Ffuncall(i64, ptr)
declare i64 @Fapply(i64, ptr)
declare i64 @Flist(i64, ptr)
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
@lp_resolver = private unnamed_addr constant [23 x i8] c\"lispect--resolve-inner\\00\"

; Restoring a serialized closure may be the first load of its native
; library. The resolver performs this load and registers nested entries.
define internal i64 @dp_inner_lookup(i64 %table, i64 %key) alwaysinline {
")
(native ("@dp_inner_lookup") i64 2 ((i64 "%table") (i64 "%key") (i64 "%value") (i1 "%missing") (i64 "%sym") (i64 "%fn") (i64 "%native") (i1 "%ready") (ptr "%resolver") (ptr "%operand") (i64 "%loaded"))
  (block "entry" ()
    (bind 2 (invoke "" "" "" "@Fgethash" "" (i64 "" 1) (i64 "" 0) (i64 "" "0")))
    (bind 3 (compare icmp "eq" i64 2 "0"))
    (branch 3 (1) (3)))
  (block "resolve" ()
    (bind 4 (invoke "" "" "" "@intern_c_string_1" "" (ptr "" "@lp_resolver") (i64 "" "22")))
    (bind 5 (invoke "" "" "" "@Fsymbol_function" "" (i64 "" 4)))
    (bind 6 (invoke "" "" "" "@Fnative_comp_function_p" "" (i64 "" 5)))
    (bind 7 (compare icmp "ne" i64 6 "0"))
    (branch 7 (2) (3)))
  (block "restore" ()
    (bind 8 (stack "[2 x i64]" 16))
    (bind 9 (offset "" "i64" ptr 8 (i64 "1")))
    (write "" i64 5 8 8)
    (write "" i64 1 9 8)
    (bind 10 (invoke "" "" "" "@Ffuncall" "" (i64 "" "2") (ptr "" 8)))
    (return 10))
  (block "done" ()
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
(native ("@lp_try_closure") "{ ptr, i64 }" 5 ((i64 "%params") (i64 "%body") (i64 "%env") (i64 "%argc") (ptr "%argv") (i64 "%state") (i64 "%width") (i64 "%w") (i1 "%prefix_ok") (i1 "%count_ok") (i1 "%small") (i64 "%tail_width") (i1 "%fits") (ptr "%vector") (ptr "%key_slot") (i64 "%key") (i64 "%target") (i1 "%found") (i64 "%n") (ptr "%frame") (ptr "%capture") (ptr "%dst") (i64 "%bytes") (ptr "%tail") (i64 "%size") (i64 "%direct") (i64 "%args") (i64 "%large") (i64 "%answer") (ptr "%result") ("{ ptr, i64 }" "%hit") ("{ ptr, i64 }" "%pair") ("{ ptr, i64 }" "%other"))
  (block "entry" ()
    (bind 5 (invoke "" "" "" "@ml_lp_dp_closure_state" "" (i64 "" 0) (i64 "" 1) (i64 "" 2)))
    (bind 6 (invoke "" "" "" "@ml_lp_dp_closure_width" "" (i64 "" 5) (i64 "" 3)))
    (bind 7 (binary add "" 6 "-1"))
    (bind 8 (compare icmp "ule" i64 7 "128"))
    (bind 9 (compare icmp "ule" i64 3 "72057594037927935"))
    (bind 10 (compare icmp "ule" i64 3 "128"))
    (bind 11 (choose i1 10 3 "1"))
    (bind 12 (binary and "" 8 9))
    (branch 12 (1) (6)))
  (block "lookup" ()
    (bind 13 (invoke "" "" "" "@dp_base" "" (i64 "" 5) (i64 "" "5")))
    (bind 14 (offset "" "i64" ptr 13 (i64 "1")))
    (bind 15 (read "" 14 8))
    (bind 16 (invoke "" "" "" "@ml_lp_dp_closure_target" "" (i64 "" 15)))
    (bind 17 (compare icmp "ne" i64 16 "0"))
    (branch 17 (2) (6)))
  (block "invoke" ()
    (bind 18 (binary add "nuw " 6 11))
    (bind 19 (stack "i64" 16 i64 18))
    (write "" i64 16 19 8)
    (bind 20 (offset "" "i64" ptr 14 (i64 "1")))
    (bind 21 (offset "" "i64" ptr 19 (i64 "1")))
    (bind 22 (binary shl "nuw " 7 "3"))
    (do (invoke "" "" "" "@llvm.memcpy.p0.p0.i64" "" (ptr "" 21) (ptr "" 20) (i64 "" 22) (i1 "" "false")))
    (bind 23 (offset "" "i64" ptr 19 (i64 6)))
    (branch 10 (3) (4)))
  (block "copy" ()
    (bind 24 (binary shl "nuw " 3 "3"))
    (do (invoke "" "" "" "@llvm.memcpy.p0.p0.i64" "" (ptr "" 23) (ptr "" 4) (i64 "" 24) (i1 "" "false")))
    (bind 25 (invoke "" "" "" "@Ffuncall" "" (i64 "" 18) (ptr "" 19)))
    (jump (5 25)))
  (block "spread" ()
    (bind 26 (invoke "" "" "" "@Flist" "" (i64 "" 3) (ptr "" 4)))
    (write "" i64 26 23 8)
    (bind 27 (invoke "" "" "" "@Fapply" "" (i64 "" 18) (ptr "" 19)))
    (jump (5 27)))
  (block "finish" (28)
    (bind 29 (cast inttoptr "" i64 28))
    (bind 30 (insertvalue "{ ptr, i64 }" "zeroinitializer" (i64 "1") 1))
    (bind 31 (insertvalue "{ ptr, i64 }" 30 (ptr 29) 0))
    (return 31))
  (block "miss" ()
    (bind 32 (invoke "tail " "" "" "@lp_try_command" "" (i64 "" 0) (i64 "" 1) (i64 "" 2) (i64 "" 3) (ptr "" 4)))
    (return 32)))

(linkage "}

@lp_command_marker = private unnamed_addr constant [24 x i8] c\"lispect--invoke-command\\00\"
define internal i64 @dp_command_marker() alwaysinline {
")
(native ("@dp_command_marker") i64 0 ((i64 "%sym"))
  (block "entry" ()
    (bind 0 (invoke "" "" "" "@intern_c_string_1" "" (ptr "" "@lp_command_marker") (i64 "" "23")))
    (return 0)))

(linkage "}

@lp_optional_marker = private unnamed_addr constant [10 x i8] c\"&optional\\00\"
define internal i64 @dp_optional_marker() alwaysinline {
")
(native ("@dp_optional_marker") i64 0 ((i64 "%sym"))
  (block "entry" ()
    (bind 0 (invoke "" "" "" "@intern_c_string_1" "" (ptr "" "@lp_optional_marker") (i64 "" "9")))
    (return 0)))

(linkage "}

@lp_called_marker = private unnamed_addr constant [23 x i8] c\"called-interactively-p\\00\"
define internal i64 @dp_called_marker() alwaysinline {
")
(native ("@dp_called_marker") i64 0 ((i64 "%sym"))
  (block "entry" ()
    (bind 0 (invoke "" "" "" "@intern_c_string_1" "" (ptr "" "@lp_called_marker") (i64 "" "22")))
    (return 0)))

(linkage "}

@lp_any_marker = private unnamed_addr constant [4 x i8] c\"any\\00\"
define internal i64 @dp_any_marker() alwaysinline {
")
(native ("@dp_any_marker") i64 0 ((i64 "%sym"))
  (block "entry" ()
    (bind 0 (invoke "" "" "" "@intern_c_string_1" "" (ptr "" "@lp_any_marker") (i64 "" "3")))
    (return 0)))

(linkage "}

@lp_function_marker = private unnamed_addr constant [9 x i8] c\"function\\00\"
define internal i64 @dp_function_marker() alwaysinline {
")
(native ("@dp_function_marker") i64 0 ((i64 "%sym"))
  (block "entry" ()
    (bind 0 (invoke "" "" "" "@intern_c_string_1" "" (ptr "" "@lp_function_marker") (i64 "" "8")))
    (return 0)))

(linkage "}

@lp_lambda_marker = private unnamed_addr constant [7 x i8] c\"lambda\\00\"
define internal i64 @dp_lambda_marker() alwaysinline {
")
(native ("@dp_lambda_marker") i64 0 ((i64 "%sym"))
  (block "entry" ()
    (bind 0 (invoke "" "" "" "@intern_c_string_1" "" (ptr "" "@lp_lambda_marker") (i64 "" "6")))
    (return 0)))

(linkage "}

@lp_list_marker = private unnamed_addr constant [5 x i8] c\"list\\00\"
define internal i64 @dp_list_marker() alwaysinline {
")
(native ("@dp_list_marker") i64 0 ((i64 "%sym"))
  (block "entry" ()
    (bind 0 (invoke "" "" "" "@intern_c_string_1" "" (ptr "" "@lp_list_marker") (i64 "" "4")))
    (return 0)))

(linkage "}

@lp_funcall_marker = private unnamed_addr constant [8 x i8] c\"funcall\\00\"
define internal i64 @dp_funcall_marker() alwaysinline {
")
(native ("@dp_funcall_marker") i64 0 ((i64 "%sym"))
  (block "entry" ()
    (bind 0 (invoke "" "" "" "@intern_c_string_1" "" (ptr "" "@lp_funcall_marker") (i64 "" "7")))
    (return 0)))

(linkage "}

@lp_interactive_marker = private unnamed_addr constant [22 x i8] c\"funcall-interactively\\00\"
define internal i64 @dp_interactive_marker() alwaysinline {
")
(native ("@dp_interactive_marker") i64 0 ((i64 "%sym"))
  (block "entry" ()
    (bind 0 (invoke "" "" "" "@intern_c_string_1" "" (ptr "" "@lp_interactive_marker") (i64 "" "21")))
    (return 0)))

(linkage "}

; Check the layout and the complete environment before calling any
; user code. A copied OClosure may have new cells for the same names.
define internal { ptr, i64 } @lp_try_command(i64 %params, i64 %body, i64 %env, i64 %argc, ptr %argv) {
")
(native ("@lp_try_command") "{ ptr, i64 }" 5 ((i64 "%params") (i64 "%body") (i64 "%env") (i64 "%argc") (ptr "%argv") (i64 "%state") (i64 "%width") (i64 "%w") (i1 "%prefix_ok") (i1 "%count_ok") (i1 "%small") (i64 "%tail_width") (i1 "%fits") (ptr "%vector") (ptr "%key_slot") (i64 "%key") (i64 "%prefix") (i64 "%n") (i64 "%total") (ptr "%frame") (i64 "%i") (i64 "%bindings") (i64 "%expressions") (i1 "%done") (i64 "%binding") (i64 "%expr") (ptr "%slot") (i64 "%mutable") (i64 "%valid") (i1 "%accepted") (i64 "%value") (i1 "%plain") (i64 "%actual") (i64 "%next") (ptr "%dst") (i64 "%rest") (i64 "%remaining") (i64 "%exact") (i1 "%end_ok") (i64 "%target") (i1 "%found") (i64 "%test") (i64 "%any") (ptr "%slot1") (i64 "%answer") (i1 "%interactive") (i64 "%yes") (i64 "%no") (i64 "%method") (i64 "%start") (ptr "%tail") (i64 "%size") (i64 "%direct") (i64 "%args") (i64 "%large") (i64 "%result") (ptr "%item") ("{ ptr, i64 }" "%hit") ("{ ptr, i64 }" "%pair"))
  (block "entry" ()
    (bind 5 (invoke "" "" "" "@ml_lp_dp_command_state" "" (i64 "" 0) (i64 "" 1) (i64 "" 3)))
    (bind 6 (invoke "" "" "" "@ml_lp_dp_closure_width" "" (i64 "" 5) (i64 "" 3)))
    (bind 7 (binary add "" 6 "-1"))
    (bind 8 (compare icmp "ule" i64 7 "128"))
    (bind 9 (compare icmp "ule" i64 3 "72057594037927935"))
    (bind 10 (compare icmp "ule" i64 3 "128"))
    (bind 11 (choose i1 10 3 "1"))
    (bind 12 (binary and "" 8 9))
    (branch 12 (1) (11)))
  (block "prepare" ()
    (bind 13 (invoke "" "" "" "@dp_base" "" (i64 "" 5) (i64 "" "5")))
    (bind 14 (offset "" "i64" ptr 13 (i64 "1")))
    (bind 15 (read "" 14 8))
    (bind 16 (invoke "" "" "" "@ml_lp_dp_command_prefix" "" (i64 "" 1)))
    (bind 17 (binary add "nuw " 6 11))
    (bind 18 (binary add "nuw " 17 "1"))
    (bind 19 (stack "i64" 16 i64 18))
    (jump (2 "1" 2 16)))
  (block "loop" (20 21 22)
    (bind 23 (compare icmp "eq" i64 20 6))
    (branch 23 (5) (3)))
  (block "capture" ()
    (bind 24 (invoke "" "" "" "@ml_lp_dp_car_safe" "" (i64 "" 21)))
    (bind 25 (invoke "" "" "" "@ml_lp_dp_car_safe" "" (i64 "" 22)))
    (bind 26 (offset "" "i64" ptr 14 (i64 20)))
    (bind 27 (read "" 26 8))
    (bind 28 (invoke "" "" "" "@ml_lp_dp_command_binding" "" (i64 "" 24) (i64 "" 25) (i64 "" 27)))
    (bind 29 (compare icmp "ne" i64 28 "0"))
    (branch 29 (4) (11)))
  (block "store" ()
    (bind 30 (invoke "" "" "" "@dp_rest" "" (i64 "" 24)))
    (bind 31 (compare icmp "eq" i64 27 "0"))
    (bind 32 (choose i1 31 30 24))
    (bind 33 (binary add "nuw " 20 "1"))
    (bind 34 (offset "" "i64" ptr 19 (i64 33)))
    (write "" i64 32 34 8)
    (bind 35 (invoke "" "" "" "@dp_rest" "" (i64 "" 21)))
    (bind 36 (invoke "" "" "" "@dp_rest" "" (i64 "" 22)))
    (jump (2 33 35 36)))
  (block "validate" ()
    (bind 37 (invoke "" "" "" "@ml_lp_dp_command_end" "" (i64 "" 21) (i64 "" 22)))
    (bind 38 (compare icmp "ne" i64 37 "0"))
    (branch 38 (6) (11)))
  (block "lookup" ()
    (bind 39 (invoke "" "" "" "@ml_lp_dp_closure_target" "" (i64 "" 15)))
    (bind 40 (compare icmp "ne" i64 39 "0"))
    (branch 40 (7) (11)))
  (block "invoke" ()
    (bind 41 (invoke "" "" "" "@dp_called_marker" ""))
    (bind 42 (invoke "" "" "" "@dp_any_marker" ""))
    (bind 43 (offset "" "i64" ptr 19 (i64 "1")))
    (write "" i64 41 19 8)
    (write "" i64 42 43 8)
    (bind 44 (invoke "" "" "" "@Ffuncall" "" (i64 "" "2") (ptr "" 19)))
    (bind 45 (compare icmp "ne" i64 44 "0"))
    (bind 46 (invoke "" "" "" "@dp_interactive_marker" ""))
    (bind 47 (invoke "" "" "" "@dp_funcall_marker" ""))
    (bind 48 (choose i1 45 46 47))
    (write "" i64 48 19 8)
    (write "" i64 39 43 8)
    (bind 49 (binary add "nuw " 6 "1"))
    (bind 50 (offset "" "i64" ptr 19 (i64 49)))
    (branch 10 (8) (9)))
  (block "copy" ()
    (bind 51 (binary shl "nuw " 3 "3"))
    (do (invoke "" "" "" "@llvm.memcpy.p0.p0.i64" "" (ptr "" 50) (ptr "" 4) (i64 "" 51) (i1 "" "false")))
    (bind 52 (invoke "" "" "" "@Ffuncall" "" (i64 "" 18) (ptr "" 19)))
    (jump (10 52)))
  (block "spread" ()
    (bind 53 (invoke "" "" "" "@Flist" "" (i64 "" 3) (ptr "" 4)))
    (write "" i64 53 50 8)
    (bind 54 (invoke "" "" "" "@Fapply" "" (i64 "" 18) (ptr "" 19)))
    (jump (10 54)))
  (block "finish" (55)
    (bind 56 (cast inttoptr "" i64 55))
    (bind 57 (insertvalue "{ ptr, i64 }" "zeroinitializer" (i64 "1") 1))
    (bind 58 (insertvalue "{ ptr, i64 }" 57 (ptr 56) 0))
    (return 58))
  (block "miss" ()
    (return "zeroinitializer")))

(linkage "}
")
