; The sum of the first n positive odd numbers is n squared modulo 2^64.
(defun square ((n i64)) i64
  (requires (>= n 0))
  (ensures (= result (* n n)))
  (fold (i 0 n) (total 0)
    (invariant (= total (* i i)))
    (+ total (+ (* 2 i) 1))))

(defthm squares-mod-four ((n i64))
  (requires (>= n 0))
  (<= (logand (square n) 3) 1))

(print (square 1000))
