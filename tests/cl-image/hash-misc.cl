
;; HASH-MISC is extracted directly from tools-for-build/ucd.lisp.
(defparameter *misc-table* (make-array 3000 :fill-pointer 0))
(defparameter *misc-hash* (make-hash-table :test #'equal))
(defun record-index (i)
  (hash-misc (mod i 16) 1 0 128 0 0 (floor i 16) 0 1))
(dotimes (i 256) (assert (= (record-index i) i)))
(dotimes (i 256) (assert (= (record-index i) i)))
(assert (equal '(0 1 0 128 0 0 0 0 1) (aref *misc-table* 0)))
(prin1 (list (hash-table-count *misc-hash*) (fill-pointer *misc-table*)))
(terpri)
;; A collision must still run EQUAL and removal must leave its neighbour.
(let* ((a (make-list 12 :initial-element 1)) (b (copy-list a))
       (h (make-hash-table :test #'equal)))
  (setf (car (last b)) 2)
  (setf (gethash a h) 1 (gethash b h) 2)
  (assert (= 1 (gethash (copy-list a) h)))
  (remhash (copy-list b) h)
  (assert (= 1 (hash-table-count h)))
  (assert (null (gethash b h))))
t
