(dolist (duration '(0 0.0 0.0d0 1/1000 0.001d0))
  (assert (null (sleep duration))))
(assert (handler-case (progn (sleep -1) nil)
          (type-error (c) (= -1 (type-error-datum c)))))
(let ((start (get-internal-real-time)))
  (sleep 1/100)
  (assert (>= (- (get-internal-real-time) start)
              (floor internal-time-units-per-second 100))))
t
