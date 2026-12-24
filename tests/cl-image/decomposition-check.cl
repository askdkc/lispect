
(defun specimen-misc (length)
  (hash-misc 0 1 0 128 length 0 0 0 1))
(let ((plain (specimen-misc 0)))
  (dotimes (i 512) (setf (gethash i *ucd-entries*) (make-ucd :misc plain))))
(setf (gethash 2 *ucd-entries*) (make-ucd :misc (specimen-misc 2) :decomp '(0 1))
      (gethash 3 *ucd-entries*) (make-ucd :misc (specimen-misc 1) :decomp '(2))
      (gethash 4 *ucd-entries*) (make-ucd :misc (specimen-misc 130) :decomp '(2 3)))
(fixup-decompositions)
(prin1 (loop for i below 6 for u = (gethash i *ucd-entries*)
             collect (list (ucd-misc u) (ucd-decomp u))))
(terpri)
(prin1 (coerce *decompositions* 'list))
(terpri)
t

;; The native slot writer must evaluate the destination before the
;; value, exactly once each, while consuming only the primary value.
(let ((u (make-ucd :decomp '(1))) (log nil))
  (assert (= 6 (setf (ucd-misc (progn (push :object log) u))
                     (progn (push :value log) (values 6 8)))))
  (assert (equal log '(:value :object)))
  (assert (= (ucd-misc u) 6)))
t
