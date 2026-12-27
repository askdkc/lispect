;;; Verify sign extension across fixnum, sign word and bignum boundaries.
(dolist (k '(0 1 28 29 61 62 63 64 65 126 127 128 191 192 255 256))
  (let* ((bit (ash 1 k)) (mask (1- bit)))
    (dolist (i (list 0 1 (max 0 (1- k)) k (1+ k) 62 63 64 127 128 129 255 256 4096))
      (assert (eql (logbitp i bit) (= i k)))
      (assert (eql (logbitp i mask) (< i k)))
      (assert (eql (logbitp i (- bit)) (>= i k)))
      (assert (eql (logbitp i (lognot bit)) (/= i k))))))
(assert (logbitp (ash 1 100) -1))
(assert (not (logbitp (ash 1 100) 1)))
t
