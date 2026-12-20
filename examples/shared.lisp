; Integer arithmetic wraps modulo 2^64. The guard also protects foreign calls.
(defun add-one ((x i64)) i64
  (requires (>= x 0))
  (ensures (= result (+ x 1)))
  (+ x 1))

(defun negative ((x i64)) bool (< x 0))
