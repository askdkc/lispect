; Adapt SBCL early-constantp.lisp's optional argument supplied-p to
; the CL image. Even an explicit NIL environment requests expansion.
(defun kc-install ((s node)) unit
  (sd-describe s (ci-intern (ci-package s "sb-c") "abstract-lexenv") "" (missing) (node "fields") (missing))
  (ci-export-name (ci-package s "sb-int") "constant-form-value")
  (cf-register s "constant-form"
    "constantp sb-int::constant-form-value sb-c::%constantp sb-c::%constant-form-value"))
(defun kc-expand ((s node) (env node) (x node)) node
  (if (or (= (tag x) "sym") (ci-pair x)) (dl-primary (mx-expand s env x false true)) x))
(defun kc-invoke ((s node) (env node) (op str) (args node)) node
  (if (or (found (ci-local (at env 0) (cat "f:" op))) (found (ci-get (at s 1) op)))
    (missing)
    (cf-call s (at env 0) op args)))
; CTYPEP must not run an arbitrary SATISFIES predicate or user DEFTYPE.
(defun kc-safe-type? ((s node) (ty node)) bool
  (if (ci-pair ty)
    (and (ci-has " integer rational real float single-float double-float signed-byte unsigned-byte mod complex " (ci-key (ci-car ty)))
         (not (found (cf-defined-type-expander s ty))))
    (and (dl-kind ty "symbolp") (not (found (cf-defined-type-expander s ty))))))
(defun kc-ctype? ((s node) (x node) (ty node)) bool
  (and (kc-safe-type? s ty) (cf-type-basic s x ty)))
(defun kc-call ((s node) (op str) (args node) (x node) (y node)) node
  (let* ((n (size args)) (internal (begins op "sb-c::%"))
         (query (or (= op "constantp") (= op "sb-c::%constantp"))))
    (cond ((if internal (/= n 3) (or (< n 1) (> n 2))) (ci-bad s op))
          ((not (or (ci-null y) (= (tag y) "environment"))) (ci-type-error s "constant form environment"))
          (else
            (let* ((expand (if internal (dl-truth (at args 2)) (= n 2)))
                   (lex (if (ci-null y) (missing) (at y 0)))
                   (ctx (two (if expand "expand" "probe") lex (missing)))
                   (modes (cn-modes s)) (v (kc-probe s ctx x 0)))
              (cn-set-modes s modes)
              (cond ((and query (= (tag (at s 5)) "error") (/= (get (at s 5) 0) "unsupported"))
                     (ci-take s) (ci-nil))
                    ((not (ci-ok s)) (ci-nil))
                    (query (dl-bool (found v))) ((found v) v)
                    (else (ci-error s "error" "nonconstant form"))))))))
