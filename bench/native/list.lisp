; Keep the entire chain live across collection, then visit every cell.
(defun sum ((xs list) (acc i64)) i64
  (if (endp xs) acc (sum (cdr xs) (+ acc (car xs)))))
(let ((xs (fold (i 0 (arg-int 0)) (tail nil) (cons i tail))))
  (gc)
  (print (sum xs 0)))
