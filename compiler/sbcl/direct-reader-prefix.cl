; Lispect stream adapter for the unmodified SHARP-VERTICAL-BAR body.
; Bootstrap input streams are CL streams. Only an instantiated SBCL
; ANSI-STREAM can use its native fast-read buffer protocol.
(defpackage "LISPECT-XC-READERS" (:use "COMMON-LISP"))
(in-package "LISPECT-XC-READERS")
(defun ansi-stream-p (object)
  (let ((class (find-class 'sb-kernel::ansi-stream nil)))
    (and class (typep object class))))
