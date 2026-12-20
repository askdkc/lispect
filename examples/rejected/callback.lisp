; A pure callback is not required to be the identity function.
(defthm identity ((f (fn (i64) i64)) (x i64))
  (= (funcall f x) x))
