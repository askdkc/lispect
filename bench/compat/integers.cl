;;; Compare exact operations and signed remainders across limb boundaries.
(let ((x 1) (y 2))
  (dotimes (i 90)
    (setq x (- (* x -11) i)
          y (+ (* y -3) 5))
    (prin1 (list (+ x y) (- x y) (* x y) (gcd x y) (lcm x y)
                 (mod x y) (rem x y) (/ x y)
                 (multiple-value-list (floor x y))
                 (multiple-value-list (ceiling x y))
                 (multiple-value-list (round x y))))
    (terpri)))

;;; Consecutive Fibonacci numbers produce many Euclidean steps. Scale both
;;; inputs, flip signs and perturb the leading estimates by one unit.
(let ((a 1) (b 1))
  (dotimes (i 400)
    (psetq a b b (+ a b))
    (let* ((factor (1+ (* i i))) (x (* a factor)) (y (* b factor)))
      (prin1 (list (gcd x y) (gcd (- y) x) (gcd (1+ x) y)
                   (gcd x (1- y)) (gcd y y) (gcd 0 (- x))))
      (terpri))))
