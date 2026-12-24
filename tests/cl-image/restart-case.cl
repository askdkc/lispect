(assert (equal '(3 4) (multiple-value-list (with-simple-restart (test-lispect-restart-8d "Retry") (values 3 4)))))
(assert (equal '(nil t) (multiple-value-list (with-simple-restart (test-lispect-restart-8d "Retry") (invoke-restart 'test-lispect-restart-8d)))))
(assert (= 42 (restart-case (invoke-restart 'use-value 42) (use-value (v) :report "Use value" v))))
(assert (equal '(1 2) (let ((seen nil)) (restart-case (unwind-protect (invoke-restart 'test-lispect-restart-8d) (push 1 seen))
  (test-lispect-restart-8d () (push 2 seen))) (reverse seen))))
(assert (eq :inner (restart-case (restart-case (invoke-restart 'test-lispect-restart-8d) (test-lispect-restart-8d () :inner)) (test-lispect-restart-8d () :outer))))
(assert (null (find-restart 'test-lispect-restart-8d)))
(assert (handler-case (progn (invoke-restart 'test-lispect-restart-8d) nil) (control-error () t)))
t
