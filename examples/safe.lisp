; Run with lispect run --safe --infer examples/safe.lisp
(defun first-label (tree fallback)
  (if (> (size tree) 0) (tag (at tree 0)) fallback))

(defun sum-odds (n)
  (requires (>= n 0))
  (ensures (= result (* n n)))
  (fold (i 0 n) (sum 0)
    (invariant (= sum (* i i)))
    (+ sum (+ (* 2 i) 1))))

(let ((tree (node "root")))
  (print (first-label tree "empty"))
  (push! tree (node "answer"))
  (print (first-label tree "empty"))
  (print (sum-odds 1000000000)))
