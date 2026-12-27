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
; SBCL src/code/defstruct.lisp, PARSE-DEFSTRUCT-OPTIONS. Typed
; structures have a sequence layout, not a class or native slot header.
; Inherited indices remain stable across offsets and additional names.
(defun sd-sequence-info ((s node) (key str)) node
  (ci-get (at s 21) (cat "sequence-structure:" key)))
(defun sd-sequence-description ((s node) (name node) (options node) (fields node) (parent node)) node
  (let* ((type (ci-first (cf-structure-option options "type") 1))
         (listp (= (ci-key type) "list"))
         (element (if (ci-pair type) (ci-first type 1) (ci-yes)))
         (kind (if listp "list" (ca-element-kind s element)))
         (offset (cf-structure-option options "initial-offset"))
         (skip (if (found offset) (ci-first offset 1) (iv-num 0)))
         (named (found (cf-structure-option options "named")))
         (pred (cf-structure-option options "predicate"))
         (indices (node "indices")) (tags (node "tags"))
         (base (if (found parent) (pos (at parent 0)) 0)))
    (cond ((not (ci-has " list vector " (ci-key (sd-first type)))) (ci-bad s "invalid structure type"))
          ((and (found parent) (/= (tag parent) kind)) (ci-bad s "incompatible included structure type"))
          ((or (not (integer? (tag skip))) (< (pos skip) 0)) (ci-bad s "invalid initial offset"))
          ((or (>= (pos skip) (ca-size-limit))
               (>= (+ (+ base (pos skip)) (+ (if named 1 0) (- (size fields) (if (found parent) (size (at parent 1)) 0))))
                   (ca-size-limit)))
           (ci-unsupported s "sequence structure size"))
          ((and (not named) (found pred)
                (or (not (ci-pair (ci-cdr pred))) (not (ci-null (ci-first pred 1)))))
           (ci-error s "simple-error" "a typed structure predicate requires :named"))
          ((and named (not listp) (not (cf-type s name element)))
           (ci-error s "simple-error" "structure name incompatible with vector element type"))
          (else
            (when (found parent)
              (each (at parent 2) (lambda ((idx node)) unit (push! indices idx)))
              (each (at parent 3) (lambda ((entry node)) unit (push! tags entry))))
            (let* ((start (+ base (pos skip))) (first (+ start (if named 1 0)))
                   (inherited (size indices)) (length (+ first (- (size fields) inherited))))
              (when named (push! tags (two "marker" (iv-num start) name)))
              (fold (i inherited (size fields)) (unused 0)
                (push! indices (iv-num (+ first (- i inherited)))) 0)
              (add (add (two kind (iv-num length) fields) indices) tags))))))
(defun sd-sequence-allocate ((s node) (layout node) (args node)) node
  (let* ((kind (tag layout)) (length (pos (at layout 0))) (items (node "args"))
         (pad (cond ((= kind "character") (one "char" (node " ")))
                    ((sa-numeric-kind? kind) (sa-numeric-zero kind))
                    ((= kind "bit") (iv-num 0)) (else (ci-nil)))))
    (if (or (< length 0) (/= (size args) (+ 1 (size (at layout 2)))))
      (ci-bad s "invalid structure size")
      (progn
        (fold (i 0 length) (unused 0) (push! items pad) 0)
        (each (at layout 3) (lambda ((entry node)) unit (set-at! items (pos (at entry 0)) (at entry 1))))
        (fold (i 0 (size (at layout 2))) (unused 0)
          (set-at! items (pos (at (at layout 2) i)) (at args (+ i 1))) 0)
        (ca-convert s kind items)))))
(defun sd-sequence-p ((s node) (layout node) (value node)) node
  (if (not (cf-type s value (node (if (= (tag layout) "list") "list" "vector")))) (ci-nil)
    (let* ((tags (at layout 3)) (marker (at tags (- (size tags) 1)))
           (items (cf-sequence s value)) (index (pos (at marker 0))))
      (dl-bool (and (< index (size items)) (ci-eql (at items index) (at marker 1)))))))
(defun sd-sequence-op ((s node) (layout node) (fn node) (args node) (value node)) node
  (cond ((= (get fn 0) "p") (sd-sequence-p s layout value))
        ((= (get fn 0) "copy") (cq-copy-seq s args))
        (else (ca-elt s "elt" (two "args" value (at (at layout 2) (- (pos (at fn 2)) 1)))))))
(defun sd-allocate ((s node) (args node) (name node)) node
  (let* ((key (ci-key name)) (info (cf-structure-info s key)) (layout (sd-sequence-info s key)))
    (cond ((found layout) (sd-sequence-allocate s layout args))
          ((or (not (found info)) (/= (size args) (+ (size (at info 1)) 1)))
           (ci-bad s "structure slot count"))
          (else (sd-initialize s (sd-shell key info) args)))))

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
