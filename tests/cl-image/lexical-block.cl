; SBCL src/compiler/ir1opt.lisp CONSTANT-FOLD-CALL uses (RETURN)
; from a callback invoked under another loop in MAP-REFS.
(defun pass-refs (fn)
  (dolist (item '(1 2)) (funcall fn item)))
(defun all-read-only-p ()
  (block nil
    (pass-refs (lambda (item) (unless (evenp item) (return nil))))
    t))
(assert (null (all-read-only-p)))
(assert (equal (multiple-value-list
                 (block out
                   (let ((f (lambda () (return-from out (values 3 7)))))
                     (block out (funcall f))
                     :miss))) '(3 7)))
(assert (equal (block nil
                 (list (loop repeat 2 do (return :loop))
                       (dolist (x '(1 2)) (return x))
                       (do () (nil) (return :do)))) '(:loop 1 :do)))
(defun nested-call (fn)
  (if fn (funcall fn)
      (progn (nested-call (lambda () (return-from nested-call :outer)))
             :miss)))
(assert (eq (nested-call nil) :outer))
t
