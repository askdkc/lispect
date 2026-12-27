; Live class definitions retain superclass names and slot specifications.
; Look up classes when instantiating, so later definitions can satisfy
; forward references. Slots with class allocation share one cell.
 ; SBCL src/pcl/defclass.lisp: validate a complete definition before
; replacing the old class or installing any reader/writer functions.
(defun cg-unique-option ((s node) (seen node) (key str)) unit
  (if (found (ci-get seen key))
    (progn (ci-bad s (cat "duplicate class option or slot " key)) (progn0))
    (progn (ci-put seen key (ci-yes)) (progn0))))
(defun cg-validate-slot ((s node) (spec node) (names node) (standard bool)) unit
  (let ((name (sd-first spec)) (opts (dl-box (ci-cdr spec))) (seen (ci-table 7)))
    (if (dl-kind name "symbolp") (cg-unique-option s names (ci-key name))
      (progn (ci-bad s "invalid slot name") (progn0)))
    (while (and (ci-ok s) (ci-more opts))
      (let ((key (ci-kw (ci-pop opts))))
        (if (not (ci-more opts)) (progn (ci-bad s "missing slot option") (progn0))
          (let ((value (ci-pop opts)))
            (cond ((ci-has " initform type allocation documentation " key) (cg-unique-option s seen key))
                  ((ci-has " initarg reader accessor " key)
                   (unless (dl-kind value "symbolp") (ci-bad s "invalid slot option") (progn0)))
                  ((or (= key "writer") (not standard)) (progn0))
                  (else (ci-bad s "unknown standard slot option") (progn0)))))))
    (when (and (ci-ok s) (not (ci-null (at opts 0)))) (ci-bad s "invalid slot options") (progn0))))
(defun cg-validate-definition ((s node) (forms node)) unit
  (let* ((slots (ci-pack s (ci-first forms 1))) (names (ci-table 31))
         (options (ci-pack s (ci-cdr (ci-cdr forms)))) (seen (ci-table 7))
         (standard (fold (i 0 (size options)) (yes true)
                     (let ((item (at options i)))
                       (and yes (or (/= (ci-kw (ci-car item)) "metaclass")
                                    (= (ci-key (ci-first item 1)) "standard-class")))))))
    (each options (lambda ((item node)) unit
      (let ((key (ci-kw (ci-car item))))
        (cond ((ci-has " default-initargs metaclass documentation " key) (cg-unique-option s seen key))
              (standard (ci-bad s "unknown standard class option") (progn0))
              (else (progn0)))
        (when (= key "default-initargs")
          (let ((p (dl-box (ci-cdr item))) (keys (ci-table 7)))
            (while (and (ci-more p) (ci-ok s))
              (cg-unique-option s keys (ci-key (ci-pop p)))
              (if (ci-more p) (ci-next p) (progn (ci-bad s "missing default initarg") (progn0)))))))))
    (each slots (lambda ((raw node)) unit (when (ci-ok s) (cg-validate-slot s raw names standard))))))
; SBCL src/pcl/std-class.lisp VALIDATE-SUPERCLASS rejects a
; BUILT-IN-CLASS parent, while SYSTEM-CLASS permits subclassing.
(defun cg-built-in-name? ((s node) (symbol node)) bool
  (let* ((key (ci-key symbol)) (model (ci-get (at s 20) key)))
    (and (or (found model) (ca-standard-class-name? s key))
         (= (cf-metaclass-name s (if (found model) model (one "class" (node key)))) "built-in-class"))))
(defun cg-class ((s node) (env node) (name node) (forms node) (condition bool)) node
  (unless condition
    (cg-validate-definition s forms)
    (when (and (ci-ok s) (cg-built-in-name? s name))
      (ci-error s "error" "cannot redefine a built-in class") (progn0))
    (when (ci-ok s)
      (each (ci-pack s (ci-car forms)) (lambda ((parent node)) unit
        (when (cg-built-in-name? s parent)
          (ci-error s "error" "invalid built-in superclass") (progn0))))))
  (if (ci-ok s) (cg-install-class s env name forms condition) (ci-nil)))
