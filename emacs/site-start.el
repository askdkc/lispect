;;; site-start.el --- Lispect editor startup -*- lexical-binding: t; -*-

;; The bundle supplies its own native units. Do not start a second compiler
;; for the bytecode that loads them. Explicit native compilation still works.
(defvar native-comp-jit-compilation-deny-list)
(defvar package-archive-contents)
(defvar package-read-archive-hook)
(defvar lispect--startup-pattern (copy-sequence "\\`"))
(defvar lispect--startup-active nil)
(defvar lispect--bundled-lisp
  (expand-file-name "../Resources/lisp/" invocation-directory))

(defun lispect--finish-startup ()
  (setq lispect--startup-active nil)
  (remove-hook 'window-setup-hook #'lispect--finish-startup)
  (when (featurep 'comp-run)
    (setq native-comp-jit-compilation-deny-list
          (delq lispect--startup-pattern native-comp-jit-compilation-deny-list))))

(defun lispect--configure-jit ()
  (add-to-list 'native-comp-jit-compilation-deny-list
               (concat "\\`" (regexp-quote lispect--bundled-lisp)))
  (when lispect--startup-active
    (push lispect--startup-pattern native-comp-jit-compilation-deny-list)))

;; package.el scans the growing archive alist for every package. Index the
;; current read only. Leave version ordering and pinning to package.el.
(defun lispect--read-package-index (read-all &rest args)
  (if (not (equal package-read-archive-hook '(package-read-archive-contents)))
      (apply read-all args)
    (let* ((table (make-hash-table :test #'eq))
           (head nil)
           (index
            (lambda (append-entry desc alist)
              (if (not (and (eq alist head) (eq alist package-archive-contents)))
                  (funcall append-entry desc alist)
                (let* ((name (package-desc-name desc))
                       (entry (gethash name table)))
                  (if entry
                      (progn (funcall append-entry desc (list entry)) alist)
                    (setq head (funcall append-entry desc nil))
                    (puthash name (car head) table)
                    (setcdr head alist)
                    head))))))
      (advice-add 'package--append-to-alist :around index)
      (unwind-protect (apply read-all args)
        (advice-remove 'package--append-to-alist index)))))

;; Loading package descriptors and autoloads creates many short-lived
;; objects. Do not override a threshold chosen later by the user's init.
(defconst lispect--startup-gc-limit (* 64 1024 1024))
(defvar lispect--previous-gc-limit nil)
(defun lispect--restore-gc-limit ()
  (remove-hook 'after-init-hook #'lispect--restore-gc-limit)
  (when (and lispect--previous-gc-limit
             (= gc-cons-threshold lispect--startup-gc-limit))
    (setq gc-cons-threshold lispect--previous-gc-limit))
  (setq lispect--previous-gc-limit nil))

(defun lispect--prepare-startup ()
  (when (< gc-cons-threshold lispect--startup-gc-limit)
    (setq lispect--previous-gc-limit gc-cons-threshold
          gc-cons-threshold lispect--startup-gc-limit)
    (add-hook 'after-init-hook #'lispect--restore-gc-limit))
  (setq lispect--startup-active t)
  (add-hook 'window-setup-hook #'lispect--finish-startup 100)
  (with-eval-after-load 'comp-run (lispect--configure-jit))
  (with-eval-after-load 'package
    (advice-add 'package-read-all-archive-contents :around #'lispect--read-package-index)))

(unless noninteractive (lispect--prepare-startup))

;; Older Marginalia bytecode may call Compat's private Emacs 31 shim.
;; Compat intentionally omits that shim when the native API is present.
(with-eval-after-load 'marginalia
  (when (and (>= emacs-major-version 31)
             (fboundp 'seconds-to-string)
             (not (fboundp 'compat--seconds-to-string)))
    (defalias 'compat--seconds-to-string #'seconds-to-string)))

;; Keep the ELN tied to this bundle. Emacs -Q and --no-site-file bypass it.
(require 'replace)
(load (expand-file-name "lispect-commands.eln" (file-name-directory load-file-name))
      nil t t)
