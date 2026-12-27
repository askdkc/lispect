; LTN-ANALYZE-MV-BIND consumes pairs of primitive types and ctypes.
(let* ((ctype (make-hash-table)) (pair (cons :primitive ctype)))
  (destructuring-bind (&whole raw &optional (p nil present) . tail) pair
    (assert (eq raw pair))
    (assert (and present (eq p :primitive) (eq tail ctype)))))
(destructuring-bind (a &optional (b (1+ a) supplied) . tail) '(7)
  (assert (= b 8))
  (assert (not (or supplied tail))))
(let ((cell (cons :second :other)))
  (destructuring-bind (head &optional x . tail) (cons :first cell)
    (assert (equal (list head x tail) '(:first :second :other)))))
(assert (handler-case
            (progn (destructuring-bind (&optional x . tail) (identity :bad)
                     (list x tail)) nil)
          (error () t)))
