(assert (handler-case (progn (pprint-tab :line -1 4) nil) (type-error () t)))
(assert (handler-case (progn (pprint-tab :line 2 18446744073709551616) nil) (type-error () t)))
(assert (handler-case (progn (pprint-tab :line 18446744073709551616 2) nil) (type-error () t)))
t
