; Run at the ready host prompt after installing the compiler adapters.
; Source data comes from src/code/cl-specials.lisp in the configured tree.
(in-package "SB-COLD")
(let* ((*readtable* *xc-readtable*)
       (sb-xc:*features* (cons :sb-xc sb-xc:*features*))
       (*package* (find-package "COMMON-LISP")))
  (with-open-file (s "src/code/cl-specials.lisp")
    (read s)
    (let* ((form (read s))
           (decl (find 'declaim (cdr form) :key #'car))
           (vars (cdr (second decl))))
      (assert (= (length vars) 52))
      (sb-c::maybe-emit-make-load-forms vars))))
(let ((cycle (loop for i below 1000 collect i)))
  (setf (cdr (last cycle)) cycle)
  (sb-c::maybe-emit-make-load-forms cycle))
t
