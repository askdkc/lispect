(defstruct ucd misc decomp)
(defparameter *ucd-entries* (make-hash-table))
(defparameter *misc-hash* (make-hash-table :test #'equal))
(defparameter *misc-table* (make-array 3000 :fill-pointer 0))
(defparameter *general-categories* (make-hash-table :test #'equal))
(defparameter *bidi-classes* (make-hash-table :test #'equal))
(defparameter *east-asian-width-table* (make-hash-table))
(defparameter *line-break-class-table* (make-hash-table))
(defparameter *age-table* (make-hash-table))
(setf (gethash "Cn" *general-categories*) 29
      (gethash "AL" *bidi-classes*) 1 (gethash "R" *bidi-classes*) 2
      (gethash "ET" *bidi-classes*) 3 (gethash "BN" *bidi-classes*) 4
      (gethash "L" *bidi-classes*) 0
      (gethash 47 *east-asian-width-table*) 2 (gethash #x600 *age-table*) 10
      (gethash 87 *line-break-class-table*) 9)
(defvar *decomp-element-type* t)
(defparameter *decompositions* (make-array 16 :element-type *decomp-element-type* :fill-pointer 0 :adjustable t))
(defun hash-misc (gc-index bidi-index ccc digit decomposition-info flags
                  script line-break age)
  (let* ((list (list gc-index bidi-index ccc digit decomposition-info flags
                     script line-break age))
         (index (gethash list *misc-hash*)))
    (or index
        (progn
          (setf (gethash list *misc-hash*)
                (fill-pointer *misc-table*))
          (when (eql nil (vector-push list *misc-table*))
            (error "Misc table too small."))
          (gethash list *misc-hash*)))))

(defun ordered-ranges-member (item vector)
  (labels ((recurse (start end)
             (when (< start end)
               (let* ((i (+ start (truncate (- end start) 2)))
                      (index (* 2 i))
                      (elt1 (svref vector index))
                      (elt2 (svref vector (1+ index))))
                 (cond ((< item elt1)
                        (recurse start i))
                       ((> item elt2)
                        (recurse (+ 1 i) end))
                       (t
                        item))))))
    (recurse 0 (/ (length vector) 2))))

(defun unallocated-bidi-class (code-point)
  ;; See tests/data/DerivedBidiClass.txt for more information
  (flet ((in (vector class)
           (when (ordered-ranges-member code-point vector)
             (gethash class *bidi-classes*))))
    (cond
      ((in #(#x0600 #x07BF
             #x0860 #x08FF
             #xFB50 #xFDCF
             #xFDF0 #xFDFF
             #xFE70 #xFEFF
             #x10D00 #x10D3F
             #x10EC0 #x10EFF
             #x10F30 #x10F6F
             #x1EC70 #x1ECBF
             #x1ED00 #x1ED4F
             #x1EE00 #x1EEFF)
           "AL"))
      ((in #(#x0590 #x05FF
             #x07C0 #x085F
             #xFB1D #xFB4F
             #x10800 #x10CFF
             #x10D40 #x10EBF
             #x10F00 #x10F2F
             #x10F70 #x10FFF
             #x1E800 #x1EC6F
             #x1ECC0 #x1ECFF
             #x1ED50 #x1EDFF
             #x1EF00 #x1EFFF)
           "R"))
      ((in #(#x20A0 #x20CF) "ET"))
      ;; BN is non-characters and default-ignorable.
      ;; Default-ignorable will be dealt with elsewhere
      ((in #(#xFDD0 #xFDEF #xFFFE #xFFFF #x1FFFE #x1FFFF #x2FFFE #x2FFFF
             #x3FFFE #x3FFFF #x4FFFE #x4FFFF #x5FFFE #x5FFFF #x6FFFE #x6FFFF
             #x7FFFE #x7FFFF #x8FFFE #x8FFFF #x9FFFE #x9FFFF #xAFFFE #xAFFFF
             #xBFFFE #xBFFFF #xCFFFE #xCFFFF #xDFFFE #xDFFFF #xEFFFE #xEFFFF
             #xFFFFE #xFFFFF #x10FFFE #x10FFFF)
            "BN"))
      ((in #(#x0 #x10FFFF) "L"))
      (t (error "Somehow we've gone too far in unallocated bidi determination")))))

(defun fixup-ages ()
  (let ((age-data (sort
                   (loop for code-point being the hash-keys in *age-table*
                           using (hash-value true-age)
                         collect (cons code-point true-age))
                   #'< :key #'car)))
    (loop for (code-point . true-age) in age-data
       for misc-index = (ucd-misc (gethash code-point *ucd-entries*))
       for (gc bidi ccc digit decomp flags script lb age) = (aref *misc-table* misc-index)
       unless (= age true-age) do
         (let* ((new-misc (hash-misc gc bidi ccc digit decomp flags script lb true-age))
                (new-ucd (make-ucd
                          :misc new-misc
                          :decomp (ucd-decomp (gethash code-point *ucd-entries*)))))
           (setf (gethash code-point *ucd-entries*) new-ucd)))))


(let ((*ucd-entries* (make-hash-table)) (*age-table* (make-hash-table))
      (*misc-hash* (make-hash-table :test #'equal))
      (*misc-table* (make-array 3000 :fill-pointer 0))
      (entries (make-hash-table)) (ages (make-hash-table))
      (hash (make-hash-table :test #'equal)) (table (make-array 3000 :fill-pointer 0)))
  (hash-misc 0 0 0 128 0 0 0 0 1)
  (let ((*misc-hash* hash) (*misc-table* table)) (hash-misc 0 0 0 128 0 0 0 0 1))
  (dotimes (i 521)
    (let* ((k (* 2047 (mod (* i 103) 521))) (age (+ 1 (mod i 17))))
      (setf (gethash k *ucd-entries*) (make-ucd :misc 0 :decomp (list k))
            (gethash k entries) (make-ucd :misc 0 :decomp (list k))
            (gethash k *age-table*) age (gethash k ages) age)))
  (setf (gethash 1114111 *age-table*) 6 (gethash 1114111 ages) 6)
  (remhash 1114111 *age-table*) (remhash 1114111 ages)
  (fixup-ages)
  (lispect:ucd-fixup-ages entries hash table ages)
  (assert (= (fill-pointer table) (fill-pointer *misc-table*)))
  (dotimes (i (fill-pointer table)) (assert (equal (aref table i) (aref *misc-table* i))))
  (dotimes (i 521)
    (let ((k (* i 2047)))
      (assert (= (ucd-misc (gethash k entries)) (ucd-misc (gethash k *ucd-entries*))))
      (assert (equal (ucd-decomp (gethash k entries)) (ucd-decomp (gethash k *ucd-entries*)))))))
t
