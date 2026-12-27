; Run under the sanitizer target with collection before every allocation.
(defun save ((s str) (v node) (xs list)) (fn () str)
  (lambda () str
    (gc)
    (assert (same-node? v (at (at v 0) 0)))
    (assert (= (length xs) 1000))
    (cat (tag (at v 0)) (cat s (decimal (car xs))))))

(defun make-graph () (fn () str)
  (let* ((a (node "a")) (b (node (cat "before" "!")))
         (xs (fold (i 0 1000) (tail nil) (cons i tail))))
    (push! a (share b))
    (push! b (share a))
    (let ((saved (save (cat ":" ":") a xs)))
      (set-tag! b (cat "after" "!"))
      saved)))

(let ((f (make-graph)))
  (gc)
  (assert (= (funcall f) "after!::999")))
; A newly allocated argument must survive collection in the next iteration.
; Each closure retains a node from the previous frame contents.
(defun retain ((n i64) (x node) (f (fn () str))) str
  (gc)
  (if (= n 0) (cat (tag x) (funcall f))
    (retain (- n 1) (node (decimal n)) (lambda () str (tag x)))))
(assert (= (retain 3000 (node "start") (lambda () str "unused")) "12"))
; Fixed environments include zero captures and more than four values.
; Growing a shared node must not invalidate either closure or list tails.
(defun plus-one ((n i64)) i64 (+ n 1))
(defun saved-values ((v node) (xs list) (a str) (b str) (c str)) (fn () str)
  (lambda () str
    (gc)
    (assert (same-node? v (at v 63)))
    (cat a (cat b (cat c (decimal (car (cdr xs))))))))
(let* ((v (node "shared")) (xs (list 41 42)) (tail (cdr xs))
       (f (saved-values v xs (decimal 1) (decimal 2) (decimal 3)))
       (g (function plus-one)))
  (fold (i 0 64) (n 0) (push! v (share v)) 0)
  (gc)
  (assert (= (funcall f) "12342"))
  (assert (= (funcall g (car xs)) (car tail))))
(let* ((seed (cat "a" "b")) (saved (node seed))
       (text (fold (i -4 65) (s seed) (cat s (decimal i)))))
  (assert (= (tag saved) "ab"))
  (assert (= (slice text 0 6) "ab-4-3"))
  (assert (= (fold (i 0 3) (s "x") (cat s s)) "xxxxxxxx"))
  (assert (= (fold (i 1 1) (s seed) (cat s "unused")) seed))
  (with-borrow-mut (v saved) (set-tag! v text) (gc) (assert (= (tag v) text)))
  (with-borrow (v saved) (gc) (assert (= (tag v) text))))
(gc)
(assert (= (gc-live) 0))
(print "collector stress passed")
