; Live compiler for the Common Lisp image. Adapted from SBCL 2.6.11
; src/compiler/main.lisp COMPILE and src/compiler/ir1tran.lisp's
; IR1-CONVERT / IR1-CONVERT-COMBINATION. See compiler/sbcl/COPYING.
; The backend uses Lispect continuations and its existing ARM64 emitter.
; References and quoted data go into a GC-visible constant pool. Only
; generated names and constant indices are emitted as source.

(defun sx-reference ((kind str) (value node)) node (one kind value))
(defun sx-combination ((s node) (env node) (name node) (forms node) (depth i64)) node
  (let ((ir (one "call" name)) (p (dl-box forms)))
    (while (and (ci-more p) (ci-ok s) (< (size ir) 128))
      (push! ir (sx-convert s env (ci-pop p) (+ depth 1))))
    (unless (ci-null (at p 0)) (ci-bad s "invalid or oversized call") (progn0)) ir))
(defun sx-sequence ((s node) (env node) (forms node) (depth i64)) node
  (let ((ir (node "sequence")) (p (dl-box forms)))
    (while (and (ci-more p) (ci-ok s) (< (size ir) 1024))
      (push! ir (sx-convert s env (ci-pop p) (+ depth 1))))
    (unless (ci-null (at p 0)) (ci-bad s "invalid or oversized body") (progn0))
    (if (= (size ir) 0) (sx-reference "constant" (ci-nil)) ir)))
(defun sx-let ((s node) (env node) (bindings node) (body node) (serial bool) (depth i64)) node
  (let* ((names (node "bindings")) (ir (one (if serial "let*" "let") names)) (p (dl-box bindings)))
    (while (and (ci-more p) (ci-ok s) (< (size ir) 128))
      (let* ((b (ci-pop p)) (var (if (ci-pair b) (ci-car b) b)))
        (unless (and (= (tag var) "sym") (not (ci-keyword? var))
                     (ci-null (ci-cdr (ci-cdr b))))
          (ci-bad s "invalid variable binding") (progn0))
        (push! names var)
        (push! ir (sx-convert s env (ci-first b 1) (+ 1 depth)))))
    (unless (ci-null (at p 0)) (ci-bad s "invalid binding list") (progn0))
    (add ir (sx-sequence s env body (+ depth 1)))))
(defun sx-convert ((s node) (env node) (form node) (depth i64)) node
  (cond
    ((or (> depth 14) (not (ci-ok s))) (sx-reference "interpret" form))
    ((and (= (tag form) "sym") (not (ci-keyword? form))) (sx-reference "variable" form))
    ((not (ci-pair form)) (sx-reference "constant" form))
    (else
      (let* ((operator (ci-car form)) (op (ci-key operator)) (args (ci-cdr form))
             (a (ci-car args)) (b (ci-first args 1)))
        (cond
          ((= op "quote")
           (unless (and (ci-pair args) (ci-null (ci-cdr args))) (ci-bad s "quote") (progn0))
           (sx-reference "constant" a))
          ((= op "if")
           (unless (and (ci-pair (ci-cdr args)) (ci-null (ci-cdr (ci-cdr (ci-cdr args)))))
             (ci-bad s "if") (progn0))
           (add (two "if" (sx-convert s env a (+ depth 1)) (sx-convert s env b (+ depth 1)))
                (sx-convert s env (ci-first args 2) (+ depth 1))))
          ((or (= op "progn") (= op "locally")) (sx-sequence s env args depth))
          ((= op "the") (sx-convert s env b (+ depth 1)))
          ((= op "block") (two "block" a (sx-sequence s env (ci-cdr args) (+ depth 1))))
          ((= op "return-from") (two "return-from" a (sx-convert s env b (+ depth 1))))
          ((sx-special? operator)
           (if (or (= op "let") (= op "let*")) (sx-let s env a (ci-cdr args) (= op "let*") depth)
             (if (and (= op "setq") (= (tag a) "sym") (ci-pair (ci-cdr args)) (ci-null (ci-cdr (ci-cdr args))))
               (two "set" a (sx-convert s env b (+ depth 1)))
               (sx-reference "interpret" form))))
          ((and (= (tag operator) "sym") (not (found (ce-function s env operator true)))
                (or (found (ci-get (at s 18) op)) (found (ce-function s env operator false))
                    (ci-has " values list list* aref elt identity eq eql equal string= " op)))
           (sx-combination s env operator args depth))
          ; Preserve the dynamic semantics of forms still missing a native
          ; lowering (including local macros and nonlocal control).
          (else (sx-reference "interpret" form)))))))
