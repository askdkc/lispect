; Live class definitions retain superclass names and slot specifications.
; Look up classes when instantiating, so later definitions can satisfy
; forward references. Slots with class allocation share one cell.
(defun cg-class ((s node) (name node) (forms node) (condition bool)) node
  (let* ((slots (ci-pack s (ci-first forms 1))) (key (ci-key name))
         (model (add (add (add (two "class" (node key) name) (ci-car forms)) slots) (dl-bool condition))))
    (ci-put (at s 20) key model)
    (each slots (lambda ((raw node)) unit
      (let* ((field (if (ci-pair raw) (ci-car raw) raw)) (p (dl-box (ci-cdr raw))))
        (while (ci-more p)
          (let ((kind (ci-kw (ci-pop p))) (fn (ci-pop p)))
            (when (or (= kind "reader") (= kind "writer") (= kind "accessor"))
              (ci-put (at s 1) (ci-key fn) (two "access" (node kind) field)) (progn0)))))))
    model))
; Bare CL condition superclasses retain the standard hierarchy even when
; the image has not materialized their complete class descriptors.
(defun cg-standard-condition-is ((from str) (to str)) bool
  (and (cf-known-condition? from) (cf-known-condition? to)
       (cf-condition-is from to)))
(defun cg-is ((s node) (class node) (key str) (depth i64)) bool
  (and (= (tag class) "class") (< depth 32)
    (or (= (get class 0) key)
      (cg-standard-condition-is (get class 0) key)
      (and (> (size class) 2)
        (let ((supers (ci-pack s (at class 2))))
          (fold (i 0 (size supers)) (ok false)
            (let ((super-key (ci-key (at supers i))))
              (or ok (= super-key key)
                  (cg-standard-condition-is super-key key)
                  (cg-is s (ci-get (at s 20) super-key) key (+ depth 1))))))))))
; Class identity is independent of CLASS-NAME and the FIND-CLASS binding.
(defun cg-is-class ((s node) (model node) (target node) (depth i64)) bool
  (and (= (tag model) "class") (< depth 32)
       (or (same-node? model target)
           (and (> (size model) 2)
                (let ((supers (ci-pack s (at model 2))))
                  (fold (i 0 (size supers)) (ok false)
                    (or ok (cg-is-class s (ci-get (at s 20) (ci-key (at supers i))) target (+ depth 1)))))))))
(defun cg-set-class-name ((s node) (args node) (value node)) node
  (let ((model (ci-arg args 0)))
    (cond ((/= (size args) 1) (ci-bad s "setf class-name"))
          ((or (/= (tag model) "class") (< (size model) 4)) (ci-type-error s "expected standard class"))
          ((not (dl-kind value "symbolp")) (ci-wrong s "setf class-name" value "symbol"))
          (else (set-at! model 1 value) value))))
(defun cg-set-find-class ((s node) (args node) (value node)) node
  (let ((name (ci-arg args 0)))
    (cond ((or (< (size args) 1) (> (size args) 3)) (ci-bad s "setf find-class"))
          ((not (dl-kind name "symbolp")) (ci-wrong s "setf find-class" name "symbol"))
          ((and (not (ci-null value)) (/= (tag value) "class")) (ci-type-error s "expected class or nil"))
          (else (ci-put (at s 20) (ci-key name) (if (ci-null value) (missing) value)) value))))

; SBCL src/pcl/cpl.lisp COMPUTE-STD-CPL, phases 1 through 3.
; An entry holds its model, direct supers, successors, and incoming
; edge count. Keep the graph local: a redefinition can change the CPL.
(defun cg-precedes ((first node) (second node)) unit
  (push! (at first 2) second)
  (move (at second 3) (+ 1 (pos (at second 3)))))
