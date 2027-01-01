; Sum squared residuals for a linear model on a unit-spaced grid.
(defun squared-error ((lo i64) (hi i64) (slope i64) (offset i64) (seed i64)) i64
  (fold (i lo hi) (total seed)
    (let ((r (+ (* slope i) offset)))
      (+ total (* r r)))))
(print (squared-error (arg-int 0) (arg-int 1) (arg-int 2) (arg-int 3) (arg-int 4)))
