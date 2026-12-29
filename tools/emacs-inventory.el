;;; emacs-inventory.el --- Account for installed top-level definitions -*- lexical-binding: t; -*-

;; Read the actual packaged files without running their top-level forms.
;; Generated definitions (e.g. generic functions) can be present in the
;; dump even when there is no corresponding direct defalias in the file.
(let* ((tree (file-name-as-directory (expand-file-name (pop command-line-args-left))))
       (selection (pop command-line-args-left))
       (output (pop command-line-args-left))
       (preloads (make-hash-table :test #'equal))
       (print-escape-newlines t) (print-escape-control-characters t)
       (print-escape-multibyte t) (print-escape-nonascii t)
       (coding-system-for-write 'utf-8-unix) rows)
  (with-temp-buffer
    (insert-file-contents selection)
    (while (not (eobp))
      (let ((row (read (current-buffer))))
        (puthash (cons (cadr row) (car row))
                 (if (eq (nth 3 (nth 2 row)) 'macro) 'macro 'function) preloads))
      (forward-line 1)))
  (dolist (path (directory-files-recursively tree "\\.elc\\'"))
    (let ((load-file-name path) (file (substring path (length tree) -1)))
      (with-temp-buffer
        (set-buffer-multibyte nil)
        (insert-file-contents-literally path)
        (condition-case nil
            (while t
              (let ((form (read (current-buffer))))
                (when (eq (car-safe form) 'defalias)
                  (let* ((name (if (eq (car-safe (cadr form)) 'quote) (cadr (cadr form))
                                 (cadr form)))
                         (key (cons file name)) (body (nth 2 form))
                         (kind (cond ((eq (car-safe body) 'lispect--fn) "library")
                                     ((eq (car-safe body) 'lispect--macro) "library-macro")
                                     ((byte-code-function-p body)
                                      (if (not (eq (gethash key preloads) 'function)) "bytecode"
                                        (remhash key preloads) "preloaded"))
                                     ((eq (car-safe (car-safe (cdr-safe body))) 'macro)
                                      (if (not (eq (gethash key preloads) 'macro)) "macro"
                                        (remhash key preloads) "preloaded-macro"))
                                     ((and (eq (car-safe body) 'quote)
                                           (length= body 2) (symbolp (cadr body))) "alias")
                                     ((symbolp body) "variable")
                                     (t "other"))))
                    (push (format "%s\t%s\t%S\n" kind file name) rows)))))
          (end-of-file nil)))))
  (maphash (lambda (key _)
             (push (format "dump-only\t%s\t%S\n" (car key) (cdr key)) rows))
           preloads)
  (with-temp-file output
    (dolist (line (sort rows #'string<)) (insert line))))
