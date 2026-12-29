; Closed interface for the sort translation unit. The checked program
; cannot construct a Lisp value from an index, return the frame to its
; caller, or stow it in a Lisp array.
(defun ts-specs () node
  (read-all "
    (ts_is_int i64 item) (ts_int i64 item) (ts_fix item i64) (ts_digit i64 i64 i64)
    (ts_flip i64 sort-state i64)
    (ts_pred item sort-state) (ts_keyfn item sort-state) (ts_autoload item sort-state)
    (ts_set_pred i64 sort-state item) (ts_size i64 sort-state)
    (ts_symbol i64 item) (ts_indirect item item) (ts_head item item)
    (ts_call1 item item item) (ts_call2 i64 item item item) (ts_value_lt i64 item item)
    (ts_item item sort-state i64) (ts_store i64 sort-state i64 item)
    (ts_key item sort-state i64) (ts_set_key i64 sort-state i64 item)
    (ts_at i64 sort-state i64) (ts_put i64 sort-state i64 i64)
    (ts_temp i64 sort-state i64) (ts_cell i64 sort-state i64)
    (ts_set i64 sort-state i64 i64)
    (ts_save i64 sort-state i64 i64) (ts_restore i64 sort-state i64 i64 i64)
    (ts_reverse i64 sort-state i64 i64) (ts_shift i64 sort-state i64 i64 i64)
    (ts_power i64 i64 i64 i64 i64) (ts_minrun i64 i64)"))

(defun ts-check-op ((x node) (ops node)) unit
  (when (group? x)
    (let ((op (head x)))
      (require (or (begins op "lp_ts_") (found (lookup ops op))) (cat "sort: unexpected operation " op))
      (when (or (= op "and") (= op "or"))
        (require (>= (size x) 3) "sort: expected boolean operands"))
      (when (or (= op "logior") (= op "logand") (= op "<=")) (arity x 2))
      (when (= op "shr")
        (require (and (= (size x) 3) (integer? (get x 2)) (>= (pos (at x 2)) 0) (< (pos (at x 2)) 64))
                 "sort: invalid shift"))
      (cond ((= op "let*")
             (require (and (>= (size x) 3) (group? (at x 1))) "sort: invalid bindings")
             (each (at x 1) (lambda ((binding node)) unit (ts-check-op (at binding 1) ops))))
            ((= op "fold")
             (require (and (>= (size x) 4) (= (size (at x 1)) 3) (= (size (at x 2)) 2))
                      "sort: invalid fold")
             (ts-check-op (at (at x 1) 1) ops) (ts-check-op (at (at x 1) 2) ops)
             (ts-check-op (at (at x 2) 1) ops))
            (else (progn0)))
      (fold (i (cond ((= op "fold") 3) ((= op "let*") 2) (else 1)) (size x)) (k 0)
        (ts-check-op (at x i) ops) 0)
      (progn0))))

(defun ts-ir ((src str)) unit
  (let ((defs (read-all src)) (main (node "")) (ops (read-all
          "let* if when unless while fold progn + - * shr = /= < > <= >= or and logand logior")))
    (each (ts-specs) (lambda ((row node)) unit (put ops (head row))))
    (each defs (lambda ((d node)) unit
      (require (and (>= (size d) 5) (begins (get d 1) "lp_ts_")
                    (or (= (get d 3) "i64") (= (get d 3) "item")))
               "sort: invalid function")
      (each (at d 2) (lambda ((p node)) unit
        (require (and (= (size p) 2) (or (= (get p 1) "sort-state") (= (get p 1) "i64")
                                         (= (get p 1) "item"))) "sort: invalid parameter")))
      (when (= (get d 1) "lp_ts_main")
        (require (and (= (get d 3) "i64") (iv-same (at d 2) (at (read-all "((s sort-state) (reverse i64))") 0)))
                 "sort: invalid entry ABI")
        (set-tag! main "yes"))
      (fold (i 4 (size d)) (k 0) (ts-check-op (at d i) ops) 0)
      (progn0)))
    (require (found main) "sort: missing entry")
    (each (nm-check-module src true) (lambda ((d node)) unit (ml-function d)))
    (ts-arrays)))

; Only the layout-dependent constants and the current dynamic binding
; depth come from the configured Emacs headers.
(defun ts-host ((s str)) str
  (cc-replace s "enum equal_kind { EQUAL_NO_QUIT,"
    "static_assert (sizeof (Lisp_Object) == 8 && sizeof (specpdl_ref) == 8 && NIL_IS_ZERO);
static_assert (USE_LSB_TAG && INTTYPEBITS == 2 && Lisp_Int0 == 2);
void lp_sort_abi (EMACS_INT *);
void
lp_sort_abi (EMACS_INT *out)
{
  out[0] = XLI (Qautoload);
  out[1] = XLI (Qidentity);
  out[2] = XLI (Qvaluelt);
  out[3] = unwrap_specpdl_ref (SPECPDL_INDEX ());
}

enum equal_kind { EQUAL_NO_QUIT,"))

(defun ts-arrays () unit
  (each (read-all "(ts_cell ts_set 0) (ts_item ts_store 1) (ts_key ts_set_key 2)
                   (ts_at ts_put 3) (ts_temp nil 4)")
    (lambda ((row node)) unit
      (let ((ptr0 (cat3 "%p = call ptr @ts_range(i64 %s,i64 " (get row 2) ",i64 %i,i64 1)")))
        (print (cat3 "define internal i64 @" (head row) "(i64 %s,i64 %i) alwaysinline {"))
        (print ptr0)
        (print "%x = load i64, ptr %p\nret i64 %x\n}")
        (unless (= (get row 1) "nil")
          (print (cat3 "define internal i64 @" (get row 1) "(i64 %s,i64 %i,i64 %x) alwaysinline {"))
          (print ptr0)
          (print "store i64 %x, ptr %p\nret i64 0\n}"))))))
