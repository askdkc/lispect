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

(defun expand-decomposition (decomposition)
  (loop for cp in decomposition
        for ucd = (gethash cp *ucd-entries*)
        for length = (elt (aref *misc-table* (ucd-misc ucd)) 4)
        if (and (not (logbitp 7 length))
                (plusp length))
        append (expand-decomposition (ucd-decomp ucd))
        else
        collect cp))

;;; Recursively expand canonical decompositions
(defun fixup-decompositions ()
  (loop for did-something = nil
        do
        (loop for ucd being each hash-value of *ucd-entries*
              when (and (ucd-decomp ucd)
                        (not (logbitp 7 (elt (aref *misc-table* (ucd-misc ucd)) 4))))
              do
              (let ((expanded (expand-decomposition (ucd-decomp ucd))))
                (unless (equal expanded (ucd-decomp ucd))
                  (setf (ucd-decomp ucd) expanded
                        did-something t))))
        while did-something)
  (loop for i below (hash-table-count *ucd-entries*)
        for ucd = (gethash i *ucd-entries*)
        for decomp = (ucd-decomp ucd)
        do
        (setf (ucd-decomp ucd)
              (cond ((not (consp decomp)) 0)
                    ((logbitp 7 (elt (aref *misc-table* (ucd-misc ucd)) 4))
                     (prog1 (length *decompositions*)
                       (loop for cp in decomp
                             do (vector-push-extend cp *decompositions*))))
                    (t
                     (let ((misc-entry (copy-list (aref *misc-table* (ucd-misc ucd)))))
                       (setf (elt misc-entry 4) (length decomp)
                             (ucd-misc ucd) (apply #'hash-misc misc-entry))
                       (prog1 (length *decompositions*)
                         (loop for cp in decomp
                               do (vector-push-extend cp *decompositions*)))))))))


(defun fill-input (entries hash table)
  (let ((*misc-hash* hash) (*misc-table* table))
    (let ((none (hash-misc 0 0 0 128 0 0 0 0 0)) (canon (hash-misc 0 0 0 128 2 0 0 0 0)) (compat (hash-misc 0 0 0 128 130 0 0 0 0)))
      (setf (gethash 0 entries) (make-ucd :misc none)
            (gethash 1 entries) (make-ucd :misc none)
            (gethash 2 entries) (make-ucd :misc canon :decomp '(0 1))
            (gethash 3 entries) (make-ucd :misc canon :decomp '(2 0))
            (gethash 4 entries) (make-ucd :misc compat :decomp '(2 1))
            (gethash 5 entries) (make-ucd :misc canon :decomp '(4 3))))))
(let ((entries (make-hash-table)) (hash (make-hash-table :test #'equal))
      (table (make-array 3000 :fill-pointer 0)) (decomps (make-array 16 :element-type *decomp-element-type* :fill-pointer 0 :adjustable t)))
  (fill-input *ucd-entries* *misc-hash* *misc-table*) (fill-input entries hash table)
  (fixup-decompositions)
  (lispect:ucd-fixup-decompositions entries hash table decomps)
  (assert (= (fill-pointer *misc-table*) (fill-pointer table)))
  (assert (= (fill-pointer *decompositions*) (fill-pointer decomps)))
  (dotimes (i (fill-pointer table)) (assert (equal (aref *misc-table* i) (aref table i))))
  (dotimes (i (fill-pointer decomps)) (assert (= (aref *decompositions* i) (aref decomps i))))
  (dotimes (i 6)
    (assert (= (ucd-misc (gethash i *ucd-entries*)) (ucd-misc (gethash i entries))))
    (assert (= (ucd-decomp (gethash i *ucd-entries*)) (ucd-decomp (gethash i entries))))))
t