(defun sx-pool ((pool node) (item node)) str
  (let ((idx (size pool))) (push! pool item) (decimal idx)))
(defun sx-hook ((pool node) (record node) (args str)) str
  (dialect-call "funcall" (cat4 "dispatch " (sx-pool pool record) " " args)))
(defun sx-args ((pool node) (x node) (start i64) (end i64)) str
  (let ((code (node "")))
    (fold (i start end) (n 0)
      (put code (dialect-binary "push!" "packet" (sx-lower pool (at x i)))) 0)
    (put code "packet")
    (dialect-let "packet" "(node (tag constants))" (dialect-call "progn" (join code " ")))))
(defun sx-lower ((pool node) (x node)) str
  (let ((op (tag x)))
    (cond
      ((= op "constant") (dialect-binary "at" "constants" (sx-pool pool (at x 0))))
      ((= op "sequence")
       (let ((code (node "")))
         (each x (lambda ((v node)) unit (put code (sx-lower pool v))))
         (dialect-call "progn" (join code " "))))
      ((= op "if")
       (let ((predicate (sx-hook pool (node "primary") (sx-args pool x 0 1))))
         (dialect-if (dialect-binary "=" (dialect-call "tag" predicate) "\"nil\"")
                     (sx-lower pool (at x 2)) (sx-lower pool (at x 1)))))
      ((= op "block")
       (dialect-if (dialect-binary "=" (dialect-call "tag" (sx-hook pool (node "active") "constants")) "\"t\"")
           (sx-hook pool (one op (at x 0)) (sx-args pool x 1 2))
           (dialect-binary "at" "constants" (sx-pool pool (ci-nil)))))
      ((or (= op "call") (= op "set") (= op "return-from"))
       (sx-hook pool (one op (at x 0)) (sx-args pool x 1 (size x))))
      ((or (= op "let") (= op "let*"))
       (let* ((serial (= op "let*")) (actions (node "")) (last (- (size x) 1)))
         (put actions (sx-hook pool (node "save") "constants"))
         (if serial
           (progn (fold (i 1 last) (k 0)
             (put actions (sx-hook pool (one "bind" (one "bindings" (at (at x 0) (- i 1))))
                                   (sx-args pool x i (+ i 1)))) 0) (progn0))
           (put actions (sx-hook pool (one "bind" (at x 0)) (sx-args pool x 1 last))))
         (put actions (dialect-let "answer" (sx-lower pool (at x last))
           (dialect-binary "progn" (sx-hook pool (node "restore") "constants") "answer")))
         (dialect-call "progn" (join actions " "))))
      (else (sx-hook pool x "constants")))))
(defun sx-code-words ((text str)) str
  ; One private entry with a fixed signature and no external relocations.
  (let* ((forms (read-all text)) (params (at (read-all "((dispatch (fn (i64 node) node)) (constants node))") 0))
         (lib (library)) (m (add (add (two "arm64" lib (node "")) (node "")) (node ""))))
    (put m "0") (put m "1") (push! m (arm-unit)) (push! m (name-index lib))
    (emit-function m "entry" params (node "node") forms 0 (node ""))
    (arm-link (at m 6))))
(defun sx-lambda ((s node) (f node)) node
  (let* ((pool (node "args")) (forms (at f 1))
         (ir (sx-sequence s (at f 2) (ci-cdr forms) 0)))
    (if (not (ci-ok s)) (ci-nil)
      (let* ((text (sx-lower pool ir)) (words (sx-code-words text))
             (code (sb-link-raw words)))
        (if (= (tag code) "machine-code")
          (two "compiled" f (add (two "unit" code pool) (node words)))
          (ci-error s "error" (tag code)))))))
