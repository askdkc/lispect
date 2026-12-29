;;; library-loader.el --- Resolve compiled library functions -*- lexical-binding: t; -*-

(defvar lispect--library-units (make-hash-table :test #'eql))
(defvar lispect--loading nil)

(defun lispect--collect (name fn)
  (unless (and lispect--loading (symbolp name) (subr-native-elisp-p fn))
    (error "Invalid Lispect library registration %s" name))
  (setcdr lispect--loading (cons fn (cdr lispect--loading))))

(defun lispect--fn (unit index)
  (let ((functions (gethash unit lispect--library-units)))
    (unless functions
      (let ((lispect--loading (list unit))
            (load-history load-history))
        (load (expand-file-name
               (format "../Frameworks/native-lisp/%s/lispect/lib-%d.eln"
                       comp-native-version-dir unit)
               invocation-directory) nil t t)
        (setq functions (vconcat (nreverse (cdr lispect--loading))))
        (puthash unit functions lispect--library-units)))
    (aref functions index)))

(defun lispect--macro (unit index)
  ;; Create a fresh macro pair at the original defalias, including on reload.
  (cons 'macro (lispect--fn unit index)))

;; The byte optimizer needs the original instructions of defsubst even
;; for native functions. Only supply them for the exact installed subr.
(defvar lispect--dump-inlines (make-hash-table :test #'eq))
(defvar lispect--library-inlines nil)

(defun lispect--remember-inlines ()
  (mapatoms
   (lambda (sym)
     (when (and (eq (get sym 'byte-optimizer) 'byte-compile-inline-expand)
                (byte-code-function-p (symbol-function sym)))
       (puthash sym (cons nil (symbol-function sym)) lispect--dump-inlines)))))

(defun lispect--bind-inlines ()
  (maphash (lambda (sym pair) (setcar pair (symbol-function sym)))
           lispect--dump-inlines))

(defun lispect--read-inlines ()
  (let ((table (make-hash-table :test #'eq))
        (path (expand-file-name
               (format "../Frameworks/native-lisp/%s/lispect/inline.dat" comp-native-version-dir)
               invocation-directory)))
    (with-temp-buffer
      (set-buffer-multibyte nil)
      (insert-file-contents-literally path)
      (let ((root (expand-file-name "../Resources/lisp/" invocation-directory)))
        (while (not (eobp))
          (let* ((owner (read (current-buffer)))
                 (load-file-name (expand-file-name owner root))
                 (row (read (current-buffer)))
                 (sym (cadr (nth 3 row))) (fn (nth 4 row)))
            (unless (and (eq (nth 2 row) 'defalias) (symbolp sym) (byte-code-function-p fn))
              (error "Invalid Lispect inline template"))
            (puthash sym (list (car row) (cadr row) fn) table))
          (skip-chars-forward " \t\n"))))
    table))

(defun lispect--compiler-function (name)
  (let* ((fn (symbol-function name)) (key (bare-symbol name))
         (pair (gethash key lispect--dump-inlines)))
    (cond ((not (subr-native-elisp-p fn)) fn)
          ((eq (car pair) fn) (cdr pair))
          (t
           (unless lispect--library-inlines
             (setq lispect--library-inlines (lispect--read-inlines)))
           (let* ((row (gethash key lispect--library-inlines))
                  (bank (and row (gethash (car row) lispect--library-units))))
             (if (and bank (eq fn (aref bank (cadr row)))) (nth 2 row) fn))))))

;; Emacs serializes compiler state into source for a subprocess. Store
;; only the unit number, native entry name and captures in a closure,
;; since the printed representation of a subr cannot be read back.
(defvar lispect--inner-keys (make-hash-table :test #'eq))
(defvar lispect--inner-functions (make-hash-table :test #'equal))

(defun lispect--collect-inner (fn)
  (unless (and (integerp (car lispect--loading)) (subr-native-elisp-p fn))
    (error "Invalid Lispect inner function"))
  (let ((key (cons (car lispect--loading) (subr-name fn))))
    (puthash fn key lispect--inner-keys)
    (puthash key fn lispect--inner-functions)))

(defun lispect--resolve-inner (key)
  (let ((fn (gethash key lispect--inner-functions)))
    (unless fn
      ;; Dumped entries already exist at startup. A missing negative
      ;; key cannot name an on-demand file in the current installation.
      (when (< (car key) 0) (error "Unknown dumped Lispect closure %S" key))
      ;; A restored closure may be the first use of its unit.
      (lispect--fn (car key) 0)
      (setq fn (gethash key lispect--inner-functions)))
    (unless fn (error "Unknown Lispect closure %S" key))
    fn))

(defun lispect--call-inner (key &rest args)
  (apply (lispect--resolve-inner key) args))

(defun lispect--partial (fn &rest captures)
  (let ((key (gethash fn lispect--inner-keys)))
    (unless key (error "Unregistered Lispect closure"))
    (let ((spec (interactive-form fn)))
      (if (not spec)
          (apply #'apply-partially #'lispect--call-inner key captures)
        ;; Forward the interactive call directly to the native body.
        ;; An ordinary apply-partially wrapper loses that information.
        (cconv--interactive-helper
         (lambda (&rest args)
           (apply (if (called-interactively-p 'any) #'funcall-interactively #'funcall)
                  (lispect--resolve-inner key) (append captures args)))
         (cadr spec))))))
