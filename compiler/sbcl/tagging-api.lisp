; SBCL 2.6.11 src/compiler/select-tagging.lisp. CMUCL, Carnegie
; Mellon University, public domain. See COPYING and CREDITS.
(defun tg-install ((s node)) unit
  (vp-record s "net" "net-" "table head to cap next" " ")
  (xm-private s "sb-c" "tagging" "%make-net make-net nid nid-p add-edge min-cut %cut-predicate
    tagged-template-results-p combination-arg-template-position tagged-template-arg-p boxing-cost select-tagging"))
(defun tg-run ((s node) (c node)) node
  (let* ((table (cf-hash-create s (node "args") "eq"))
         (ctx (tg-state s table (ci-keyword s "tag") (ci-keyword s "untag"))))
    (tg-select s ctx c (lambda ((v node)) bool
      (dl-truth (ir-value-call s "constant-lvar-p" v (ci-nil)))))))
(defun tg-call ((s node) (op str) (fn node) (args node) (n i64) (x node) (y node) (z node)) node
  (cond ((and (= op "select-tagging") (= n 1) (ir-component? x)) (tg-run s x))
        ((and (= op "make-net") (= n 0))
         (tg-new s (cf-hash-create s (node "args") "eq") (ci-keyword s "tag") (ci-keyword s "untag")))
        ((and (= op "%make-net") (= n 0)) (tg-net (cf-hash-create s (node "args") "eq")))
        ((and (= op "tagged-template-results-p") (= n 1)) (tg-result-cost x))
        ((and (= op "boxing-cost") (= n 1) (ir-lvar? x)) (iv-num (tg-boxing x)))
        ((and (= op "tagged-template-arg-p") (= n 3) (ir-lvar? x) (bn-count? y 255) (ir-kind? z "sb-c::vop-info"))
         (tg-arg-cost x (pos y) z))
        ((and (= op "combination-arg-template-position") (= n 2) (ir-kind? y "sb-c::combination"))
         (let ((i (tg-arg-index x y))) (if (< i 0) (ci-nil) (iv-num i))))
        ((and (= op "%cut-predicate") (= n 1) (= (tag fn) "builtin") (= (size fn) 3))
         (dl-bool (tg-tagged? s (at fn 1) (at fn 2) x)))
        ((not (ir-kind? x "sb-c::net")) (ci-type-error s op))
        ((and (= op "min-cut") (= n 1))
         (add (two "builtin" (node "sb-c::%cut-predicate") x) (tg-cut s x)))
        ((and (= op "nid") (= n 2)) (tg-id s x y))
        ((and (= op "nid-p") (= n 2))
         (let ((id (cf-hash-value s (at x 1) y)))
           (two "values" (if (found id) id (ci-nil)) (dl-bool (found id)))))
        ((and (= op "add-edge") (or (= n 4) (= n 5)) (bn-count? (at args 3) 4294967295)
              (or (= n 4) (bn-count? (at args 4) 4294967295)))
         (tg-edge s x y z (pos (at args 3)) (if (= n 4) 0 (pos (at args 4)))))
        (else (ci-bad s op))))
