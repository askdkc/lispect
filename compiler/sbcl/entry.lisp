; SBCL src/compiler/entry.lisp. CMUCL, Carnegie Mellon University,
; public domain. See COPYING and CREDITS. The forms in this pass are
; image objects. No printer or reader round trip for names or args.
(defun en-type ((spec node) (sfunction node)) node
  (let* ((returns (ci-first spec 2)) (tail (ci-cdr (ci-cdr returns))))
    (if (and (= (ci-key (ci-car returns)) "values") (ci-pair (ci-cdr returns))
             (= (ci-key (ci-car tail)) "&optional") (ci-null (ci-cdr tail)))
      (dl-pair sfunction (ci-two (ci-first spec 1) (ci-first returns 1))) spec)))
(defun en-describe ((internal node) (info node) (closure node) (label node) (xref node)
                    (source bool) (debug bool) (sfunction node)) node
  (let* ((name (if (ci-null (at internal 8)) (at internal 3) (at internal 8)))
         (form (if source (at internal 11) (ci-nil))) (doc (at internal 14)))
    (set-at! info 1 closure) (set-at! info 2 label) (set-at! info 3 name)
    (set-at! info 7 xref)
    (set-at! info 5 (cond ((ci-null form) doc) ((ci-null doc) form) (else (dl-pair form doc))))
    (when debug
      (set-at! info 4 (at internal 13))
      (set-at! info 6 (en-type (at internal 4) sfunction)))
    (node "values")))
(defun en-analyze ((s node) (c node) (make (fn () node)) (compute (fn (node node) unit))) node
  (let ((ic (at c 13)) (p (dl-box (at c 6))))
    (if (not (ir-kind? ic "sb-c::ir2-component")) (ci-type-error s "missing IR2 component for entries")
      (progn
        (while (and (ci-more p) (ci-budget s))
          (let ((f (ci-pop p)))
            (when (rt-xep? f)
              (when (ci-null (at f 7)) (set-at! f 7 (funcall make)))
              (let ((info (at f 7)))
                (funcall compute f info)
                (when (ci-ok s) (set-at! ic 12 (dl-pair info (at ic 12))))))))
        (node "values")))))

; INIT-XEP-ENVIRONMENT in src/compiler/ir2tran.lisp. The first
; lambda variable holds the count, outside the user argument sequence.
(defun en-required ((name node) (ftype node)) node
  (cond ((= (ci-key (ci-car name)) "sb-int::specialized-xep") (ci-first name 2))
        ((ci-has " function sb-int::sfunction " (ci-key (ci-car ftype))) (ci-first ftype 1))
        (else (ci-nil))))
(defun en-arguments ((s node) (vars node) (types node) (count node)
                     (fixed (fn (node) node)) (standard (fn (i64) node)) (emit (fn (node node) unit))) unit
  (let ((p (dl-box vars)) (ts (dl-box types)) (i (iv-num 0)))
    (when (ci-more p)
      (let ((hidden (ci-pop p)))
        (unless (ci-null (at hidden 6)) (funcall emit count hidden))))
    (while (and (ci-more p) (ci-budget s))
      (let* ((var (ci-pop p)) (used (not (ci-null (at var 6))))
             (pass (cond ((ci-pair types) (funcall fixed (ci-pop ts)))
                         (used (funcall standard (pos i))) (else (ci-nil)))))
        (when (and used (ci-ok s)) (funcall emit pass var))
        (move i (+ (pos i) 1))))))