; Readers and writers share a generic function across class definitions.
; A writer specializes the second argument, leaving the new value unrestricted.
(defun cg-install-access ((s node) (owner node) (field node) (name node) (writer bool)) unit
  (let* ((g (cg-ensure s name))
         (types (if writer (two "types" (ci-yes) owner) (one "types" owner)))
         (fn (two "access" (node (if writer "writer" "reader")) field))
         (method (cg-method types fn (iv-num (size types)) (node "qualifiers"))))
    (when (ci-ok s)
      (if (cg-congruent? (at g 3) (at method 2))
        (progn (cg-replace-method s g method) (progn0))
        (progn (ci-bad s "incongruent slot accessor") (progn0))))))
; Retain the defining lexical cells for each initform, including inherited
; slots. Copy the option list so repeated execution never mutates source.
(defun cg-capture-slot ((s node) (env node) (slot node)) node
  (if (or (not (ci-pair slot)) (not (found env))) slot
    (let ((opts (ci-pack s (ci-cdr slot))))
      (fold (i 0 (/ (size opts) 2)) (unused 0)
        (let ((k (* i 2)))
          (when (= (ci-kw (at opts k)) "initform")
            (set-at! opts (+ k 1) (two "slot-initform" env (at opts (+ k 1))))) 0))
      (dl-pair (ci-car slot) (dl-suffix opts 0)))))
(defun cg-eval-initform ((s node) (init node)) node
  (if (= (tag init) "slot-initform") (ce-one s (at init 0) (at init 1))
    (ce-one s (missing) init)))
; DEFINE-CONDITION expands :REPORT into a PRINT-OBJECT method with
; the lexical environment of the definition.
(defun cg-install-report ((s node) (env node) (name node) (report node)) unit
  (let* ((obj (ci-gen s "CONDITION")) (stream (ci-gen s "STREAM"))
         (params (ci-two (ci-two obj name) stream))
         (call (if (cf-string-object? report)
                 (dl-pair (ci-cl-symbol s "write-string") (ci-two report stream))
                 (dl-pair (ci-two (ci-cl-symbol s "function") report) (ci-two obj stream))))
         (body (if (cf-string-object? report) call (dl-pair (ci-cl-symbol s "funcall") call)))
         (escaped (dl-pair (ci-cl-symbol s "format")
                    (dl-pair stream (ci-two (dl-text "#<~S>") (ci-two (ci-cl-symbol s "type-of") obj)))))
         (print (dl-pair (ci-cl-symbol s "if")
                  (dl-pair (ci-cl-symbol s "*print-escape*") (ci-two escaped body)))))
    (cg-define s env (ci-cl-symbol s "print-object") (dl-pair params (ci-two print obj)) true)
    (progn0)))
(defun cg-install-class ((s node) (env node) (name node) (forms node) (condition bool)) node
  (let* ((slots (ci-pack s (ci-first forms 1))) (key (ci-key name))
         (model (add (add (add (two "class" (node key) name) (ci-car forms)) slots) (dl-bool condition))))
    (fold (i 0 (size slots)) (unused 0)
      (set-at! slots i (cg-capture-slot s env (at slots i))) 0)
    (push! model (node "defaults"))
    (push! model (node "current-layout"))
    ; Removing a FIND-CLASS binding does not sever superclass links.
    (let ((parents (ci-table 7)))
      (each (ci-pack s (ci-car forms)) (lambda ((super node)) unit
        (ci-put parents (ci-key super) (ci-get (at s 20) (ci-key super))) (progn0)))
      (push! model parents))
    (let ((prior (ci-get (at s 20) key)))
      ; SBCL src/pcl/std-class.lisp ENSURE-CLASS redefines only the
      ; properly named class. An alias cannot take over its layout.
      (if (and (= (tag prior) "class") (> (size prior) 6)
               (ci-eql name (at prior 1)) (= (get prior 6) "current-layout"))
        (progn
          ; DEFCLASS changes the existing class, preserving identity.
          (set-tag! (at prior 6) "obsolete-layout")
          (fold (i 1 8) (unused 0) (set-at! prior i (at model i)) 0)
          (progn0))
        (progn (ci-put (at s 20) key model) (progn0))))
    (ci-put (at s 21) (cat "doc:type:" key) (ci-nil))
    (each (ci-pack s (ci-cdr (ci-cdr forms))) (lambda ((option node)) unit
      (when (and condition (= (ci-kw (ci-car option)) "report"))
        (cg-install-report s env name (ci-first option 1)))
      (when (= (ci-kw (ci-car option)) "default-initargs")
        (let ((p (dl-box (ci-cdr option))))
          (while (ci-more p)
            (let* ((arg (ci-pop p)) (form (ci-pop p)))
              (push! (at model 5) (add (two "default" arg form) env))))))
      (when (= (ci-kw (ci-car option)) "documentation")
        (ci-put (at s 21) (cat "doc:type:" key) (ci-first option 1)) (progn0))))
    (each slots (lambda ((raw node)) unit
      (let* ((field (if (ci-pair raw) (ci-car raw) raw)) (p (dl-box (ci-cdr raw))))
        (while (ci-more p)
          (let ((kind (ci-kw (ci-pop p))) (fn (ci-pop p)))
            (when (or (= kind "reader") (= kind "writer") (= kind "accessor"))
              (cg-install-access s name field fn (= kind "writer"))
              (when (and (ci-ok s) (= kind "accessor"))
                (cg-install-access s name field (ci-two (ci-cl-symbol s "setf") fn) true))))))))
    (ci-get (at s 20) key)))
