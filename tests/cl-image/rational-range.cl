(assert (typep 1/2 '(rational 0 1)))
(assert (typep 1 '(rational 0 1)))
(assert (not (typep 1 '(rational 0 (1)))))
(assert (not (typep 0.5 '(rational * *))))
(assert (typep -1/3 '(rational * 0)))
(assert (not (typep -1/3 '(rational (-1/3) *))))
(assert (typep 2/3 '(rational)))
t
