; The checkpoint retains the original function forms from SBCL 2.6.11.
; Compile the listed host call sites together under their SB-C package.
; Helpers are fixed arity except the final literal :VALUE-SOURCE-FORMS.
; Reject other call shapes. Re-entry into the same helper remains a real
; function call. No target forms or upstream definitions on disk change.
; Sources: src/compiler/{main,ir1tran,ir1tran-lambda,ir1-translators}.lisp
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(in-package "COMMON-LISP-USER")
; COMPILE of a generated named block can report NIL for the lambda
; name. Accept only the exact DEFUN block emitted below in that case.
(defun lispect-function-source (name)
  (multiple-value-bind (form closed actual)
      (function-lambda-expression (symbol-function name))
    (declare (ignore closed))
    (let ((body (cddr form)))
      (loop while (and (consp (first body)) (eq (caar body) 'declare)) do (pop body))
      (assert (and (eq (car form) 'lambda)
                   (or (eq actual name)
                       (and (null actual) (consp (first body))
                            (eq (caar body) 'block) (eq (second (first body)) name))))))
    form))
(defun lispect-compile-host-function (name source)
  ;; COMPILE receives a LAMBDA. Preserve the named block originally
  ;; supplied by DEFUN and keep declarations in the parameter scope.
  (let ((body (cddr source)) (declarations nil))
    (when (and (cdr body) (stringp (car body))) (pop body))
    (loop while (and (consp (car body)) (eq (caar body) 'declare))
          do (push (pop body) declarations))
    (let ((*package* (symbol-package name)))
      (compile name `(lambda ,(second source) ,@(nreverse declarations)
                       (block ,name ,@body))))))
(defun lispect-inline-expansion (name params body args)
  (let ((keys (position '&key params)))
    (when keys
      (assert (equal (nthcdr keys params) '(&key sb-c::value-source-forms)))
      (assert (and (= (length args) (+ 2 keys)) (eq (nth keys args) :value-source-forms)))
      (setf params (remove '&key params)
            args (append (subseq args 0 keys) (nthcdr (1+ keys) args))))
    (assert (= (length params) (length args)))
    `(let ,(mapcar #'list params args)
       (block ,name
         (macrolet ((,name (&rest nested) (list* 'funcall '(function ,name) nested)))
           (locally ,@body))))))
(defun lispect-inline-helper (name)
  (let* ((source (lispect-function-source name))
         (params (second source)) (body (cddr source)))
    (assert (every (lambda (p) (and (symbolp p) (or (eq p '&key) (not (member p lambda-list-keywords))))) params))
    (when (stringp (car body)) (pop body))
    `(,name (&rest args) (lispect-inline-expansion ',name ',params ',body args))))
(defun lispect-inline-edges (name helpers)
  (let* ((source (lispect-function-source name))
         (macros (mapcar #'lispect-inline-helper helpers))
         (body (cddr source)) (decls nil))
    (when (stringp (car body)) (pop body))
    (loop while (and (consp (car body)) (eq 'declare (caar body))) do (push (pop body) decls))
    (lispect-compile-host-function name
      `(lambda ,(second source) ,@(nreverse decls) (macrolet ,macros ,@body)))))
(lispect-inline-edges 'sb-c::ir1-convert
  '(sb-c::ir1-convert-functoid sb-c::ir1-convert-common-functoid sb-c::ir1-convert-global-functoid))
(lispect-inline-edges 'sb-c::ir1-convert-lambda-body
  '(sb-c::ir1-convert-special-bindings sb-c::ir1-convert-aux-bindings sb-c::ir1-convert-progn-body))
(lispect-inline-edges 'sb-c::ir1-convert-aux-bindings '(sb-c::ir1-convert-progn-body))
(lispect-inline-edges 'sb-c::process-toplevel-form '(sb-c::process-toplevel-progn))
(lispect-inline-edges 'sb-c::ir1-convert-srctran
  '(sb-c::ir1-convert-maybe-predicate sb-c::ir1-convert-combination-checking-type sb-c::ir1-convert-combination))
(lispect-inline-edges 'sb-c::ir1-translate-locally '(sb-c::ir1-convert-progn-body))
; The definitions below use the original WITH-CACHE metadata restored
; from src/code/type.lisp before expanding these type checks.
(lispect-inline-edges 'sb-c::assert-lvar-type '(sb-c::type-asserted-p))
(lispect-inline-edges 'sb-kernel::values-subtypep
    '(sb-kernel::values-types-equal-or-intersect sb-kernel::values-type-intersection))
(lispect-inline-edges 'sb-kernel::type-intersection2 '(sb-kernel::%type-intersection2))
(lispect-inline-edges 'sb-kernel::%type-union '(sb-kernel::simplify-unions))
(lispect-inline-edges 'sb-kernel::%type-intersection '(sb-kernel::simplify-intersections))
