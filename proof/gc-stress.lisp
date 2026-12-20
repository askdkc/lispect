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
(gc)
(assert (= (gc-live) 0))
(print "collector stress passed")