(defun sx-execute ((s node) (frame node) (index i64) (args node)) node
  (let* ((env (at frame 0)) (record (at (at frame 2) index)) (op (tag record)))
    (cond
      ((= op "save")
       (set-at! frame 1 (add (two "saved" env (at s 4)) (at frame 1))) (ci-nil))
      ((= op "restore")
       (let ((saved (at frame 1)))
         (set-at! frame 0 (at saved 0)) (set-at! s 4 (at saved 1)) (set-at! frame 1 (at saved 2)) (ci-nil)))
      ((= op "block") (ce-end-block s (at record 0) (at args 0)))
      ((not (ci-ok s)) (ci-nil))
      ((= op "active") (ci-yes))
      ((= op "return-from") (ci-exit s "return" (at record 0) (at args 0)))
      ((= op "primary") (dl-primary (at args 0)))
      ((or (= op "variable") (= op "interpret")) (ce-eval s env (at record 0)))
      ((= op "set") (ci-store s env (ci-key (at record 0)) (dl-primary (at args 0))))
      ((= op "bind")
       (fold (i 0 (size args)) (n 0)
         (set-at! frame 0 (ci-bind s (at frame 0) (ci-key (at (at record 0) i)) (dl-primary (at args i)))) 0)
       (ci-nil))
      (else
        (fold (i 0 (size args)) (n 0) (set-at! args i (dl-primary (at args i))) 0)
        (if (ci-budget s) (ce-call s env (at record 0) args) (ci-nil))))))
(defun sx-run ((s node) (compiled node) (args node)) node
  (let* ((f (at compiled 0)) (unit-data (at compiled 1)) (saved (at s 4))
         (env (ce-scope s (at f 2) (ci-car (at f 1)) args (ci-nil))) (pool (at unit-data 1))
         (frame (add (two "frame" env (missing)) pool))
         (v (if (ci-ok s)
              (sb-run-raw (at unit-data 0)
                (lambda ((i i64) (packet node)) node (sx-execute s frame i packet)) pool)
              (ci-nil))))
    (set-at! s 4 saved)
    (if (ci-null (at f 0)) v (ce-end-block s (sx-block-name (at f 0)) v))))
(defun sx-compiled? ((f node)) bool
  (or (= (tag f) "compiled") (= (tag f) "builtin") (= (tag f) "structure-op")
      (= (tag f) "expander") (= (tag f) "access") (= (tag f) "formatter") (= (tag f) "constant-fn") (= (tag f) "complement")))
; The file compiler prepares a native code component without changing
; the global function binding until LOAD visits that top-level form.
; Port SBCL src/compiler/main.lisp PARSE-EVAL-WHEN-SITUATIONS
; and PROCESS-TOPLEVEL-FORM's CT/LT/E transitions. Compile-time-only
; effects are never written to the FASL; load-only bodies are emitted.
(defun sx-when-flags ((s node) (situations node)) node
  (let ((flags (add (two "flags" (ci-nil) (ci-nil)) (ci-nil))))
    (each (ci-pack s situations) (lambda ((item node)) unit
      (let ((key (ci-key item)) (kw (ci-kw item)))
        (cond ((or (= kw "compile-toplevel") (= key "compile")) (set-at! flags 0 (ci-yes)))
              ((or (= kw "load-toplevel") (= key "load")) (set-at! flags 1 (ci-yes)))
              ((or (= kw "execute") (= key "eval")) (set-at! flags 2 (ci-yes)))
              (else (ci-bad s "invalid eval-when situation") (progn0))))))
    flags))
(defun sx-auto-compile-effect? ((op str)) bool
  (ci-has " in-package defpackage defmacro defconstant deftype defstruct define-condition declaim " op))
(defun sx-process-top-body ((s node) (forms node) (out node) (compile-too bool) (depth i64)) unit
  (each (ci-pack s forms) (lambda ((form node)) unit
    (when (ci-ok s) (sx-process-top s form out compile-too (+ depth 1))))))
(defun sx-process-top ((s node) (form node) (out node) (compile-too bool) (depth i64)) unit
  (if (> depth 128) (progn (ci-unsupported s "top-level expansion depth") (progn0))
    (let ((op (ci-key (ci-car form))))
      (cond
        ((= op "progn") (sx-process-top-body s (ci-cdr form) out compile-too depth))
        ((= op "eval-when")
         (let* ((situations (ci-first form 1)) (body (ci-cdr (ci-cdr form)))
                (flags (sx-when-flags s situations))
                (ct (or (dl-truth (at flags 0)) (and compile-too (dl-truth (at flags 2))))))
           (when (ci-ok s)
             (if (dl-truth (at flags 1)) (sx-process-top-body s body out ct depth)
               (when ct (ce-body s (missing) body) (progn0))))))
        ((and (ci-pair form) (found (ce-function s (missing) (ci-car form) true))
              (not (sx-auto-compile-effect? op)))
         (let* ((macro (ce-function s (missing) (ci-car form) true))
                (expanded (dl-primary (sh-expand s (missing) macro form))))
           (when (ci-ok s) (sx-process-top s expanded out compile-too (+ depth 1)))))
        (else
          (when (or compile-too (sx-auto-compile-effect? op))
            (ce-eval s (missing) form) (progn0))
          (when (ci-ok s) (push! out (sx-toplevel s form))))))))
