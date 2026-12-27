; Never use EQUALP alone on the LOAD-IF expression. A string and
; a vector of characters could otherwise name different expressions.
(defun vr-share-op ((s node) (table node) (op node)) node
  (let ((match (dl-box (missing))))
    (each (at table 0) (lambda ((bucket node)) unit
      (each bucket (lambda ((entry node)) unit
        (let ((p (at entry 0)))
          (when (and (not (found (at match 0))) (va-parse? p))
            (let ((items (dl-box (at p 9))))
              (while (and (ci-ok s) (not (found (at match 0))) (ci-more items) (ci-budget s))
                (let ((old (ci-pop items)))
                  (when (and (ve-operand? old) (ci-equal s (at op 8) (at old 8)) (ci-equalp s op old))
                    (dl-store match old) (progn0)))))))))))
    (if (found (at match 0)) (at match 0) op)))
(defun vr-register ((s node) (args node)) node
  (let ((table (ci-var s "sb-c::*backend-parsed-vops*")))
    (if (/= (tag table) "hash") (ci-type-error s "*backend-parsed-vops*")
      (let ((p (vr-decode s args (lambda ((op node)) node (vr-share-op s table op)))))
        (cond ((not (ci-ok s)) (ci-nil))
              ((/= (get p 2) "sym") (ci-type-error s "VOP name"))
              (else (cf-hash-set s table (at p 2) p)))))))
(defun vr-registration-form ((s node) (p node)) node
  (let* ((args (vr-encode s p)) (pkg (ci-package s "sb-c")) (q (ci-cl-symbol s "quote"))
         (forms (fold (i 0 (size args)) (out (node "forms"))
                  (add out (if (= i 24) (ci-one (ci-intern pkg "source-location")) (ci-two q (at args i)))))))
    (dl-pair (ci-intern pkg "register-vop-parse") (dl-suffix forms 0))))
(defun vr-prepare ((s node) (name node) (inherits node) (specs node)) node
  (let* ((parent (if (ci-null inherits) (ci-nil) (vp-table-ref s "*backend-parsed-vops*" inherits)))
         (p (if (ci-null inherits) (va-new-parse s (node "args")) (copy parent))))
    (if (not (va-parse? p)) (ci-error s "error" "unknown parent VOP")
      (progn
        (set-at! p 2 name) (set-at! p 3 inherits)
        (va-parse-definition s p specs parent)
        (when (and (ci-ok s) (ci-null name) (ci-pair (at p 24)) (ci-null (ci-cdr (at p 24))))
          (set-at! p 2 (ci-car (at p 24))))
        (when (ci-ok s) (vc-check-group s p true))
        (when (ci-ok s) (vc-check-group s p false))
        p))))
; Base definitions publish only their parse. A concrete generator must
; validate before registration and be reconstructed on loading its FASL.
(defun vr-expand ((s node) (form node)) node
  (let* ((head0 (ci-pack s (ci-first form 1))) (specs (ci-cdr (ci-cdr form)))
         (p (vr-prepare s (ci-arg head0 0) (ci-arg head0 1) specs)))
    (cond ((not (ci-ok s)) (ci-nil))
          ((or (> (size head0) 2) (/= (get p 2) "sym")) (ci-bad s "define-vop name"))
          (else
            (let* ((run (vr-registration-form s p)) (cl (lambda ((n str)) node (ci-cl-symbol s n)))
                   (situations (dl-pair (ci-keyword s "compile-toplevel")
                                (ci-two (ci-keyword s "load-toplevel") (ci-keyword s "execute"))))
                   (name (ci-two (funcall cl "quote") (at p 2)))
                   (init (if (= (ci-kw (at p 17)) "unspecified") (ci-one run)
                           (progn (vg-prepare s p)
                             (ci-two run (ci-two (ci-intern (ci-package s "sb-c") "%install-register-vop") name)))))
                   (register (dl-pair (funcall cl "eval-when") (dl-pair situations init))))
              (dl-pair (funcall cl "progn") (ci-two register name)))))))
