;; Target numeric type symbols name structures, not host packed numeric lanes.
(shadow '("SINGLE-FLOAT" "DOUBLE-FLOAT" "COMPLEX") "SB-XC")
(defstruct (sb-xc::single-float (:constructor target-single (bits))) bits)
(defstruct (sb-xc::double-float (:constructor target-double (bits))) bits)
(defstruct (target-complex (:constructor target-complex (re im))) re im)
(dolist (case (list (list 'sb-xc::single-float (target-single 0))
                    (list 'sb-xc::double-float (target-double 0))
                    (list '(sb-xc::complex sb-xc::single-float) (target-complex (target-single 0) (target-single 0)))
                    (list '(sb-xc::complex sb-xc::double-float) (target-complex (target-double 0) (target-double 0)))))
  (destructuring-bind (kind value) case
    (assert (eq (upgraded-array-element-type kind) t))
    (let ((a (make-array 2 :element-type kind :initial-element value))
          (b (make-array 2 :element-type kind :initial-contents (list value value))))
      (assert (eq (array-element-type a) t))
      (assert (eq (aref a 1) value))
      (assert (eq (aref b 0) value)))))
(dolist (case '((single-float 0f0) (double-float 0d0)
                ((complex single-float) #c(0f0 0f0))
                ((complex double-float) #c(0d0 0d0))))
  (destructuring-bind (kind value) case
    (assert (equal (upgraded-array-element-type kind) kind))
    (assert (eql (aref (make-array 2 :element-type kind :initial-element value) 1) value))
    (assert (handler-case (progn (make-array 1 :element-type kind :initial-element 0) nil) (type-error () t)))))
t
