; Native function entry and runtime bindings. Lexical bindings are shared cells. Dynamic frames are restored
; on normal return and on every transfer of control.
(defun ce-one ((s node) (env node) (x node)) node (dl-primary (sn-operand s env x)))
(defun ce-body ((s node) (env node) (xs node)) node
  (let ((cur (dl-box xs)) (v (dl-box (ci-nil))))
    (while (and (ci-more cur) (ci-ok s)) (dl-store v (sn-operand s env (ci-pop cur)))) (at v 0)))
(defun ce-args ((s node) (env node) (xs node) (many bool)) node
  (let ((cur (dl-box xs)) (vs (node "args")))
    (while (and (ci-more cur) (ci-ok s))
      (let ((v (sn-operand s env (ci-pop cur))))
        (if many (progn (dl-packet-append vs v) (progn0)) (push! vs (dl-primary v)))))
    (unless (ci-null (at cur 0)) (ci-bad s "invalid argument list") (progn0)) vs))
(defun ce-scope ((s node) (env node) (ps node) (vs node) (whole node)) node
  (ce-scope-special s env ps vs whole (node "names")))
 ; Lambda-list keyword names compare by symbol identity, not spelling.
(defun ce-lambda-key ((s node) (spec node)) node
  (let ((first (if (ci-pair spec) (ci-car spec) spec)))
    (if (ci-pair first) (ci-car first) (ci-keyword s (ci-name first)))))
(defun ce-key-argument ((args node) (start i64) (key node)) node
  (let ((n (/ (dt-max 0 (- (size args) start)) 2)))
    (fold (j 0 n) (value (missing))
      (let ((k (+ start (* 2 (- (- n 1) j)))))
        (if (ci-eql key (at args k)) (at args (+ k 1)) value)))))
; Collect accepted keys without evaluating their default forms.
(defun ce-lambda-keys ((s node) (params node)) node
  (let ((p (dl-box params)) (keys (node "keys")) (allow (node "")) (done (node "")))
    (while (and (ci-more p) (not (found done)) (ci-ok s))
      (let* ((spec (ci-pop p)) (name (ci-name spec)))
        (cond ((= name "&aux") (set-tag! done "yes"))
              ((= name "&allow-other-keys") (set-tag! allow "yes"))
              ((= name "&environment") (ci-next p))
              (else (push! keys (ce-lambda-key s spec))))))
    (two "lambda-keys" keys allow)))
(defun ce-key-allowed? ((keys node) (key node)) bool
  (fold (j 0 (size keys)) (ok false) (or ok (ci-eql key (at keys j)))))
(defun ce-validate-key-tail ((s node) (allowed node) (declared-open bool) (args node) (start i64)) unit
  (let* ((allow-key (ci-keyword s "allow-other-keys"))
         (caller (ce-key-argument args start allow-key))
         (open (or declared-open (and (found caller) (dl-truth caller))))
         (count (- (size args) start)))
    (when (/= (rem count 2) 0) (ci-bad s "odd keyword arguments") (progn0))
    (fold (j 0 (/ count 2)) (dummy 0)
      (let ((key (at args (+ start (* 2 j)))))
        (when (and (ci-ok s)
                   (or (not (dl-kind key "symbolp"))
                       (and (not open) (not (ci-eql key allow-key)) (not (ce-key-allowed? allowed key)))))
          (ci-bad s "unknown or invalid keyword argument") (progn0))) 0)
    (progn0)))
(defun ce-validate-key-arguments ((s node) (params node) (args node) (start i64)) unit
  (let ((decl (ce-lambda-keys s params)))
    (ce-validate-key-tail s (at decl 0) (found (at decl 1)) args start)))
 ; Binding a destructuring pattern is the same operation whether
