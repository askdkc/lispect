;;; preload-check.el --- Inspect real bytecode bindings at site-load -*- lexical-binding: t; -*-

(defun lispect-preload-match-p (row)
  (let* ((name (car row)) (binding (symbol-function name))
         (macro (eq (nth 3 (nth 2 row)) 'macro))
         (fn (if macro (and (eq (car-safe binding) 'macro) (cdr binding)) binding)))
    (and (byte-code-function-p fn)
         (equal (list (func-arity fn)
                      (if (consp (cadr (interactive-form fn)))
                          '(interactive :lispect-computed)
                        (interactive-form fn))
                      (command-modes fn))
                (if macro (butlast (nth 2 row)) (nth 2 row)))
         (equal (symbol-file name 'defun) (concat (cadr row) "c")))))

(let ((rows (with-temp-buffer
              (insert-file-contents "../functions.sexp")
              (read (current-buffer))))
      (coding-system-for-write 'utf-8-unix)
      (print-length nil) (print-level nil) (print-escape-newlines t) (print-escape-control-characters t)
      (seen (make-hash-table :test #'eq))
      (files (make-hash-table :test #'equal)))
  (with-temp-file "../preloaded.txt"
    (dolist (row load-history)
      (when (and (stringp (car row)) (string-suffix-p ".elc" (car row)))
        (let ((file (substring (car row) 0 -1)))
          (puthash file t files)
          (insert file "\n")))))
  (with-temp-file "../selected.sexp"
    (dolist (row rows)
      (when (lispect-preload-match-p row)
        (puthash (car row) t seen)
        (prin1 row (current-buffer)) (insert "\n"))))
  ;; Some definitions exist only after byte compilation and cconv.
  ;; Never intern names from libraries that weren't loaded into the dump.
  (with-temp-buffer
    (insert-file-contents "../candidates.tsv")
    (goto-char (point-min))
    (let (matches unbound)
      (while (not (eobp))
        (let* ((fields (split-string (buffer-substring (point) (line-end-position)) "\t"))
               (file (nth 1 fields))
               (sym (intern-soft (replace-regexp-in-string
                                  "\\\\\\(.\\)" "\\1" (nth 2 fields) t)))
               (name (and (gethash file files) sym)))
          (unless (and sym (fboundp sym))
            (push (car fields) unbound))
          (when (and name (not (eq name 'apply-partially)) (not (gethash name seen)))
            (let ((row (list name file (car (read-from-string (nth 3 fields))))))
              (when (lispect-preload-match-p row)
                (puthash name t seen)
                (push (cons (car fields) row) matches)))))
        (forward-line 1))
      (with-temp-file "../unbound.txt"
        (dolist (index unbound) (insert index "\n")))
      (with-temp-file "../captured.tsv"
        (dolist (match (nreverse matches))
          (insert (car match) "\t")
          (prin1 (cdr match) (current-buffer)) (insert "\n"))))))
(kill-emacs 0)
