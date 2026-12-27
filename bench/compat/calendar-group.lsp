; Run only these ANSI files from an isolated checkout.
(load "gclload1.lsp")
(in-package :cl-test)
(load "environment/sleep.lsp")
(load "environment/decode-universal-time.lsp")
(rt:do-tests)
(format t "~&CALENDAR-RESULT ~D ~D~%" (length rt::*passed-tests*) (length rt::*failed-tests*))
(dolist (x rt::*failed-tests*) (format t "~&FAIL ~A~%" x))
(null rt::*failed-tests*)