(defun sx-toplevel ((s node) (x node)) node
  (if (and (ci-pair x) (= (ci-key (ci-car x)) "defun")
           (= (tag (ci-first x 1)) "sym") (dl-kind (ci-first x 2) "listp"))
    (let* ((name (ci-first x 1)) (def (ce-fn (missing) name (ci-cdr (ci-cdr x))))
           (compiled (sx-lambda s def)))
      (two "install-compiled" name compiled))
    x))
(defun sx-load ((s node) (form node)) node
  (if (= (tag form) "install-compiled")
    (let ((name (at form 0)))
      (ci-put (at s 1) (ci-key name) (at form 1)) name)
    (ce-eval s (missing) form)))
(defun sx-install ((s node)) unit
  (let ((pkg (ci-new-pkg s "lispect")))
    (each (read-all "ucd-normalize-stream ucd-split-string") (lambda ((n node)) unit
      (let ((sym (ci-intern pkg (tag n))))
        (ci-put (at pkg 1) (cat "." (tag n)) sym)
        (ci-put (at s 18) (ci-key sym) (node "ucd")) (progn0))))
    (each (read-all "gc heap-statistics representation code-info") (lambda ((n node)) unit
      (let ((sym (ci-intern pkg (tag n))))
        (ci-put (at pkg 1) (cat "." (tag n)) sym)
        (ci-put (at s 18) (ci-key sym) (node "heap")) (progn0))))))
(defun sx-inspect ((s node) (op str) (args node)) node
  (let ((v (ci-arg args 0)) (n (size args)))
    (cond
      ((= op "lispect::gc")
       (cond ((or (= n 0) (and (= n 1) (= (ci-kw v) "full"))) (sb-gc-raw true) (ci-nil))
             ((and (= n 1) (= (ci-kw v) "minor")) (sb-gc-raw false) (ci-nil))
             (else (ci-bad s "GC expects :minor or :full"))))
      ((= op "lispect::heap-statistics")
       (let ((keys (read-all "minor full copied forwarded young-bytes old-bytes dirty-host dirty-slots code-components"))
             (values (node "args")))
         (fold (i 0 (size keys)) (k 0)
           (push! values (ci-keyword s (get keys i))) (push! values (iv-num (sb-stat-raw i))) 0)
         (dl-suffix values 0)))
      ((/= n 1) (ci-bad s op))
      ((= op "lispect::representation")
       (let ((kind (sb-kind-raw v)))
         (ci-keyword s (cond ((= kind 0) "fixnum") ((= kind 7) "cons")
                             ((= kind 45) "symbol") ((= kind 17) "bignum") ((= kind 21) "ratio") ((= kind 33) "complex")
                             ((= kind 229) "simple-character-string") ((= kind 141) "simple-bit-vector")
                             ((= kind 137) "simple-vector") ((= kind 81) "character")
                             ((= kind -1) "nil") (else "host")))))
      ((and (= op "lispect::code-info") (= (tag v) "compiled"))
       (let* ((pool (at (at v 1) 1))
              (dynamic (fold (i 0 (size pool)) (k 0) (if (= (get pool i) "interpret") (+ k 1) k))))
         (ci-two (ci-keyword s "arm64") (iv-num dynamic))))
      (else (ci-nil)))))

(defun sx-fixnum? ((x node)) bool
  (and (integer? (tag x)) (<= -4611686018427387904 (pos x)) (<= (pos x) 4611686018427387903)))
(defun sx-integer ((x node)) node
  (if (or (< (bytes (tag x)) 19) (not (dl-number? x)) (sx-fixnum? x) (= (sb-kind-raw x) 17))
    x (sb-big-raw (sp-words x) x)))

; SBCL's function-name protocol for plain symbols and (SETF symbol).
(defun sx-setter? ((name node)) bool
  (and (ci-pair name) (= (ci-key (ci-car name)) "setf") (ci-pair (ci-cdr name))
       (dl-kind (ci-first name 1) "symbolp") (ci-null (ci-cdr (ci-cdr name)))))
