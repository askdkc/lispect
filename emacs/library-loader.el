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

(defun lispect--call-inner (key &rest args)
  (let ((fn (gethash key lispect--inner-functions)))
    (unless fn
      ;; Dumped entries already exist at startup. A missing negative
      ;; key cannot name an on-demand file in the current installation.
      (when (< (car key) 0) (error "Unknown dumped Lispect closure %S" key))
      ;; A restored closure may be the first use of its unit.
      (lispect--fn (car key) 0)
      (setq fn (gethash key lispect--inner-functions)))
    (unless fn (error "Unknown Lispect closure %S" key))
    (apply fn args)))

(defun lispect--partial (fn &rest captures)
  (let ((key (gethash fn lispect--inner-keys)))
    (unless key (error "Unregistered Lispect closure"))
    (apply #'apply-partially #'lispect--call-inner key captures)))
