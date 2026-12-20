; Reuse the original list while building a reversed copy.
(defun rev-onto ((xs list) (acc list)) list
  (requires (<= (length xs) (- 9223372036854775807 (length acc))))
  (ensures (= (length result) (+ (length xs) (length acc))))
  (decreases (length xs))
  (if (endp xs)
      acc
      (rev-onto (cdr xs) (cons (car xs) acc))))

(let* ((xs '(2 3 5 7 11))
       (backwards (rev-onto xs nil)))
  (assert (= (length xs) (length backwards)))
  (print xs)
  (print backwards))
