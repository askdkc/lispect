; INSTANCE-CONSTRUCTOR-FORM uses the ordinary native lambda path. Slot
; defaults and &AUX forms therefore see the constructor's lexical scope.
(defun sd-default-plan ((s node) (fields node)) node
  (let ((params (one "params" (ci-cl-symbol s "&key"))) (bindings (node "forms")))
    (each fields (lambda ((field node)) unit
      (let* ((name (cf-field-name field)) (var (ci-gen s name)) (key (ci-keyword s name)))
        (push! params (ci-two (ci-two key var) (ci-first field 1)))
        (push! bindings var))))
    (two "ctor-plan" (dl-suffix params 0) bindings)))
(defun sd-constructor-body ((s node) (name node) (forms node)) node
  (let* ((pkg (ci-package s "lispect-sb")) (alloc (ci-intern pkg "%make-structure-instance"))
         (params (one "args" (ci-two (ci-cl-symbol s "quote") name))))
    (each forms (lambda ((form node)) unit
      (push! params (if (= (tag form) "skip-slot")
                      (ci-one (ci-intern pkg "make-unbound-marker")) form))))
    (dl-pair alloc (dl-suffix params 0))))
(defun sd-install-ctor ((s node) (env node) (name node) (ctor node) (fields node) (ll node)) unit
  (when (ci-ok s)
    (let ((plan (if (found ll) (sd-boa-plan s fields (ci-pack s ll)) (sd-default-plan s fields))))
      (when (ci-ok s)
        (let* ((body (sd-constructor-body s name (at plan 1)))
               (f (ce-fn env ctor (ci-two (at plan 0) body)))
               (native (sx-lambda s f)))
          (when (ci-ok s) (ci-put (at s 1) (ci-key ctor) native) (progn0)))))))
(defun cf-structure-constructors ((s node) (env node) (pkg node) (name node) (fields node) (options node)) unit
  (let ((seen (node "")) (default (cat "make-" (ci-name name))))
    (each options (lambda ((opt node)) unit
      (when (= (ci-kw (sd-first opt)) "constructor")
        (set-tag! seen "yes")
        (let ((ctor (if (ci-pair opt) (ci-first opt 1) (ci-intern pkg default)))
              (tail (ci-cdr (ci-cdr opt))))
          (cond ((ci-null ctor) (progn0))
                ((or (/= (tag ctor) "sym") (ci-pair (ci-cdr tail))) (ci-bad s "DEFSTRUCT :constructor") (progn0))
                (else (sd-install-ctor s env name ctor fields (if (ci-pair tail) (ci-car tail) (missing)))))))))
    (unless (found seen) (sd-install-ctor s env name (ci-intern pkg default) fields (missing)))))
(defun sd-allocate ((s node) (args node) (name node)) node
  (let* ((key (ci-key name)) (info (cf-structure-info s key)))
    (if (or (not (found info)) (/= (size args) (+ (size (at info 1)) 1)))
      (ci-bad s "structure slot count")
      (fold (i 1 (size args)) (obj (one "struct" (node key))) (add obj (at args i))))))
