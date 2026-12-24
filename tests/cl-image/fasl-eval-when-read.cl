(assert (not (boundp '*compile-marker*)))
(assert (not (macro-function 'emit-value)))
(assert (= *expanded* 42))
(assert (= *nested* 4))
(assert (= *load-marker* 99))
(assert (= *from-progn* 88))
(assert (null (eval '(eval-when (:load-toplevel) (error "not execute")))))
t
