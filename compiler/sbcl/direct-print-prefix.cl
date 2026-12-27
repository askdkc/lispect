; Bootstrap bindings for the printer functions selected from SBCL.
; Only the diagnostic identity suffix uses this host-side ID. It is
; never passed to a SAP operation or used as a target address.
(defpackage "LISPECT-XC-PRINT" (:use "COMMON-LISP") (:shadow "APROPOS" "APROPOS-LIST"))
(in-package "LISPECT-XC-PRINT")
; SBCL adds EXTERNAL-ONLY. Keep the extended entry points in the
; implementation package and export only the ANSI lambda lists in CL.
(defun cl:apropos (string &optional package)
  (apropos string package))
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
