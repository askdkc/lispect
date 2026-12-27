; Inferred parameters, explicit sharing, and a transfer into a graph.
(defun rename (target label)
  (set-tag! target label))

(let* ((tree (node "root"))
       (child (node "draft"))
       (kept (share child)))
  (with-borrow-mut (edit child)
    (rename edit "ready"))
  (push! tree child)
  (print (tag kept))
  (let ((next tree))
    (print (size next))))
