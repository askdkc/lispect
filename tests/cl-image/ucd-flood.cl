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

(defun complete-misc-table ()
  (loop for code-point from 0 to #x6FF do ; Flood-fill unallocated codepoints
       (unless (second (multiple-value-list (gethash code-point *ucd-entries*)))
         (let* ((unallocated-misc
                 ;; unallocated characters have a GC of "Cn", aren't digits
                 ;; (digit = 128), have a bidi that depends on their block, and
                 ;; don't decompose, combine, or have case. They have an East
                 ;; Asian Width (eaw) of "N" (0), and a script, line breaking
                 ;; class, and age of 0 ("Unknown"), unless some of those
                 ;; properties are otherwise assigned.
                 `(,(gethash "Cn" *general-categories*)
                    ,(unallocated-bidi-class code-point) 0 128 0
                    ,(gethash code-point *east-asian-width-table* 0)
                    0 ,(gethash code-point *line-break-class-table* 0)
                    ,(gethash code-point *age-table* 0)))
                (unallocated-index (apply #'hash-misc unallocated-misc))
                (unallocated-ucd (make-ucd :misc unallocated-index)))
           (setf (gethash code-point *ucd-entries*) unallocated-ucd)))))


(let ((port-hash (make-hash-table :test #'equal)) (port-table (make-array 3000 :fill-pointer 0)))
  (dotimes (i 400)
    (let ((fields (list (mod i 7) (mod i 9) 0 128 0 (mod i 3) 0 (mod i 5) 0)))
      (assert (= (apply #'hash-misc fields) (apply #'lispect:ucd-hash-misc port-hash port-table fields)))))
  (assert (= (hash-table-count port-hash) (hash-table-count *misc-hash*)))
  (assert (= (fill-pointer port-table) (fill-pointer *misc-table*)))
  (dotimes (i (fill-pointer port-table))
    (assert (equal (aref port-table i) (aref *misc-table* i)))))
(let ((ranges '#(0 3 8 9 12 24 27 27 40 100)))
  (loop for i from -1 to 102 do
    (assert (eql (ordered-ranges-member i ranges) (lispect:ucd-range-member i ranges)))))
;; Fresh tables for flood comparison; ordinary source is used as oracle.
(setf *misc-hash* (make-hash-table :test #'equal) *misc-table* (make-array 3000 :fill-pointer 0))
(let ((entries (make-hash-table)) (hash (make-hash-table :test #'equal)) (table (make-array 3000 :fill-pointer 0)))
  (complete-misc-table)
  (lispect:ucd-fill-unallocated #x6ff entries hash table 29 *east-asian-width-table* *line-break-class-table* *age-table* *bidi-classes* #'make-ucd)
  (assert (= (hash-table-count entries) (hash-table-count *ucd-entries*) 1792))
  (assert (= (fill-pointer table) (fill-pointer *misc-table*)))
  (dotimes (i 1792)
    (assert (= (ucd-misc (gethash i entries)) (ucd-misc (gethash i *ucd-entries*)))))
  (dotimes (i (fill-pointer table)) (assert (equal (aref table i) (aref *misc-table* i)))))
t
