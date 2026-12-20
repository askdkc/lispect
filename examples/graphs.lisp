; Alias updates must reach the original node, even through a cycle.
(defun mark-first ((root node)) unit
  (requires (> (size root) 0))
  (ensures (= (tag (at root 0)) "visited"))
  (set-tag! (at root 0) "visited"))

(let* ((a (node "a")) (b (node "b")))
  (push! a b)
  (push! b a)
  (mark-first a)
  (assert (= (tag b) "visited"))
  (assert (same-node? a (at (at a 0) 0)))
  (set-at! a 0 a)
  (assert (same-node? (at a 0) a))
  (assert (not (same-node? a b))))
