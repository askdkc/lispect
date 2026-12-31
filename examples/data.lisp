; A closed instruction set and a recursive expression tree.
(defdata operation (plus) (minus) (times))
(defdata expression (constant i64) (binary operation expression expression))

(defun apply-op ((op operation) (a i64) (b i64)) i64
  (match op
    ((plus) (+ a b))
    ((minus) (- a b))
    ((times) (* a b))))

(defun evaluate ((e expression)) i64
  (match e
    ((constant n) n)
    ((binary op left right) (apply-op op (evaluate left) (evaluate right)))))

(print (evaluate (binary (times) (constant 6)
                         (binary (minus) (constant 9) (constant 2)))))
