; Adapted from pinned SBCL tools-for-build/ucd.lisp. See compiler/sbcl/COPYING and CREDITS.
(in-package :cl-user)
(defun split-string (line character)
  (loop for prev-position = 0 then (1+ position)
     for position = (position character line :start prev-position)
     collect (subseq line prev-position position)
     do (unless position
          (loop-finish))))

(defun parse-codepoints (string &key (singleton-list t))
  "Gets a list of codepoints out of 'aaaa bbbb cccc', stripping surrounding space"
  (let ((list (mapcar
              (lambda (s) (parse-integer s :radix 16))
              (remove "" (split-string string #\Space) :test #'string=))))
    (if (not (or (cdr list) singleton-list)) (car list) list)))



(defun capture-value (x) (lambda (y) (+ x y)))
(defun local-function (x) (flet ((plus-one (y) (+ y 1))) (plus-one x)))
(defun local-recursion (x)
  (labels ((sum-down (n) (if (zerop n) 0 (+ n (sum-down (1- n))))))
    (sum-down x)))
t
