; INSTANCE-CONSTRUCTOR-FORM uses the ordinary native lambda path. Slot
; defaults and &AUX forms therefore see the constructor's lexical scope.
(defun sd-default-plan ((s node) (fields node)) node
  (let ((params (one "params" (ci-cl-symbol s "&key"))) (bindings (node "forms")))
    (each fields (lambda ((field node)) unit
      (let* ((name (cf-field-name field)) (var (ci-gen s name))
             (key (cs-intern (ci-package s "keyword") (cs-spelling (sd-first field)) true)))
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
(defun cf-structure-constructors ((s node) (env node) (name node) (fields node) (ctors node)) unit
  (each ctors (lambda ((ctor node)) unit
    (sd-install-ctor s env name (at ctor 0) fields (at ctor 1)))))
(defun sd-allocate ((s node) (args node) (name node)) node
  (let* ((key (ci-key name)) (info (cf-structure-info s key)))
    (if (or (not (found info)) (/= (size args) (+ (size (at info 1)) 1)))
      (ci-bad s "structure slot count")
      (sd-initialize s (sd-shell key info) args))))

; DEFINE-RAW-SLOT-ACCESSORS in target-defstruct.lisp generates three
; calling conventions per kind. SETF puts the new value first.
(defun si-register ((s node) (pkg node) (suffix str) (kind i64)) unit
  (let* ((prefix (if (= kind 0) "%instance-" "%raw-instance-"))
         (reader (ci-key (ci-export-name pkg (cat3 prefix "ref" suffix))))
         (writer (ci-key (ci-export-name pkg (cat3 prefix "set" suffix))))
         (setter (cat "setf:" reader)))
    (ci-put (at s 18) reader (add (two "instance" (node "reader") (iv-num 2)) (iv-num kind)))
    (ci-put (at s 18) writer (add (two "instance" (node "writer") (iv-num 3)) (iv-num kind)))
    (ci-put (at s 18) setter (add (two "instance" (node "setter") (iv-num 3)) (iv-num kind)))
    (ci-put (at s 1) setter (one "builtin" (node setter))) (progn0)))
(defun si-install ((s node)) unit
  (let ((kernel (ci-package s "sb-kernel")) (ext (ci-package s "sb-ext")))
    (ci-export-name ext "word") (ci-export-name ext "signed-word")
    (ci-export-name kernel "complex-single-float") (ci-export-name kernel "complex-double-float")
    (si-register s kernel "" 0)
    (si-register s kernel "/word" 185) (si-register s kernel "/signed-word" 205)
    (si-register s kernel "/single" 209) (si-register s kernel "/double" 213)
    (si-register s kernel "/complex-single" 217) (si-register s kernel "/complex-double" 221)
    (each (read-all "%copy-instance %copy-instance-slots")
      (lambda ((op node)) unit
        (ci-put (at s 18) (ci-key (ci-export-name kernel (tag op))) (two "instance" op (iv-num 2))) (progn0)))
    (each (read-all "do-layout-bitmap do-instance-tagged-slot")
      (lambda ((op node)) unit
        (let* ((key (ci-key (ci-export-name kernel (tag op)))) (hook (cat "%expand:" key)))
          (ci-put (at s 2) key (one "macro-hook" (one "builtin" (node hook))))
          (ci-put (at s 18) hook (one "instance-expander" op)) (progn0))))
    (each (read-all "%instance-length %instance-layout layout-length layout-bitmap %layout-bitmap allocate-struct")
      (lambda ((op node)) unit
        (let ((sym (if (ci-has " %layout-bitmap allocate-struct " (tag op))
                     (ci-intern kernel (tag op)) (ci-export-name kernel (tag op)))))
          (ci-put (at s 18) (ci-key sym) (two "instance" op (iv-num 1))) (progn0))))))

(defun sd-init-key ((s node) (slot node)) node
  (if (not (cf-string-designator? slot)) (ci-error s "reader-error" "invalid #S slot designator")
    (cs-intern (ci-package s "keyword") (get (sp-text s slot) 0) true)))
(defun sd-read-structure ((s node) (body node)) node
  (let ((name (ci-car body)))
    (cond ((not (ci-ok s)) (ci-nil))
          ((or (not (ci-pair body)) (not (dl-kind name "symbolp")))
           (ci-error s "reader-error" "expected a structure name after #S("))
          (else
           (let ((info (cf-structure-info s (ci-key name))))
             (cond ((not (found info)) (ci-error s "reader-error" "undefined #S type"))
                   ((not (found (at info 3))) (ci-error s "reader-error" "#S requires a default constructor"))
                   (else
                     (let ((args (sd-sharp-args s (ci-cdr body) (lambda ((key node)) node (sd-init-key s key)))))
                       (if (ci-ok s) (dl-primary (ce-call s (missing) (at info 3) args)) (ci-nil))))))))))
(defun sd-print-default ((s node) (v node) (escape bool) (depth i64)) str
  (let* ((key (get v 0)) (info (cf-structure-info s key)) (name (ci-get (at s 21) (cat "type:" key)))
         (level (ci-print-bound s "*print-level*")))
    (cond ((or (not (found info)) (not (found name)) (/= (size v) (+ (size (at info 1)) 1)))
           (ci-show v escape 0))
          ((and (> (size v) 1) (>= level 0) (>= (+ depth (ci-pretty-depth s)) level)) "#")
          (else
           (let ((fields (at info 1)))
             (sd-render (ci-print-value s name (or escape (= (size fields) 0)) depth)
               (size fields) (ci-print-bound s "*print-length*")
               (lambda ((i i64)) str
                 (ci-print-case-token s (cs-spelling (sd-first (at fields i))) true))
               (lambda ((i i64)) str
                 (if (ci-ok s) (ci-print-value s (sd-value v i) escape (+ depth 1)) ""))))))))

(defun si-expand ((s node) (op str) (form node)) node
  (let* ((tagged (= op "do-instance-tagged-slot")) (spec (ci-pack s (ci-first form 1)))
         (body (ci-cdr (ci-cdr form))) (kernel (ci-package s "sb-kernel"))
         (cl (lambda ((name str)) node (ci-cl-symbol s name))))
    (if (or (/= (size spec) (if tagged 2 4)) (not (se-variable-name? (at spec 0)))
            (and (not tagged) (not (se-variable-name? (at spec 1)))))
      (ci-bad s op)
      (let* ((obj (ci-gen s "instance")) (flag (if tagged (ci-gen s "taggedp") (at spec 1)))
             (layout (if tagged (ci-two (ci-intern kernel "%instance-layout") obj) (at spec 2)))
             (count (if tagged (ci-two (ci-intern kernel "%instance-length") obj) (at spec 3)))
             (mask (ci-two (ci-intern kernel "layout-bitmap") layout))
             (work (if tagged (ci-one (dl-pair (funcall cl "when") (dl-pair flag body))) body))
             (loop-form (si-loop cl (at spec 0) flag (ci-gen s "mask") (ci-gen s "end") mask count work)))
        (if tagged
          (dl-pair (funcall cl "let") (ci-two (ci-one (ci-two obj (at spec 1))) loop-form))
          loop-form)))))
