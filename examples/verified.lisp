; A saturated increment agrees with addition until the boundary.
(defun increment ((x i64)) i64
  (ensures (>= result x))
  (if (= x 9223372036854775807)
      x
      (+ x 1)))

(defthm exact-before-limit ((x i64))
  (requires (< x 9223372036854775807))
  (= (increment x) (+ x 1)))

(defthm monotone ((x i64) (y i64))
  (requires (<= x y))
  (<= (increment x) (increment y)))

(print (increment 41))
(print (increment 9223372036854775807))