; Bare CL condition superclasses retain the standard hierarchy even when
; the image has not materialized their complete class descriptors.
(defun cg-standard-condition-is ((from str) (to str)) bool
  (and (cf-known-condition? from) (cf-known-condition? to)
       (cf-condition-is from to)))
(defun cg-parent ((s node) (model node) (key str)) node
  (let ((parent (if (> (size model) 7) (ci-get (at model 7) key) (missing))))
    (if (found parent) parent
      (let ((resolved (ci-get (at s 20) key)))
        (when (and (found resolved) (> (size model) 7)) (ci-put (at model 7) key resolved) (progn0))
        resolved))))
(defun cg-is ((s node) (class node) (key str) (depth i64)) bool
  (and (= (tag class) "class") (< depth 32)
    (or (= (get class 0) key)
      (and (= key "condition") (> (size class) 4) (dl-truth (at class 4)))
      (cg-standard-condition-is (get class 0) key)
      (and (> (size class) 2)
        (let ((supers (ci-pack s (at class 2))))
          (fold (i 0 (size supers)) (ok false)
            (let ((super-key (ci-key (at supers i))))
              (or ok (= super-key key)
                  (cg-standard-condition-is super-key key)
                  (cg-is s (cg-parent s class super-key) key (+ depth 1))))))))))
; Class identity is independent of CLASS-NAME and the FIND-CLASS binding.
(defun cg-is-class ((s node) (model node) (target node) (depth i64)) bool
  (and (= (tag model) "class") (< depth 32)
       (or (same-node? model target)
           (and (= (size target) 1)
                (or (= (get target 0) "t")
                    (and (= (get target 0) "standard-object") (> (size model) 3))
                    (cg-is s model (get target 0) 0)))
           (and (> (size model) 2)
                (let ((supers (ci-pack s (at model 2))))
                  (fold (i 0 (size supers)) (ok false)
                    (or ok (cg-is-class s (cg-parent s model (ci-key (at supers i))) target (+ depth 1)))))))))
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
                   (let* ((key (ci-key name)) (known (cg-parent s model key))
                          (base (if (and (not (found known)) (or (cf-known-condition? key) (ci-has " standard-object t " key)))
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
          (cond ((not (dl-kind key "symbolp")) (ci-bad s "initarg name must be a symbol") (progn0))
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
  (let* ((order (cg-precedence s model)) (versions (node "versions"))
         (layout (two "instance-layout" versions (node "locals")))
         (obj (add (two "object" model (ci-table 15)) layout)))
    (each order (lambda ((entry node)) unit
      (let ((owner (at entry 0)))
        (when (> (size owner) 6) (push! versions (at owner 6)))
        (when (ci-ok s) (cg-direct-slots s obj owner (node "args") false order)))))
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
                                                           (cg-eval-initform s init) (missing))))))
                (when (found given) (dl-store cell given) (progn0))
                (when shared (ci-put (at s 21) shared-key cell) (progn0))
                (when (and (not shared) (> (size obj) 2) (= (get obj 2) "instance-layout"))
                  (push! (at (at obj 2) 1) field))
                (ci-put storage key cell) (progn0))))))))
