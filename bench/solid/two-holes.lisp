; Volume in voxels of a ball drilled through all three axes.
; Use exact squared distances, with a slight offset on each bore.
(defun pierced ((bits i64) (radius i64) (bore i64)) i64
  (let* ((side (shl 1 bits)) (mid (shr side 1)) (mask (- side 1))
         (r2 (* radius radius)) (h2 (* bore bore)))
    (fold (i 0 (shl 1 (* 3 bits))) (occupied 0)
      (let* ((x (- (logand i mask) mid))
             (y (- (logand (shr i bits) mask) mid))
             (z (- (shr i (* 2 bits)) mid))
             (a (+ x 3)) (b (- y 5)) (c (+ z 7)) (d (- z 9)))
        (+ occupied
           (if (and (<= (+ (* x x) (* y y) (* z z)) r2)
                    (> (+ (* a a) (* b b)) h2)
                    (> (+ (* b b) (* c c)) h2)
                    (> (+ (* d d) (* a a)) h2))
               1 0))))))

(print (pierced (arg-int 0) (arg-int 1) (arg-int 2)))