(defun sx-name ((f node)) str
  (if (sx-setter? f) (cat "setf:" (ci-key (ci-first f 1))) (ci-key f)))
(defun sx-block-name ((f node)) node (if (sx-setter? f) (ci-first f 1) f))
(defun sx-special? ((sym node)) bool
  (ci-has " block catch eval-when flet function go if labels let let* load-time-value locally macrolet multiple-value-call multiple-value-prog1 progn progv quote return-from setq symbol-macrolet tagbody the throw unwind-protect " (ci-key sym)))
(defun sx-defined ((s node) (sym node)) node
  (let* ((key (sx-name sym)) (fn (ci-get (at s 1) key)) (m (ci-get (at s 2) key)))
    (cond ((found fn) fn)
          ((found m) (if (= (tag m) "macro-hook") (at m 0) (one "expander" m)))
          ((or (found (ci-get (at s 18) key))
               (ci-has " compile compiled-function-p fdefinition fmakunbound function-lambda-expression typep make-array make-list list values values-list aref apply funcall eval error warn format prin1 princ print read write symbol-function vector macro-function not type-of " key))
           (one "builtin" (node key)))
          ((sx-special? sym) (one "special" sym))
          (else (let ((expander (sh-macro s (missing) sym)))
                  (if (ci-null expander) (missing) expander))))))
(defun sx-function-op ((s node) (op str) (args node)) node
  (let ((x (ci-arg args 0)))
    (cond
      ((/= (size args) 1) (ci-bad s op))
      ((= op "function-lambda-expression")
       (let ((f (if (= (tag x) "compiled") (at x 0) x)))
         (cond
           ((= (tag f) "function")
            (add (two "values" (dl-pair (cr-atom s "lambda") (at f 1)) (dl-bool (found (at f 2)))) (at f 0)))
           ((cf-type s f (node "function"))
            (add (two "values" (ci-nil) (ci-yes))
                 (if (= (tag f) "builtin") (cr-atom s (get f 0)) (ci-nil))))
           (else (ci-wrong s op x "function")))))
      ((= op "cell-error-name")
       (if (and (= (tag x) "condition") (> (size x) 2)) (at x 2) (ci-type-error s op)))
      ((and (not (dl-kind x "symbolp"))
            (or (= op "symbol-function") (= op "special-operator-p") (not (sx-setter? x))))
       (ci-wrong s op x "symbol"))
      ((= op "special-operator-p") (dl-bool (sx-special? x)))
      ((= op "fmakunbound")
       (ci-put (at s 1) (sx-name x) (missing)) (ci-put (at s 2) (sx-name x) (missing)) x)
      (else
        (let ((v (sx-defined s x)))
          (cond ((= op "fboundp") (dl-bool (found v))) ((found v) v)
                (else (ci-exit s "error" (node "undefined-function")
                  (add (two "condition" (node "undefined-function") (node (sx-name x))) x)))))))))
(defun sx-compiler-call ((s node) (op str) (args node)) node
  (let ((x (ci-arg args 0)) (y (ci-arg args 1)))
    (cond
      ((= op "lispect-sb::memq") (dl-bool (co-member y x)))
      ((= op "lispect-sb::make-null-lexenv") (one "environment" (missing)))
      ((= op "lispect-sb::make-unbound-marker") (node "unbound-definition"))
      ((= op "lispect-sb::unbound-marker-p") (dl-bool (= (tag x) "unbound-definition")))
      ((= op "lispect-sb::compiler-generic-p") (dl-bool (= (tag x) "generic")))
      ((= op "lispect-sb::prepare-for-compile")
       (if (= (tag x) "function")
         (two "values" (dl-pair (cr-atom s "lambda") (at x 1)) (two "environment" (at x 2) (at x 0)))
         (ci-type-error s "function definition")))
      ((= op "lispect-sb::compile-in-lexenv")
       (if (and (ci-pair x) (= (ci-key (ci-car x)) "lambda") (ci-pair (ci-cdr x))
                (dl-kind (ci-first x 1) "listp") (= (tag y) "environment"))
         (let* ((name (if (= (size y) 2) (at y 1) (ci-nil)))
                (f (ce-fn (at y 0) name (ci-cdr x))))
           (add (two "values" (sx-lambda s f) (ci-nil)) (ci-nil)))
         (ci-type-error s "COMPILE expects a lambda expression")))
      (else (ci-unsupported s op)))))
