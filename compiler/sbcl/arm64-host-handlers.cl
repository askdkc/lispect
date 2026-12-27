; On older checkpoint images, use SBCL's own HANDLER-CASE expansion
; for the saved definitions with :NO-ERROR. Restore all return values
; of CAREFUL-CALL before the first constant fold. No recovery is added
; to a failed compiler invocation. See src/code/error.lisp and COPYING.
(in-package "COMMON-LISP-USER")
(defun lispect-host-handler (form)
  (cond ((atom form) form)
        ((eq (car form) 'quote) form)
        ((and (eq (car form) 'handler-case) (assoc :no-error (cddr form)))
         (funcall (sb-int:info :function :macro-function 'handler-case) form nil))
        (t (cons (lispect-host-handler (car form))
                 (lispect-host-handler (cdr form))))))
(defun lispect-refresh-handler (name)
  (let* ((*package* (symbol-package name)) (body (lispect-function-source name)))
    (lispect-compile-host-function name (lispect-host-handler body))))
(dolist (name '(sb-c::careful-call sb-c::strip-lambda-list sb-c::reduce-constants sb-impl::show-interned-numbers))
  (when (fboundp name)
    (lispect-refresh-handler name)))
