
;; State declarations from tools-for-build/ucd.lisp with small storage.
(defstruct ucd misc decomp)
(defparameter *misc-table* (make-array 32 :fill-pointer 0))
(defparameter *misc-hash* (make-hash-table :test #'equal))
(defparameter *ucd-entries* (make-hash-table))
(defparameter *decompositions*
  (make-array 2 :element-type '(unsigned-byte 24) :fill-pointer 0 :adjustable t))
