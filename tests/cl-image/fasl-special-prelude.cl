(defpackage "SB-VM" (:use "CL"))
(defpackage "TEST-SPECIAL" (:use "CL"))
(in-package "TEST-SPECIAL")
(defun observe-special () (symbol-value 'sb-vm::*adjustable-vectors*))
