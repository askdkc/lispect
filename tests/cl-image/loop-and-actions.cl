; src/compiler/{locall,pack-iterative}.lisp and src/code/type.lisp.
(let ((seen nil))
  (assert (equal (loop for x in '(1 2 3)
                       unless (evenp x) collect x and collect (- x)
                       else do (push x seen) and collect 0)
                 '(1 -1 0 3 -3)))
  (assert (equal seen '(2))))
(let ((visits 0))
  (assert (= (loop for x in '(0 1 2)
                   if (plusp x) do (incf visits) and sum x
                   else sum 10 and do (incf visits))
             13))
  (assert (= visits 3)))
(assert (eq (loop repeat 1 when t return :done and do (error "unreachable")) :done))
