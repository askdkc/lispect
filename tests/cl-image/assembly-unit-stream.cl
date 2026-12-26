(defpackage "ASSEMBLY-UNIT-PROBE" (:use "CL"))
(in-package "ASSEMBLY-UNIT-PROBE")
; Exact definitions from pinned src/compiler/assem.lisp, separate package.
(defconstant assembly-unit-bits 8)
(deftype assembly-unit ()
  `(unsigned-byte ,assembly-unit-bits))
(let* ((file (pathname "object.assem-obj-tmp"))
       (stream (open file :direction :output :if-exists :supersede
                          :element-type 'assembly-unit)))
  (format t "ELEMENT-TYPE ~S~%" (stream-element-type stream))
  (write-sequence (make-array 4 :element-type '(unsigned-byte 8)
                                :initial-contents '(0 65 128 254)) stream)
  (write-byte 255 stream)
  (close stream)
  (with-open-file (in file :element-type 'assembly-unit)
    (assert (equal (loop for x = (read-byte in nil nil) while x collect x)
                   '(0 65 128 254 255)))))
t
