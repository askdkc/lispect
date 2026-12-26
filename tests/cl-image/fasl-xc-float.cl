(in-package "SB-XC")
(defparameter *single-neg-zero* '#.(make-single-float -2147483648))
(defparameter *single-positive* '#.(make-single-float 1065353216))
(defparameter *double-neg-zero* '#.(%make-double-float -9223372036854775808))
(defparameter *double-nan* '#.(%make-double-float 9221120237041090561))
(defparameter *shared* '#.(list (make-single-float -2147483648) (make-single-float -2147483648) (%make-double-float 9221120237041090561)))
t
