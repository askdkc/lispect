(unless (find-package "SB-VM") (make-package "SB-VM" :use nil))
(defpackage "TEST-SPECIAL" (:use "CL"))
(in-package "TEST-SPECIAL")
(defun observe-special () (symbol-value 'sb-vm::*adjustable-vectors*))
