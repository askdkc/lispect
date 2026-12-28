(load "loader.lisp")
(load "src/cold/shared.lisp")
(in-package "SB-COLD")
(setf *host-obj-prefix* "obj/from-host/" *target-obj-prefix* "obj/from-xc/")
(load "src/cold/set-up-cold-packages.lisp")
(load "src/cold/defun-load-or-cload-xcompiler.lisp")
(with-math-journal
 (dolist (entry (subseq (remove-if (lambda (row) (member :not-host (cdr row))) (get-stems-and-flags 1)) 0 18))
   (host-load-stem (car entry) (cdr entry))))
(format t "~&CHECK ~D~%" (length (get-stems-and-flags 1)))
t