; its value comes from a required, optional, key or rest argument.
; A required-only dotted pattern consumes a finite prefix and binds the
; remaining object itself, including a non-list tail. &WHOLE observes the
; original value; other markers use the existing mode-aware binder.
(defun ce-required-dotted-pattern? ((pattern node)) bool
  (let ((p (dl-box pattern)) (fast (dl-box pattern)) (plain (node "yes")))
    (while (and (ci-more p) (= (tag plain) "yes"))
      (let ((k (ci-name (ci-pop p))))
        (when (or (= k "&optional") (= k "&key") (= k "&rest") (= k "&body")
                  (= k "&environment") (= k "&allow-other-keys") (= k "&aux"))
          (set-tag! plain "no")))
      (when (ci-more fast) (ci-next fast))
      (when (ci-more fast) (ci-next fast))
      (when (and (ci-more p) (same-node? (at p 0) (at fast 0))) (set-tag! plain "no")))
    (and (= (tag plain) "yes") (= (tag (at p 0)) "sym"))))
(defun ce-bind-required-dotted ((s node) (env node) (pattern node) (value node) (specials node)) node
  (let ((p (dl-box pattern)) (v (dl-box value)) (e (dl-box env)))
    (while (and (ci-more p) (ci-ok s))
      (let ((spec (ci-pop p)))
        (cond ((= (ci-name spec) "&whole")
               (if (ci-more p)
                 (progn (dl-store e (ce-bind-pattern s (at e 0) (ci-pop p) value specials)) (progn0))
                 (progn (ci-bad s "missing &whole pattern") (progn0))))
              ((ci-more v)
               (dl-store e (ce-bind-pattern s (at e 0) spec (ci-pop v) specials)) (progn0))
              (else (ci-bad s "missing destructuring argument") (progn0)))))
    (if (ci-ok s) (ce-let-bind s (at e 0) (ci-key (at p 0)) (at v 0) specials) (at e 0))))
(defun ce-bind-pattern ((s node) (env node) (pattern node) (value node) (specials node)) node
  (cond ((and (ci-pair pattern) (ce-required-dotted-pattern? pattern))
         (ce-bind-required-dotted s env pattern value specials))
        ((ci-pair pattern)
         (ce-scope-special s env pattern (ci-pack s value) value specials))
        ((ci-null pattern)
         (unless (ci-null value) (ci-bad s "nonempty value for empty destructuring pattern") (progn0)) env)
        (else (ce-let-bind s env (ci-key pattern) value specials))))
 ; &ENVIRONMENT is bound before any default initializer, even if the
; lambda-list marker occurs after that initializer.
(defun ce-expansion-environment ((env node)) node
  (if (found env) (one "environment" env) (ci-nil)))
(defun ce-macro-environment ((s node) (env node) (params node) (specials node)) node
  (let ((p (dl-box params)) (scope (dl-box env)) (done (node "")))
    (while (and (ci-more p) (not (found done)) (ci-ok s))
      (let ((spec (ci-pop p)))
        (when (= (ci-name spec) "&environment")
          (let ((var (ci-pop p)))
            (dl-store scope (ce-let-bind s env (ci-key var) (ce-expansion-environment (at s 23)) specials))
            (progn0)) (set-tag! done "yes"))))
    (at scope 0)))
