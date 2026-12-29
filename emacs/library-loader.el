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
