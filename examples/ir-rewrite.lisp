; Each declaration creates a node -> node function after proving the
; identity for every i64 assignment. A mismatch returns the input.
(defrewrite add-zero (add i64 ?x 0) ?x)
(defrewrite mul-eight (mul i64 ?x 8) (shl i64 ?x 3))

(let* ((expr `(add i64 (mul i64 input 8) 0))
       (result-tree (mul-eight (add-zero expr))))
  (match-node result-tree
    ((shl i64 (? operand node) (? bits i64))
     (print (tag operand)) (print bits))
    (else (print "unchanged"))))
