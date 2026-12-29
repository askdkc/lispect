;;; emacs-inventory.el --- Account for installed top-level definitions -*- lexical-binding: t; -*-

;; Read the actual packaged files without running their top-level forms.
;; Generated definitions (e.g. generic functions) can be present in the
;; dump even when there is no corresponding direct defalias in the file.
(let* ((tree (file-name-as-directory (expand-file-name (pop command-line-args-left))))
       (selection (pop command-line-args-left))
       (output (pop command-line-args-left))
       (init-output (getenv "LISPECT_INIT_AUDIT"))
       (bootstrap (and (equal (car command-line-args-left) "--bootstrap-scan")
                       (pop command-line-args-left)))
       (index 0) initializers
       (preloads (make-hash-table :test #'equal))
       (print-escape-newlines t) (print-escape-control-characters t)
       (print-escape-multibyte t) (print-escape-nonascii t)
       (coding-system-for-write 'utf-8-unix) rows)
  (with-temp-buffer
    (insert-file-contents selection)
    (while (not (eobp))
      (let ((row (read (current-buffer))))
        (puthash (cons (cadr row) (car row))
                 (cons index (if (eq (nth 3 (nth 2 row)) 'macro) 'macro 'function)) preloads)
        (setq index (1+ index)))
      (forward-line 1)))
  (dolist (path (directory-files-recursively tree "\\.elc\\'"))
    (let ((load-file-name path) (file (substring path (length tree) -1)))
      (with-temp-buffer
        (set-buffer-multibyte nil)
        (insert-file-contents-literally path)
        (condition-case nil
            (while t
              (let ((form (read (current-buffer))))
                (when init-output
                  (let* ((variable (memq (car-safe form) '(defvar defconst)))
                         (value (if variable (nth 2 form) form)))
                    (when (eq (car-safe value) 'byte-code)
                      (error "Untranslated initializer in %s at %s" file (point)))
                    ;; The compiler emits this load policy directly in its
                    ;; file header, outside the library instruction stream.
                    (unless (or (eq (car-safe form) 'defalias)
                                (equal form '(when (boundp 'comp--no-native-compile)
                                               (puthash load-file-name t comp--no-native-compile)))
                                (memq (car-safe value) '(lispect--i lispect--b quote))
                                (and (atom value)
                                     (or (not (symbolp value)) (memq value '(t nil))
                                         (keywordp value))))
                      (error "Untranslated file-level expression in %s at %s: %S"
                             file (point) (car-safe value)))
                    (when (memq (car-safe value) '(lispect--i lispect--b))
                      (unless (and (natnump (nth 1 value)) (natnump (nth 2 value))
                                   (if (eq (car value) 'lispect--b)
                                       (and (length= value 5) (vectorp (nth 3 value))
                                            (natnump (nth 4 value)))
                                     (length= value 3)))
                        (error "Invalid initializer in %s at %s" file (point)))
                      (push (format "%s\t%d\t%d\t%d\n" file (nth 1 value) (nth 2 value)
                                    (if (eq (car value) 'lispect--b) 1 0))
                            initializers))))
                (when (eq (car-safe form) 'defalias)
                  (let* ((name (if (eq (car-safe (cadr form)) 'quote) (cadr (cadr form))
                                 (cadr form)))
                         (key (cons file name)) (body (nth 2 form))
                         (entry (gethash key preloads))
                         (kind (cond ((eq (car-safe body) 'lispect--p)
                                      (unless (and (not bootstrap) entry (length= body 2)
                                                   (eql (nth 1 body) (car entry)))
                                        (error "Wrong Lispect preload slot for %S in %s" name file))
                                      (remhash key preloads)
                                      (if (eq (cdr entry) 'macro) "preloaded-macro" "preloaded"))
                                     ((eq (car-safe body) 'lispect--fn) "library")
                                     ((eq (car-safe body) 'lispect--macro) "library-macro")
                                     ((byte-code-function-p body)
                                      (if (not (and bootstrap (eq (cdr entry) 'function))) "bytecode"
                                        (remhash key preloads) "preloaded"))
                                     ((eq (car-safe (car-safe (cdr-safe body))) 'macro)
                                      (if (not (and bootstrap (eq (cdr entry) 'macro))) "macro"
                                        (remhash key preloads) "preloaded-macro"))
                                     ((and (eq (car-safe body) 'quote)
                                           (length= body 2) (symbolp (cadr body))) "alias")
                                     ((symbolp body) "variable")
                                     (t "other"))))
                    (when (and (not bootstrap) entry (member kind '("bytecode" "macro")))
                      (error "Bytecode retained for native preload %S in %s" name file))
                    (push (format "%s\t%s\t%S\n" kind file name) rows)))))
          (end-of-file nil)))))
  (maphash (lambda (key _)
             (push (format "dump-only\t%s\t%S\n" (car key) (cdr key)) rows))
           preloads)
  (when init-output
    (with-temp-file init-output
      (dolist (line (nreverse initializers)) (insert line))))
  (with-temp-file output
    (dolist (line (sort rows #'string<)) (insert line))))
