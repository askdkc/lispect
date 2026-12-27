; Keep a captured, mutable node alive while discarding cyclic graphs.
(defun counter ((initial i64)) (fn () i64)
  (let ((state (node (decimal initial))))
    (lambda () i64
      (let ((next (+ 1 (integer (tag state)))))
        (set-tag! state (decimal next))
        next))))

(defun garbage () unit
  (let* ((a (node "a")) (b (node "b")))
    (push! a (share b))
    (push! b a)))

(let ((next (counter 40)))
  (print (funcall next))
  (fold (i 0 50000) (n 0) (garbage) n)
  (assert (> (gc-count) 0))
  (gc)
  (assert (< (gc-live) 10))
  (print (funcall next)))
(gc)
(assert (= (gc-live) 0))
