; Bootstrap bindings for the printer functions selected from SBCL.
; Only the diagnostic identity suffix uses this host-side ID. It is
; never passed to a SAP operation or used as a target address.
(defpackage "LISPECT-XC-PRINT" (:use "COMMON-LISP"))
(in-package "LISPECT-XC-PRINT")
(defvar *printed-objects* (make-hash-table :test #'eq))
(defun get-lisp-obj-address (object)
  (or (gethash object *printed-objects*)
      (setf (gethash object *printed-objects*) (1+ (hash-table-count *printed-objects*)))))
(defun %output-integer-in-base (number base stream)
  (write number :stream stream :base base :radix nil :escape t))
(defun output-object (object stream)
  (write object :stream stream))
(defun pretty-stream-p (stream)
  (typep stream 'pretty-stream))
