
;; Host-facing paths exercised by loader.lisp and tools-for-build/ucd.lisp.
(let* ((source (make-pathname :directory '(:absolute "private" "src" "tools-for-build")))
       (relative (make-pathname :directory '(:relative :up "output" "ucd")))
       (output (merge-pathnames relative source)))
  (assert (equal (namestring output) "/private/src/tools-for-build/../output/ucd/"))
  (prin1 (namestring output))
  (terpri))
(let ((events nil) (saved nil))
  (let ((values (multiple-value-list
                  (restart-case
                      (unwind-protect
                          (progn
                            (setq saved (find-restart 'accept))
                            (invoke-restart saved 6 7))
                        (push :cleanup events))
                    (accept (a b)
                      :report "Use the supplied values."
                      (assert (null (find-restart 'accept)))
                      (push :handler events)
                      (values (+ a b) (* a b)))))))
    (assert (equal values '(13 42)))
    (assert (equal events '(:handler :cleanup)))
    (assert (handler-case (progn (invoke-restart 'accept) nil) (control-error () t)))
    (prin1 (list values events))
    (terpri)))
(assert (eq :inner (restart-case (restart-case (invoke-restart 'use-it)
                                    (use-it () :inner)) (use-it () :outer))))
(assert (eq :normal (restart-case :normal (abort-build () :bad))))
(assert (eq :outer
            (restart-case (restart-case (invoke-restart 'use-it)
                            (use-it () :test (lambda (c) (declare (ignore c)) nil) :inner))
              (use-it () :outer))))
t
