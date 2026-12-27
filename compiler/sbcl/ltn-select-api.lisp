; SBCL 2.6.11 src/compiler/{ir1util,ltn}.lisp. CMUCL, Carnegie
; Mellon University, public domain. See COPYING and CREDITS.
(defun ls-install ((s node)) unit
  (xm-private s "sb-c" "ltn-select" "template-args-ok template-results-ok operand-restriction-ok
    is-ok-template-use find-template-for-ltn-policy ltn-analyze-known-call lvar-single-value-p
    cast-single-value-p principal-lvar-end"))
(defun ls-single? ((s node) (v node)) bool
  (if (ci-null v) true
    (let ((dest (at v 1)))
      (cond ((ir-kind? dest "sb-c::creturn") false)
            ((ir-kind? dest "sb-c::mv-combination") (same-node? v (at dest 9)))
            ((ir-kind? dest "sb-c::exit") (and (ci-budget s) (ls-single? s (at dest 8))))
            ((cf-structure-instance? s dest "sb-alien::cast")
             (and (/= (ci-key (ci-car (at dest 9))) "values") (ci-budget s) (ls-single? s (at dest 8))))
            (else true)))))
(defun ls-end ((s node) (v node)) node
  (let ((p (dl-box v)))
    (while (and (ir-lvar? (at p 0)) (cf-structure-instance? s (at (at p 0) 1) "sb-alien::cast") (ci-budget s))
      (set-at! p 0 (at (at (at p 0) 1) 8)))
    (two "values" (if (ir-lvar? (at p 0)) (at (at p 0) 1) (ci-nil)) (at p 0))))
(defun ls-quality ((s node) (call node) (index i64)) i64
  (let* ((env (if (cf-structure-instance? s call "sb-c::node") (at call 5) (ci-nil)))
         (policy (cond ((po-policy? env) env)
                       ((and (ir-kind? env "sb-kernel::lexenv") (po-policy? (at env 10))) (at env 10))
                       (else (ci-var s "sb-c::*policy*")))))
    (po-effective policy index (ci-var s "sb-c::*policy-min*") (ci-var s "sb-c::*policy-max*"))))
(defun ls-restriction? ((s node) (spec node) (pt node) (v node) (tn node) (allow-t bool)) bool
  (cond ((= (ci-key spec) "*") true)
        ((= (ci-kw (ci-car spec)) "or")
         (it-allowed? spec pt (if allow-t (vp-ref s "primitive-type-or-lose" (ci-yes)) (ci-nil))))
        ((= (ci-kw (ci-car spec)) "constant")
         (let ((value
                (cond ((ir-lvar? v)
                       (let* ((uses (at v 3)) (x (if (ci-pair uses) (ci-car uses) uses))
                              (ref (ir-known-ref s v (= (ls-quality s x 12) 3))))
                         (ir-ref-value ref)))
                      ((and (tn-valid? tn) (= (ci-kw (at tn 2)) "constant")
                            (ir-kind? (at tn 5) "sb-kernel::constant")) (at (at tn 5) 8))
                      (else (missing)))))
           (and (found value) (not (ca-view? value)) (cf-type s value (ci-cdr spec)))))
        (else (ci-type-error s "operand restriction") false)))
(defun ls-args? ((s node) (template node) (call node)) bool
  (lt-args-ok? s template call (lambda ((spec node) (type node) (arg node)) bool
    (ls-restriction? s spec type arg (ci-nil) true))))
(defun ls-results? ((s node) (template node) (ty node) (single bool)) bool
  (lt-results-ok? s template ty single (lambda ((spec node) (type node)) bool
    (ls-restriction? s spec (vp-resolve s type) (ci-nil) (ci-nil) true))))
(defun ls-usable ((s node) (template node) (call node)) node
  (let ((guard (at template 7)) (v (at call 8)) (ok (two "values" (ci-yes) (ci-nil))))
    (cond ((and (not (ci-null guard))
                (ci-null (dl-primary (ce-call s (missing) guard (one "args" call)))))
           (two "values" (ci-nil) (ci-keyword s "guard")))
          ((not (ls-args? s template call)) (two "values" (ci-nil) (ci-keyword s "arg-types")))
          ((vp-conditional? (at template 4))
           (let ((dest (ir-node-dest call))
                 (move0 (vp-table-ref s "*backend-template-names*" (ci-intern (ci-package s "sb-vm") "move-conditional-result"))))
             (if (or (and (found move0) (dl-truth move0))
                     (and (ir-kind? dest "sb-c::cif") (ir-immediate? (at dest 7) call false)))
               ok (two "values" (ci-nil) (ci-keyword s "conditional")))))
          ((ls-results? s template (at call 7) (ls-single? s v)) ok)
          (else (two "values" (ci-nil) (ci-keyword s "result-types"))))))
(defun ls-select ((s node) (call node)) node
  (lt-select s (at (at call 11) 14) (ls-quality s call -3)
    (lambda ((template node)) bool (dl-truth (dl-primary (ls-usable s template call))))))
(defun ls-known ((s node) (call node)) node
  (let* ((info (at call 11)) (hook (at info 7)) (method (at info 5)) (args (at call 10)))
    (unless (ci-null hook) (ce-call s (missing) hook (one "args" call)) (progn0))
    (cond ((not (ci-ok s)) (ci-nil))
          ((not (ci-null method)) (ce-call s (missing) method (one "args" call)) (node "values"))
          (else
           (let ((items (ci-pack s args)))
             (each items (lambda ((v node)) unit
               (when (ci-ok s)
                 (if (ir-lvar? v) (set-at! v 6 (lt-lvar s (vp-resolve s (lt-type s v))))
                   (progn (ci-type-error s "argument LVAR") (progn0))))))
             (let ((choice (if (ci-ok s) (dl-primary (ls-select s call)) (ci-nil))))
               (when (and (ci-ok s) (ci-null choice)) (lb-default s call) (progn0))
               (when (and (ci-ok s) (not (ci-null choice)))
                 (set-at! call 13 choice) (set-at! call 2 (iv-num (logand (pos (at call 2)) -3)))
                 (each items (lambda ((v node)) unit (when (ci-ok s) (lt-ordinary s v false) (progn0)))))))
           (node "values")))))
(defun ls-call ((s node) (op str) (args node) (n i64) (x node) (y node) (z node)) node
  (cond ((and (= n 1) (= op "lvar-single-value-p") (or (ci-null x) (ir-lvar? x))) (dl-bool (ls-single? s x)))
        ((and (= n 1) (= op "cast-single-value-p") (cf-structure-instance? s x "sb-alien::cast"))
         (dl-bool (/= (ci-key (ci-car (at x 9))) "values")))
        ((and (= n 1) (= op "principal-lvar-end") (or (ci-null x) (ir-lvar? x))) (ls-end s x))
        ((and (= n 1) (ir-kind? x "sb-c::combination") (fi-valid? (at x 11)))
         (if (= op "ltn-analyze-known-call") (ls-known s x)
           (if (= op "find-template-for-ltn-policy") (ls-select s x) (ci-bad s op))))
        ((= op "operand-restriction-ok")
         (if (sp-valid s args op 2 -1 "lvar tn t-ok")
           (dl-bool (ls-restriction? s x y (ci-opt args 2 "lvar" (ci-nil)) (ci-opt args 2 "tn" (ci-nil))
                      (dl-truth (ci-opt args 2 "t-ok" (ci-yes))))) (ci-nil)))
        ((not (cf-structure-instance? s x "sb-c::template")) (ci-type-error s op))
        ((and (= op "template-results-ok") (or (= n 2) (= n 3))) (dl-bool (ls-results? s x y (dl-truth z))))
        ((not (and (= n 2) (ir-kind? y "sb-c::combination"))) (ci-type-error s op))
        ((= op "template-args-ok") (dl-bool (ls-args? s x y)))
        ((= op "is-ok-template-use") (ls-usable s x y))
        (else (ci-bad s op))))
