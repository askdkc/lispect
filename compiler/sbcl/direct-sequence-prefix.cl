; src/code/seq.lisp MAKE-SEQUENCE applies TYPEXPAND to named types.
; Use the original type body and src/code/cross-misc.lisp's target
; array element upgrade. Existing CL storage handles the resulting type.
; SBCL 2.6.11. CMUCL, Carnegie Mellon University. See COPYING and CREDITS.
(in-package "COMMON-LISP-USER")
(defvar *lispect-sequence-expanders* (make-hash-table :test #'eq))
(defmacro lispect-sequence-type (name args &body body)
  (assert (null args))
  `(setf (gethash ',name *lispect-sequence-expanders*) (lambda () ,@body)))
(defun lispect-sequence-type-specifier (type)
  (let ((fn (gethash type *lispect-sequence-expanders*)))
    (if fn
        (let ((spec (funcall fn)))
          (assert (member (car spec) '(array simple-array vector)))
          (list* (car spec)
                 (sb-kernel::upgraded-array-element-type (second spec))
                 (cddr spec)))
        type)))
(let ((make #'make-sequence))
  (setf (symbol-function 'make-sequence)
        (lambda (type n &rest options)
          (apply make (lispect-sequence-type-specifier type) n options))))
