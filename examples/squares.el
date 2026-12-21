;;; -*- lexical-binding: t; -*-
(defun square (x)
  "Return the square of X."
  (* x x))

(princ (format "%S\n" (mapcar #'square '(6 3037000500))))
