; SBCL 2.6.11 src/compiler/ltn.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
(defun lt-safe ((s node) (policy node)) node
  (let ((p (ci-kw policy)))
    (cond ((or (= p "fast-safe") (= p "small-safe")) (node "t"))
          ((or (= p "fast") (= p "small")) (ci-nil))
          (else (ci-type-error s "LTN policy")))))
(defun lt-lvar ((s node) (primitive node)) node
  (let ((v (tn-record "sb-c::ir2-lvar" 3)))
    (set-at! v 1 (ci-keyword s "fixed")) (set-at! v 2 primitive) v))
(defun lt-ensure ((b node)) node
  (if (or (ci-null (at b 4)) (not (ci-null (at b 17)))) (ci-nil)
    (let ((v (ve-block b))) (set-at! b 17 v) v)))
(defun lt-fixup ((s node) (old node) (new node)) node
  (lt-ensure new)
  (let ((a (at old 17)) (b (at new 17)))
    (if (not (and (ve-block? a) (ve-block? b))) (ci-type-error s "split IR2 block")
      (let ((p (dl-box (at a 6))) (left (node "args")) (right (node "args")))
        (while (and (ci-more p) (ci-budget s))
          (let ((v (ci-pop p)))
            (if (and (ir-lvar? v) (not (ci-null (at v 1))))
              (push! (if (same-node? (ir-node-block (at v 1)) old) left right) v)
              (progn (ci-type-error s "popped LVAR") (progn0)))))
        (when (and (ci-ok s) (ci-pair (at a 6)))
          (set-at! a 6 (dl-suffix left 0)) (set-at! b 6 (dl-suffix right 0)))
        (ci-nil)))))
(defun lt-change-successor ((s node) (x node) (target node)) node
  (let ((b (ir-node-block x)))
    (if (not (ir-block? b)) (ci-type-error s "IR1 block")
      (let ((old (if (same-node? (at b 5) x) (ci-car (at b 3))
                   (let ((tail (ir-split s x)))
                     (when (and (ci-ok s) (ir-block? tail)) (lt-fixup s b tail) (progn0)) tail))))
        (when (and (ci-ok s) (ir-block? old)) (ir-unlink-blocks s b old) (progn0))
        (if (and (ci-ok s) (ir-block? old)) (ir-link-blocks s b target) (ci-nil))))))
(defun lt-delayed-leaf ((v node)) node
  (let ((use (at v 3)))
    (if (not (ir-kind? use "sb-c::ref")) (ci-nil)
      (let ((leaf (at use 9)))
        (if (or (ir-kind? leaf "sb-kernel::constant")
                (and (ir-kind? leaf "sb-c::lambda-var") (ci-null (at leaf 8)))) leaf (ci-nil))))))
(defun lt-legal-immediate? ((leaf node)) bool
  (let ((value (at leaf 8)))
    (or (= (ci-key (at leaf 3)) "sb-c::.anonymous.") (dl-kind value "symbolp")
        (dl-numeric? value) (= (tag value) "char"))))
(defun lt-annotate ((s node) (v node) (ty node) (allocate (fn (node node) node))) node
  (let ((info (at v 6)))
    (cond ((not (and (ir-kind? info "sb-c::ir2-lvar") (= (ci-kw (at info 1)) "fixed")))
           (ci-type-error s "expected fixed IR2-LVAR"))
          ((not (ci-null (lt-delayed-leaf v)))
           (set-at! info 1 (ci-keyword s "delayed")) (node "values"))
          (else
           (let ((tn (funcall allocate (at info 2) ty)))
             (when (tn-valid? tn)
               (set-at! tn 4 ty) (set-at! tn 5 (at v 10)) (set-at! info 3 (ci-one tn)))
             (node "values"))))))
