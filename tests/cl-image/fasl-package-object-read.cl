(assert (eq *package-object* (find-package "COMMON-LISP")))
(assert (eq (aref *package-aliases* 0) *package-object*))
(assert (eq (aref *package-aliases* 1) *package-object*))
(assert (eq *local-package-object* (find-package "FASL-LOCAL-OBJECT")))
t
