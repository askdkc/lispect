; Same integer lattice. Each thread intersects one vertical line with the
; ball, then clips away the union of the two bores centered at z=-7.
(defkernel columns ((bits i32 6 9) (radius i32 0 256) (bore i32 0 256))
  (sum i32)
  (grid (shl 1 (* 2 bits)))
  (ensures (and (>= result 0) (<= result (shl 1 bits))))
  (let* ((side (shl 1 bits)) (mid (shr side 1))
         (x (- (logand gid (- side 1)) mid))
         (y (- (shr gid bits) mid))
         (a (+ x 3)) (b (- y 5))
         (h2 (* bore bore))
         (sphere (- (* radius radius) (+ (* x x) (* y y))))
         (reach (isqrt (max 0 sphere)))
         (lo (max (- 0 mid) (- 0 reach)))
         (hi (min (- mid 1) reach))
         (cut (- h2 (min (* a a) (* b b))))
         (d (isqrt (max 0 cut)))
         (first (max lo (- -7 d))) (last (min hi (+ -7 d)))
         (removed (if (< cut 0) 0 (max 0 (+ 1 (- last first))))))
    (if (or (< sphere 0) (<= (+ (* a a) (* b b)) h2))
      0
      (- (+ 1 (- hi lo)) removed))))

