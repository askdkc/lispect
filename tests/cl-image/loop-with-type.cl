;; SBCL type-class.lisp HASH-CTYPE-LIST uses a typed WITH accumulator.
(defun hash-list (items)
  (loop with res of-type (signed-byte 62) = 0
        for value in items
        do (setq res (logxor (ash res -1) value))
        finally (return (ldb (byte 61 0) res))))
(assert (= (hash-list '(4 7 9)) 11))
(assert (= (loop with res of-type (and fixnum unsigned-byte) = 0
                 for x in '(2 3 5) do (incf res x) finally (return res)) 10))
(assert (= (loop with n fixnum = 1 repeat 3 do (incf n) finally (return n)) 4))
(assert (= (let ((x 10))
             (loop with x of-type fixnum = 1 and y of-type fixnum = x
                   repeat 0 finally (return (+ x y)))) 11))
(assert (= (loop with x of-type fixnum = 1 with y of-type fixnum = x repeat 0 finally (return (+ x y))) 2))
(assert (= (loop with x of-type fixnum repeat 0 finally (return x)) 0))
(assert (eql (loop with x of-type double-float repeat 0 finally (return x)) 0d0))
(assert (equal (loop with (a b) = '(4 5) repeat 0 finally (return (list a b))) '(4 5)))
(assert (eql (loop repeat 0 when nil sum 1 of-type short-float) 0.0))
(assert (eql (loop repeat 0 sum 1 of-type (complex double-float)) #c(0d0 0d0)))
(assert (eql (loop for x in '(1 2 3)
                   if (oddp x) sum x into total of-type double-float
                   else count x into total of-type double-float
                   finally (return total))
             5d0))
(assert (= (loop for x in '(5 -1 9) minimizing x of-type integer) -1))
t
