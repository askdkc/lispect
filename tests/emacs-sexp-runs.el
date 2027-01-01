;;; emacs-sexp-runs.el --- Compare grouped sexp motion with single steps -*- lexical-binding: t; -*-
(require 'ert)

(defun lp-sexp-result (start count single)
  ;; One step never uses the repeated-list shortcut.  Retain the complete
  ;; scan-error data so that a wrong last-good position also fails.
  (condition-case err
      (if single
          (let ((pos start))
            (while (and pos (> count 0))
              (setq pos (scan-sexps pos 1)
                    count (1- count)))
            pos)
        (scan-sexps start count))
    (scan-error err)))

(defun lp-check-sexps (start counts)
  (let ((saved (point)))
    (dolist (n counts)
      (should (equal (lp-sexp-result start n nil)
                     (lp-sexp-result start n t)))
      (should (= (point) saved)))))

(ert-deftest lp-sexp-runs-mixed ()
  (dolist (unit '("(a)" " (λ \"a)\")" "\n; 語\n'(a [b c])" "(a ; )\n (x))"
                  " (a ?\\) b)" " (a \"\\\"\" b)" " (a) 'x" " abc"))
    (with-temp-buffer
      (emacs-lisp-mode)
      (insert (apply #'concat (make-list 35 unit)) " (different (b))"
              (apply #'concat (make-list 35 unit)) " (unclosed")
      (syntax-propertize (point-max))
      (lp-check-sexps 1 '(1 2 3 4 7 8 9 16 31 32 33 35 36 37 70 71 72 150)))))

(ert-deftest lp-sexp-runs-gap-and-narrowing ()
  (dolist (multi '(nil t))
    (with-temp-buffer
      (set-buffer-multibyte multi)
      (emacs-lisp-mode)
      (insert "xx" (apply #'concat (make-list 65 (if multi "(あ)" "(x)"))) "yy")
      (narrow-to-region 3 (- (point-max) 2))
      (dolist (pos '(3 4 5 6 7 9 46 98 193 198))
        (goto-char pos)
        (insert "z")
        (delete-char -1)
        (lp-check-sexps 3 '(3 16 63 64 65 66)))
      (narrow-to-region 3 (1- (point-max)))
      (lp-check-sexps 3 '(63 64 65 66)))))

(ert-deftest lp-sexp-runs-property-boundary ()
  (with-temp-buffer
    ;; Keep explicit properties intact instead of regenerating them.
    (insert (apply #'concat (make-list 64 "(x)")))
    (let ((parse-sexp-lookup-properties t))
      ;; Unchanged bytes, but one closing delimiter becomes a word.
      (put-text-property 48 49 'syntax-table (string-to-syntax "w"))
      (should-error (scan-sexps 1 16) :type 'scan-error)
      (lp-check-sexps 1 '(3 15 16 17 32 64))
      (remove-text-properties 48 49 '(syntax-table nil))
      (should (= (scan-sexps 1 64) (point-max)))
      (let ((parse-sexp-lookup-properties nil))
        (lp-check-sexps 1 '(3 15 64 65))))))

(ert-deftest lp-sexp-runs-changed-input ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (insert (apply #'concat (make-list 100 "(x)")))
    (should (= (scan-sexps 1 100) (point-max)))
    (goto-char 149)
    (delete-char 1)
    (insert "(")
    (should-error (scan-sexps 1 100) :type 'scan-error)
    (lp-check-sexps 1 '(48 49 50 51 99 100))
    (delete-char -1)
    (insert "x")
    (should (= 1 (scan-sexps (point-max) -100)))
    (should (= (point-max) (scan-sexps 1 100)))))

(ert-deftest lp-sexp-runs-intervals-and-polls ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (insert (apply #'concat (make-list 32769 "(a)")))
    (let ((syntax-propertize-chunk-size 1024))
      (should (= (point-max) (scan-sexps 1 32769)))
      (should (>= syntax-propertize--done (1- (point-max)))))
    (should (= 65536 (scan-sexps 1 21845)))
    (should (= 65539 (scan-sexps 1 21846)))
    (should-not (scan-sexps 1 32770))
    (should (= (point-max) (scan-lists 1 32769 0)))))

(ert-deftest lp-sexp-runs-long-comment ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (insert (apply #'concat (make-list 5 (concat ";" (make-string 65537 ?a) "\n(x)"))))
    (syntax-propertize (point-max))
    (lp-check-sexps 1 '(3 4 5 6))))

(ert-deftest lp-sexp-runs-lazy-properties ()
  (with-temp-buffer
    (insert (apply #'concat (make-list 256 "(x)")))
    (setq-local parse-sexp-lookup-properties t)
    (setq-local syntax-propertize-extend-region-functions nil)
    (let ((syntax-propertize-chunks 32)
          (syntax-propertize-chunk-size 32)
          (calls 0))
      (setq-local syntax-propertize-function
                  (lambda (beg end)
                    (cl-incf calls)
                    (when (and (<= beg 384) (< 384 end))
                      (put-text-property 384 385 'syntax-table (string-to-syntax "w")))))
      (should-error (scan-sexps 1 256) :type 'scan-error)
      (should (> calls 1))
      (lp-check-sexps 1 '(126 127 128 129 256)))))

(ert-deftest lp-sexp-runs-custom-table ()
  (with-temp-buffer
    (let* ((parent (copy-syntax-table))
           (table (make-syntax-table parent)))
      (set-syntax-table table)
      (modify-syntax-entry ?@ "(!" parent)
      (modify-syntax-entry ?! ")@" parent)
      (insert (apply #'concat (make-list 100 "@a!")))
      (should (= (point-max) (scan-sexps 1 100)))
      (modify-syntax-entry ?! "w" parent)
      (should-error (scan-sexps 1 100) :type 'scan-error)
      (modify-syntax-entry ?! ")@" table)
      (lp-check-sexps 1 '(3 15 63 100 101)))))
