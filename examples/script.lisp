#!/usr/bin/env lispect
; Use the first argument as a countdown, or count down from three.
(defun countdown ((n i64)) unit
  (requires (>= n 0))
  (decreases n)
  (when (> n 0)
    (print n)
    (countdown (- n 1))))

(let ((n (arg-int-or 0 3)))
  (when (>= n 0) (countdown n)))
(print "Go!")
