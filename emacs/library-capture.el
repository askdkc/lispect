;;; library-capture.el --- Record expanded function sites -*- lexical-binding: t; -*-

(require 'bytecomp)
(load (expand-file-name "library-forms.el" (file-name-directory load-file-name)) nil t t)
(defvar lispect--candidate nil)
(defvar lispect--sites nil)
(defvar lispect--optimized nil)
(defvar lispect--macro-site nil)

(defun lispect--capture-lambda (old name macro args body rest)
  (let ((lispect--inline-names nil)
        (lispect--optimized nil)
        (lispect--macro-site macro)
        (lispect--normal-calls nil)
        (lispect--candidate
         (and lexical-binding (not rest)
              (not (bound-and-true-p no-native-compile))
              (consp body) (proper-list-p args)
              (list name args body))))
    (funcall old name macro args body rest)))

(defun lispect--capture-inline (old form)
  (let ((result (funcall old form)))
    (when (and lispect--candidate (symbolp (car-safe form))
               (byte-code-function-p (car-safe result)))
      (let ((name (bare-symbol (car form))))
        (push (cons (car result) name) lispect--inline-names)))
    result))

(defun lispect--capture-optimized (old form &rest args)
  ;; Only the outer function has this exact body tail. In particular an
  ;; interactive spec or an inner lambda must not replace its definition.
  (let* ((body (nth 2 lispect--candidate))
         (body (if (and (cdr body) (stringp (car body))) (cdr body) body))
         (body (if (eq (car-safe (car body)) 'interactive) (cdr body) body))
         (outer (and body (eq (car-safe form) 'progn) (eq (cdr form) body)))
         (result (apply old form args)))
    (when outer (setq lispect--optimized (list result)))
    result))

(defun lispect--capture-call (form)
  ;; Includes forward references and autoloads that the byte compiler
  ;; actually emitted as calls after macro expansion and optimization.
  (when (and lispect--candidate (symbolp (car-safe form)))
    (push (bare-symbol (car form)) lispect--normal-calls)))

(defun lispect--print-form (form)
  ;; Both prompts and string literals in ethio-util.el can contain
  ;; Emacs characters beyond Unicode. Round-trip them through the reader.
  (let ((text (prin1-to-string form)))
    (if (string-match-p "[^\0-\U0010ffff]" text)
        (let ((print-escape-multibyte t)) (prin1-to-string form))
      text)))

(defun lispect--optimizer-lookup (expr)
  ;; byte-compile-inline-expand needs the compiler template when the
  ;; installed function has already become a native subr.
  (cond ((equal expr '(symbol-function name)) '(lispect--compiler-function name))
        ((or (not (consp expr)) (eq (car expr) 'quote)) expr)
        (t (cons (lispect--optimizer-lookup (car expr))
                 (lispect--optimizer-lookup (cdr expr))))))

(defun lispect--expanded-form (signature name args body)
  (let* ((env byte-compile-bound-variables)
         (lispect--has-declaration nil)
         (original-args args) accepted
         (lispect--converted t)
         (lispect--functions byte-compile-function-environment)
         (lispect--specials nil)
         (doc (and (cdr body) (stringp (car body)) (pop body)))
         (spec (when (eq (car-safe (car body)) 'interactive) (pop body)))
         (command (and spec (lispect-command-form signature spec env))))
    (let ((normalized (lispect-normalize-function args body env))
          (command-specials lispect--specials))
      ;; Source optimization can remove a dead compatibility branch
      ;; or alter the scope of a local defvar. Only use the optimizer
      ;; result for this exact body, retaining the command metadata.
      (setq accepted (and (not (and lispect--has-declaration lispect--optimized))
                          (seq-every-p (lambda (x) (lispect-expr-p x env))
                                       (cdr normalized))))
      (when (and (not accepted) lispect--optimized)
        (setq lispect--specials command-specials
              normalized (lispect-normalize-function
                          args (byte-run-strip-symbol-positions lispect--optimized) env)
              accepted (seq-every-p (lambda (x) (lispect-expr-p x env)) (cdr normalized))))
      (setq body (cdr normalized)
            args (car normalized)))
    (when (and signature (or (lispect-name-p name)
                             (lispect-escaped-name-p name)
                             (and lispect--macro-site (lispect-quoted-symbol-p name)))
               (or command (not (or spec (nth 1 signature))))
               (lispect-arguments-p args env)
               (or (null doc) (lispect-literal-p doc))
               accepted (not (and (stringp (car body)) (cdr body))))
      (when (and (eq name 'byte-compile-inline-expand)
                 (equal (file-name-nondirectory byte-compile-current-file) "byte-opt.el"))
        (setq body (lispect--optimizer-lookup body)))
      (when command (push command body))
      (setq body (lispect-with-specials body))
      (when original-args (setq doc (help-add-fundoc-usage doc original-args)))
      (let ((print-escape-newlines t) (print-escape-control-characters t)
            (print-length nil) (print-level nil) (print-quoted nil))
        (concat (if lispect--macro-site "(defmacro " "(defun ") (prin1-to-string name) " "
                (if args (prin1-to-string args) "()") " "
                (mapconcat #'lispect--print-form (if doc (cons doc body) body) " ") ")")))))

(defun lispect--site-function (definition)
  ;; The compiler emits a quoted (macro . FUNCTION) pair for macros.
  ;; Only unwrap the exact representation we can restore at defalias.
  (if (not lispect--macro-site) definition
    (when (and (eq (car-safe definition) 'quote) (length= definition 2)
               (eq (car-safe (cadr definition)) 'macro))
      (cdr (cadr definition)))))

(defun lispect--capture-output (old form)
  (let ((start (with-current-buffer byte-compile--outbuffer (point))))
    (prog1 (funcall old form)
      (when (and lispect--candidate (eq (car-safe form) 'defalias)
                 (byte-code-function-p (lispect--site-function (nth 2 form)))
                 (equal (nth 1 form) (list 'quote (bare-symbol (car lispect--candidate)))))
        (let* ((candidate (byte-run-strip-symbol-positions lispect--candidate))
               (signature (lispect-signature (lispect--site-function (nth 2 form))))
               (signature (if (and signature lispect--macro-site)
                              (append signature '(macro)) signature))
               (definition (apply #'lispect--expanded-form signature candidate)))
          (when definition
            (with-current-buffer byte-compile--outbuffer
              (let* ((bytes (encode-coding-string (buffer-substring-no-properties start (point))
                                                   'no-conversion))
                     (print-escape-newlines t) (print-escape-control-characters t)
                     (print-length nil) (print-level nil)
                     (path (file-relative-name byte-compile-current-file (getenv "LISPECT_TREE"))))
                (push (format "%s\t%s\t%d\t%d\t%s\t%s\t%s\n"
                              path (prin1-to-string (car candidate)) (1- (position-bytes start))
                              (length bytes) (secure-hash 'sha256 bytes)
                              (lispect--print-form signature) definition)
                      lispect--sites)))))))))

(defun lispect--write-sites ()
  (let ((coding-system-for-write 'utf-8-unix))
    (with-temp-file (getenv "LISPECT_SITES")
      (dolist (row (nreverse lispect--sites)) (insert row)))))

(advice-add 'byte-compile-inline-expand :around #'lispect--capture-inline)
(advice-add 'byte-optimize-one-form :around #'lispect--capture-optimized)
(advice-add 'byte-compile-normal-call :before #'lispect--capture-call)
(advice-add 'byte-compile-file-form-defmumble :around #'lispect--capture-lambda)
(advice-add 'byte-compile-output-file-form :around #'lispect--capture-output)
(add-hook 'kill-emacs-hook #'lispect--write-sites)