(defun ce-scope-special ((s node) (env node) (ps node) (vs node) (whole node) (specials node)) node
  (let ((p (dl-box ps)) (e (dl-box (ce-macro-environment s env ps specials))) (i (iv-num 0)) (mode (node "required")) (rest (node "no")))
    (while (and (ci-more p) (ci-ok s))
      (let* ((spec (ci-pop p)) (k (ci-name spec)) (listp (ci-pair spec))
             (first (if listp (ci-car spec) spec)) (key (= (tag mode) "&key"))
             (var (if (and key (ci-pair first)) (ci-first first 1) first)))
        (cond
          ((= k "&environment") (ci-next p))
          ((or (= k "&rest") (= k "&body") (= k "&whole"))
           (let ((v (if (= k "&whole") whole
                       (progn (set-tag! rest "yes") (dl-suffix vs (pos i))))))
             (dl-store e (ce-bind-pattern s (at e 0) (ci-pop p) v specials)) (progn0)))
          ((= k "&key")
           (ce-validate-key-arguments s (at p 0) vs (pos i))
           (set-tag! rest "yes") (set-tag! mode k))
          ((or (= k "&optional") (= k "&aux")) (set-tag! mode k))
          ((= k "&allow-other-keys") (progn0))
          (else
            (let* ((arg (cond (key (ce-key-argument vs (pos i) (ce-lambda-key s spec)))
                              ((= (tag mode) "&aux") (missing))
                              ((< (pos i) (size vs)) (move i (+ 1 (pos i))) (at vs (- (pos i) 1)))
                              (else (missing))))
                   (v (cond ((found arg) arg) ((= (tag mode) "required") (ci-bad s "missing argument"))
                            (else (ce-one s (at e 0) (ci-first spec 1))))))
              (dl-store e (ce-bind-pattern s (at e 0) (if (= (tag mode) "required") spec var) v specials))
              (when (and listp (/= (tag mode) "required") (ci-pair (ci-cdr (ci-cdr spec))))
                (dl-store e (ce-let-bind s (at e 0) (ci-key (ci-first spec 2)) (dl-bool (found arg)) specials)) (progn0)))))))
    (when (and (not (ci-null (at p 0))) (= (get p 0) "sym"))
      (dl-store e (ce-let-bind s (at e 0) (ci-key (at p 0)) (dl-suffix vs (pos i)) specials)) (set-tag! rest "yes"))
    (when (and (< (pos i) (size vs)) (= (tag rest) "no") (/= (tag mode) "&key"))
      (ci-bad s "excess arguments") (progn0))
    (at e 0)))
; A lexical function binding suppresses a macro of the same name,
; including a global macro. Nearest lexical operator binding wins.
(defun ce-lexical-macro ((env node) (key str)) node
  (let ((p (dl-box env)) (answer (dl-box (missing))) (done (node "")))
    (while (and (> (size (at p 0)) 0) (not (found done)))
      (let ((frame (at p 0)))
        (cond ((= (tag frame) (cat "m:" key))
               (dl-store answer (at (at frame 0) 0)) (set-tag! done "yes"))
              ((= (tag frame) (cat "f:" key))
               (dl-store answer (node "macro-shadow")) (set-tag! done "yes"))
              (else (dl-store p (at frame 1)) (progn0)))))
    (at answer 0)))
(defun ce-function ((s node) (env node) (sym node) (macro bool)) node
  (let* ((key (sx-name sym)) (l (if macro (ce-lexical-macro env key) (ci-local env (cat "f:" key)))))
    (cond ((= (tag l) "macro-shadow") (missing))
          ((found l) (if macro l (at l 0)))
          (else (ci-get (at s (if macro 2 1)) key)))))
(defun ce-fn ((env node) (name node) (forms node)) node (add (two "function" name forms) env))
(defun ce-end-block ((s node) (name node) (v node)) node
  (if (and (= (get s 5) "return") (ci-eql (at (at s 5) 0) name)) (ci-take s) v))
(defun ce-call ((s node) (env node) (fn node) (vs node)) node
  (if (not (ci-ok s)) (ci-nil)
    (let* ((f (if (dl-kind fn "symbolp") (ce-function s env fn false) fn)))
      (cond ((= (tag f) "compiled") (sx-run s f vs))
            ((= (tag f) "expander") (sh-apply-macro s f vs))
            ((= (tag f) "formatter") (ct-formatter s f vs))
            ((= (tag f) "complement") (dl-bool (ci-null (dl-primary (ce-call s env (at f 0) vs)))))
            ((= (tag f) "constant-fn") (at f 0))
            ((= (tag f) "access")
             (if (= (get f 0) "writer") (cg-slot s (ci-arg vs 1) (at f 1) "store" (ci-arg vs 0))
               (cg-slot s (ci-arg vs 0) (at f 1) "read" (missing))))
            ((= (tag f) "package-doc-reader") (cg-package-doc-read (ci-arg vs 0)))
            ((= (tag f) "package-doc-writer") (cg-package-doc-write s (ci-arg vs 1) (ci-arg vs 0)))
            ((= (tag f) "variable-doc-reader") (cg-variable-doc-read s (ci-arg vs 0)))
            ((= (tag f) "variable-doc-writer") (cg-variable-doc-write s (ci-arg vs 1) (ci-arg vs 0)))
            ((= (tag f) "function-doc-reader") (cg-function-doc-read (ci-arg vs 0)))
            ((= (tag f) "function-doc-writer") (cg-function-doc-write s (ci-arg vs 1) (ci-arg vs 0)))
            ((= (tag f) "function-name-doc-reader") (cg-function-name-doc-read s (ci-arg vs 0)))
            ((= (tag f) "function-name-doc-writer") (cg-function-name-doc-write s (ci-arg vs 1) (ci-arg vs 0)))
            ((= (tag f) "generic") (cg-dispatch s env f vs))
            ((= (tag f) "call-next-method") (cg-next-method s env (at f 0) vs false))
            ((= (tag f) "next-method-p") (cg-next-method s env (at f 0) vs true))
            ((= (tag f) "standard-reader") (sh-standard-reader s f vs))
            ((= (tag f) "structure-op") (cf-structure-op s f vs))
            ((or (not (found f)) (= (tag f) "builtin"))
             (cf-call-named s env (if (= (tag f) "builtin") (get f 0) (ci-key fn)) vs fn))
            (else (ci-type-error s "expected function designator"))))))
