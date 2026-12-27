; SBCL src/compiler/{tn,ir2tran,arm64/vm,generic/static-syms}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun vt-install ((s node)) unit
  (let ((symbols (vm64-static-symbols)) (functions (vm64-static-functions)) (pkg (ci-package s "sb-vm")))
    (ci-put (at s 21) "static-symbol-indices" (vm64-static-index symbols))
    (ci-put (at s 21) "static-fdefn-indices" (vm64-static-index functions))
    (sv-define s pkg "lflist-tail-value-nil-offset" (iv-num (vm64-tail-offset (size symbols))))
    (pe-functions s "sb-vm" "constant-tn" "static-symbol-p immediate-constant-sc boxed-immediate-sc-p")
    (xm-private s "sb-vm" "constant-tn" "static-fdefn-offset static-fun-offset")
    (pe-functions s "sb-c" "constant-tn" "make-constant-tn constant-tn emit-constant")
    (xm-private s "sb-c" "constant-tn" "static-fdefn-p make-alias-tn component-live-tn constant-sc leaf-tn
      make-load-time-value-tn make-load-time-constant-tn")))
(defun vt-immediate ((s node) (value node)) node
  (vm64-immediate (ci-get (at s 21) "static-symbol-indices") value))
(defun vt-static ((s node) (op str) (x node)) node
  (let ((i (ci-get (ci-get (at s 21) "static-fdefn-indices") (ci-key x))))
    (cond ((= op "static-fdefn-p") (dl-bool (found i)))
          ((found i) (iv-num (vm64-static-offset (pos (ci-var s "sb-vm::lflist-tail-value-nil-offset"))
                                  (pos i) (= op "static-fun-offset"))))
          ((= op "static-fdefn-offset") (ci-nil))
          (else (ci-type-error s "unknown static function")))))
(defun vt-class ((s node) (number node)) node
  (if (ci-null number) (ci-nil)
    (let ((classes (ci-var s "sb-c::*backend-sc-numbers*")))
      (if (ca-subscript? number (iv-num (size classes))) (at classes (pos number))
        (ci-type-error s "storage class index")))))
(defun vt-constant-sc ((s node) (leaf node)) node
  (let ((old (at leaf 7)) (imm (vt-immediate s (at leaf 8))))
    (cond ((tn-valid? old) (at old 16)) ((= (tag imm) "values") (at imm 0))
          (else (vt-class s (vt-scn imm true))))))
(defun vt-make ((s node) (c node) (leaf node) (force bool)) node
  (if (tn-valid? (at leaf 7)) (at leaf 7)
    (let* ((imm (vt-immediate s (at leaf 8))) (type (vp-resolve s (at leaf 4))))
      (cond ((not (ci-ok s)) (ci-nil))
            ((= (tag imm) "values")
             (let ((tn (ve-allocate s type (at imm 0) (at imm 1) (ci-cl-symbol s "null") false)))
               (if (not (ci-ok s)) (ci-nil)
                 (progn (vt-live s c tn) (set-at! tn 5 leaf) (set-at! leaf 7 tn) tn))))
            (else
             (let* ((n (vt-scn imm force)) (sc (vt-class s n))
                    (tn (tn-make (iv-num 0) (ci-keyword s "constant") type sc (ve-bits))))
               (vt-record s c tn leaf (= (tag n) "3"))))))))
(defun vt-constant ((s node) (c node) (leaf node)) node
  (let ((k (if (lt-legal-immediate? leaf) (in-find-constant s (at leaf 8)) leaf)))
    (if (ci-ok s) (vt-make s c k false) (ci-nil))))
(defun vt-load-record ((s node) (c node) (op str) (x node) (y node)) node
  (let* ((share (= op "make-load-time-constant-tn")) (type (if share (ci-yes) y))
         (kind (if share x (ci-keyword s "load-time-value")))
         (tn (tn-make (iv-num 0) (ci-keyword s "constant") (vp-resolve s type) (vt-class s (iv-num 3)) (ve-bits))))
    (if (and (ci-keyword? kind) (ci-ok s)) (vt-load s c tn kind (if share y x) type share)
      (ci-type-error s op))))
(defun vt-call ((s node) (op str) (n i64) (x node) (y node)) node
  (cond ((and (= n 1) (= op "immediate-constant-sc")) (vt-immediate s x))
        ((and (= n 1) (= op "boxed-immediate-sc-p")) (dl-bool (= (tag x) "5")))
        ((and (= n 1) (= op "static-symbol-p")) (vm64-static-symbol (ci-get (at s 21) "static-symbol-indices") x))
        ((and (= n 1) (ci-has " static-fdefn-offset static-fun-offset static-fdefn-p " op)) (vt-static s op x))
        ((and (= n 1) (= op "constant-sc") (ir-kind? x "sb-kernel::constant")) (vt-constant-sc s x))
        (else
         (let ((c (ve-current s)))
           (cond ((not (ir-kind? c "sb-c::ir2-component")) (ci-type-error s "IR2 component"))
                 ((and (= op "make-alias-tn") (= n 1) (tn-valid? x)) (vt-alias s c x (ve-bits)))
                 ((and (= op "component-live-tn") (= n 1) (tn-valid? x)) (vt-live s c x))
                 ((and (= op "make-constant-tn") (or (= n 1) (= n 2)) (ir-kind? x "sb-kernel::constant"))
                  (vt-make s c x (dl-truth y)))
                 ((and (= op "constant-tn") (= n 1) (ir-kind? x "sb-kernel::constant")) (vt-constant s c x))
                 ((and (= op "leaf-tn") (= n 2) (ir-kind? x "sb-c::lambda-var") (ir-kind? y "sb-c::environment"))
                  (if (gt-indirect? x) (ci-nil) (gt-find s x y)))
                 ((and (= op "leaf-tn") (= n 2) (ir-kind? x "sb-kernel::constant")) (vt-constant s c x))
                 ((and (= op "emit-constant") (= n 1)) (vt-constant s c (in-find-constant s x)))
                 ((and (= n 2) (ci-has " make-load-time-value-tn make-load-time-constant-tn " op))
                  (vt-load-record s c op x y))
                 (else (ci-type-error s op)))))))
