;;; Principal branch and precision of nonintegral powers.
(let ((v (expt -8 1/3)))
  (assert (typep v '(complex single-float)))
  (assert (< (abs (- (realpart v) 1)) 1f-6))
  (assert (< (abs (- (imagpart v) (sqrt 3.0))) 1f-6)))
(assert (eql (expt 9d0 1/2) 3d0))
(assert (eql (expt 0 #c(2.0d0 1.0d0)) #c(0d0 0d0)))
(assert (eql 0d0 (sb-int:with-float-traps-masked (:underflow)
                   (expt least-positive-double-float 2))))
(assert (handler-case (expt least-positive-double-float 2)
          (floating-point-underflow () t)))
t