(defun cg-fill ((s node) (obj node) (model node) (args node) (initialize bool) (level i64)) unit
  (when (and (ci-ok s) (> (size model) 3))
    (if (> level 32) (progn (ci-error s "error" "cyclic superclass list") (progn0))
      (progn
        (cg-direct-slots s obj model args initialize (missing))
        (each (ci-pack s (at model 2)) (lambda ((name node)) unit
          (let ((super (ci-get (at s 20) (ci-key name))))
            (when (found super) (cg-fill s obj super args initialize (+ 1 level))))))))))
; SBCL src/pcl/slots.lisp. SLOT-VALUE keeps only the primary result
; of a user method. SETF and SLOT-MAKUNBOUND have prescribed return values.
(defun cg-missing-slot ((s node) (obj node) (field node) (op str) (value node)) node
  (let* ((method (ci-get (at s 1) "slot-missing"))
         (operation (cond ((= op "read") "slot-value") ((= op "store") "setf") (else op))))
    (if (not (found method)) (ci-error s "error" (cat "missing slot " (ci-key field)))
      (let* ((args (add (add (two "args" (ca-class-of s obj) obj) field) (ci-cl-symbol s operation)))
             (answer (dl-primary (ce-call s (missing) method (if (= op "store") (add args value) args)))))
        (cond ((= op "store") value) ((= op "slot-makunbound") obj)
              ((= op "slot-boundp") (dl-bool (dl-truth answer)))
              (else answer))))))
(defun cg-unbound-slot ((s node) (obj node) (field node)) node
  (let ((method (ci-get (at s 1) "slot-unbound")))
    (if (found method)
      (dl-primary (ce-call s (missing) method (add (two "args" (ca-class-of s obj) obj) field)))
      (ci-exit s "error" (node "unbound-slot")
        (add (add (two "condition" (node "unbound-slot") (node (ci-key field))) field) obj)))))
(defun cg-structure-slot ((s node) (obj node) (field node) (op str) (value node)) node
  (let* ((info (cf-structure-info s (get obj 0)))
         (slots (if (found info) (at info 1) (missing)))
         (index (fold (i 0 (size slots)) (found-index 0)
                  (if (ci-eql field (sd-first (at slots i))) (+ i 1) found-index))))
    (cond ((= op "slot-exists-p") (dl-bool (> index 0)))
          ((= index 0) (cg-missing-slot s obj field op value))
          ((= op "store") (sd-store s obj index value))
          ((= op "slot-makunbound")
           (sd-store s obj index (node "unbound-definition")) obj)
          (else (let ((v (sd-value obj index)))
                  (cond ((= op "slot-boundp") (dl-bool (/= (tag v) "unbound-definition")))
                        ((= (tag v) "unbound-definition") (cg-unbound-slot s obj field))
                        (else v)))))))
; SBCL src/pcl/std-class.lisp, MAKE-INSTANCES-OBSOLETE and
; OBSOLETE-INSTANCE-TRAP. Old instances pin their previous local names
; and a layout token for every contributor to the precedence list.
(defun cg-obsolete ((s node) (designator node) (model node)) node
  (cond ((or (/= (tag model) "class") (< (size model) 7))
         (ci-error s "error" "expected a defined standard class"))
        ((dl-kind designator "symbolp")
         (ce-call s (missing) (ci-cl-symbol s "make-instances-obsolete") (one "args" model))
         designator)
        (else
          (set-tag! (at model 6) "obsolete-layout")
          (set-at! model 6 (node "current-layout")) model)))
(defun cg-refresh-layout ((s node) (obj node)) unit
  (let* ((fresh (cg-allocate s (at obj 0))) (old (at obj 1))
         (locals (ci-table 15)) (added (node "args")) (removed (node "args")) (plist (node "args")))
    (each (at (at fresh 2) 1) (lambda ((field node)) unit
      (let* ((key (ci-key field)) (prior (ci-get old key)))
        (ci-put locals key field)
        (if (found prior)
          (progn (dl-store (ci-get (at fresh 1) key) (at prior 0)) (progn0))
          (push! added field)))))
    (each (at (at obj 2) 1) (lambda ((field node)) unit
      (let ((key (ci-key field)))
        (unless (found (ci-get locals key))
          (push! removed field)
          (let ((value (at (ci-get old key) 0)))
            (when (found value) (push! plist field) (push! plist value)))))))
    (when (ci-ok s)
      ; Publish the new layout before calling user methods that read slots.
      (set-at! obj 1 (at fresh 1)) (set-at! obj 2 (at fresh 2))
      (ce-call s (missing) (ci-cl-symbol s "update-instance-for-redefined-class")
               (add (add (two "args" obj (dl-suffix added 0)) (dl-suffix removed 0)) (dl-suffix plist 0)))
      (progn0))))
