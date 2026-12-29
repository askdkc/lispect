(linkage "; Leaf operations for the pinned Darwin Lisp_Object layout. Each access
; checks the tag at the point of use. No untagged address leaves a leaf.
declare i64 @dp_positions()
declare i64 @dp_poll()
declare i64 @dp_bad_length(i64, i64) noreturn
declare void @circular_list(i64) noreturn
declare void @lp_wrong_list(i64) noreturn
declare void @lp_wrong_cons(i64) noreturn
declare void @abort() noreturn

define internal i64 @dp_invalid() alwaysinline {
")
(native ("@dp_invalid") i64 0 ()
  (block "0" ()
    (do (invoke "" "" "" "@abort" ""))
    (unreachable)))

(linkage "}
define internal i64 @dp_bad_list(i64 %x) alwaysinline {
")
(native ("@dp_bad_list") i64 1 ((i64 "%x"))
  (block "0" ()
    (do (invoke "" "" "" "@lp_wrong_list" "" (i64 "" 0)))
    (unreachable)))

(linkage "}
define internal i64 @dp_bad_cons(i64 %x) alwaysinline {
")
(native ("@dp_bad_cons") i64 1 ((i64 "%x"))
  (block "0" ()
    (do (invoke "" "" "" "@lp_wrong_cons" "" (i64 "" 0)))
    (unreachable)))

(linkage "}
define internal i64 @dp_cycle(i64 %tail) alwaysinline {
")
(native ("@dp_cycle") i64 1 ((i64 "%tail"))
  (block "0" ()
    (do (invoke "" "" "" "@circular_list" "" (i64 "" 0)))
    (unreachable)))

(linkage "}
define internal i64 @dp_length(i64 %n) alwaysinline {
")
(native ("@dp_length") i64 1 ((i64 "%n") (i1 "%ok") (i64 "%bits") (i64 "%value"))
  (block "0" ()
    (bind 1 (compare icmp "ule" i64 0 "2305843009213693951"))
    (branch 1 (1) (2)))
  (block "valid" ()
    (bind 2 (binary shl "" 0 "2"))
    (bind 3 (binary or "" 2 "2"))
    (return 3))
  (block "overflow" ()
    (do (invoke "" "" "" "@abort" ""))
    (unreachable)))

(linkage "}
define internal i64 @dp_nil() alwaysinline {
")
(native ("@dp_nil") i64 0 ()
  (block "0" ()
    (return "0")))

(linkage "}
define internal i64 @dp_true() alwaysinline {
")
(native ("@dp_true") i64 0 ()
  (block "0" ()
    (return "48")))

(linkage "}
define internal i64 @dp_tag(i64 %x) alwaysinline {
")
(native ("@dp_tag") i64 1 ((i64 "%x") (i64 "%tag"))
  (block "0" ()
    (bind 1 (binary and "" 0 "7"))
    (return 1)))

(linkage "}
define internal i64 @dp_fix(i64 %x) alwaysinline {
")
(native ("@dp_fix") i64 1 ((i64 "%x") (i64 "%tag") (i1 "%ok") (i64 "%n") (i64 "%value"))
  (block "0" ()
    (bind 1 (binary and "" 0 "3"))
    (bind 2 (compare icmp "eq" i64 1 "2"))
    (bind 3 (binary ashr "" 0 "2"))
    (bind 4 (choose i1 2 3 "-1"))
    (return 4)))

(linkage "}
define internal ptr @dp_base(i64 %x, i64 %tag) alwaysinline {
")
(native ("@dp_base") ptr 2 ((i64 "%x") (i64 "%tag") (i64 "%t") (i1 "%match") (i1 "%present") (i1 "%ok") (i64 "%addr") (ptr "%ptr"))
  (block "0" ()
    (bind 2 (binary and "" 0 "7"))
    (bind 3 (compare icmp "eq" i64 2 1))
    (bind 4 (compare icmp "ugt" i64 0 "7"))
    (bind 5 (binary and "" 3 4))
    (branch 5 (1) (2)))
  (block "access" ()
    (bind 6 (binary sub "" 0 1))
    (bind 7 (cast inttoptr "" i64 6))
    (return 7))
  (block "invalid" ()
    (do (invoke "" "" "" "@abort" ""))
    (unreachable)))

(linkage "}
define internal i64 @dp_chars(i64 %x) alwaysinline {
")
(native ("@dp_chars") i64 1 ((i64 "%x") (ptr "%p") (i64 "%len"))
  (block "0" ()
    (bind 1 (invoke "" "" "" "@dp_base" "" (i64 "" 0) (i64 "" "4")))
    (bind 2 (read "" 1 8))
    (return 2)))

(linkage "}
; The first non-Lisp word in a bool vector holds its bit count.
define internal i64 @dp_bool_size(i64 %x) alwaysinline {
")
(native ("@dp_bool_size") i64 1 ((i64 "%x") (ptr "%p") (i64 "%h") (i64 "%kind") (i1 "%valid") (ptr "%field") (i64 "%n"))
  (block "0" ()
    (bind 1 (invoke "" "" "" "@dp_base" "" (i64 "" 0) (i64 "" "5")))
    (bind 2 (read "" 1 8))
    (bind 3 (binary and "" 2 "4611686019484352512"))
    (bind 4 (compare icmp "eq" i64 3 "4611686018628714496"))
    (branch 4 (1) (2)))
  (block "access" ()
    (bind 5 (offset "" "i64" ptr 1 (i64 "1")))
    (bind 6 (read "" 5 8))
    (return 6))
  (block "invalid" ()
    (do (invoke "" "" "" "@abort" ""))
    (unreachable)))

(linkage "}
define internal i64 @dp_bytes(i64 %x) alwaysinline {
")
(native ("@dp_bytes") i64 1 ((i64 "%x") (ptr "%p") (ptr "%field") (i64 "%len"))
  (block "0" ()
    (bind 1 (invoke "" "" "" "@dp_base" "" (i64 "" 0) (i64 "" "4")))
    (bind 2 (offset "" "i64" ptr 1 (i64 "1")))
    (bind 3 (read "" 2 8))
    (return 3)))

(linkage "}
define internal i64 @dp_header(i64 %x) alwaysinline {
")
(native ("@dp_header") i64 1 ((i64 "%x") (ptr "%p") (i64 "%h"))
  (block "0" ()
    (bind 1 (invoke "" "" "" "@dp_base" "" (i64 "" 0) (i64 "" "5")))
    (bind 2 (read "" 1 8))
    (return 2)))

(linkage "}
define internal i64 @dp_slot(i64 %x, i64 %kind, i64 %i) alwaysinline {
")
(native ("@dp_slot") i64 3 ((i64 "%x") (i64 "%kind") (i64 "%i") (ptr "%p") (i64 "%h") (i64 "%bits") (i64 "%code") (i64 "%wanted") (i1 "%match") (i64 "%size") (i1 "%enough") (i1 "%ok") (ptr "%field") (i64 "%value"))
  (block "0" ()
    (bind 3 (invoke "" "" "" "@dp_base" "" (i64 "" 0) (i64 "" "5")))
    (bind 4 (read "" 3 8))
    (bind 5 (binary and "" 4 "4611686019484352512"))
    (bind 6 (binary shl "" 1 "24"))
    (bind 7 (binary or "" 6 "4611686018427387904"))
    (bind 8 (compare icmp "eq" i64 5 7))
    (bind 9 (binary and "" 4 "4095"))
    (bind 10 (compare icmp "uge" i64 9 2))
    (bind 11 (binary and "" 8 10))
    (branch 11 (1) (2)))
  (block "access" ()
    (bind 12 (offset "" "i64" ptr 3 (i64 2)))
    (bind 13 (read "" 12 8))
    (return 13))
  (block "invalid" ()
    (do (invoke "" "" "" "@abort" ""))
    (unreachable)))

(linkage "}
define internal i64 @dp_code(i64 %x) alwaysinline {
")
(native ("@dp_code") i64 1 ((i64 "%x") (i64 "%v"))
  (block "0" ()
    (bind 1 (invoke "" "" "" "@dp_slot" "" (i64 "" 0) (i64 "" "31") (i64 "" "2")))
    (return 1)))

(linkage "}
define internal i64 @dp_symbol(i64 %x) alwaysinline {
")
(native ("@dp_symbol") i64 1 ((i64 "%x") (i64 "%v"))
  (block "0" ()
    (bind 1 (invoke "" "" "" "@dp_slot" "" (i64 "" 0) (i64 "" "6") (i64 "" "1")))
    (return 1)))

(linkage "}
define internal i64 @dp_first(i64 %x) alwaysinline {
")
(native ("@dp_first") i64 1 ((i64 "%x") (ptr "%p") (i64 "%v"))
  (block "0" ()
    (bind 1 (invoke "" "" "" "@dp_base" "" (i64 "" 0) (i64 "" "3")))
    (bind 2 (read "" 1 8))
    (return 2)))

(linkage "}
define internal i64 @dp_rest(i64 %x) alwaysinline {
")
(native ("@dp_rest") i64 1 ((i64 "%x") (ptr "%p") (ptr "%q") (i64 "%v"))
  (block "0" ()
    (bind 1 (invoke "" "" "" "@dp_base" "" (i64 "" 0) (i64 "" "3")))
    (bind 2 (offset "" "i64" ptr 1 (i64 "1")))
    (bind 3 (read "" 2 8))
    (return 3)))

(linkage "}
define internal i64 @dp_set_first(i64 %x, i64 %v) alwaysinline {
")
(native ("@dp_set_first") i64 2 ((i64 "%x") (i64 "%v") (ptr "%p"))
  (block "0" ()
    (bind 2 (invoke "" "" "" "@dp_base" "" (i64 "" 0) (i64 "" "3")))
    (write "" i64 1 2 8)
    (return 1)))

(linkage "}
define internal i64 @dp_set_rest(i64 %x, i64 %v) alwaysinline {
")
(native ("@dp_set_rest") i64 2 ((i64 "%x") (i64 "%v") (ptr "%p") (ptr "%q"))
  (block "0" ()
    (bind 2 (invoke "" "" "" "@dp_base" "" (i64 "" 0) (i64 "" "3")))
    (bind 3 (offset "" "i64" ptr 2 (i64 "1")))
    (write "" i64 1 3 8)
    (return 1)))

(linkage "}
")
