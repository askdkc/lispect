(defun unreachable ((n i64)) i64
  (requires (and (> n 10) (< n 5)))
  (ensures false)
  n)
