(let ((x (1- (ash 1 1024))) (y (+ (ash 1 991) 17)))
  (let ((start (get-internal-real-time)) (z 0))
    (dotimes (k 100) (setq z (* x y)))
    (format t "TIME ~D~%" (- (get-internal-real-time) start))
    (format t "PRODUCT ~D~%" z)))
(dolist (x '(0 1 -1 999999999 1000000000 -9223372036854775808 9999999999999999999999999999999999999999999))
  (dolist (y '(0 1 -1 1000000000 -99999999999999999999999999))
    (format t "~D~%" (* x y))))
t
