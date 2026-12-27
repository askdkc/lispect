; All coefficients, bounds and the initial carry are runtime inputs.
(defun series ((lo i64) (hi i64) (slope i64) (offset i64) (seed i64)) i64
  (fold (i lo hi) (sum seed)
    (+ sum (+ (* slope i) offset))))
(print (series (arg-int 0) (arg-int 1) (arg-int 2) (arg-int 3) (arg-int 4)))
