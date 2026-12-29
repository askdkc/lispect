;;; emacs-unit-path.el --- Check local bundle identity -*- lexical-binding: t; -*-

(defun lispect-test-same-path-p (expected actual)
  ;; Emacs 31 file-equal-p compares access times on Darwin. A concurrent
  ;; read between stat calls can change that timestamp on the same inode.
  (let* ((left (directory-file-name (file-truename expected)))
         (right (directory-file-name (file-truename actual)))
         (a (file-attributes left))
         (b (file-attributes right)))
    (and a b (equal left right)
         (equal (file-attribute-file-identifier a)
                (file-attribute-file-identifier b)))))

(defun lispect-test-signature (fn)
  ;; Computed arguments must be prepared by a nullary native function
  ;; owned by the same unit, not by evaluating the old bytecode.
  (let ((spec (interactive-form fn)))
    (when (consp (cadr spec))
      (let* ((expr (cadr spec)) (thunk (cadr expr)))
        (cl-assert (and (eq (car expr) 'funcall) (= (length expr) 2)
                        (subrp thunk) (subr-native-elisp-p thunk)
                        (eq (subr-native-comp-unit fn) (subr-native-comp-unit thunk))
                        (equal (func-arity thunk) '(0 . 0))))
        (setq spec '(interactive :lispect-computed))))
    (list (func-arity fn) spec (command-modes fn))))