(defun cg-descriptor ((s node) (entries node) (model node) (depth i64)) node
  (let ((old (lookup entries (get model 0))))
    (cond ((found old) old)
          ((> depth 96) (ci-error s "error" "superclass depth exceeded"))
          (else
           (let* ((supers (node "supers")) (previous (dl-box (missing)))
                  (entry (add (add (two (get model 0) model supers) (node "after")) (iv-num 0))))
             (push! entries entry)
             (when (> (size model) 2)
               (each (ci-pack s (at model 2)) (lambda ((name node)) unit
                 (when (ci-ok s)
                   (let* ((key (ci-key name)) (known (ci-get (at s 20) key))
                          (base (if (and (not (found known)) (ci-has " standard-object t " key))
                                  (one "class" (node key)) known)))
                     (if (not (found base))
                       (progn (ci-error s "error" (cat "unknown superclass " key)) (progn0))
                       (let ((parent (cg-descriptor s entries base (+ depth 1))))
                         (when (ci-ok s)
                           (push! supers parent)
                           (cg-precedes entry parent)
                           (when (found (at previous 0)) (cg-precedes (at previous 0) parent))
                           (dl-store previous parent) (progn0)))))))))
             entry)))))
(defun cg-cpl-next ((entries node) (order node)) node
  ; Resolve ties using the most recently chosen direct subclass.
  (let ((candidate (dl-box (missing))) (last (iv-num -1)))
    (each entries (lambda ((entry node)) unit
      (when (= (pos (at entry 3)) 0)
        (let ((rank (fold (i 0 (size order)) (best -1)
                      (if (found (lookup (at (at order i) 1) (tag entry))) i best))))
          (when (or (not (found (at candidate 0))) (> rank (pos last)))
            (dl-store candidate entry) (move last rank))))))
    (at candidate 0)))
(defun cg-precedence ((s node) (model node)) node
  (let ((entries (node "classes")) (order (node "order")))
    (cg-descriptor s entries model 0)
    (while (and (ci-ok s) (< (size order) (size entries)))
      (let ((next (cg-cpl-next entries order)))
        (if (found next)
          (progn (push! order next) (move (at next 3) -1)
                 (each (at next 2) (lambda ((item node)) unit
                   (move (at item 3) (- (pos (at item 3)) 1)))))
          (progn (ci-error s "error" "inconsistent class precedence") (progn0)))))
    order))
; Adapted from SBCL src/pcl/init.lisp CHECK-INITARGS-2-PLIST.
(defun cg-check-initargs ((s node) (order node) (args node)) unit
  (let ((allowed (node "keys")))
    (each order (lambda ((entry node)) unit
      (let ((model (at entry 0)))
        (when (> (size model) 3)
          (each (at model 3) (lambda ((raw node)) unit
            (let ((p (dl-box (ci-cdr raw))))
              (while (and (ci-more p) (ci-ok s))
                (let ((key (ci-pop p)) (arg (ci-pop p)))
                  (when (= (ci-kw key) "initarg") (put allowed (ci-key arg))))))))))))
    (when (= (rem (size args) 2) 0) (ci-bad s "missing initarg value") (progn0))
    (let* ((context (ci-var s "%initialization-initargs"))
           (method-keys (if (and (found context) (same-node? (at context 0) (ci-arg args 0)))
                            (at context 1) (missing)))
           (open (or (= (tag method-keys) "all") (dl-truth (ci-opt args 1 "allow-other-keys" (ci-nil))))))
      (fold (i 0 (/ (size args) 2)) (unused 0)
        (let ((key (at args (+ 1 (* i 2)))))
          (cond ((not (dl-kind key "symbolp")) (ci-wrong s "initarg" key "symbol") (progn0))
                ((or open (= (ci-kw key) "allow-other-keys") (found (lookup allowed (ci-key key)))
                     (found (lookup method-keys (ci-key key)))) (progn0))
                (else (ci-bad s (cat "invalid initarg " (ci-key key))) (progn0)))) 0)
      (progn0))))
 ; Collect inherited initialization options in precedence order. The
; first initform and the leftmost matching argument supply the value.
(defun cg-slot-options ((s node) (order node) (key str) (spec node)) node
  (if (= (size order) 0) spec
    (let ((opts (node "options")))
      (each order (lambda ((entry node)) unit
        (let ((model (at entry 0)))
          (when (> (size model) 3)
            (each (at model 3) (lambda ((slot node)) unit
              (when (and (ci-pair slot) (= (ci-key (ci-car slot)) key))
                (each (ci-pack s (ci-cdr slot)) (lambda ((item node)) unit (push! opts item))))))))))
      opts)))
