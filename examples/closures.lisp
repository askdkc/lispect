; A closure can outlive its creator and capture another closure.
(defun offset ((by i64)) (fn (i64) i64)
  (lambda ((x i64)) i64 (+ x by)))

(defun compose ((f (fn (i64) i64)) (g (fn (i64) i64))) (fn (i64) i64)
  (lambda ((x i64)) i64 (funcall f (funcall g x))))

(let* ((plus-two (offset 2))
       (apply-both (compose plus-two (offset 3))))
  (gc)
  (print (funcall apply-both 37)))
