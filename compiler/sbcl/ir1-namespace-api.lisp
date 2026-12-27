; SBCL 2.6.11 src/compiler/{early-c,ir1tran,main}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun in-install ((s node)) unit
  (vp-record s "ir1-namespace" "" "free-vars free-funs eql-constants similar-constants" " ")
  (let ((pkg (ci-package s "sb-c")))
    (each (read-all "*ir1-namespace* *allow-instrumenting* *compiler-error-context* *current-path*
       *current-component* *source-info* *source-plist* *source-namestring* *lexenv* *inline-expansions*")
      (lambda ((name node)) unit
        (ci-put (at s 12) (ci-key (ci-intern pkg (tag name))) (ci-yes)) (progn0)))
    (each (read-all "*compiler-trace-output* *handled-conditions* *disabled-package-locks*")
      (lambda ((name node)) unit (sv-special s (ci-intern pkg (tag name)) (ci-nil))))
    (sv-special s (ci-intern pkg "*stack-allocate-dynamic-extent*") (ci-yes))
    (let ((targets (read-all "ir1 ir2 vop symbolic-asm disassemble")))
      (sv-special s (ci-intern pkg "*compile-trace-targets*")
        (dl-suffix (fold (i 0 (size targets)) (xs (node "args"))
          (add xs (ci-keyword s (get targets i)))) 0))))
  (xm-private s "sb-c" "ir1-namespace" "make-ir1-namespace find-constant reference-constant
    clear-constant-info clear-ir1-info clear-ir1-namespace"))
(defun in-current ((s node)) node
  (let ((ns (ci-var s "sb-c::*ir1-namespace*")))
    (if (ir-kind? ns "sb-c::ir1-namespace") ns (ci-error s "unbound-variable" "*IR1-NAMESPACE*"))))
(defun in-find-constant ((s node) (value node)) node
  (let ((ns (in-current s)))
    (if (not (ci-ok s)) (ci-nil)
      (in-intern s ns value (lambda ((x node)) node
        (ir-constant x (cf-type-of s x) (ci-intern (ci-package s "sb-c") ".anonymous.")))))))
(defun in-reference ((s node) (start node) (next node) (v node) (value node)) node
  (let ((k (in-find-constant s value)))
    (if (not (ci-ok s)) (ci-nil)
      (let ((ref (ir-new s "make-ref" (one "args" k) 1 k (ci-nil) (ci-nil))))
        (if (ci-ok s) (ir-reference s start next v ref) (ci-nil))))))
(defun in-call ((s node) (op str) (args node) (n i64) (x node) (y node) (z node)) node
  (cond ((and (= op "make-ir1-namespace") (= n 0)) (in-create s))
        ((and (= op "find-constant") (= n 1)) (in-find-constant s x))
        ((and (= op "reference-constant") (or (= n 4) (= n 5)) (ir-ctran? x) (ir-ctran? y)
              (or (ci-null z) (ir-lvar? z)))
         (if (dl-truth (ci-arg args 4)) (ci-unsupported s "IR1 MAKE-LOAD-FORM")
           (in-reference s x y z (at args 3))))
        ((and (= op "clear-ir1-namespace") (= n 0))
         (let ((ns (ci-var s "sb-c::*ir1-namespace*")))
           (if (ir-kind? ns "sb-c::ir1-namespace") (in-reset ns) (ci-nil))))
        ((or (and (= op "clear-ir1-info") (= n 1) (ir-component? x))
             (and (= op "clear-constant-info") (= n 0)))
         (let ((ns (in-current s))) (if (ci-ok s) (in-clear s ns x) (ci-nil))))
        (else (ci-bad s op))))
