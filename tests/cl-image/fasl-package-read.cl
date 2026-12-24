(assert (= *seen-package-value* 71))
(assert (= fasl-example:value 71))
(assert (equal fasl-example::list '(1 2)))
(assert (not (eq 'fasl-example::list 'cl:list)))
(assert (eq (find-symbol "VALUE" "FASL-EXAMPLE") 'fasl-example:value))
t
(assert (eq *shadow-symbol* (find-symbol "LIST" "FASL-EXAMPLE")))
t
