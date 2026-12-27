; SBCL src/compiler/{node,ir1util}.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
(defun fn-install ((s node)) unit
  (ir-class s "lexenv" "lexenv-" "sb-c::abstract-lexenv"
    "funs vars blocks tags type-restrictions lambda cleanup handled-conditions disabled-package-locks
     %policy user-data parent var-cache flushable" " ")
  (ir-class s "functional" "functional-" "sb-c::leaf"
    "%debug-name kind entry-fun inline-expansion lexenv arg-documentation documentation enclose plist xref" " ")
  (ir-class s "clambda" "lambda-" "sb-c::functional"
    "vars optional-dispatch bind return home lets entries dynamic-extents calls-or-closes tail-set environment call-lexenv" " ")
  (ir-class s "optional-dispatch" "optional-dispatch-" "sb-c::functional"
    "arglist source-path min-args max-args entry-points more-entry main-entry" " ")
  (vp-record s "cleanup" "cleanup-" "kind mess-up nlx-info block" " ")
  (vp-record s "environment" "environment-" "lambda closure nlx-info escapes-elsewhere-p info" " ")
  (pe-functions s "sb-kernel" "ir1-fun" "make-null-lexenv coerce-to-lexenv")
  (xm-private s "sb-c" "ir1-fun" "make-null-lexenv coerce-to-lexenv make-almost-null-lexenv
    make-package-lock-lexenv internal-make-lexenv null-lexenv-p lexenv-policy lexenv-p
    make-functional make-clambda make-cleanup make-environment functional-p lambda-p
    node-home-lambda node-environment node-enclosing-cleanup block-start-cleanup block-end-cleanup
    lambda-block lambda-component entry-point-reached-p"))
(defun fn-new ((s node) (op str) (args node) (n i64) (x node) (y node)) node
  (cond ((or (and (= op "make-null-lexenv") (= n 0)) (and (= op "internal-make-lexenv") (= n 13))
             (and (= op "make-package-lock-lexenv") (= n 2))
             (and (= op "make-almost-null-lexenv") (or (= n 5) (= n 6))))
         (fn-lexenv op args (ir-special s "sb-c::*handled-conditions*") (ir-special s "sb-c::*disabled-package-locks*")))
        ((and (= op "make-environment") (= n 1) (ir-kind? x "sb-c::clambda"))
         (let ((v (tn-record "sb-c::environment" 5))) (set-at! v 1 x) v))
        ((and (= op "make-cleanup") (or (= n 1) (= n 2)))
         (let ((v (tn-record "sb-c::cleanup" 4))) (set-at! v 1 x) (set-at! v 2 y) v))
        ((or (= op "make-functional") (= op "make-clambda"))
         (let ((lambda0 (= op "make-clambda")))
           (if (sp-valid s args op 0 -1 (if lambda0 "vars kind bind home %debug-name %source-name lexenv allow-instrumenting"
                                           "kind info %source-name %debug-name lexenv"))
             (fn-functional args lambda0 (ci-intern (ci-package s "sb-c") ".anonymous.")
                            (ir-special s "sb-c::*lexenv*") (ci-cl-symbol s "function")
                            (ir-special s "sb-c::*allow-instrumenting*"))
             (ci-nil))))
        (else (ci-bad s op))))
(defun fn-call ((s node) (op str) (args node) (n i64) (x node) (y node)) node
  (cond ((or (begins op "make-") (= op "internal-make-lexenv")) (fn-new s op args n x y))
        ((/= n 1) (ci-bad s op))
        ((= op "lambda-p") (dl-bool (ir-kind? x "sb-c::clambda")))
        ((= op "functional-p") (dl-bool (cf-structure-instance? s x "sb-c::functional")))
        ((= op "lexenv-p") (dl-bool (ir-kind? x "sb-kernel::lexenv")))
        ((= op "coerce-to-lexenv")
         (cond ((ir-kind? x "sb-kernel::lexenv") x)
               ((ci-null x) (fn-new s "make-null-lexenv" (node "args") 0 x y))
               (else (ci-type-error s op))))
        ((and (= op "null-lexenv-p") (ir-kind? x "sb-kernel::lexenv")) (dl-bool (ci-null (at x 10))))
        ((and (= op "lexenv-policy") (ir-kind? x "sb-kernel::lexenv"))
         (if (ci-null (at x 10)) (ci-var s "sb-c::*policy*") (at x 10)))
        ((and (= op "entry-point-reached-p") (ir-block? x)) (dl-bool (fn-entry? s x)))
        ((and (= op "block-start-cleanup") (ir-block? x) (ir-ctran? (at x 4)) (not (ci-null (at (at x 4) 2))))
         (fn-enclosing s (at (at x 4) 2)))
        ((and (= op "block-end-cleanup") (ir-block? x) (not (ci-null (at x 5)))) (fn-enclosing s (at x 5)))
        ((and (ci-has " lambda-block lambda-component " op) (ir-kind? x "sb-c::clambda")
              (ir-kind? (at x 20) "sb-kernel::bind"))
         (let ((b (ir-node-block (at x 20))))
           (if (and (= op "lambda-component") (ir-block? b)) (at b 15) b)))
        ((not (cf-structure-instance? s x "sb-c::node")) (ci-type-error s op))
        ((= op "node-home-lambda") (fn-home s x))
        ((= op "node-enclosing-cleanup") (fn-enclosing s x))
        ((= op "node-environment") (let ((f (fn-home s x))) (if (ir-kind? f "sb-c::clambda") (at f 28) (ci-nil))))
        (else (ci-bad s op))))
