;;; -*- lexical-binding: t; -*-
(require 'cl-lib)
(module-load (expand-file-name (pop command-line-args-left)))
(cl-assert (= 0 (lp-retire-probe)))
(cl-assert (eq t (thread-join (make-thread (lambda () (lp-retire-probe t))))))
(dotimes (_ 4) (garbage-collect))
(cl-assert (= 256 (lp-retire-probe)))
(princ "128 user pointers and 128 module functions finalized exactly once\n")