(defun cg-slot-arg ((args node) (opts node)) node
  (fold (i 0 (/ (size args) 2)) (v (missing))
    (let* ((idx (+ 1 (* 2 i))) (key (at args idx)))
      (if (and (not (found v)) (< (+ idx 1) (size args))
               (fold (j 0 (/ (size opts) 2)) (ok false)
                 (or ok (and (= (ci-kw (at opts (* 2 j))) "initarg")
                             (ci-eql key (at opts (+ 1 (* 2 j))))))))
        (at args (+ idx 1)) v))))
(defun cg-allocate ((s node) (model node)) node
  (let ((order (cg-precedence s model)) (obj (two "object" model (ci-table 15))))
    (each order (lambda ((entry node)) unit
      (when (ci-ok s) (cg-direct-slots s obj (at entry 0) (node "args") false order))))
    obj))

(defun cg-direct-slots ((s node) (obj node) (model node) (args node) (initialize bool) (order node)) unit
  (when (and (ci-ok s) (> (size model) 3))
        (each (at model 3) (lambda ((raw node)) unit
          (let* ((field (if (ci-pair raw) (ci-car raw) raw)) (key (ci-key field))
                 (spec (ci-pack s (ci-cdr raw)))
                 (shared (= (ci-kw (ci-opt spec 0 "allocation" (missing))) "class"))
                 (storage (at obj 1)) (shared-key (cat4 "shared:" (get model 0) ":" key)))
            (unless (found (ci-find storage key))
              (let* ((options (cg-slot-options s order key spec))
                     (init (ci-opt options 0 "initform" (missing)))
                     (given (cg-slot-arg args options))
                     (prev (if shared (ci-get (at s 21) shared-key) (missing)))
                     (cell (if (found prev) prev (dl-box (if (and (or shared initialize) (not (found given)) (found init))
                                                           (ce-one s (missing) init) (missing))))))
                (when (found given) (dl-store cell given) (progn0))
                (when shared (ci-put (at s 21) shared-key cell) (progn0))
                (ci-put storage key cell) (progn0))))))))
(defun cg-fill ((s node) (obj node) (model node) (args node) (initialize bool) (level i64)) unit
  (when (and (ci-ok s) (> (size model) 3))
    (if (> level 32) (progn (ci-error s "error" "cyclic superclass list") (progn0))
      (progn
        (cg-direct-slots s obj model args initialize (missing))
        (each (ci-pack s (at model 2)) (lambda ((name node)) unit
          (let ((super (ci-get (at s 20) (ci-key name))))
            (when (found super) (cg-fill s obj super args initialize (+ 1 level))))))))))
(defun cg-slot ((s node) (v node) (field node) (op str) (value node)) node
  (let* ((key (ci-key field)) (cell (if (= (tag v) "object") (ci-get (at v 1) key) (missing))))
    (cond ((= op "slot-exists-p") (dl-bool (found cell)))
          ((not (found cell)) (ci-error s "error" (cat "missing slot " key)))
          ((= op "slot-boundp") (dl-bool (found (at cell 0))))
          ((= op "slot-makunbound") (dl-store cell (missing)) v)
          ((= op "store") (dl-store cell value))
          ((found (at cell 0)) (at cell 0))
          (else (ci-error s "unbound-slot" key)))))
(defun cg-initialize-slot ((s node) (cell node) (options node) (args node) (selected bool)) unit
  (let ((given (cg-slot-arg args options)) (init (ci-opt options 0 "initform" (missing))))
    (cond ((found given) (dl-store cell given) (progn0))
          ((and selected (not (found (at cell 0))) (found init))
           (let ((value (ce-one s (missing) init)))
             (when (ci-ok s) (dl-store cell value) (progn0))))
          (else (progn0)))))
