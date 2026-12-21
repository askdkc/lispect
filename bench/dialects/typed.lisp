; Separate fixed-width reference for the same input sizes.
(defun lp-squares ((n i64)) i64
  (fold (i 0 n) (acc 0) (+ acc (* i i))))

(defun lp-fib ((n i64)) i64
  (if (< n 2) n (+ (lp-fib (- n 1)) (lp-fib (- n 2)))))

; The sum is independent of traversal order. Prepending during the map
; reverses the second list and avoids a third list allocation.
(defun lp-map ((xs list) (acc list)) list
  (if (endp xs) acc (lp-map (cdr xs) (cons (+ 1 (car xs)) acc))))

(defun lp-total ((xs list) (acc i64)) i64
  (if (endp xs) acc (lp-total (cdr xs) (+ acc (car xs)))))

(defun lp-lists ((n i64)) i64
  (let ((items (fold (i 0 n) (xs nil) (cons i xs))))
    (lp-total (lp-map items nil) 0)))
