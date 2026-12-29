;;; preload-check.el --- Inspect real bytecode bindings at site-load -*- lexical-binding: t; -*-

(let ((rows (with-temp-buffer
              (insert-file-contents "../functions.sexp")
              (read (current-buffer))))
      (coding-system-for-write 'utf-8-unix)
      (print-length nil) (print-level nil)
      selected)
  (dolist (row rows)
    (let* ((name (car row)) (fn (symbol-function name)))
      (when (and (byte-code-function-p fn) (not (commandp name))
                 (equal (func-arity fn) (nth 2 row))
                 (equal (symbol-file name 'defun)
                        (concat (cadr row) "c")))
        (push row selected))))
  (with-temp-file "../selected.sexp"
    (dolist (row (nreverse selected))
      (prin1 row (current-buffer)) (insert "\n"))))
(kill-emacs 0)