(defun cg-shared-initialize ((s node) (obj node) (slots node) (args node)) node
  (cond ((/= (tag obj) "object") (ci-wrong s "shared-initialize" obj "standard-object"))
        ((not (or (= (tag slots) "t") (dl-kind slots "listp")))
         (ci-wrong s "shared-initialize" slots "list or t"))
        (else
         (let ((order (cg-precedence s (at obj 0))) (initargs (one "args" obj))
               (selected (if (= (tag slots) "t") (node "slots") (ci-pack s slots))) (seen (ci-table 31)))
           (fold (i 2 (size args)) (unused 0) (push! initargs (at args i)) 0)
           (when (ci-ok s) (cg-check-initargs s order initargs))
           (each order (lambda ((entry node)) unit
             (let ((model (at entry 0)))
               (when (> (size model) 3)
                 (each (at model 3) (lambda ((raw node)) unit
                   (let* ((field (if (ci-pair raw) (ci-car raw) raw)) (key (ci-key field))
                          (cell (ci-get (at obj 1) key)))
                     (when (and (ci-ok s) (found cell) (not (found (ci-get seen key))))
                       (ci-put seen key (ci-yes))
                       (cg-initialize-slot s cell (cg-slot-options s order key (missing)) initargs
                         (or (= (tag slots) "t")
                             (fold (i 0 (size selected)) (yes false)
                               (or yes (ci-eql (at selected i) field)))))))))))))
           obj))))
(defun cg-call-with-initargs ((s node) (op str) (actual node) (args node)) node
  (fold (i 1 (size args)) (unused 0) (push! actual (at args i)) 0)
  (ce-call s (missing) (ci-cl-symbol s op) actual))
(defun cg-op ((s node) (op str) (args node) (x node) (y node)) node
  (let ((model (if (= (tag x) "class") x (ci-get (at s 20) (ci-key x)))))
    (cond
      ((= op "class-name") (if (> (size model) 1) (at model 1)
                             (if (found model) (cr-atom s (get model 0)) (ci-type-error s op))))
      ((= op "allocate-instance")
       (if (and (= (tag x) "class") (> (size model) 3))
         (cg-allocate s model)
         (ci-type-error s "expected standard class")))
      ((= op "shared-initialize") (cg-shared-initialize s x y args))
      ((or (= op "initialize-instance") (= op "reinitialize-instance"))
       (cg-call-with-initargs s "shared-initialize"
         (two "args" x (dl-bool (= op "initialize-instance"))) args))
      ((= op "make-condition")
       (if (and (found model) (> (size model) 3))
         (let ((obj (two "object" model (ci-table 15))))
           (cg-fill s obj model args true 0)
           (if (and (ci-ok s) (cg-is s model "simple-condition" 0))
             (add obj (two "simple-fields" (ci-opt args 1 "format-control" (ci-nil))
                                           (ci-opt args 1 "format-arguments" (ci-nil))))
             obj))
         (cs-make-condition s args)))
      ((= op "make-instance")
       (if (not (found model))
         (ci-error s "error" (cat "unknown class " (ci-key x)))
         (let ((obj (cg-call-with-initargs s "allocate-instance" (one "args" model) args)))
           (when (ci-ok s) (cg-call-with-initargs s "initialize-instance" (one "args" obj) args) (progn0))
           obj)))
      (else (cg-slot s x y op (missing))))))
; Package documentation belongs to the package object, not its name.
(defun cg-package-doc-read ((pkg node)) node
  (let ((v (ci-get (at pkg 1) "package-documentation"))) (if (found v) v (ci-nil))))
(defun cg-package-doc-write ((s node) (pkg node) (v node)) node
  (if (or (ci-null v) (= (tag v) "text"))
    (ci-put (at pkg 1) "package-documentation" v)
    (ci-type-error s "package documentation")))
; Variable documentation belongs to the symbol identity, independent
; of whether its value cell is bound and of other documentation kinds.
(defun cg-variable-doc-read ((s node) (sym node)) node
  (let ((v (ci-get (at s 21) (cat "variable-documentation:" (ci-key sym)))))
    (if (found v) v (ci-nil))))
(defun cg-variable-doc-write ((s node) (sym node) (v node)) node
  (if (or (ci-null v) (= (tag v) "text"))
    (ci-put (at s 21) (cat "variable-documentation:" (ci-key sym)) v)
    (ci-type-error s "variable documentation")))
 ; Return the actual leading documentation string, not a lone body value.
