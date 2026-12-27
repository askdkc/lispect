; SBCL 2.6.11 src/compiler/{gtn,tn,ir2tran,arm64/call}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; ARM64 saves both FP and PC in the control frame. All environments
; belonging to this component share these two wired TNs.
(defun gt-var ((s node) (name node) (args node)) node
  (let* ((v (tn-record "sb-c::lambda-var" 23))
         (where (ci-kw (ci-opt args 1 "where-from" (ci-keyword s "assumed"))))
         (code (gv-origin where)))
    (when (< code 0) (ci-type-error s "leaf origin") (progn0))
    (set-at! v 2 (iv-num code)) (set-at! v 3 name)
    (set-at! v 4 (ci-opt args 1 "type" (node "t"))) (set-at! v 5 (node "t"))
    (set-at! v 10 (ci-opt args 1 "arg-info" (ci-nil)))
    (set-at! v 11 (ci-opt args 1 "specvar" (ci-nil)))
    (set-at! v 23 (ci-opt args 1 "source-form" (ci-nil))) v))
(defun gt-debug? ((var node) (debug i64) (speed i64)) bool
  (let ((home (at var 9)))
    (and (> debug 0) (/= speed 3) (or (= debug 3) (same-node? home (at home 22))))))
(defun gt-indirect? ((var node)) bool (/= (logand (pos (at var 2)) 128) 0))
(defun gt-explicit? ((var node)) bool (/= (logand (pos (at var 2)) 512) 0))
(defun gt-env ((closure node) (pc node)) node
  (let ((info (tn-record "sb-c::ir2-environment" 11)))
    (set-at! info 1 closure) (set-at! info 4 pc) info))
(defun gt-live ((s node) (tn node) (env node) (debug bool)) node
  (let ((info (at env 5)) (slot (if debug 7 6)))
    (if (not (and (ir-kind? info "sb-c::ir2-environment") (tn-valid? tn) (= (ci-kw (at tn 2)) "normal")))
      (ci-type-error s "environment-live TN")
      (progn (set-at! tn 2 (ci-keyword s (if debug "debug-environment" "environment")))
             (set-at! tn 19 env) (set-at! info slot (dl-pair tn (at info slot))) tn))))
(defun gt-lookup ((xs node) (key node)) node
  (let ((p (dl-box xs)))
    (while (and (ci-more p) (not (same-node? (ci-car (ci-car (at p 0))) key))) (ci-next p))
    (ci-cdr (ci-car (at p 0)))))
(defun gt-capture ((s node) (x node) (fps node) (allocate (fn (node) node))) node
  (cond ((not (ir-kind? x "sb-c::lambda-var")) (funcall allocate (node "t")))
        ((not (gt-indirect? x)) (funcall allocate (at x 4)))
        ((gt-explicit? x) (funcall allocate (node "t")))
        ((not (ir-kind? (at x 9) "sb-c::clambda")) (ci-type-error s "lambda variable home"))
        (else
          (let* ((env (at (at x 9) 28)) (prior (gt-lookup (at fps 0) env)))
            (if (tn-valid? prior) prior
              (let ((tn (funcall allocate (node "t"))))
                (set-at! fps 0 (dl-pair (dl-pair env tn) (at fps 0))) tn))))))
(defun gt-assign ((s node) (fun node) (fp node) (pc node) (allocate (fn (node) node))) node
  (let ((env (at fun 28)) (fps (dl-box (ci-nil))) (items (node "args")))
    (if (not (ir-kind? env "sb-c::environment")) (ci-type-error s "lambda environment")
      (let ((p (dl-box (at env 2))))
        (while (and (ci-more p) (ci-budget s))
          (let ((x (ci-pop p))) (push! items (dl-pair x (gt-capture s x fps allocate)))))
        (when (ci-ok s)
          (let ((info (gt-env (dl-suffix items 0) pc)))
            (set-at! env 5 info) (set-at! info 2 fp) (set-at! info 3 pc)
            (set-at! info 6 (ci-two pc fp))))
        (node "values")))))
(defun gt-find ((s node) (thing node) (env node)) node
  (let* ((info (at env 5)) (captured (if (ir-kind? info "sb-c::ir2-environment")
                                      (gt-lookup (at info 1) thing) (ci-nil))))
    (cond ((tn-valid? captured) captured)
          ((and (ir-kind? thing "sb-c::lambda-var") (ir-kind? (at thing 9) "sb-c::clambda")
                (same-node? env (at (at thing 9) 28)) (tn-valid? (at thing 7))) (at thing 7))
          ((and (ir-kind? thing "sb-c::nlx-info") (ir-kind? (at thing 5) "sb-c::ir2-nlx-info"))
           (at (at thing 5) 1))
          ((and (ir-kind? thing "sb-c::clambda") (ir-kind? (at thing 7) "sb-c::entry-info"))
           (at (at thing 7) 1))
          (else (ci-error s "error" "missing IR2 environment location")))))
(defun gt-nlx ((home node) (sp node) (label node) (block node)) node
  (let ((v (tn-record "sb-c::ir2-nlx-info" 4)))
    (set-at! v 1 home) (set-at! v 2 sp) (set-at! v 3 label) (set-at! v 4 block) v))
