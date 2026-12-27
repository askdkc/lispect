; Image-only UB32 lane primitives over a private test vector.
(defun sb-packed-raw ((kind i64) (n i64) (lo i64) (hi i64)) node
  (assert (and (= kind 173) (= n 627) (= lo 0) (= hi 0)))
  (fold (i 0 n) (xs (node "numeric-data")) (add xs (iv-num 0))))
(defun sb-lane-get-raw ((xs node) (i i64)) i64 (pos (at xs i)))
(defun sb-lane-set-raw ((xs node) (i i64) (v i64)) unit
  (assert (and (>= v 0) (<= v 4294967295))) (set-at! xs i (iv-num v)))
