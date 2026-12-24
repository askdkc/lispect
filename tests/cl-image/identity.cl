(assert (equal (lisp-implementation-type) "Lispect"))
(assert (stringp (lisp-implementation-version)))
(assert (handler-case (funcall 'lisp-implementation-version nil) (program-error () t)))
(princ (lisp-implementation-version))
t
