; Append to the image source without its entry point. Each pair processes
; the same input per iteration. Write the last result for byte comparison.
(defun measure-primitives () unit
  (let* ((s (ci-image)) (mode (arg 0)) (reps (arg-int 1))
         (pieces (fold (i 0 512) (out (node "")) (add out (node "ab\"cd\\efあいうえお"))))
         (sample (join pieces "")))
    (cf-init s)
    (cond
      ((or (= mode "quote") (= mode "quote-reference"))
       (write (fold (i 0 reps) (last "")
                (if (= mode "quote") (ci-quote-text sample) (dl-quoted sample)))))
      ((or (= mode "float") (= mode "float-reference"))
       (print (fold (i 0 reps) (sum 0)
                (let* ((x (iv-num (+ 100000 (rem i 1000))))
                       (f (if (= mode "float") (cn-fit s x "double") (dl-to-float x "double"))))
                  (+ sum (pos (at f 0)))))))
      (else (error "expected quote or float mode")))))
(measure-primitives)
