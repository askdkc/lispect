; Pre-fix host images return the wrong storage kind for a copied
; specialized sequence. Retain the existing operation's result and
; restore only the source element representation (seq.lisp VECTOR-SUBSEQ).
(in-package "COMMON-LISP-USER")
(defun lispect-sequence-result (sequence value)
  (if (and (vectorp sequence)
           (not (equal (array-element-type sequence) (array-element-type value))))
      (make-array (length value) :element-type (array-element-type sequence)
                                 :initial-contents value)
      value))
(let ((slice #'subseq) (backwards #'reverse))
  (setf (symbol-function 'subseq)
        (lambda (sequence start &optional end)
          (lispect-sequence-result sequence (funcall slice sequence start end))))
  (setf (symbol-function 'reverse)
        (lambda (sequence)
          (lispect-sequence-result sequence (funcall backwards sequence)))))
