; A callback supplied by the caller has an arbitrary, consistent meaning.
(defun apply-twice ((f (fn (i64) i64)) (x i64)) i64
  (ensures (= result (funcall f (funcall f x))))
  (funcall f (funcall f x)))

(defun offset ((n i64)) (fn (i64) i64)
  (ensures (= (funcall result 0) n))
  (lambda ((x i64)) i64
    (ensures (= result (+ x n)))
    (+ x n)))

(defthm twice ((x i64) (k i64))
  (= (apply-twice (offset k) x) (+ x k k)))

(defthm repeat ((x i64) (f (fn (i64) i64)))
  (= (apply-twice f x) (funcall f (funcall f x))))

(print (apply-twice (offset 3) 36))
