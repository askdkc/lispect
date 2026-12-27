; SBCL src/compiler/{ir2tran,ltn}.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
; Reference-args keeps the argument order separately for machine
; operands and generator-time constants. Never turn a literal NIL into
; a missing argument.
(defun it-reference-args ((s node) (args node) (template node) (location (fn (node) node))
                          (type (fn (node) node)) (constant (fn (node) node))) node
  (let ((p (dl-box args)) (types (dl-box (at template 3))) (info (node "info"))
        (count (pos (at template 11))) (first (dl-box (ci-nil))) (last (dl-box (ci-nil))))
    (while (and (ci-more p) (ci-budget s))
      (let ((v (ci-pop p)) (spec (ci-pop types)))
        (cond ((not (ir-lvar? v)) (ci-type-error s "argument LVAR") (progn0))
              ((or (= (ci-kw (ci-car spec)) "constant") (and (ci-null spec) (< (size info) count)))
               (push! info (funcall constant v)))
              (else
               (let ((tn (funcall location v)))
                 (if (not (tn-valid? tn)) (progn (ci-type-error s "argument TN") (progn0))
                   (let ((ref (tn-reference tn false)))
                     (set-at! ref 11 (funcall type v))
                     (if (ci-null (at last 0)) (set-at! first 0 ref) (set-at! (at last 0) 7 ref))
                     (set-at! last 0 ref))))))))
    (two "values" (at first 0) (dl-suffix info 0))))
(defun it-allowed? ((spec node) (type node) (universal node)) bool
  (or (= (ci-key spec) "*")
      (and (= (ci-kw (ci-car spec)) "or")
           (or (vp-member? (ci-cdr spec) type)
               (and (not (ci-null universal)) (vp-member? (ci-cdr spec) universal))))))
(defun it-matching-results? ((s node) (locs node) (rtypes node)) bool
  (let ((a (dl-box locs)) (b (dl-box rtypes)) (ok (node "yes")))
    (while (and (ci-more a) (ci-more b) (found ok) (ci-budget s))
      (let ((loc (ci-pop a)) (spec (ci-pop b)))
        (unless (and (tn-valid? loc) (not (it-unused? loc)) (it-allowed? spec (at loc 3) (ci-nil)))
          (set-tag! ok ""))))
    (and (found ok) (ci-null (at a 0)) (ci-null (at b 0)))))
(defun it-derived-results ((s node) (type node) (rtypes node)) node
  (let* ((types (dl-box (if (= (ci-key (ci-car type)) "values") (ci-cdr type) (ci-one type))))
         (rs (dl-box rtypes)) (out (node "args")))
    (while (and (ci-more rs) (ci-budget s))
      (ci-next rs)
      (when (= (ci-key (ci-car (at types 0))) "&optional") (ci-next types))
      (when (= (ci-key (ci-car (at types 0))) "&rest") (set-at! types 0 (ci-nil)))
      (let ((ty (ci-pop types)))
        (push! out (if (or (ci-null ty) (= (ci-key ty) "*")) (node "t") ty))))
    (dl-suffix out 0)))
