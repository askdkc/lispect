; Exercise a strict module and the same original source in clean processes.
(defun check-call ((cmd node)) str
  (let ((r (run-process cmd "")))
    (unless (= (tag r) "0") (error (tag (at r 1))))
    (tag (at r 0))))
(defun check-library ((path str) (native bool)) str
  (let ((cmd (node "emacs")))
    (push! cmd (node "-Q")) (push! cmd (node "--batch"))
    (push! cmd (node "--module-assertions"))
    (push! cmd (node "--eval"))
    (push! cmd (node (cat "(progn (require 'cl-lib) "
      (cat (if native
            "(module-load (expand-file-name (pop command-line-args-left)))
             (dolist (name '(lp-acc lp-exit lp-err lp-buf lp-factory lp-index lp-narrow
                             lp-kind lp-template lp-arguments lp-position lp-match))
               (unless (module-function-p (symbol-function name)) (error \"host fallback: %S\" name)))"
            "(load (expand-file-name (pop command-line-args-left)) nil t t)")
      "(let ((counter (lp-factory 3)))
         (garbage-collect)
         (prin1 (list (funcall counter 7) (funcall counter 1) (lp-index '(1 2 3))
                      (lp-acc 6 5 4 8) (lp-exit t) (lp-exit nil) (lp-err) (lp-buf)
                      (lp-narrow) (command-modes 'lp-narrow) (macroexpand '(lp-add 1 2 3))
                      (lp-template 3) (mapcar #'lp-kind '(a 33 nil)) (lp-arguments 8)
                      (lp-position) (lp-match)))))"))))
    (push! cmd (node path)) (check-call cmd)))
(let ((cmd (node (arg 0))) (source "tests/emacs-module.el"))
  (push! cmd (node "build")) (push! cmd (node source))
  (push! cmd (node (arg 1))) (push! cmd (node (arg 2)))
  (print (check-call cmd))
  (let ((expected (check-library source false)) (actual (check-library (arg 1) true)))
    (print actual) (unless (= expected actual) (error (cat "expected " expected)))))