(defun cg-function-body-doc ((forms node)) node
  (let ((body (dl-box (ci-cdr forms))))
    (while (and (ci-more body) (= (ci-key (ci-car (ci-car (at body 0)))) "declare"))
      (ci-next body))
    (let ((head (ci-car (at body 0))))
      (if (and (= (tag head) "text") (ci-pair (ci-cdr (at body 0)))) head (ci-nil)))))
; Every compiled function owns its metadata; shared code does not share it.
(defun cg-compiled-function ((f node) (unit-data node)) node
  (add (two "compiled" f unit-data) (cg-function-body-doc (at f 1))))
(defun cg-function-doc-owner ((f node)) node
  (if (and (= (tag f) "expander") (= (tag (at f 0)) "compiled")) (at f 0) f))
(defun cg-function-doc-read ((f node)) node
  (let ((owner (cg-function-doc-owner f)))
    (if (and (= (tag owner) "compiled") (> (size owner) 2)) (at owner 2) (ci-nil))))
(defun cg-function-doc-write ((s node) (f node) (v node)) node
  (let ((owner (cg-function-doc-owner f)))
    (cond ((not (or (ci-null v) (= (tag v) "text"))) (ci-type-error s "function documentation"))
          ((/= (tag owner) "compiled") (ci-unsupported s "function documentation owner"))
          (else (if (> (size owner) 2) (set-at! owner 2 v) (push! owner v)) v))))
(defun cg-function-name-doc-read ((s node) (name node)) node
  (let ((f (sx-defined s name)))
    (if (found f) (cg-function-doc-read f) (ci-nil))))
(defun cg-function-name-doc-write ((s node) (name node) (v node)) node
  (let ((f (sx-defined s name)))
    (if (found f) (cg-function-doc-write s f v)
      (ci-unsupported s "unbound function documentation owner"))))
(defun cg-documentation-types ((s node) (owner str) (kind node) (writer bool)) node
  (let ((types (node "types")))
    (when writer (push! types (ci-yes)))
    (push! types (ci-cl-symbol s owner))
    (push! types (ci-two (ci-cl-symbol s "eql") kind))
    types))
(defun cg-doc-add-method ((s node) (g node) (owner str) (kind node) (writer bool) (handler str)) unit
  (let ((types (cg-documentation-types s owner kind writer)))
    (cg-replace-method s g (cg-method types (node handler) (iv-num (size types)) (node "qualifiers")))
    (progn0)))
(defun cg-doc-define-generic ((s node) (writer bool)) node
  (let* ((name (ci-cl-symbol s "documentation"))
         (g (cg-generic (if writer (ci-two (ci-cl-symbol s "setf") name) name)))
         (function (ci-cl-symbol s "function")))
    (cg-doc-add-method s g "package" (ci-yes) writer (if writer "package-doc-writer" "package-doc-reader"))
    (cg-doc-add-method s g "symbol" (ci-cl-symbol s "variable") writer (if writer "variable-doc-writer" "variable-doc-reader"))
    (cg-doc-add-method s g "function" (ci-yes) writer (if writer "function-doc-writer" "function-doc-reader"))
    (cg-doc-add-method s g "function" function writer (if writer "function-doc-writer" "function-doc-reader"))
    (cg-doc-add-method s g "symbol" function writer (if writer "function-name-doc-writer" "function-name-doc-reader"))
    (cg-doc-add-method s g "cons" function writer (if writer "function-name-doc-writer" "function-name-doc-reader"))
    g))
(defun cg-install-documentation ((s node)) unit
  (ci-put (at s 1) "documentation" (cg-doc-define-generic s false))
  (ci-put (at s 1) "setf:documentation" (cg-doc-define-generic s true))
  (progn0))
 ; Apply DEFPACKAGE options in their semantic order, not source order.
; Validate singleton options and disjoint symbol sets before creating a package.
(defun cg-package-name-set-option? ((kind str)) bool
  (ci-has " shadow shadowing-import-from import-from intern export " kind))
(defun cg-package-import-option? ((kind str)) bool
  (or (= kind "shadowing-import-from") (= kind "import-from")))
(defun cg-package-name-conflict? ((a str) (b str)) bool
  (and (/= a b)
       (if (or (= a "export") (= b "export")) (or (= a "intern") (= b "intern")) true)))