(defun cg-ensure-current ((s node) (obj node)) unit
  (when (and (= (tag obj) "object") (> (size obj) 2) (= (get obj 2) "instance-layout") (ci-ok s))
    (let ((versions (at (at obj 2) 0)))
      (when (fold (i 0 (size versions)) (stale false)
              (or stale (= (get versions i) "obsolete-layout")))
        (cg-refresh-layout s obj)))))
(defun cg-slot ((s node) (v node) (field node) (op str) (value node)) node
  (cg-ensure-current s v)
  (let* ((key (ci-key field)) (cell (if (= (tag v) "object") (ci-get (at v 1) key) (missing))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((= (tag v) "struct") (cg-structure-slot s v field op value))
          ((= op "slot-exists-p") (dl-bool (found cell)))
          ((not (found cell)) (cg-missing-slot s v field op value))
          ((= op "slot-boundp") (dl-bool (found (at cell 0))))
          ((= op "slot-makunbound") (dl-store cell (missing)) v)
          ((= op "store") (dl-store cell value))
          ((found (at cell 0)) (at cell 0))
          (else (cg-unbound-slot s v field)))))
(defun cg-initialize-slot ((s node) (cell node) (options node) (args node) (selected bool)) unit
  (let ((given (cg-slot-arg args options)) (init (ci-opt options 0 "initform" (missing))))
    (cond ((found given) (dl-store cell given) (progn0))
          ((and selected (not (found (at cell 0))) (found init))
           (let ((value (cg-eval-initform s init)))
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
; SBCL src/pcl/init.lisp DEFAULT-INITARGS. Explicit arguments win.
; Visit classes most-specific first and evaluate only surviving defaults.
(defun cg-default-initargs ((s node) (model node) (args node)) node
  (let ((actual (node "args")) (seen (ci-table 15)))
    (fold (i 0 (size args)) (unused 0)
      (push! actual (at args i))
      (when (= (rem i 2) 1) (ci-put seen (ci-key (at args i)) (ci-yes)) (progn0)) 0)
    (each (cg-precedence s model) (lambda ((entry node)) unit
      (let ((owner (at entry 0)))
        (when (and (> (size owner) 5) (= (get owner 5) "defaults"))
          (each (at owner 5) (lambda ((item node)) unit
            (let ((key (ci-key (at item 0))))
              (when (and (ci-ok s) (not (found (ci-get seen key))))
                (ci-put seen key (ci-yes))
                (push! actual (at item 0))
                (push! actual (ce-one s (at item 2) (at item 1)))))))))))
    actual))
(defun cg-call-with-initargs ((s node) (op str) (actual node) (args node)) node
  (fold (i 1 (size args)) (unused 0) (push! actual (at args i)) 0)
  (ce-call s (missing) (ci-cl-symbol s op) actual))
 ; SBCL src/pcl/std-class.lisp %CHANGE-CLASS and src/pcl/init.lisp
; UPDATE-INSTANCE-FOR-DIFFERENT-CLASS. Each local slot has its own
; binding cell. Only previously present local values are copied into
; the new instance. Class-allocated destinations keep their shared cells.
(defun cg-change-slots ((s node) (old node) (current node) (initargs node) (copy-values bool)) node
  (let ((order (cg-precedence s (at current 0))) (seen (ci-table 31)) (added (node "args")))
    (each order (lambda ((entry node)) unit
      (let ((model (at entry 0)))
        (when (> (size model) 3)
          (each (at model 3) (lambda ((raw node)) unit
            (let* ((field (sd-first raw)) (key (ci-key field)) (prior (ci-get (at old 1) key)))
              (when (not (found (ci-get seen key)))
                (ci-put seen key (ci-yes))
                (let ((opts (cg-slot-options s order key (missing))))
                  (unless (= (ci-kw (ci-opt opts 0 "allocation" (ci-nil))) "class")
                    (cond ((not (found prior)) (push! added field))
                          ((and copy-values (not (found (cg-slot-arg initargs opts))))
                           (dl-store (ci-get (at current 1) key) (at prior 0)) (progn0))
                          (else (progn0)))))))))))))
    (dl-suffix added 0)))
(defun cg-update-class ((s node) (args node) (old node) (current node)) node
  (let* ((initargs (dx-tail args 1))
         (added (cg-change-slots s old current initargs false)))
    (if (ci-ok s)
      (cg-call-with-initargs s "shared-initialize" (two "args" current added) initargs)
      (ci-nil))))
(defun cg-change-class ((s node) (args node) (instance node) (model node)) node
  (cond ((or (/= (tag instance) "object") (/= (tag model) "class") (< (size model) 4))
         (ci-error s "error" "CHANGE-CLASS requires standard objects and classes"))
        ((/= (rem (size args) 2) 0) (ci-bad s "missing change-class initarg value"))
        (else
         (let* ((layout (if (> (size instance) 2) (at instance 2) (missing)))
                (old (two "object" (at instance 0) (at instance 1)))
                (fresh (cg-allocate s model)) (initargs (dx-tail args 1)))
           (when (ci-ok s) (cg-change-slots s old fresh initargs true) (progn0))
           (when (ci-ok s)
             (set-at! instance 0 model)
             (set-at! instance 1 (at fresh 1))
             (when (> (size instance) 2) (set-at! instance 2 (at fresh 2)))
             (cg-call-with-initargs s "update-instance-for-different-class"
                                    (two "args" old instance) initargs)
             (unless (ci-ok s)
               (set-at! instance 0 (at old 0))
               (set-at! instance 1 (at old 1))
               (when (found layout) (set-at! instance 2 layout))))
           instance))))
(defun cg-op ((s node) (op str) (args node) (x node) (y node)) node
  (let ((model (if (= (tag x) "class") x (ci-get (at s 20) (ci-key x)))))
    (cond
      ((= op "make-instances-obsolete") (cg-obsolete s x model))
      ((= op "update-instance-for-redefined-class")
       (cg-call-with-initargs s "shared-initialize" (two "args" x y) (dx-tail args 3)))
      ((= op "change-class") (cg-change-class s args x y))
      ((= op "update-instance-for-different-class") (cg-update-class s args x y))
      ((= op "class-name") (if (> (size model) 1) (at model 1)
                             (if (found model) (cr-atom s (get model 0)) (ci-type-error s op))))
      ((= op "allocate-instance")
       (cond ((and (= (tag x) "class") (> (size model) 3)) (cg-allocate s model))
             ((cf-type s x (node "structure-class"))
              (sd-shell (get x 0) (cf-structure-info s (get x 0))))
             (else (ci-type-error s "expected standard or structure class"))))
      ((= op "shared-initialize") (cg-shared-initialize s x y args))
      ((or (= op "initialize-instance") (= op "reinitialize-instance"))
       (cg-call-with-initargs s "shared-initialize"
         (two "args" x (dl-bool (= op "initialize-instance"))) args))
      ((= op "make-condition")
       (if (and (found model) (> (size model) 3))
         (let ((obj (two "object" model (ci-table 15))))
           (cg-fill s obj model (cg-default-initargs s model (xc-condition-args s (get model 0) args)) true 0)
           (if (and (ci-ok s) (cg-is s model "simple-condition" 0))
             (add obj (two "simple-fields" (ci-opt args 1 "format-control" (ci-nil))
                                           (ci-opt args 1 "format-arguments" (ci-nil))))
             obj))
         (cs-make-condition s args)))
      ((= op "make-instance")
       (if (not (found model))
         (ci-error s "error" (cat "unknown class " (ci-key x)))
         (let* ((actual (cg-default-initargs s model args))
                (obj (cg-call-with-initargs s "allocate-instance" (one "args" model) actual)))
           (when (ci-ok s) (cg-call-with-initargs s "initialize-instance" (one "args" obj) actual) (progn0))
           obj)))
      ((/= (size args) 2) (ci-bad s op))
      ((not (dl-kind y "symbolp")) (ci-wrong s op y "symbol"))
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
    (cond ((and (= (tag owner) "compiled") (> (size owner) 2)) (at owner 2))
          ((and (= (tag owner) "generic") (> (size owner) 4)) (at owner 4))
          (else (ci-nil)))))
(defun cg-function-doc-write ((s node) (f node) (v node)) node
  (let ((owner (cg-function-doc-owner f)))
    (cond ((not (or (ci-null v) (= (tag v) "text"))) (ci-type-error s "function documentation"))
          ((= (tag owner) "generic")
           (if (> (size owner) 4) (set-at! owner 4 v) (push! owner v)) v)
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
(defun cg-expander-doc ((s node) (vs node) (writer bool)) node
  (let* ((owner (ci-arg vs (if writer 1 0))) (kind (ci-key (ci-arg vs (if writer 2 1))))
         (key (cat3 "doc:" kind (cat ":" (sx-name owner)))) (published (ci-get (at s 21) key)))
    (cond (writer (ci-put (at s 21) key (ci-arg vs 0)))
          ((found published) published)
          ((= kind "compiler-macro")
           (let ((fn (ci-get (at s 21) (mx-name owner))))
             (if (found fn) (cg-function-doc-read fn) (ci-nil))))
          (else (let ((doc (ci-get (at s 21) (cat "setf-doc:" (ci-key owner)))))
                  (if (found doc) doc (ci-nil)))))))
 ; PCL documentation.lisp shares type documentation between the
; class and the defining symbol. Method documentation belongs to the
; compiled method function and survives changes to the method table.
(defun cg-class-doc ((s node) (vs node) (writer bool)) node
  (let* ((obj (ci-arg vs (if writer 1 0))) (kind (ci-arg vs (if writer 2 1)))
         (owner (if (= (tag obj) "class") (get obj 0) (ci-key obj)))
         (key (cat (if (= (ci-key kind) "method-combination") "doc:method-combination:" "doc:type:") owner))
         (doc (ci-get (at s 21) key)))
    (cond ((= (tag obj) "method")
           (if writer (cg-function-doc-write s (at obj 1) (ci-arg vs 0)) (cg-function-doc-read (at obj 1))))
          (writer (ci-put (at s 21) key (ci-arg vs 0)))
          ((found doc) doc)
          (else (ci-nil)))))
(defun cg-doc-define-generic ((s node) (writer bool)) node
  (let* ((name (ci-cl-symbol s "documentation"))
         (g (cg-generic (if writer (ci-two (ci-cl-symbol s "setf") name) name)))
         (function (ci-cl-symbol s "function")))
    (let ((handler (if writer "expander-doc-writer" "expander-doc-reader")))
      (cg-doc-add-method s g "symbol" (ci-cl-symbol s "setf") writer handler)
      (cg-doc-add-method s g "symbol" (ci-cl-symbol s "compiler-macro") writer handler)
      (cg-doc-add-method s g "cons" (ci-cl-symbol s "compiler-macro") writer handler))
    (let ((handler (if writer "class-doc-writer" "class-doc-reader")))
      (cg-doc-add-method s g "class" (ci-yes) writer handler)
      (cg-doc-add-method s g "class" (ci-cl-symbol s "type") writer handler)
      (cg-doc-add-method s g "symbol" (ci-cl-symbol s "type") writer handler)
      (cg-doc-add-method s g "symbol" (ci-cl-symbol s "structure") writer handler)
      (cg-doc-add-method s g "symbol" (ci-cl-symbol s "method-combination") writer handler)
      (cg-doc-add-method s g "method" (ci-yes) writer handler))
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
        ((= kind "export")
         (let ((users (cf-export-users s pkg)))
           (each (ci-pack s args) (lambda ((item node)) unit
             (when (ci-ok s)
               (let ((raw (get (sp-text s item) 0)))
                 (when (ci-ok s) (cf-export-symbol s pkg (cs-intern pkg raw true) users))))))))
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
                    ((= kind "intern")
                      (let ((raw (get (sp-text s item) 0)))
                        (when (ci-ok s)
                          (cs-intern pkg raw true) (progn0))))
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
