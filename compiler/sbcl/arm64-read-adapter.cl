; Late compatibility forms go here in the private build tree. The
; earlier adapter has already initialized the host in the parent.
(in-package "COMMON-LISP-USER")
(format t "~&XC-RESUME ~D~%" (get-internal-real-time))
; Retain the translator registered in INFO and compile its selected
; helpers in the same scope. See src/compiler/{macros,ir1-translators,
; ir1tran}.lisp. Applied after the earlier host adapter has run.
; SBCL 2.6.11, CMUCL, Carnegie Mellon University. See COPYING and CREDITS.
(in-package "COMMON-LISP-USER")
(defun lispect-inline-translator (op name helpers)
  (let* ((fn (symbol-function name))
         (source (function-lambda-expression fn))
         (bindings (mapcar #'lispect-inline-helper helpers)))
    (assert (and (eq fn (sb-int:info :function :ir1-convert op)) (eq (car source) 'lambda)))
    (lispect-compile-host-function name
      `(lambda ,(second source) (macrolet ,bindings ,@(cddr source))))
    (setf (sb-int:info :function :ir1-convert op) (symbol-function name))))
(in-package "SB-C")
(dolist (row '((tagbody ir1-convert-tagbody ir1-convert-progn-body)
               (progn ir1-convert-progn ir1-convert-progn-body)
               (block ir1-convert-block ir1-convert-progn-body)
               (setq ir1-convert-setq ir1-convert-progn-body setq-var)
               (function ir1-convert-function find-or-convert-fun-leaf)))
  (cl-user::lispect-inline-translator (first row) (second row) (cddr row)))
(cl-user::lispect-inline-edges 'ir1-convert-var '(reference-leaf))
; Lower the compiler's branch forms with the original SB-XC macros
; from src/code/macros.lisp. Keep tests and clause keys intact. Bind
; the form once in the defining package, including inline helper bodies.
(in-package "COMMON-LISP-USER")
(defun lispect-case-arguments (args)
  (if (consp args)
      (cons (lispect-cold-cases (car args))
            (lispect-case-arguments (cdr args))) args))
(defun lispect-cold-cases (form)
  (cond ((atom form) form)
        ((member (first form) '(quote quasiquote sb-int::quasiquote)) form)
        ((member (first form) '(case typecase ecase etypecase))
         (let* ((test (lispect-cold-cases (second form)))
                (clauses (mapcar (lambda (clause)
                                   (cons (car clause) (lispect-case-arguments (cdr clause))))
                                 (cddr form)))
                (expand (sb-int:info :function :macro-function (first form))))
           (assert expand)
           (funcall expand (list* (first form) test clauses) nil)))
        (t (lispect-case-arguments form))))
(defun lispect-host-cases (name)
  (let* ((source (function-lambda-expression (symbol-function name)))
         (*package* (symbol-package name)))
    (assert (eq (first source) 'lambda))
    (compile name (lispect-cold-cases source))))
(let ((old (symbol-function 'lispect-inline-expansion)))
  (setf (symbol-function 'lispect-inline-expansion)
        (lambda (name params body args)
          (funcall old name params (lispect-case-arguments body) args))))
(in-package "SB-C")
(dolist (name '(ir1-convert ir1-convert-lambdalike ir1-convert-hairy-args ir1-convert-lambda-body ir1-convert-srctran))
  (cl-user::lispect-host-cases name))
; The host compiler needs dotted optional patterns while analysing
; multiple values. Use the actual cross-macro from src/code/macros.lisp.
; It delegates to EXPAND-DS-BIND from src/compiler/parse-lambda-list.lisp.
(in-package "COMMON-LISP-USER")
(defun lispect-optional-tail-p (pattern)
  (let ((optional nil))
    (loop while (consp pattern) do
      (when (eq (pop pattern) '&optional) (setq optional t)))
    (and optional pattern (symbolp pattern))))
(defun lispect-host-destructure (expr)
  (cond ((atom expr) expr)
        ((eq (car expr) 'quote) expr)
        ((and (eq (car expr) 'destructuring-bind)
              (consp (cdr expr)) (lispect-optional-tail-p (second expr)))
         (funcall (sb-int:info :function :macro-function 'destructuring-bind) expr nil))
        (t (cons (lispect-host-destructure (car expr))
                 (lispect-host-destructure (cdr expr))))))
(defun lispect-refresh-ds (name)
  (let ((*package* (symbol-package name)))
    (lispect-compile-host-function name (lispect-host-destructure (lispect-function-source name)))))
(dolist (name '(sb-c::parse-key-arg-spec sb-c::map-callable-arguments sb-c::ltn-analyze-mv-bind))
  (lispect-refresh-ds name))
; The early compiler already has a translated COPY-LIST-TO internally.
; XC emits SB-IMPL:COPY-LIST-TO for APPEND and needs the callable name.
; Use the original definition and LOOP-STANDARD-EXPANSION for clauses
; from type.lisp PARTITION-LIST and combination-match.lisp. The latter
; has already had the earlier AND transformation applied.
(in-package "COMMON-LISP-USER")
(sb-cold::in-host-compilation-mode (lambda () (load "obj/lispect/copy-list-to.lisp")))
(in-package "COMMON-LISP-USER")
(defun lispect-separate-collectors (expr)
  (cond ((atom expr) expr)
        ((eq (car expr) 'quote) expr)
        ((and (eq (car expr) 'loop)
              (member 'into (cdr expr) :test #'string= :key (lambda (x) (if (symbolp x) x "")))
              (member 'else (cdr expr) :test #'string= :key (lambda (x) (if (symbolp x) x ""))))
         (sb-loop::loop-standard-expansion (cdr expr) nil sb-loop::*loop-ansi-universe*))
        (t (cons (lispect-separate-collectors (car expr))
                 (lispect-separate-collectors (cdr expr))))))
(let ((name 'sb-kernel::partition-list))
  (lispect-compile-host-function name (lispect-separate-collectors (lispect-function-source name))))
(let* ((name 'sb-c::combination-match-transform)
       (fn (symbol-function name))
       (source (function-lambda-expression fn)))
  (assert (eq (car source) 'lambda))
  (let ((*package* (symbol-package name)))
    (compile name (lispect-separate-collectors source))))
; The aux-binding path in ir1tran-lambda.lisp re-enters the lambda
; converter once for each argument. Inline a single turn of that cycle
; after installing the cross-compiler CASE macro expansions.
(in-package "COMMON-LISP-USER")
(load "obj/lispect/arm64-keyword-cycle.cl")
(lispect-inline-keyword-cycle 'sb-c::ir1-convert-lambda-body)
