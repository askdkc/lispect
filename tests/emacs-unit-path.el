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
