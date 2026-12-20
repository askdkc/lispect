; A 2D annulus with a shifted inner disk. Strict outer bound, reversed
; comparison and reversed add order exercise the discovery pass.
(defun ring ((l i64) (outer i64) (inner i64)) i64
  (let* ((w (shl 1 l)) (half (shr w 1)))
    (fold (pixel 0 (* w w)) (points 0)
      (let* ((p (- (logand pixel (- w 1)) half))
             (q (- (shr pixel l) half))
             (dy (- q 2)))
        (+ (if (and (> (* outer outer) (+ (* p p) (* q q)))
                    (>= (+ (* p p) (* dy dy)) (* inner inner)))
               1 0)
           points)))))
(print (ring (arg-int 0) (arg-int 1) (arg-int 2)))
