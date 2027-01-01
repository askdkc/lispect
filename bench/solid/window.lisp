; A causal window. For small rows, two bits per column store document IDs.
; The repeated shift counts in wider rows retain their ordinary i64 meaning.
(defun visible ((n i64) (row i64) (width i64) (ids i64) (seed i64)) i64
  (fold (j 0 n) (bits seed)
    (if (and (<= j row) (< (- row j) width)
             (= (logand (shr ids (* row 2)) 3) (logand (shr ids (* j 2)) 3)))
      (+ bits (shl 1 j))
      bits)))

(print (visible (arg-int 0) (arg-int 1) (arg-int 2) (arg-int 3) (arg-int 4)))
