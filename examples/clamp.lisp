(defun clamp ((x i64) (lo i64) (hi i64)) i64
  (requires (<= lo hi))
  (ensures (and (<= lo result) (<= result hi)))
  (cond ((< x lo) lo)
        ((> x hi) hi)
        (else x)))

(defthm already-in-range ((x i64))
  (requires (and (>= x 0) (<= x 100)))
  (= (clamp x 0 100) x))

(print (clamp (arg-int-or 0 42) 0 100))
