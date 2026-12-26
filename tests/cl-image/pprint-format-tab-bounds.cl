(assert (handler-case (progn (format nil "~vT" -1) nil) (error () t)))
(assert (handler-case (progn (format nil "~vT" 100000000000000000000) nil) (error () t)))
(assert (handler-case (progn (format nil "~1,1,1T") nil) (error () t)))
(assert (handler-case (progn (format nil "~vT" "x") nil) (error () t)))
t
