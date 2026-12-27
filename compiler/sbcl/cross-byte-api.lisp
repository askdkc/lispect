; Register the cross-host functions on the existing SB-XC package.
(defun xb-install ((s node)) unit
  (let ((xc (ci-package s "sb-xc")))
    (each (read-all "byte byte-size byte-position ldb ldb-test mask-field dpb deposit-field")
      (lambda ((name node)) unit
        (let ((key (ci-key (ci-export-name xc (tag name)))))
          (ci-put (at s 18) key (one "cross-byte" name))
          (when (ci-has " ldb dpb " (tag name))
            (let ((hook (cat "%compiler-macro:" key)))
              (ci-put (at s 18) hook (one "cross-byte-macro" name))
              (ci-put (at s 21) (cat "define-compiler-macro:" key) (one "builtin" (node hook))) (progn0)))
          (progn0))))
    (ci-put (at s 18) "sb-int::uncross-byte" (one "cross-byte" (node "uncross-byte"))) (progn0)))
(defun xb-unshadowed? ((s node) (env node) (sym node)) bool
  (and (not (found (ce-function s env sym false))) (not (found (ce-function s env sym true)))))
(defun xb-open-code? ((s node) (env node) (form node) (op str)) bool
  (let ((write (= op "sb-xc::dpb")))
    (and (xb-literal? form write)
         (xb-unshadowed? s env (ci-car form))
         (xb-unshadowed? s env (ci-car (ci-first form (if write 2 1))))
         (let ((fn (ci-get (at s 21) (cat "define-compiler-macro:" op))))
           (and (= (tag fn) "builtin") (= (get fn 0) (cat "%compiler-macro:" op)))))))
(defun xb-cl-expand ((s node) (form node) (write bool)) node
  (xb-expand (lambda ((name str)) node (ci-cl-symbol s name)) form write))
(defun xb-place ((s node) (env node) (place node) (depth i64)) node
  (let ((base (co-setf-expansion s env (ci-first place 2) (+ depth 1))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((or (/= (tag base) "values") (/= (size base) 5) (not (ci-pair (at base 2)))
               (not (ci-null (ci-cdr (at base 2))))) (ci-bad s "byte place needs one store"))
          (else (xb-packet (lambda ((name str)) node (ci-cl-symbol s name))
                  (= (co-field-op place) "mask-field")
                  (if (co-cross-field? place) (ci-intern (ci-package s "sb-int") "uncross-byte") (missing))
                  (ci-first place 1) (cf-gensym-counter s "BYTE") (cf-gensym-counter s "NEW") base)))))
