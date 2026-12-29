;;; preload-check.el --- Inspect real bytecode bindings at site-load -*- lexical-binding: t; -*-

;; Both selection passes ask for the defining file of actual Lisp
;; functions, never autoloads or native file names. Match symbol-file's
;; defun branch, including names recorded under define-symbol-props.
(defun lispect-preload-owners (history)
  (let ((table (make-hash-table :test #'eq)))
    ;; Newer rows overwrite older ones. Store the row itself so that a
    ;; definition with no file also shadows an older file-backed one.
    (dolist (row (reverse history))
      (dolist (entry (cdr row))
        (when (eq (car-safe entry) 'defun)
          (puthash (cdr entry) row table)))
      (dolist (name (alist-get 'defun (alist-get 'define-symbol-props (cdr row))))
        (puthash name row table)))
    (cons history table)))

(defun lispect-preload-owner (name owners)
  ;; Normalization can autoload a new library in the bootstrap process.
  (unless (eq load-history (car owners))
    (let ((updated (lispect-preload-owners load-history)))
      (setcar owners (car updated))
      (setcdr owners (cdr updated))))
  (car (gethash name (cdr owners))))

(defun lispect-preload-match-p (row owners)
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
         (equal (lispect-preload-owner name owners) (concat (cadr row) "c")))))

(defun lispect-select-preloads ()
  (let ((rows (with-temp-buffer
                (insert-file-contents "../functions.sexp")
                (read (current-buffer))))
        (coding-system-for-write 'utf-8-unix)
        (print-length nil) (print-level nil) (print-escape-newlines t) (print-escape-control-characters t)
        (owners (lispect-preload-owners load-history))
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
        (when (lispect-preload-match-p row owners)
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
            (when (and name (not (gethash name seen)))
              (let ((row (list name file (car (read-from-string (nth 3 fields))))))
                (when (lispect-preload-match-p row owners)
                  (puthash name t seen)
                  (push (cons (car fields) row) matches)))))
          (forward-line 1))
        (with-temp-file "../unbound.txt"
          (dolist (index unbound) (insert index "\n")))
        (with-temp-file "../captured.tsv"
          (dolist (match (nreverse matches))
            (insert (car match) "\t")
            (prin1 (cdr match) (current-buffer)) (insert "\n"))))))
  (kill-emacs 0))
