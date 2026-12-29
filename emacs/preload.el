;;; preload.el --- Extract expanded bootstrap definitions -*- lexical-binding: t; -*-

(load (expand-file-name "library-forms.el" (file-name-directory load-file-name)) nil t t)

(load (expand-file-name "preload-check.el" (file-name-directory load-file-name)) nil t t)

(defun lispect-definition (name fn owners)
  (let ((args (aref fn 0)) (body (aref fn 1)) (env (aref fn 2))
        (lispect--specials nil)
        (lispect--inline-getters t)
        (signature (lispect-signature fn)) command normalized
        (doc (and (> (length fn) 4) (aref fn 4))))
    ;; Use the cconv expansion for apply-partially so its body receives
    ;; the same indexed captures as other compiled library functions.
    (when (and (not (eq name 'apply-partially)) (lispect-name-p name) signature
               (<= (length fn) 6) (or (= (length fn) 3) (null (aref fn 3)))
               (memq t env) (seq-every-p #'symbolp env)
               (or (not (nth 1 signature))
                   (setq command (lispect-command-form
                                  signature (append (interactive-form fn) (command-modes fn)) env)))
               (or (null doc) (and (stringp doc) (lispect-literal-p doc)))
               body (proper-list-p body)
               (proper-list-p args)
               (setq normalized (lispect-normalize-function args body env))
               (lispect-arguments-p (car normalized) env)
               (setq body (cdr normalized))
               (not (and (stringp (car body)) (cdr body)))
               (seq-every-p (lambda (x) (lispect-expr-p x env)) body))
      (let ((source (lispect-preload-owner name owners)))
        (when (and source (string-prefix-p (car load-path) source)
                   (string-suffix-p ".el" source))
          ;; Keep argument names in the same form as byte-compile-lambda.
          (when args (setq doc (help-add-fundoc-usage doc args)))
          (when command (push command body))
          (setq body (lispect-with-specials body))
          (list name (file-relative-name source (car load-path)) signature
                (cons 'defun (cons name (cons (car normalized) (if doc (cons doc body) body))))))))))

(defun lispect-preload-docs (dir defs)
  ;; Some mode macros add help only during byte compilation. Use that
  ;; documentation only for the very same source, signature and body.
  (let ((sites (expand-file-name "sites" dir)) (index (make-hash-table :test 'equal)))
    (dolist (row defs)
      (let ((form (nth 3 row)))
        (when (and (stringp (nth 3 form)) (nthcdr 4 form))
          (puthash (cons (cadr row) (symbol-name (car row))) form index))))
    (when (file-directory-p sites)
      (dolist (file (directory-files sites t "\\.tsv\\'"))
        (with-temp-buffer
          (insert-file-contents file)
          (while (re-search-forward "^\\([^\t\n]+\\)\t\\([^\t\n]+\\)\t" nil t)
            (let ((form (gethash (cons (match-string 1) (match-string 2)) index)))
              (when form
                (let* ((line (buffer-substring-no-properties (point) (line-end-position)))
                       (compiled (car (read-from-string (nth 4 (split-string line "\t"))))))
                  (when (and (eq (car-safe compiled) 'defun)
                             (eq (nth 1 form) (nth 1 compiled))
                             (equal (nth 2 form) (nth 2 compiled))
                             (stringp (nth 3 compiled))
                             (equal (nthcdr 4 form) (nthcdr 4 compiled)))
                    (setcar (nthcdr 3 form) (nth 3 compiled))))))
            (forward-line 1)))))))

(let ((dir (pop command-line-args-left)) defs
      (owners (lispect-preload-owners load-history))
      (print-length nil) (print-level nil) (print-quoted nil)
      (print-escape-newlines t) (print-escape-control-characters t)
      (coding-system-for-write 'utf-8-unix))
  (mapatoms (lambda (s)
              (let ((fn (symbol-function s)))
                (when (interpreted-function-p fn)
                  (let ((row (lispect-definition s fn owners)))
                    (when row (push row defs)))))))
  (lispect-preload-docs dir defs)
  (setq defs (sort defs (lambda (a b) (string< (car a) (car b)))))
  (with-temp-file (expand-file-name "functions.el" dir)
    (insert ";;; -*- lexical-binding: t; -*-\n")
    (dolist (row defs)
      (let ((form (nth 3 row)))
        (insert "(defun " (symbol-name (car row)) " "
                (if (nth 2 form) (prin1-to-string (nth 2 form)) "()"))
        (dolist (x (cdddr form)) (insert " " (prin1-to-string x)))
        (insert ")\n"))))
  (with-temp-file (expand-file-name "functions.sexp" dir)
    (prin1 (mapcar (lambda (row) (butlast row)) defs) (current-buffer))))
