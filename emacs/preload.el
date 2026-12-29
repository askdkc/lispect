;;; preload.el --- Extract expanded bootstrap definitions -*- lexical-binding: t; -*-

(load (expand-file-name "library-forms.el" (file-name-directory load-file-name)) nil t t)

(defun lispect-definition (name fn)
  (let ((args (aref fn 0)) (body (aref fn 1)) (env (aref fn 2))
        (lispect--specials nil)
        (lispect--inline-getters t)
        (signature (lispect-signature fn))
        (doc (and (> (length fn) 4) (aref fn 4))))
    ;; Capturing native functions use this Emacs function for partial
    ;; application. Compiling it in terms of itself would recurse.
    (when (and (not (eq name 'apply-partially)) (lispect-name-p name) signature
               (<= (length fn) 6) (or (= (length fn) 3) (null (aref fn 3)))
               (memq t env) (seq-every-p #'symbolp env)
               (lispect-arguments-p args env)
               (or (null doc) (and (stringp doc) (lispect-literal-p doc)))
               body (proper-list-p body)
               (setq body (lispect-normalize-body body args env))
               (not (and (stringp (car body)) (cdr body)))
               (seq-every-p (lambda (x) (lispect-expr-p x env)) body))
      (let ((source (symbol-file name 'defun)))
        (when (and source (string-prefix-p (car load-path) source)
                   (string-suffix-p ".el" source))
          ;; Keep argument names in the same form as byte-compile-lambda.
          (when args (setq doc (help-add-fundoc-usage doc args)))
          (when (nth 1 signature) (push (lispect-command-form signature) body))
          (setq body (lispect-with-specials body))
          (list name (file-relative-name source (car load-path)) signature
                (cons 'defun (cons name (cons args (if doc (cons doc body) body))))))))))

(let ((dir (pop command-line-args-left)) defs
      (print-length nil) (print-level nil) (print-quoted nil)
      (print-escape-newlines t) (print-escape-control-characters t)
      (coding-system-for-write 'utf-8-unix))
  (mapatoms (lambda (s)
              (let ((fn (symbol-function s)))
                (when (interpreted-function-p fn)
                  (let ((row (lispect-definition s fn)))
                    (when row (push row defs)))))))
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