(defun ce-qq-tail-form? ((x node)) bool
  (let ((head (ci-car x)))
    (and (= (tag head) "sym") (= (get head 2) "lispect-reader")
         (or (= (ci-name head) "unquote") (= (ci-name head) "quasiquote")))))
; Lists and vectors share the same element expansion and splicing rules.
(defun ce-qq-element ((s node) (env node) (a node) (depth i64) (items node)) unit
  (let ((v (ce-qq s env a depth)))
    (if (and (= depth 1) (= (ci-name (ci-car a)) "unquote-splicing"))
      (let ((ys (ci-pack s v))) (each ys (lambda ((y node)) unit (push! items y))))
      (push! items v))))
(defun ce-qq-vector ((s node) (env node) (x node) (depth i64)) node
  (let ((items (node "args")))
    (each x (lambda ((a node)) unit
      (when (ci-ok s) (ce-qq-element s env a depth items))))
    (dl-vector items)))
(defun ce-qq ((s node) (env node) (x node) (depth i64)) node
  (let ((op (ci-name (ci-car x))))
    (cond ((= (tag x) "vector") (ce-qq-vector s env x depth))
          ((not (ci-pair x)) x)
          ((or (= op "unquote") (= op "unquote-splicing"))
           (if (= depth 1) (ce-one s env (ci-first x 1))
             (ci-two (ci-car x) (ce-qq s env (ci-first x 1) (- depth 1)))))
          ((= op "quasiquote") (ci-two (ci-car x) (ce-qq s env (ci-first x 1) (+ depth 1))))
          (else
            (let ((items (node "args")) (cur (dl-box x)))
              (while (and (ci-more cur) (not (ce-qq-tail-form? (at cur 0))) (ci-ok s))
                (ce-qq-element s env (ci-pop cur) depth items))
              (fold (i 0 (size items)) (v (if (ce-qq-tail-form? (at cur 0))
                                             (ce-qq s env (at cur 0) depth) (at cur 0)))
                (dl-pair (at items (- (- (size items) 1) i)) v)))))))
; Collect local SPECIAL names from leading declarations only.
(defun ce-let-specials ((s node) (body node)) node
  (let ((cur (dl-box body)) (names (node "names")))
    (while (and (ci-more cur) (= (ci-key (ci-car (ci-car (at cur 0)))) "declare") (ci-ok s))
      (let ((decs (ci-pack s (ci-cdr (ci-pop cur)))))
        (each decs (lambda ((spec node)) unit
          (when (= (ci-key (ci-car spec)) "special")
            (each (ci-pack s (ci-cdr spec)) (lambda ((sym node)) unit
              (push! names sym))))))))
    names))
; Persist SPECIAL declarations as Lisp symbols, not untyped key nodes.
(defun ce-special-name? ((specials node) (key str)) bool
  (fold (i 0 (size specials)) (found-name false)
    (or found-name (= (ci-key (at specials i)) key))))
