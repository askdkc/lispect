; Compatibility for the old checkpoint's deferred SETF sites.
; src/compiler/node.lisp DEFATTR uses SYMBOLICATE in the SB-C package.
; Get both operations from the actual !DEF-BOOLEAN-ATTRIBUTE expander
; (src/compiler/macros.lisp). Its first argument is a structure slot.
; A generated function pair keeps the place single-evaluation even on
; hosts that fully macroexpand the read form before checking its writer.
; SBCL 2.6.11. CMUCL, Carnegie Mellon University. See COPYING and CREDITS.
(in-package "COMMON-LISP-USER")
(defun lispect-host-place (name)
  (let* ((reader (gensym "ACCESS"))
         (object (gensym "OBJECT"))
         (place (let ((*package* (symbol-package name)))
                  (macroexpand-1 (list name object)))))
    (multiple-value-bind (temps forms stores writer getter)
        (get-setf-expansion place)
      (assert (and (consp stores) (null (cdr stores))))
      (let ((bindings (mapcar #'list temps forms)))
        (setf (fdefinition reader)
              (compile nil `(lambda (,object) (let* ,bindings ,getter))))
        (setf (fdefinition (list 'setf reader))
              (compile nil `(lambda (,(first stores) ,object)
                              (let* ,bindings ,writer)))))
      (setf (macro-function name)
            (lambda (form env)
              (declare (ignore env))
              (unless (= (length form) 2) (error "Bad place ~S" form))
              (list reader (second form)))))))
(dolist (name '(sb-c::block-reoptimize sb-c::block-flush-p
                sb-c::block-type-check sb-c::block-delete-p))
  (lispect-host-place name))
