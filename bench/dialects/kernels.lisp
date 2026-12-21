;;; -*- lexical-binding: t; -*-
;; Identical input for Common Lisp and Emacs Lisp.
(defun lp-squares (n)
  (let ((acc 0))
    (dotimes (i n)
      (setq acc (+ acc (* i i))))
    acc))

(defun lp-fib (n)
  (if (< n 2) n
    (+ (lp-fib (- n 1)) (lp-fib (- n 2)))))

(defun lp-lists (n)
  (let ((items nil) (acc 0))
    (dotimes (i n)
      (setq items (cons i items)))
    (dolist (v (mapcar #'1+ items))
      (setq acc (+ acc v)))
    acc))
