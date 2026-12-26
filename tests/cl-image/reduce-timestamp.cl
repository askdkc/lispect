(defun outputs-up-to-date (inputs outputs)
  (let ((min-output-stamp))
    (dolist (name outputs)
      (unless (probe-file name)
        (return-from outputs-up-to-date nil))
      (let ((time (file-write-date name)))
        (when (or (null min-output-stamp) (< time min-output-stamp))
          (setq min-output-stamp time))))
    (> min-output-stamp
       (reduce #'max inputs :key #'file-write-date))))

(assert (outputs-up-to-date '("input-a" "input-b") '("output-a" "output-b")))
(assert (not (outputs-up-to-date '("output-a") '("input-a"))))
(assert (not (outputs-up-to-date '("input-a") '("does-not-exist"))))
(format t "ACTUAL OUTPUTS-UP-TO-DATE OK~%")
t
