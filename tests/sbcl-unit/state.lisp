; Only the state fields used by the individual numeric kernels.
(defun float-test-state () node
  (let ((s (fold (i 0 46) (v (node "state")) (add v (node "")))))
    (add s (iv-num (cn-default-modes)))))
