; Extend only the interpreted branch of funcall_lambda. Tags are passed
; as Lisp_Object words while the borrowed argument vector stays a ptr.
(slots (i64 "%lp.params") (i64 "%lp.body") (i64 "%lp.env")
       ("{ ptr, i64 }" "%lp.closure.answer") (i64 "%lp.closure.hit")
       (i1 "%lp.closure.handled") (ptr "%lp.closure.value"))
(block "lp.closure.probe" ()
  (bind 174 (cast ptrtoint "" ptr 22))
  (bind 175 (cast ptrtoint "" ptr 29))
  (bind 176 (cast ptrtoint "" ptr 34))
  (bind 177 (invoke "" "" "" "@lp_try_closure" ""
              (i64 "" 174) (i64 "" 175) (i64 "" 176) (i64 "" 1) (ptr "" 2)))
  (bind 178 (extractvalue "{ ptr, i64 }" 177 1))
  (bind 179 (compare icmp "ne" i64 178 "0"))
  (branch 179 (58) (14 34 22)))
(block "lp.closure.return" ()
  (bind 180 (extractvalue "{ ptr, i64 }" 177 0))
  (return 180))
