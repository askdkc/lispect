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
    (push! a b)
    (push! b a)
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
(gc)
(assert (= (gc-live) 0))
(print "collector stress passed")
