;;; Verify actual startup, without explicitly loading the command ELN.  -*- lexical-binding: t; -*-
(require 'cl-lib)
(load (expand-file-name "emacs-unit-path.el" (file-name-directory load-file-name)) nil t t)
(let ((unit (expand-file-name "../site-lisp/lispect-commands.eln" data-directory)))
  (cl-assert (lispect-test-same-path-p unit (pop command-line-args-left)))
  (let ((enabled (equal (pop command-line-args-left) "enabled")))
    (cl-assert (eq enabled (not (null site-run-file)))))
  (dolist (name '(move-beginning-of-line move-end-of-line back-to-indentation
                  delete-horizontal-space delete-space--internal count-words
                  count-lines how-many replace-string-in-region))
    (let* ((fn (symbol-function name))
           (loaded (and (native-comp-function-p fn)
                        (lispect-test-same-path-p unit (native-comp-unit-file
                                          (subr-native-comp-unit fn))))))
      (cl-assert (eq (not (null loaded)) (not (null site-run-file))))))
  (with-temp-buffer
    (insert "  abc def")
    (back-to-indentation)
    (cl-assert (= (point) 3))
    (cl-assert (= 2 (count-words (point-min) (point-max))))
    (delete-horizontal-space)
    (cl-assert (equal (buffer-string) "abc def"))))
