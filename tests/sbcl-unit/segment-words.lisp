(defun sb-packed-raw ((tag0 i64) (n i64) (low i64) (high i64)) node
  (assert (= tag0 157)) (fold (i 0 n) (xs (node "numeric-data")) (add xs (iv-num 0))))
(defun sb-lane-get-raw ((v node) (i i64)) i64 (pos (at v i)))
(defun sb-lane-set-raw ((v node) (i i64) (x i64)) unit (set-at! v i (iv-num x)))
