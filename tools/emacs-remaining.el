;;; emacs-remaining.el --- Explain rejected Elisp definitions -*- lexical-binding: t; -*-

(defvar lispect-audit--reason nil)
(defvar lispect-audit--rows nil)

(defun lispect-audit--check (old expr env)
  (or (funcall old expr env)
      (progn
        (unless lispect-audit--reason
          (setq lispect-audit--reason
                (cond ((atom expr) (type-of expr))
                      ((symbolp (car expr)) (car expr))
                      (t 'computed-call))))
        nil)))

(defun lispect-audit--definition (old signature name args body)
  (let* ((lispect-audit--reason nil)
         (form (funcall old signature name args body)))
    (unless form
      (let ((reason (cond ((not signature) 'interactive-spec)
                          (lispect-audit--reason)
                          ((not (lispect-name-p name)) 'name)
                          ((not (lispect-arguments-p args byte-compile-bound-variables)) 'arguments)
                          (t 'definition))))
        (push (format "%s\t%S\t%S\n"
                      (file-relative-name byte-compile-current-file (getenv "LISPECT_TREE"))
                      name reason)
              lispect-audit--rows)))
    form))

(advice-add 'lispect-expr-p :around #'lispect-audit--check)
(advice-add 'lispect--expanded-form :around #'lispect-audit--definition)
(add-hook 'kill-emacs-hook
          (lambda ()
            (let ((coding-system-for-write 'utf-8-unix))
              (with-temp-file (concat (getenv "LISPECT_SITES") ".reasons")
                (dolist (row lispect-audit--rows) (insert row))))))
