; SBCL 2.6.11 src/compiler/{gtn,tn,ir2tran,arm64/call}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun gt-install ((s node)) unit
  (ir-class s "basic-var" "basic-var-" "sb-c::leaf" "sets" " ")
  (ir-class s "lambda-var" "lambda-var-" "sb-c::basic-var" "home arg-info specvar constraints ctype-constraints
    eq-constraints eql-var-constraints inheritable-constraints equality-constraints equality-constraints-hash
    vector-length-constraint optimistic-type optimistic-leaf copies source-form" " ")
  (vp-record s "ir2-environment" "ir2-environment-" "closure old-fp return-pc return-pc-pass number-stack-p
    live-tns debug-live-tns elsewhere-start environment-start closure-save-tn bsp-save-tn" " ")
  (vp-record s "nlx-info" "nlx-info-" "cleanup block target safe-p info" " ")
  (vp-record s "ir2-nlx-info" "ir2-nlx-info-" "home save-sp target block-tn" " ")
  (xm-private s "sb-c" "gtn" "make-lambda-var lambda-var-p make-ir2-environment make-nlx-info make-ir2-nlx-info
    assign-ir2-environment assign-ir2-nlx-info assign-lambda-var-tns gtn-analyze debug-environment-var-p
    find-in-environment environment-live-tn environment-debug-live-tn make-representation-tn make-nlx-sp-tn
    make-old-fp-save-location make-return-pc-save-location")
  (xm-private s "sb-vm" "gtn" "make-old-fp-save-location make-return-pc-save-location primitive-type-indirect-cell-type"))
(defun gt-normal ((s node) (ty node)) node
  (ve-allocate s (vp-resolve s ty) (ci-nil) (ci-nil) (ci-yes) false))
(defun gt-save ((s node) (return-pc bool)) node
  (let* ((ty (if return-pc (ci-yes) (ci-cl-symbol s "fixnum")))
         (tn (ve-allocate s (vp-resolve s ty) (iv-num 1) (iv-num (if return-pc 1 0)) (ci-yes) false)))
    (when (tn-valid? tn) (set-at! tn 2 (ci-keyword s "environment"))) tn))
; A representation TN has an SC but is chained among normal TNs.
(defun gt-representation ((s node) (pt node) (scn node) (ty node)) node
  (let* ((sc (vt-class s scn)) (tn (ve-allocate s pt (ci-nil) (ci-nil) ty false)))
    (when (tn-valid? tn) (set-at! tn 16 sc)) tn))
(defun gt-nlx-sp ((s node) (env node)) node
  (let ((tn (gt-representation s (vp-resolve s (ci-cl-symbol s "fixnum")) (iv-num 4) (ci-yes))))
    (if (ci-ok s) (gt-live s tn env false) (ci-nil))))
(defun gt-assign-nlx ((s node) (fun node)) node
  (let ((env (at fun 28)))
    (if (not (ir-kind? env "sb-c::environment")) (ci-type-error s "lambda environment")
      (let ((p (dl-box (at env 3))))
        (while (and (ci-more p) (ci-budget s))
          (let* ((nlx (ci-pop p)) (kind (ci-kw (at (at nlx 1) 1)))
                 (home (cond ((not (ci-has " block tagbody " kind)) (ci-nil))
                             ((dl-truth (at nlx 4)) (gt-normal s (ci-yes))) (else (al-stack s false))))
                 (sp (if (= kind "unwind-protect") (ci-nil) (gt-nlx-sp s env)))
                 (name (if (= kind "catch") "catch-block" "unwind-block"))
                 (pt (vp-ref s "primitive-type-or-lose" (vp-vm-name s name)))
                 (tn (ve-allocate s pt (ci-nil) (ci-nil) (ci-yes) false)))
            (when (ci-ok s)
              (gt-live s tn env false)
              (set-at! nlx 5 (gt-nlx home sp (as-label (ci-nil)) tn)))))
        (node "values")))))
(defun gt-debug-var? ((s node) (var node)) bool
  (let ((home (at var 9)))
    (and (ir-kind? home "sb-c::clambda")
         (gt-debug? var (ls-quality s (at home 20) -2) (ls-quality s (at home 20) -5)))))
(defun gt-set-type ((s node) (var node)) node
  (let ((p (dl-box (at var 8))) (types (node "types")))
    (while (and (ci-more p) (ci-budget s))
      (let ((ty (lt-type s (at (ci-pop p) 10))))
        (unless (and (> (size types) 0) (ci-equal s (at types 0) ty)) (push! types ty))))
    (cond ((= (size types) 0) (at var 4)) ((= (size types) 1) (at types 0))
          (else (dl-pair (ci-cl-symbol s "or") (dl-suffix types 0))))))
(defun gt-variable ((s node) (var node) (env node) (local bool)) unit
  (let* ((debug (gt-debug-var? s var)) (indirect (gt-indirect? var))
         (unused (and local (not debug) (not indirect) (/= (logand (pos (at var 2)) 4096) 0)))
         (ty (if unused (gt-set-type s var) (at var 4)))
         (tn (gt-normal s (if indirect (ci-yes) ty))))
    (when (tn-valid? tn)
      (cond (unused (set-at! var 2 (iv-num (logior (pos (at var 2)) 24))))
            ((and indirect (not (gt-explicit? var)))
             (set-at! tn 16 (vt-class s (iv-num 1))) (gt-live s tn env false) (progn0))
            (debug
             (when (and local (vp-member? (at (at tn 3) 2) (iv-num 4)))
               (set-at! tn 16 (vt-class s (iv-num 1))))
             (unless (or (= (ci-key (ci-car ty)) "eql") (= (ci-key ty) "null"))
               (gt-live s tn env true) (progn0)))
            (else (progn0)))
      (set-at! tn 5 var) (set-at! tn 4 ty) (set-at! var 7 tn))))
(defun gt-variables ((s node) (fun node) (local bool)) node
  (let ((vars (dl-box (at fun 18))))
    (while (and (ci-more vars) (ci-budget s))
      (let ((var (ci-pop vars)))
        (unless (ci-null (at var 6)) (gt-variable s var (at fun 28) local))))
    (node "values")))
(defun gt-assign-fun ((s node) (fun node) (fp node) (pc node)) node
  (gt-assign s fun fp pc (lambda ((ty node)) node (gt-normal s ty))))
(defun gt-analyze ((s node) (c node)) node
  (let ((saved (at s 4)) (funs (dl-box (at c 6))))
    (set-at! c 13 (ve-component s))
    (set-at! s 4 (ci-env saved "sb-c::*component-being-compiled*" c))
    (let* ((fp (gt-save s false)) (pc (gt-save s true)))
      (while (and (ci-more funs) (ci-budget s))
        (let ((fun (ci-pop funs)))
          (if (not (ir-kind? fun "sb-c::clambda")) (progn (ci-type-error s "component lambda") (progn0))
            (let ((lets (dl-box (at fun 23))))
              (gt-assign-fun s fun fp pc)
              (when (ci-ok s) (gt-assign-nlx s fun) (gt-variables s fun false) (progn0))
              (while (and (ci-more lets) (ci-budget s)) (gt-variables s (ci-pop lets) true)))))))
    (set-at! s 4 saved) (node "values")))
(defun gt-call ((s node) (op str) (args node) (n i64) (x node) (y node) (z node)) node
  (cond ((and (= n 1) (= op "gtn-analyze") (ir-component? x)) (gt-analyze s x))
        ((and (= op "make-lambda-var") (sp-valid s args op 1 -1 "type where-from specvar source-form arg-info"))
         (gt-var s x args))
        ((and (= n 1) (= op "lambda-var-p")) (dl-bool (ir-kind? x "sb-c::lambda-var")))
        ((and (= n 1) (= op "primitive-type-indirect-cell-type")) (ci-nil))
        ((and (= n 1) (= op "debug-environment-var-p") (ir-kind? x "sb-c::lambda-var")) (dl-bool (gt-debug-var? s x)))
        ((and (= n 2) (= op "make-ir2-environment")) (gt-env x y))
        ((and (= n 2) (= op "make-nlx-info"))
         (let ((nlx (tn-record "sb-c::nlx-info" 5))) (set-at! nlx 1 x) (set-at! nlx 2 y) nlx))
        ((and (= n 3) (= op "make-ir2-nlx-info")) (gt-nlx x y (as-label (ci-nil)) z))
        ((and (= n 3) (= op "assign-ir2-environment") (ir-kind? x "sb-c::clambda")) (gt-assign-fun s x y z))
        ((and (= n 2) (= op "assign-lambda-var-tns") (ir-kind? x "sb-c::clambda")) (gt-variables s x (dl-truth y)))
        ((and (= n 1) (= op "assign-ir2-nlx-info") (ir-kind? x "sb-c::clambda")) (gt-assign-nlx s x))
        ((and (= n 2) (= op "find-in-environment") (ir-kind? y "sb-c::environment")) (gt-find s x y))
        ((and (= n 2) (ci-has " environment-live-tn environment-debug-live-tn " op) (ir-kind? y "sb-c::environment"))
         (gt-live s x y (= op "environment-debug-live-tn")))
        ((and (or (= n 2) (= n 3)) (= op "make-representation-tn") (bn-count? y 61))
         (gt-representation s x y (if (= n 3) z (ci-yes))))
        ((and (= n 1) (= op "make-nlx-sp-tn") (ir-kind? x "sb-c::environment")) (gt-nlx-sp s x))
        ((and (= n 0) (ci-has " make-old-fp-save-location make-return-pc-save-location " op))
         (gt-save s (= op "make-return-pc-save-location")))
        (else (ci-type-error s op))))
