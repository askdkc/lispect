; Observe a fresh integer list through scalar fields and a returned tail.
; The first and last lines report collection counts.
(defun rest-of ((pair list)) list (cdr pair))
(defun right-of ((values list)) i64 (car (rest-of values)))
(defun remaining ((values list)) i64 (length (rest-of values)))
(defun accumulate ((n i64)) i64
  (fold (i 0 n) (sum 0)
    (let ((pair (list (logand (* i 19) 1023) (logxor i 257))))
      (+ (logxor sum (right-of pair)) (car pair) (remaining pair) 1))))
(print (gc-count))
(print (accumulate (arg-int-or 0 200000)))
(print (gc-count))
