; Verify the selected source-host declarations without writing the final
; late-globaldb.lisp TLS file. Run before advancing past GLOBALS.
(in-package "SB-COLD")
(defun lispect-tls-info (form)
  (mapcar (lambda (key) (multiple-value-list (sb-int:info :variable key (second form))))
          '(:wired-tls :always-bound)))

(defun lispect-check-tls-source (&optional (source "src/code/globals.lisp"))
  (let* ((forms (lispect-tls-forms source))
         (before (mapcar #'lispect-tls-info forms))
         (data (lispect-tls-snapshot forms)))
    (assert (and data (equal (mapcar #'second forms) (mapcar #'cdr data))))
    (assert (equal data (lispect-tls-snapshot forms)))
    (assert (equal before (mapcar #'lispect-tls-info forms)))
    data))

(defun lispect-check-cold-tls (&optional (source "src/code/globals.lisp"))
  (let ((data (lispect-check-tls-source source)))
    (destructuring-bind (prefix objects next names bindings)
        *lispect-cold-continuation*
      (declare (ignore prefix objects next))
      (progv names bindings
        (dolist (pair data)
          (assert (get (cdr pair) 'sb-fasl::cold-intern-info))
          (assert (= (car pair) (sb-fasl::get-symbol-tls-index (cdr pair)))))
        (mapcar #'car data)))))

(defun lispect-check-tls-plan (path)
  (let* ((initial (lispect-check-tls-source))
         (all (lispect-check-tls-source path))
         (step sb-vm:n-word-bytes))
    (assert (equal initial (subseq all 0 (length initial))))
    (loop for (a b) on all while b
          do (assert (= (+ (car a) step) (car b))))
    (list (length all) (caar all) (car (car (last all))))))
