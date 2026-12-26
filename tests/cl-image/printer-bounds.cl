(with-standard-io-syntax
  (let* ((*print-readably* nil)
         (v (make-array 102 :initial-element 7))
         (l (loop for i below 102 collect i))
         (v2 (read-from-string (prin1-to-string v)))
         (l2 (read-from-string (prin1-to-string l))))
    (assert (equalp v2 v))
    (assert (equal l2 l))))
t
(assert (equal (let ((*print-length* 2)) (prin1-to-string '(1 2 3))) "(1 2 ...)"))
(assert (equal (let ((*print-length* 2)) (prin1-to-string #(1 2 3))) "#(1 2 ...)"))
(assert (equal (let ((*print-level* 1)) (prin1-to-string '(1 (2 3)))) "(1 #)"))
(assert (equal (let ((*print-length* 1) (*print-readably* t)) (prin1-to-string '(1 2 3))) "(1 2 3)"))
(let ((*print-length* 1))
  (assert (equal (with-standard-io-syntax (let ((*print-readably* nil)) (prin1-to-string '(1 2 3)))) "(1 2 3)"))
  (assert (equal (prin1-to-string '(1 2 3)) "(1 ...)")))
(let ((tree 42)) (dotimes (i 20) (setf tree (list tree))) (assert (equal tree (read-from-string (prin1-to-string tree)))))
t
