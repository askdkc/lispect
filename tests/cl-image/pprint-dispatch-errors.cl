(assert (handler-case (progn (copy-pprint-dispatch 42) nil) (type-error () t)))
(assert (handler-case (progn (pprint-dispatch 1 42) nil) (type-error () t)))
(assert (handler-case (progn (set-pprint-dispatch 'integer 42) nil) (type-error () t)))
(assert (handler-case (progn (set-pprint-dispatch 'integer #'prin1 'not-real) nil) (type-error () t)))
(assert (handler-case (progn (set-pprint-dispatch 'integer #'prin1 0 nil) nil) (type-error () t)))
t
