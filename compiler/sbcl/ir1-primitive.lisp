; SBCL 2.6.11 src/compiler/{ir1-translators,ir2tran}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun pr-conditional? ((v node)) bool (= (ci-kw (sd-first (at v 4))) "conditional"))
(defun pr-form ((s node) (v node) (args node)) node
  (if (not (and (ir-kind? v "sb-c::vop-info") (> (size v) 24))) (ci-type-error s "%PRIMITIVE template")
    (let* ((more (not (ci-null (at v 5)))) (argc (size (ci-pack s args)))
           (required (+ (- (pos (at v 23)) (if more 1 0)) (pos (at v 11)))))
      (cond ((if more (< argc required) (/= argc required)) (ci-bad s "%PRIMITIVE arity"))
            ((not (ci-null (at v 6))) (ci-bad s "%PRIMITIVE with unknown values"))
            (else
             (let* ((head0 (ci-intern (ci-package s "sb-c") "%%primitive"))
                    (form (dl-pair head0 (dl-pair (ci-two (ci-cl-symbol s "quote") v) args))))
               (if (pr-conditional? v)
                 (dl-pair (ci-cl-symbol s "if") (dl-pair form (ci-two (ci-yes) (ci-nil)))) form)))))))
(defun pr-derive ((s node) (call node)) unit
  (let* ((v (ci-car (at call 10))) (template (if (ir-lvar? v) (ir-ref-value (at v 3)) (missing))))
    (if (not (ir-kind? template "sb-c::vop-info"))
      (progn (ci-type-error s "%%PRIMITIVE requires a constant template") (progn0))
      (let ((type (at template 2)))
        (set-at! call 7
          (cond ((pr-conditional? template) (ci-cl-symbol s "boolean"))
                ((= (get template 24) "0") (ci-two (ci-cl-symbol s "values") (ci-cl-symbol s "&optional")))
                ((= (ci-key (ci-car type)) "function") (ci-first type 2))
                (else (ci-cl-symbol s "*"))))
        (set-at! call 13 template) (ir-flag call 2 12)))))
