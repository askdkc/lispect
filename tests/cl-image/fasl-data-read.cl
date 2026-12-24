(assert (= *persistent-value* 314159))
(assert (equal *persistent-text* "日本語"))
(assert (eq (aref *persistent-vector* 0) (aref *persistent-vector* 1)))
(assert (equal (aref *persistent-vector* 0) '(left right)))
t
(assert (eq *persistent-cycle* (cdr *persistent-cycle*)))
(assert (= (aref *persistent-array* 1 0) 3))
(assert (equal *persistent-bits* #*1011))
(assert (equal (namestring *persistent-path*) "sample.txt"))
t
(assert (= *persistent-ratio* 22/7))
(assert (eql *persistent-double* 0.125d0))
(assert (eql *persistent-single* 0.1))
(assert (minusp (float-sign *persistent-negative-zero*)))
(assert (= *persistent-complex* #C(3/7 -2/5)))
(assert (= *persistent-big* 1267650600228229401496703205376))
t
