;;; preload-check.el --- Inspect real bytecode bindings at site-load -*- lexical-binding: t; -*-

(let ((rows (with-temp-buffer
              (insert-file-contents "../functions.sexp")
              (read (current-buffer))))
      (coding-system-for-write 'utf-8-unix)
      (print-length nil) (print-level nil) (print-escape-newlines t) (print-escape-control-characters t)
      selected)
  (dolist (row rows)
    (let* ((name (car row)) (fn (symbol-function name)))
      (when (and (byte-code-function-p fn)
                 (equal (list (func-arity fn)
                              (if (consp (cadr (interactive-form fn)))
                                  '(interactive :lispect-computed)
                                (interactive-form fn))
                              (command-modes fn))
                        (nth 2 row))
                 (equal (symbol-file name 'defun)
                        (concat (cadr row) "c")))
        (push row selected))))
  (with-temp-file "../selected.sexp"
    (dolist (row (nreverse selected))
      (prin1 row (current-buffer)) (insert "\n"))))
(with-temp-file "../preloaded.txt"
  (dolist (row load-history)
    (when (and (stringp (car row)) (string-suffix-p ".elc" (car row)))
      (insert (substring (car row) 0 -1) "\n"))))
(kill-emacs 0)
