; Sum a masked counter mix. The loop count comes from the command line.
(defun checksum ((n i64)) i64
  (requires (and (>= n 0) (< n 536870912)))
  (ensures (and (>= result 0) (<= result (shl n 32))))
  (fold (i 0 n) (total 0)
    (invariant (and (>= total 0) (<= total (shl i 32))))
    (let ((x (logand (+ (* i 1664525) 1013904223) 4294967295)))
      (+ total (logxor x (shr x 16))))))

(let ((n (arg-int-or 0 0)))
  (when (and (>= n 0) (< n 536870912))
    (print (checksum n))))
