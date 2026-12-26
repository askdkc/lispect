(in-package "SB-XC")
(defparameter *rational-complex* '#.(complex 1/3 -2/5))
(defparameter *single-complex* '#.(complex (make-single-float -2147483648) (make-single-float 1065353216)))
(defparameter *double-complex* '#.(complex (%make-double-float 9221120237041090561) (%make-double-float -9223372036854775808)))
(defparameter *complex-shared* '#.(list (complex 1/3 -2/5) (complex 1/3 -2/5)))
t
