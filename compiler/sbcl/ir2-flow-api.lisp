; SBCL src/compiler/{ltn,control,ir2opt}.lisp, CMUCL, Carnegie
; Mellon University, public domain. See COPYING and CREDITS.
(defun lt-install ((s node)) unit
  (vp-record s "ir2-lvar" "ir2-lvar-" "kind primitive-type locs" " kind primitive-type locs ")
  (ci-put (at s 12) "sb-c::*2block-info*" (ci-yes))
  (pe-functions s "sb-c" "ir2-flow" "ltn-policy-safe-p lvar-ptype make-ir2-lvar")
  (xm-private s "sb-c" "ir2-flow" "ensure-block-has-ir2-block fixup-ir2-blocks-for-split-block
    ir2-change-node-successor legal-immediate-constant-p lvar-delayed-leaf annotate-1-value-lvar
    annotate-ordinary-lvar add-to-emit-order control-relevance-to control-order-successors
    find-rotated-loop-head control-analyze-block control-analyze-1-fun control-analyze
    block-home-lambda block-environment initialize-ir2-blocks-flow-info update-block-succ"))
(defun lt-type ((s node) (v node)) node
  (let* ((use (at v 3)) (ty (cond ((not (ci-null (at v 2))) (at v 2))
                                 ((ir-kind? use "sb-c::ref") (at (at use 9) 4))
                                 ((cf-structure-instance? s use "sb-c::valued-node") (at use 7))
                                 (else (ci-yes)))))
    (if (= (ci-key (ci-car ty)) "values") (ci-first ty 1) ty)))
(defun lt-ordinary ((s node) (v node) (init bool)) node
  (let ((ty (lt-type s v)))
    (when init (set-at! v 6 (lt-lvar s (vp-resolve s ty))))
    (when (ci-ok s)
      (lt-annotate s v ty (lambda ((primitive node) (type node)) node
        (ve-allocate s primitive (ci-nil) (ci-nil) type false))) (progn0))
    (if (ci-ok s) (rt-casts s v) (ci-nil))))
(defun lt-call ((s node) (op str) (n i64) (x node) (y node)) node
  (cond ((and (= n 1) (= op "ltn-policy-safe-p")) (lt-safe s x))
        ((and (= n 1) (= op "make-ir2-lvar")) (lt-lvar s x))
        ((and (= n 1) (= op "ensure-block-has-ir2-block") (ir-block? x)) (lt-ensure x))
        ((and (= n 1) (= op "legal-immediate-constant-p") (ir-kind? x "sb-kernel::constant"))
         (dl-bool (lt-legal-immediate? x)))
        ((and (= n 1) (= op "lvar-delayed-leaf") (ir-lvar? x)) (lt-delayed-leaf x))
        ((and (= n 1) (= op "lvar-ptype") (ir-lvar? x) (ir-kind? (at x 6) "sb-c::ir2-lvar"))
         (at (at x 6) 2))
        ((and (= n 1) (ir-lvar? x) (ci-has " annotate-1-value-lvar annotate-ordinary-lvar " op))
         (lt-ordinary s x (= op "annotate-ordinary-lvar")))
        ((and (= n 2) (= op "fixup-ir2-blocks-for-split-block") (ir-block? x) (ir-block? y))
         (lt-fixup s x y))
        ((and (= n 2) (= op "ir2-change-node-successor") (cf-structure-instance? s x "sb-c::node") (ir-block? y))
         (lt-change-successor s x y))
        ((and (= n 2) (= op "add-to-emit-order") (ve-block? x) (ve-block? y)) (ct-add s x y))
        ((and (= n 2) (= op "control-relevance-to") (ir-block? x) (ir-block? y)) (iv-num (ct-relevance x y)))
        ((and (= n 2) (= op "control-order-successors") (ir-block? x)) (ct-order x y))
        ((and (= n 1) (= op "find-rotated-loop-head") (ir-block? x)) (ct-rotate s x))
        ((and (= n 1) (= op "block-home-lambda") (ir-block? x)) (ct-home s x))
        ((and (= n 1) (= op "block-environment") (ir-block? x)) (ct-env s x))
        ((and (= n 1) (= op "control-analyze") (ir-component? x))
         (ct-analyze s x (lambda ((b node)) unit (df-delete-block s b) (progn0))))
        ((and (= n 2) (= op "control-analyze-1-fun") (ir-kind? x "sb-c::clambda") (ir-component? y))
         (ct-one-fun s x y))
        ((and (= n 2) (= op "control-analyze-block") (ir-block? x) (ve-block? y)) (ct-walk s x y))
        ((or (= op "initialize-ir2-blocks-flow-info") (= op "update-block-succ"))
         (let ((table (ci-var s "sb-c::*2block-info*")))
           (cond ((/= (tag table) "hash") (ci-type-error s "*2BLOCK-INFO*"))
                 ((and (= op "initialize-ir2-blocks-flow-info") (= n 1) (ir-component? x)) (io-initialize s table x))
                 ((and (= op "update-block-succ") (= n 2) (ve-block? x)) (io-update s table x y))
                 (else (ci-bad s op)))))
        (else (ci-type-error s op))))
