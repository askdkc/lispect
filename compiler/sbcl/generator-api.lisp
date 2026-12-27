; ARM64 register generator path from SBCL meta-vmdef.lisp SET-UP-VOP-INFO
; and SET-UP-FUN-TRANSLATION. Publish only after all fields are resolved.
(defun vg-install ((s node)) unit
  (vp-record s "fun-info" "fun-info-"
    "attributes transforms derive-type optimizer ltn-annotate ir2-convert ir2-hook stack-allocate-result
     constraint-propagate constraint-propagate-back constraint-propagate-result constraint-propagate-if
     equality-constraint templates predicate-type result-arg call-type-deriver annotation folder fold-p
     externally-checkable-type constants read-only-args rewrite-full-call flushable" " attributes templates ")
  (xm-private s "sb-c" "arm64-template" "make-fun-info fun-info-or-lose adjoin-template %install-register-vop"))
(defun vg-info-for ((s node) (name node)) node
  (let ((key (gd-key (gd-name s name))))
    (gd-lookup s (gd-root s key) key (iv-num 2))))
(defun vg-translate ((s node) (v node) (name node)) unit
  (let* ((old (vg-info-for s name))
         (info (if (fi-valid? old) old (tn-record "sb-c::fun-info" 25))))
    (when (not (fi-valid? old)) (set-at! info 1 (iv-num 0)))
    (let ((list0 (fi-adjoin v (ci-pack s (at info 14)) (lambda ((sym node)) str (cs-spelling sym)))))
      (when (ci-ok s)
        (set-at! info 14 list0)
        (unless (fi-valid? old) (gd-write s (gd-name s name) (iv-num 2) info) (progn0))))))
(defun vg-operand-types ((s node) (specs node) (count i64)) node
  (if (= (ci-kw specs) "unspecified")
    (fold (i 0 count) (xs (ci-nil)) (dl-pair (ci-cl-symbol s "*") xs))
    (let ((items (ci-pack s specs)) (out (node "types")))
      (each items (lambda ((spec node)) unit
        (cond ((= (ci-key spec) "*") (push! out spec))
              ((= (ci-kw (ci-car spec)) "or")
               (let ((group (node "group")))
                 (each (ci-pack s (ci-cdr spec)) (lambda ((name node)) unit
                   (push! group (vp-ref s "primitive-type-or-lose" name))))
                 (push! out (dl-pair (ci-car spec) (dl-suffix group 0)))))
              (else (ci-unsupported s "non-register VOP restriction") (progn0)))))
      (dl-suffix out 0))))
(defun vg-costs ((s node) (v node) (items node) (load bool)) unit
  (let ((costs (node "costs")) (loads (node "loads")))
    (each items (lambda ((op node)) unit
      (when (ci-ok s)
        (let ((packet (vc-calculate s op load true)))
          (when (and (> (size packet) 2) (not (ci-null (at packet 2))))
            (ci-unsupported s "conditional VOP loads") (progn0))
          (push! costs (at packet 0)) (push! loads (at packet 1))))))
    (set-at! v (if load 14 15) (dl-suffix costs 0))
    (set-at! v (if load 18 19) (dl-suffix loads 0))))
(defun vg-template ((s node) (p node) (generator node)) node
  (let* ((args (ci-pack s (at p 4))) (results (ci-pack s (at p 5)))
         (ops (ci-pack s (at p 9))) (n (size args)) (r (size results))
         (order (ve-ordering s ops n r)) (v (tn-record "sb-c::vop-info" 39)))
    (set-at! v 1 (at p 2))
    (set-at! v 3 (vg-operand-types s (at p 13) n))
    (set-at! v 4 (vg-operand-types s (at p 14) r))
    (when (ci-ok s) (set-at! v 2 (vp-template-call s "template-type-specifier" 1 v (ci-nil))))
    (set-at! v 8 (at p 25)) (set-at! v 9 (at p 16)) (set-at! v 10 (at p 23))
    (set-at! v 11 (iv-num 0)) (set-at! v 12 (at p 26)) (set-at! v 13 (at p 27))
    (vg-costs s v args true) (vg-costs s v results false)
    (set-at! v 21 generator)
    (set-at! v 23 (iv-num n)) (set-at! v 24 (iv-num r))
    (when (ci-ok s)
      (set-at! v 25 (ve-describe-temps s (ci-pack s (at p 6))))
      (set-at! v 26 (ve-indices s "(unsigned-byte 8)" (at order 0)))
      (when (> (size (at order 1)) 0)
        (set-at! v 27 (ve-indices s "(unsigned-byte 16)" (at order 1)))))
    (set-at! v 33 (at p 24)) (set-at! v 34 (iv-num 0)) (set-at! v 36 (iv-num -1))
    (tt-fill s v (at p 33))
    v))

(defun vg-prepare ((s node) (p node)) node
  (let ((body (ci-pack s (at p 17))) (ops (ci-pack s (at p 9))))
    (cond ((or (= (size body) 0) (not (ci-null (at p 7))) (not (ci-null (at p 8)))
               (not (ci-null (at p 12))) (not (ci-null (at p 15))) (not (ci-null (at p 18)))
               (not (ci-null (at p 22))) (/= (ci-kw (at p 28)) "unspecified")
               (not (ci-null (at p 29))) (not (ci-null (at p 30))) (not (ci-null (at p 31)))
               (not (ci-null (at p 32))))
           (ci-unsupported s "VOP requires a specialized generator"))
          (else (vg-plan s ops body)))))
(defun vg-publish ((s node) (name node)) node
  (let ((p (vp-table-ref s "*backend-parsed-vops*" name)))
    (if (not (va-parse? p)) (ci-error s "error" "VOP parse is not installed")
      (let* ((plan (vg-prepare s p)) (key (cat "%generate:" (ci-key name)))
             (v (if (ci-ok s) (vg-template s p (one "builtin" (node key))) (ci-nil))))
        (when (ci-ok s)
          (ci-put (at s 18) key (one "vop-generator" plan))
          (cf-hash-set s (ci-var s "sb-c::*backend-template-names*") name v)
          (each (ci-pack s (at p 24)) (lambda ((fn node)) unit (when (ci-ok s) (vg-translate s v fn)))))
        v))))
(defun vg-call ((s node) (op str) (args node) (x node) (y node)) node
  (let ((n (size args)))
    (cond ((= op "make-fun-info") (if (= n 8) (fi-new args) (ci-bad s op)))
          ((= op "adjoin-template")
           (if (and (= n 2) (= (tag x) "struct") (>= (size x) 10))
             (fi-adjoin x (ci-pack s y) (lambda ((name node)) str (cs-spelling name))) (ci-type-error s op)))
          ((/= n 1) (ci-bad s op))
          ((= op "fun-info-or-lose")
           (let ((info (vg-info-for s x)))
             (if (fi-valid? info) info (ci-error s "error" "unknown function"))))
          (else (vg-publish s x)))))