(defun ce-let-bind ((s node) (env node) (key str) (v node) (specials node)) node
  (if (ce-special-name? specials key) (ci-special-bind s env key v)
    (ci-bind s env key v)))
 ; Install special references only in the lexical body, without binding a value.
(defun ce-special-scope ((env node) (specials node)) node
  (fold (i 0 (size specials)) (e env) (ci-special-reference e (ci-key (at specials i)))))
(defun ce-function-scope ((s node) (f node) (vs node) (whole node)) node
  (let* ((forms (at f 1)) (body (ci-cdr forms))
         (decs (if (and (= (tag (ci-car body)) "text") (ci-pair (ci-cdr body))) (ci-cdr body) body))
         (specials (ce-let-specials s decs))
         (scope (ce-scope-special s (at f 2) (ci-car forms) vs whole specials)))
    (ce-special-scope scope specials)))
 ; SYMBOL-MACROLET bindings must be ordinary non-special variables.
; A local SPECIAL declaration for another variable affects only the body.
(defun ce-symbol-macro-binding ((s node) (env node) (b node) (specials node)) node
  (let* ((parts (ci-pack s b)) (sym (ci-arg parts 0)) (key (ci-key sym)))
    (cond ((not (ci-ok s)) env)
          ((or (/= (size parts) 2) (/= (tag sym) "sym") (ci-keyword? sym)
               (found (ci-get (at s 12) key))
               (found (ci-get (at s 21) (cat "constant:" key)))
               (ce-special-name? specials key))
           (ci-bad s "symbol-macrolet binding") env)
          (else (ci-env env (cat "symbol-macro:" key) (ci-arg parts 1))))))
(defun ce-symbol-macrolet ((s node) (env node) (forms node) (body node)) node
  (let* ((bindings (ci-pack s forms)) (specials (ce-let-specials s body))
         (scope (fold (i 0 (size bindings)) (e env)
                  (ce-symbol-macro-binding s e (at bindings i) specials))))
    (if (ci-ok s) (ce-body s (ce-special-scope scope specials) body) (ci-nil))))
(defun ce-locally ((s node) (env node) (body node)) node
  (ce-body s (ce-special-scope env (ce-let-specials s body)) body))
 ; Validate the PROGV name list before installing any dynamic cells.
(defun ce-progv-symbols ((s node) (symbols node)) unit
  (each symbols (lambda ((sym node)) unit
    (when (ci-ok s)
      (cond ((not (dl-kind sym "symbolp")) (ci-wrong s "progv symbol" sym "symbol") (progn0))
            ((or (ci-null sym) (= (tag sym) "t") (ci-keyword? sym)
                 (found (ci-get (at s 21) (cat "constant:" (ci-key sym)))))
             (ci-bad s "progv constant") (progn0))
            (else (progn0)))))))
 ; PROGV creates dynamic value cells, never lexical references.
(defun ce-progv-bind ((s node) (symbols node) (bindings node)) unit
  (let ((i (iv-num 0)))
    (each symbols (lambda ((sym node)) unit
      (set-at! s 4 (ci-env (at s 4) (ci-key sym)
                     (if (< (pos i) (size bindings)) (at bindings (pos i)) (missing))))
      (move i (+ (pos i) 1))))))
 ; Evaluate both operands in the caller, then restore the dynamic environment
; even when the body returns through THROW, GO, RETURN-FROM or an error.
(defun ce-progv ((s node) (env node) (forms node)) node
  (if (not (ci-pair (ci-cdr forms))) (ci-bad s "progv operands")
    (let* ((names (ce-one s env (ci-car forms)))
           (vals (ce-one s env (ci-first forms 1)))
           (symbols (ci-pack s names)) (bindings (ci-pack s vals))
           (saved (at s 4)))
      (ce-progv-symbols s symbols)
      (if (not (ci-ok s)) (ci-nil)
        (progn (ce-progv-bind s symbols bindings)
          (let ((v (ce-locally s env (ci-cdr (ci-cdr forms)))))
            (set-at! s 4 saved) v))))))
