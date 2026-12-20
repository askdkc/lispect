; The end of a fold range is exclusive. An empty range returns the seed.
(defun factorial ((n i64)) i64
  (requires (and (>= n 0) (<= n 20)))
  (fold (i 1 (+ n 1)) (product 1)
    (* product i)))

(assert (= (factorial 0) 1))
(print (factorial 10))