(defun cg-defpackage-validate ((s node) (specs node)) unit
  (let ((fields (ci-table 127)) (names (ci-table 2047)))
    (each specs (lambda ((spec node)) unit
      (when (ci-ok s)
        (let ((kind (ci-name (ci-car spec))))
          (when (or (= kind "size") (= kind "documentation"))
            (if (found (ci-get fields kind)) (ci-bad s "duplicate defpackage option") (ci-put fields kind (ci-yes))) (progn0))
          (when (cg-package-name-set-option? kind)
            (each (ci-pack s (if (cg-package-import-option? kind) (ci-cdr (ci-cdr spec)) (ci-cdr spec)))
              (lambda ((item node)) unit
                (let* ((raw (get (sp-text s item) 0)) (previous (ci-get names raw)))
                  (if (found previous)
                    (progn
                      (each previous (lambda ((old node)) unit
                        (when (cg-package-name-conflict? kind (tag old)) (ci-bad s "overlapping defpackage symbol options") (progn0))))
                      (push! previous (node kind)))
                    (progn (ci-put names raw (one "args" (node kind))) (progn0))) (progn0)))))))))))
(defun cg-defpackage-import ((s node) (pkg node) (kind str) (args node)) unit
  (let* ((source (ci-car args)) (other (cf-package-designator s source)))
    (if (not (found other)) (progn (cs-missing-package s source) (progn0))
      (each (ci-pack s (ci-cdr args)) (lambda ((item node)) unit
        (when (ci-ok s)
          (let* ((raw (get (sp-text s item) 0)) (sym (cs-intern other raw false)))
            (unless (found sym)
              (cs-cerror s (two "args" (dl-text "Intern the missing symbol.") (cs-package-condition other (node raw)))) (progn0))
            (when (ci-ok s)
              (let ((value (if (found sym) sym (cs-intern other raw true))))
                (if (= kind "shadowing-import-from")
                  (cf-shadowing-import-symbol s pkg value)
                  (cf-import-symbol s pkg value)))))))))))
(defun cg-defpackage-option ((s node) (pkg node) (kind str) (args node)) unit
  (cond ((= kind "use") (cf-use-package-list s pkg args) (progn0))
        ((cg-package-import-option? kind) (cg-defpackage-import s pkg kind args))
        (else
          (each (ci-pack s args) (lambda ((item node)) unit
            (when (ci-ok s)
              (cond ((= kind "documentation") (cg-package-doc-write s pkg item) (progn0))
                    ((= kind "nicknames")
                      (let* ((nick (cf-package-name-key s item)) (other (ci-package s nick)))
                        (if (and (found other) (not (same-node? other pkg)))
                          (cs-package-error s pkg nick)
                          (ci-put (at s 3) nick pkg)) (progn0)))
                    ((= kind "shadow") (cf-shadow-symbol s pkg item))
                    ((or (= kind "intern") (= kind "export"))
                      (let ((raw (get (sp-text s item) 0)))
                        (when (ci-ok s)
                          (let ((sym (cs-intern pkg raw true)))
                            (when (= kind "export") (cf-export-symbol s pkg sym))))))
                    (else (progn0)))))))))
(defun cg-defpackage ((s node) (name node) (opts node)) node
  (let* ((n (cf-package-name-key s name)) (specs (ci-pack s opts)))
    (cg-defpackage-validate s specs)
    (if (not (ci-ok s)) (ci-nil)
      (let* ((prev (ci-package s n)) (pkg (if (found prev) prev (ci-new-pkg s n))))
        (each (read-all "nicknames documentation shadow shadowing-import-from use import-from intern export")
          (lambda ((phase node)) unit
            (each specs (lambda ((spec node)) unit
              (when (and (ci-ok s) (= (ci-name (ci-car spec)) (tag phase)))
                (cg-defpackage-option s pkg (tag phase) (ci-cdr spec)))))))
        (if (ci-ok s) pkg (ci-nil))))))
(defun cg-bind ((env node) (pattern node) (v node)) node
  (cond ((ci-null pattern) env)
        ((ci-pair pattern) (cg-bind (cg-bind env (ci-car pattern) (ci-car v)) (ci-cdr pattern) (ci-cdr v)))
        (else (ci-env env (ci-key pattern) v))))
