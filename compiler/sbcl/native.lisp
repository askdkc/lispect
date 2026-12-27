; Native components in the live image. Adapted from SBCL's
; IR1-CONVERT-PROGN-BODY, IR1-CONVERT-COMBINATION and the translators
; in src/compiler/ir1-translators.lisp. See compiler/sbcl/COPYING.
; Limits are generated from the 25 SBCL DEF-IR1-TRANSLATOR signatures.
; A negative maximum denotes a variadic tail.
(defun sn-arity ((args node) (required i64) (maximum i64)) bool
  (let ((tail (fold (i 0 required) (p args) (if (ci-pair p) (ci-cdr p) (missing)))))
    (and (found tail)
         (if (< maximum 0) (dl-kind tail "listp")
           (ci-null (fold (j required maximum) (p tail) (if (ci-pair p) (ci-cdr p) p)))))))
; Code contains pool indexes, never addresses of Lisp objects. An identical
; sequence of instructions can therefore serve different constant pools.
(defun sn-clear-code-cache ((s node)) unit
  (let ((count (at s 40)))
    (set-at! s 39 (ci-table (if (> (size count) 0) 4095 511)))
    (move count 0)
    (when (> (size count) 0) (move (at count 0) 0))))
; SB-COLD emits repeated, large entry bodies with different pools. Bound
; retained text plus word streams as well as the number of RX mappings.
(defun sn-code ((s node) (text str)) node
  (let* ((count (at s 40)) (cold (> (size count) 0))
         (share (<= (bytes text) (if cold 65536 3072)))
         (hit (if share (ci-get (at s 39) text) (missing))))
    (if (found hit) hit
      (let* ((words (sx-code-words text)) (code (sn-link-code text words))
             (entry (two "linked-unit" code (node words))) (cost (+ (bytes text) (bytes words))))
        (when (= (tag s) "trace") (move (at s 54) (+ 1 (pos (at s 54)))))
        (when (and share (= (tag code) "machine-code") (<= cost 16777216))
          (when (or (>= (pos count) (if cold 4096 384))
                    (and cold (> (+ (pos (at count 0)) cost) 16777216)))
            (sn-clear-code-cache s))
          (ci-put (at s 39) text entry)
          (when cold (move (at count 0) (+ (pos (at count 0)) cost)))
          (move count (+ 1 (pos count)))) entry))))
(defun sn-link-code ((text str) (words str)) node (sb-link-raw words))
 ; Split IR before printing the private Lispect entry. A nested CL call
; expands into several Lispect forms. Bound reader and emitter nesting
; independently of source depth and keep the original dynamic frame.
(defun sn-partition ((s node) (ir node) (depth i64)) node
  (let* ((op (tag ir))
         (start (cond ((ci-has " sequence arguments if and or cond-clause hash-place flat-qq multiple-value-list nth-value throw retain retain-primary " op) 0)
                      ((ci-has " let let* block call set slot-write return-from tail-self mv-bind catch mv-call iteration flet second-values suspend " op) 1)
                      (else (size ir)))))
    (if (and (>= depth 10) (< start (size ir))) (one "region" (sn-unit s ir))
      (progn
        (fold (i start (size ir)) (unused 0)
          (set-at! ir i (sn-partition s (at ir i) (+ depth 1))) 0)
        ir))))
(defun sn-unit ((s node) (ir node)) node
  (if (not (ci-ok s)) (missing)
    (let* ((pool (node "args")) (text (sx-lower pool (sn-partition s ir 0)))
           (entry (sn-code s text)) (code (at entry 0)))
      (if (= (tag code) "machine-code")
        (progn (move (at s 44) (+ 1 (pos (at s 44))))
               (add (add (add (two "unit" code pool) (node "fragments")) (at entry 1)) (node text)))
        (progn (ci-error s "error" (tag code)) (missing))))))
(defun sn-enter ((s node) (unit-data node) (env node) (compiled node) (saved node)) node
  (if (not (ci-ok s)) (ci-nil)
    (let* ((pool (at unit-data 1)) (prior (at s 38))
           (frame (add (add (add (two "frame" env (missing)) pool) compiled) saved)))
      (set-at! s 38 (at unit-data 2))
      (let ((v (sb-run-raw (at unit-data 0)
                 (lambda ((i i64) (packet node)) node (sx-execute s frame i packet)) pool)))
        (set-at! s 38 prior) v))))
(defun sn-variable ((s node) (env node) (x node)) node
  (let* ((key (ci-key x)) (frame (sb-frame-raw env key true)))
    (cond ((and (> (size frame) 0) (/= (tag frame) key))
           (ce-one s env (dl-primary (sh-macroexpand s env x false))))
          ((and (> (size frame) 0) (/= (get frame 0) "local-special-reference"))
           (sn-cell-value s x (at frame 0)))
          (else
            (let ((dynamic (ci-local (at s 4) key)))
              (cond ((found dynamic) (sn-cell-value s x dynamic))
                    ((and (= (size frame) 0) (found (ci-get (at s 21) (cat "symbol-macro:" key))))
                     (ce-one s env (dl-primary (sh-macroexpand s env x false))))
                    (else (sn-cell-value s x (ci-find (at s 0) key)))))))))
(defun sn-cell-value ((s node) (x node) (cell node)) node
  (if (and (found cell) (found (at cell 0))) (at cell 0) (ci-cell-error s "unbound-variable" x)))
; Some constructs supply new forms only at run time, e.g. EVAL, a reader
; macro, or a LOOP initialization form in its own lexical environment.
; Compile a separate component there. Only immutable operand sites in an
; enclosing code component may be reused. EVAL always compiles afresh.
(defun sn-fragment ((s node) (env node) (x node) (cache node)) node
  (let ((i (sb-site-raw cache x)))
    (if (< i (size cache)) (at (at cache i) 1)
      (let* ((ir (sx-convert s env x 0))
             (cold-call (and (ci-ok s) (> (size (at s 40)) 0) (= (tag ir) "call")))
             (unit-data
               (cond ((and cold-call (fold (i 1 (size ir)) (ok true) (and ok (= (get ir i) "constant"))))
                      (one "literal-call" ir))
                     ((and cold-call (fold (i 1 (size ir)) (ok true)
                                      (and ok (ci-has " constant variable " (get ir i)))))
                      (one "simple-call" ir))
                     (else (sn-unit s ir)))))
        (when (and (ci-ok s) (not (ci-has " literal-call simple-call " (tag unit-data))))
          (move (at s 45) (+ 1 (pos (at s 45)))))
        (when (and (ci-ok s) (found cache) (< (size cache) 96))
          (push! cache (two "site" x unit-data)))
        unit-data))))
; The compiled call dispatcher is shared across literal argument lists.
; Preserve conversion, multiple value projection and a fresh packet per call.
; Cold-runtime call with simple operands: the normal converter has already
; selected variable versus constant. Preserve lexical lookup, error order,
; primary-value projection, call budget, and isolated fragment cache.
(defun sn-enter-simple-fragment ((s node) (env node) (entry node)) node
  (let* ((ir (at entry 0)) (args (node "args")) (prior (at s 38)))
    (set-at! s 38 (node "fragments"))
    (fold (i 1 (size ir)) (unused 0)
      (let ((arg (at ir i)))
        (when (ci-ok s)
          (push! args (dl-primary (if (= (tag arg) "constant") (at arg 0)
                                     (sn-variable s env (at arg 0))))))) 0)
    (let ((v (if (and (ci-ok s) (ci-budget s)) (ce-call s env (at ir 0) args) (ci-nil))))
      (set-at! s 38 prior) v)))
(defun sn-enter-fragment ((s node) (env node) (entry node)) node
  (cond ((= (tag entry) "simple-call") (sn-enter-simple-fragment s env entry))
        ((/= (tag entry) "literal-call") (sn-enter s entry env (missing) (at s 4)))
        (else
    (let* ((ir (at entry 0)) (args (node "args")) (prior (at s 38)))
      (fold (i 1 (size ir)) (unused 0)
        (push! args (dl-primary (at (at ir i) 0))) 0)
      (set-at! s 38 (missing))
      (let ((v (if (ci-budget s) (ce-call s env (at ir 0) args) (ci-nil))))
        (set-at! s 38 prior) v)))))
(defun sn-evaluate ((s node) (env node) (x node) (cache node)) node
  (cond ((not (ci-budget s)) (ci-nil))
        ((and (= (tag x) "sym") (not (ci-keyword? x))) (sn-variable s env x))
        ((not (ci-pair x)) x)
        ; Captured SETF places quote each evaluated argument. The
        ; literal already is the result, with no native code to emit.
        ((and (= (ci-key (ci-car x)) "quote") (ci-pair (ci-cdr x))
              (ci-null (ci-cdr (ci-cdr x)))) (ci-first x 1))
        ((not (ci-eval-depth-allowed? s)) (ci-unsupported s "compilation depth"))
        (else
          (move (at s 11) (+ 1 (pos (at s 11))))
          (let* ((unit-data (sn-fragment s env x cache))
                 (v (sn-enter-fragment s env unit-data)))
            (move (at s 11) (- (pos (at s 11)) 1)) v))))
(defun sn-operand ((s node) (env node) (x node)) node
  (sn-evaluate s env x (at s 38)))
; A runtime closure template intentionally excludes its compile-time
; lexical environment. SN-CLOSURE binds the actual runtime environment.
(defun sn-runtime-template ((compiled node)) node
  (let* ((original (at compiled 0)) (f (ce-fn (missing) (at original 0) (at original 1))))
    (when (> (size original) 3) (push! f (ci-yes)))
    (two "runtime-template" f (at compiled 1))))
(defun sn-closure ((template node) (env node)) node
  (let* ((original (at template 0)) (f (ce-fn env (at original 0) (at original 1))))
    (when (> (size original) 3) (push! f (ci-yes)))
    (cg-compiled-function f (at template 1))))
(defun sn-template ((s node) (env node) (name node) (forms node)) node
  (if (and (ci-pair forms) (dl-kind (ci-car forms) "listp"))
    (sx-lambda s (ce-fn env name forms))
    (ci-bad s "invalid function lambda list")))
; DEFTYPE's bare optional/key parameters default to the quoted wildcard,
; not NIL. Explicit initialization forms remain unchanged.
(defun sn-deftype-parameters ((s node) (parameters node)) node
  (let ((mode (node "required")) (names (ci-pack s parameters)) (out (node "args")))
    (each names (lambda ((parameter node)) unit
      (let ((key (ci-name parameter)))
        (cond ((and (= (tag parameter) "sym") (begins key "&"))
               (set-tag! mode key) (push! out parameter))
              ((and (= (tag parameter) "sym")
                    (or (= (tag mode) "&optional") (= (tag mode) "&key")))
               (push! out (ci-two parameter (ci-two (ci-cl-symbol s "quote") (ci-cl-symbol s "*")))))
              (else (push! out parameter))))))
    (dl-suffix out 0)))
(defun sn-deftype-forms ((s node) (forms node)) node
  (if (ci-pair forms) (dl-pair (sn-deftype-parameters s (ci-car forms)) (ci-cdr forms))
    forms))
(defun sn-function ((s node) (env node) (name node)) node
  (let ((f (ce-function s env name false)))
    (cond ((found f) f)
          ((se-simple-writer? name) (sx-function-op s "fdefinition" (one "args" name)))
          ((dl-kind name "symbolp") (one "builtin" (node (ci-key name))))
          (else (ci-bad s "invalid function name")))))
; MULTIPLE-VALUE-CALL splices the complete packets in left-to-right
; order. A zero-value packet contributes no argument.
(defun sn-values-call ((s node) (env node) (args node)) node
  (let ((vs (node "args")))
    (fold (i 1 (size args)) (unused 0) (dl-packet-append vs (at args i)) 0)
    (ce-call s env (dl-primary (at args 0)) vs)))
(defun sn-catch ((s node) (env node) (key node) (body node)) node
  (let ((saved (at s 22)))
    (set-at! s 22 (dl-pair key saved))
    (let ((v (sn-enter s body env (missing) (at s 4))))
      (set-at! s 22 saved)
      (if (and (= (get s 5) "throw") (ci-eql (at (at s 5) 0) key)) (ci-take s) v))))
(defun sn-unwind ((s node) (env node) (protected node) (cleanup node)) node
  (let* ((v (sn-enter s protected env (missing) (at s 4))) (status (at s 5)))
    (set-at! s 5 (missing))
    (sn-enter s cleanup env (missing) (at s 4))
    (when (ci-ok s) (set-at! s 5 status)) v))
(defun sn-mv-bind ((s node) (env node) (names node) (packet node) (body node) (specials node)) node
  (let* ((saved (at s 4)) (values (dl-values packet))
         (scope (fold (i 0 (size names)) (e env)
                  (ce-let-bind s e (ci-key (at names i)) (ci-arg values i) specials)))
         (v (sn-enter s body (ce-special-scope scope specials) (missing) saved)))
    (set-at! s 4 saved) v))
; Adapt the dynamic compilation-unit boundary from SBCL 2.6.11
; src/compiler/main.lisp %WITH-COMPILATION-UNIT. The native compiler
; records unresolved named function references during translation of
; function bodies, then checks definitions at the owning unit's exit.
; Other compiler diagnostics and SBCL-specific policy options are not
; implemented by this first port.
(defun cu-note-call ((s node) (env node) (name node)) unit
  (let ((unit-data (at s 50)))
    (when (and (found unit-data) (> (pos (at s 41)) 0)
               (= (tag name) "sym") (not (ci-keyword? name))
               (not (found (ce-function s env name false)))
               (not (found (sx-defined s name))))
      (let ((key (sx-name name)))
        (unless (found (ci-get (at unit-data 0) key))
          (ci-put (at unit-data 0) key name)
          (push! (at unit-data 1) name)))) (progn0)))
(defun cu-options ((s node) (env node) (options node)) node
  (let ((p (dl-box options)) (override (dl-box (ci-nil))) (seen (node "")))
    (while (and (ci-ok s) (ci-more p))
      (let ((key (ci-pop p)))
        (cond ((or (/= (ci-kw key) "override") (not (ci-more p)) (found seen))
               (ci-bad s "invalid or unsupported compilation unit option") (progn0))
              (else (set-tag! seen "yes")
                    (dl-store override (ce-one s env (ci-pop p))) (progn0)))))
    (unless (ci-null (at p 0)) (ci-bad s "invalid compilation unit options") (progn0))
    (at override 0)))
(defun cu-warn-unresolved ((s node) (name node)) unit
  (let ((message (dl-text (cat "undefined function: " (sx-name name)))))
    (cs-notify-condition s (two "condition" (node "style-warning") message))
    (if (= (get s 5) "muffle") (progn (ci-take s) (progn0))
      (when (ci-ok s) (console "stderr" (cat3 "Style warning: " (get message 0) "\n"))))))
(defun cu-note-definition ((s node) (name node)) unit
  (let ((unit-data (at s 50)))
    (when (and (found unit-data) (= (tag name) "sym") (ci-ok s))
      (ci-put (at unit-data 2) (sx-name name) name) (progn0))))
(defun cu-file-body ((s node) (forms node)) node
  ; Persistent native DEFUNs bypass SX-LAMBDA but still translate a
  ; function body. Count the same nesting only during translation.
  (let ((depth (at s 41)))
    (move depth (+ 1 (pos depth)))
    (let ((ir (sx-sequence s (missing) (ci-cdr forms) 0)))
      (move depth (- (pos depth) 1)) ir)))
(defun cu-finish ((s node) (unit-data node)) unit
  (each (at unit-data 1) (lambda ((name node)) unit
    (when (and (ci-ok s) (not (found (ci-get (at unit-data 2) (sx-name name))))
               (not (found (sx-defined s name))))
      (cu-warn-unresolved s name)))))
(defun cu-run ((s node) (env node) (options node) (body node)) node
  (let* ((saved (at s 50)) (override (cu-options s env options)))
    (cond ((not (ci-ok s)) (ci-nil))
          ((and (found saved) (ci-null override)) (ce-body s env body))
          (else
           (let ((unit-data (add (two "compilation-unit" (ci-table 255) (node "args")) (ci-table 255))))
             (set-at! s 50 unit-data)
             (let ((v (ce-body s env body)))
               (set-at! s 50 saved)
               (when (ci-ok s) (cu-finish s unit-data))
               v))))))
; Runtime operations with binding syntax or deferred operands. The
; compiler selects the operation. Executable subexpressions use native
; fragments and never re-enter a tree evaluator.
(defun sn-invoke-primitive ((s node) (env node) (op str) (xs node)) node
  (let* ((a (ci-car xs)) (tail (ci-cdr xs)) (b (ci-car tail)))
    (cond
      ((or (= op "do-external-symbols") (= op "do-all-symbols") (= op "do-symbols"))
       (sh-do-symbols s env op a tail))
      ((= op "with-package-iterator") (sh-with-package-iterator s env a tail))
      ((= op "package-iterator-next") (sh-iterator-next s (ce-one s env a)))
      ((= op "with-hash-table-iterator") (sh-with-hash-table-iterator s env a tail))
      ((= op "hash-iterator-next") (sh-hash-iterator-next s (ce-one s env a)))
      ((= op "with-open-file") (sf-with s env a tail))
      ((= op "formatter") (if (= (tag a) "text")
           (one "formatter" (ct-parse s (get a 0) (iv-num 0) 0)) (ci-type-error s "format control")))
      ((or (= op "with-input-from-string") (= op "with-output-to-string"))
       (ct-stream s env a tail (= op "with-output-to-string")))
      ((= op "pprint-logical-block") (ct-pretty-block s env a tail))
      ((= op "progv") (ce-progv s env xs))
      ((or (= op "setq") (= op "setf") (= op "psetq") (= op "psetf")) (co-assign s env xs (= (byte-at op 0) 112)))
      ((or (= op "rotatef") (= op "shiftf")) (co-shift-places s env xs (= op "rotatef")))
      ((= op "pushnew") (co-pushnew s env xs))
      ((or (= op "push") (= op "pop") (= op "incf") (= op "decf")) (co-update s env op a b))
      ((= op "remf") (co-remf s env xs))
      ((= op "quasiquote") (ce-qq s env a 1))
      ((= op "define-symbol-macro") (ci-define-symbol-macro s a b))
      ((and (ci-has " defvar defparameter defconstant " op)
            (found (ci-get (at s 21) (cat "symbol-macro:" (ci-key a)))))
       (ci-bad s "variable definition conflicts with symbol macro"))
      ((or (= op "defvar") (= op "defparameter") (= op "defconstant"))
       (when (= op "defconstant") (ci-put (at s 21) (cat "constant:" (ci-key a)) a) (progn0))
       (ci-put (at s 12) (ci-key a) (ci-yes))
       (when (and (ci-pair tail) (or (/= op "defvar") (not (found (ci-get (at s 0) (ci-key a))))))
         (let ((v (ce-one s env b))) (when (ci-ok s) (ci-global s (ci-key a) v) (progn0))))
       (when (and (ci-ok s) (ci-pair (ci-cdr tail)))
         (cg-variable-doc-write s a (ci-first tail 1)) (progn0)) a)
      ((= op "declaim")
       (each (ci-pack s xs) (lambda ((spec node)) unit (when (ci-ok s) (cs-proclaim s spec) (progn0)))) (ci-nil))
      ((= op "declare")
       (each (ci-pack s xs) (lambda ((spec node)) unit (cs-declaration s spec) (progn0))) (ci-nil))
      ((and (or (= op "defclass") (= op "defstruct") (= op "define-condition") (= op "deftype"))
            (found (ci-get (at s 21) (cat "decl:" (ci-key a)))))
       (ci-error s "error" "type conflicts with declaration"))
      ((= op "in-package")
       (let ((pkg (cf-package-designator s a)))
         (if (found pkg) (ci-store s env "*package*" pkg) (ci-error s "package-error" (ci-name a)))))
      ((or (= op "defgeneric") (= op "defmethod")) (cg-define s env a tail (= op "defmethod")))
      ((or (= op "defclass") (= op "define-condition")) (cg-class s a tail (= op "define-condition")))
      ((= op "defpackage") (cg-defpackage s a tail))
      ((or (= op "prog") (= op "prog*") (= op "do") (= op "do*")) (co-program s env op a tail))
      ((= op "symbol-macrolet") (ce-symbol-macrolet s env a tail))
      ((= op "destructuring-bind")
       (let* ((v (ce-one s env b)) (saved (at s 4))
              (e (ce-bind-pattern s env a v (node "names"))) (r (ce-body s e (ci-cdr tail))))
         (set-at! s 4 saved) r))
      ((and (= op "defsetf") (= (tag b) "sym"))
       (ci-put (at s 21) (cat "short-setter:" (ci-key a)) b) a)
      ((or (= op "define-compiler-macro") (= op "deftype") (= op "define-setf-expander"))
       (when (= op "deftype") (ci-put (at s 21) (cat "type:" (ci-key a)) a) (progn0))
       (let ((fn (sn-template s env a (if (= op "deftype") (sn-deftype-forms s tail) tail))))
         (when (ci-ok s)
           (if (= op "define-compiler-macro")
             (ci-put (at s 21) (sh-compiler-macro-key a) (two "expander" fn (node "compiler-macro")))
             (ci-put (at s 21) (cat3 op ":" (ci-key a)) fn)) (progn0)) a))
      ((or (= op "define-method-combination") (= op "defsetf"))
       (ci-put (at s 21) (cat3 op ":" (ci-key a)) (one "definition" tail)) a)
      ((= op "with-compilation-unit")
       (if (ci-pair xs) (cu-run s env a tail) (ci-bad s "with-compilation-unit options")))
      ((= op "with-standard-io-syntax")
       (let* ((saved (at s 4)) (base (ci-env (ci-env saved "*package*" (ci-package s "cl-user")) "*read-base*" (iv-num 10)))
              (printer (ci-env (ci-env (ci-env base "*print-length*" (ci-nil)) "*print-level*" (ci-nil)) "*print-readably*" (ci-yes))))
         (set-at! s 4 printer)
         (let ((v (ce-body s env xs))) (set-at! s 4 saved) v)))
      ((= op "defstruct") (cf-structure s env a tail))
      ((= op "loop-finish")
       (if (ci-null xs) (ci-exit s "loop-finish" (ci-nil) (ci-nil)) (ci-bad s "LOOP-FINISH arguments")))
      ((= op "loop") (co-loop s env xs true))
      ((= op "multiple-value-setq") (co-set-values s env a b))
      ((= op "check-type") (co-check-type s env xs))
      ((or (= op "ccase") (= op "ctypecase")) (co-correctable-case s env op a tail))
      ((or (= op "case") (= op "ecase") (= op "typecase") (= op "etypecase")) (co-case s env op (ce-one s env a) tail))
      ((= op "restart-bind") (cs-restart-bind s env xs))
      ((or (= op "handler-case") (= op "handler-bind") (= op "ignore-errors")) (co-handler s env op xs))
      ((= op "assert") (if (dl-truth (ce-one s env a)) (ci-nil) (ci-error s "simple-error" "assertion")))
      (else (ci-unsupported s (cat "native primitive " op))))))

; Split a result call at recursive argument sites. The prefix, the
; recursive arguments and each continuation are separate native regions.
; Only values and a return component are kept across a recursive call.
(defun sn-split-call ((s node) (ir node) (name node) (start i64)) node
  (let* ((end (size ir))
         (split (fold (i start end) (idx end)
                  (let ((x (at ir i)))
                    (if (and (= idx end) (= (tag x) "call") (ci-eql (at x 0) name)) i idx))))
         (part (one (if (= split end) "call" "suspend") (at ir 0))))
    (fold (i 1 start) (unused 0) (push! part (one "resumed-value" (iv-num (- i 1)))) 0)
    (fold (i start split) (unused 0) (push! part (at ir i)) 0)
    (when (< split end)
      (let* ((site (at ir split)) (tail (sn-split-call s ir name (+ split 1)))
             (unit-data (sn-unit s tail)))
        (set-at! part 0 (add (two "suspend" name (iv-num (- split 1))) unit-data))
        (fold (j 1 (size site)) (unused 0) (push! part (at site j)) 0) (progn0)))
    part))
(defun sn-resume ((s node) (compiled node) (record node) (answer node)) node
  (let ((saved (at s 42)) (values (at record 4)) (f (at compiled 0)))
    (push! values (dl-primary answer))
    (set-at! s 42 values) (set-at! s 4 (at record 1))
    (let ((v (sn-enter s (at record 3) (at record 2) compiled (at s 4))))
      (set-at! s 42 saved)
      (ce-end-block s (sx-block-name (at f 0)) v))))
(defun sn-suspend ((s node) (frame node) (record node) (packet node)) node
  (let* ((name (at record 0)) (n (pos (at record 1))) (env (at frame 0))
         (prefix (fold (i 0 n) (xs (node "values")) (add xs (dl-primary (at packet i)))))
         (args (fold (i n (size packet)) (xs (node "args")) (add xs (dl-primary (at packet i)))))
         (task (add (add (add (two "self-resume" args (at s 4)) env) (at record 2)) prefix)))
    (cond ((not (ci-budget s)) (ci-nil))
          ((same-node? (ce-function s env name false) (at frame 3)) task)
          (else
           (let ((answer (ce-call s env name args)))
             (if (ci-ok s) (sn-resume s (at frame 3) task answer) (ci-nil)))))))
(defun sn-drive ((s node) (compiled node) (args node) (whole node)) node
  (let* ((outer (at s 4)) (stack (dl-box (ci-nil)))
         (v (dl-box (sx-run-inner s compiled args whole))))
    (while (and (ci-ok s) (or (= (get v 0) "self-tail") (= (get v 0) "self-resume") (ci-more stack)))
      (let ((action (at v 0)))
        (if (or (= (tag action) "self-tail") (= (tag action) "self-resume"))
          (progn
            (when (= (tag action) "self-resume") (dl-store stack (dl-pair action (at stack 0))) (progn0))
            (set-at! s 4 (at action 1))
            (dl-store v (sx-run-inner s compiled (at action 0) whole)) (progn0))
          (progn
            (dl-store v (sn-resume s compiled (ci-pop stack) action)) (progn0)))))
    (set-at! s 4 outer) (at v 0)))

; TAGBODY compiles maximal straight-line regions between tags. GO
; transfers to the selected region with the caller's lexical cells.
(defun sn-tag-region ((s node) (env node) (body node) (depth i64)) node
  (sn-unit s (sx-sequence s env (dl-suffix body 0) depth)))
(defun sn-tagbody ((s node) (env node) (forms node) (depth i64)) node
  (let ((labels (node "tags")) (units (node "blocks")) (body (dl-box (node "args"))))
    (each (ci-pack s forms) (lambda ((form node)) unit
      (when (ci-ok s)
        (cond ((ci-pair form) (push! (at body 0) form))
              ((or (dl-kind form "symbolp") (dl-number? form))
               (when (> (size (at body 0)) 0)
                 (push! units (sn-tag-region s env (at body 0) depth))
                 (dl-store body (node "args")) (progn0))
               (push! labels (two "label" form (iv-num (size units)))))
              (else (ci-bad s "invalid tag") (progn0))))))
    (when (and (ci-ok s) (> (size (at body 0)) 0))
      (push! units (sn-tag-region s env (at body 0) depth)))
    (two "tagbody" labels units)))
(defun sn-go-regions ((s node) (env node) (block node)) node
  (let ((labels (at block 0)) (units (at block 1)) (pc (iv-num 0)))
    (while (and (ci-ok s) (< (pos pc) (size units)) (ci-budget s))
      (sn-enter s (at units (pos pc)) env (missing) (at s 4))
      (move pc (+ 1 (pos pc)))
      (when (= (get s 5) "go")
        (let ((destination (fold (i 0 (size labels)) (k -1)
                     (let ((target (at labels i)))
                       (if (ci-eql (at (at s 5) 0) (at target 0)) (pos (at target 1)) k)))))
          (when (>= destination 0) (ci-take s) (move pc destination)))))
    (ci-nil)))
; DOLIST and DOTIMES have an implicit NIL block and a TAGBODY.
; The source expression, body and final form are all lowered at compile
; time, including the case in which the iteration count is zero.
(defun sn-iteration ((s node) (env node) (spec node) (body node) (op str) (depth i64)) node
  (let ((parts (ci-pack s spec)))
    (if (not (and (<= 2 (size parts)) (<= (size parts) 3) (= (get parts 0) "sym")))
      (sn-invalid s op)
      (let* ((var (at parts 0)) (specials (ce-let-specials s body))
             (source (sx-convert s env (at parts 1) depth))
             (code (sn-tagbody s env body depth))
             (last (sn-unit s (sx-convert s env (ci-arg parts 2) depth))))
        (two "iteration" (add (add (two op var specials) code) last) source)))))
(defun sn-iterate ((s node) (env node) (record node) (source node)) node
  (let* ((key (ci-key (at record 0))) (specials (at record 1)) (count (= (tag record) "dotimes"))
         (limit (if (and count (integer? (tag source))) (pos source) 0))
         (i (iv-num 0)) (p (dl-box source)) (saved (at s 4)))
    (when (and count (not (integer? (tag source)))) (ci-type-error s "dotimes count") (progn0))
    (while (and (ci-ok s) (if count (< (pos i) limit) (ci-more p)) (ci-budget s))
      (sn-go-regions s (co-iteration-scope s env key (if count (iv-num (pos i)) (ci-pop p)) specials) (at record 2))
      (set-at! s 4 saved) (move i (+ 1 (pos i))))
    (when (and (not count) (ci-ok s) (not (ci-null (at p 0))))
      (ci-wrong s "dolist" (at p 0) "list") (progn0))
    (let ((v (if (ci-ok s) (sn-enter s (at record 3)
                   (co-iteration-scope s env key (if count i (ci-nil)) specials) (missing) saved) (ci-nil))))
      (set-at! s 4 saved) (ce-end-block s (ci-nil) v))))

; A long argument list is emitted in native regions and concatenated in
; source order. No region borrows a raw pointer from a previous region.
(defun sn-wide-call ((s node) (env node) (name node) (args node) (depth i64)) node
  (let ((groups (one "wide-call" name)))
    (fold (i 0 (/ (+ 31 (size args)) 32)) (unused 0)
      (when (ci-ok s)
        (let ((part (node "arguments")) (base (* 32 i)))
          (fold (j base (dt-min (size args) (+ 32 base))) (k 0)
            (push! part (sx-convert s env (at args j) (+ 1 depth))) 0)
          (push! groups (sn-unit s part)))) 0)
    groups))
(defun sn-wide-invoke ((s node) (env node) (record node)) node
  (let ((args (node "args")))
    (fold (i 1 (size record)) (unused 0)
      (when (ci-ok s)
        (let ((packet (sn-enter s (at record i) env (missing) (at s 4))))
          (when (ci-ok s) (each packet (lambda ((v node)) unit
            (push! args (if (= (tag record) "wide-mv") v (dl-primary v)))))))) 0)
    (cond ((not (ci-budget s)) (ci-nil))
          ((= (tag record) "wide-mv") (sn-values-call s env args))
          (else (ce-call s env (at record 0) args)))))
; SBCL src/compiler/main.lisp PARSE-EVAL-WHEN-SITUATIONS and
; PROCESS-TOPLEVEL-FORM. Bits 0, 1 and 2 select compilation, loading
; and execution respectively. Ordinary expressions select EXECUTE.
(defun sn-situations ((s node) (items node)) i64
  (let ((values (ci-pack s items)))
    (fold (i 0 (size values)) (mask 0)
      (let* ((v (at values i)) (name (ci-key v)) (kw (ci-kw v)))
        (cond ((or (= kw "compile-toplevel") (= name "compile")) (logior mask 1))
              ((or (= kw "load-toplevel") (= name "load")) (logior mask 2))
              ((or (= kw "execute") (= name "eval")) (logior mask 4))
              (else (ci-bad s "invalid eval-when situation") mask))))))
 ; PROCESS-TOPLEVEL-FORM preserves top-level status in MACROLET,
; SYMBOL-MACROLET and LOCALLY. Keep lexical wrappers on each emitted
; leaf, rather than executing an entire lexical body at compile time.
(defun sn-file-copy ((items node)) node
  (fold (i 0 (size items)) (copy (node (tag items))) (add copy (at items i))))
(defun sn-file-wrap ((wrappers node) (form node)) node
  (fold (i 0 (size wrappers)) (v form)
    (let ((prefix (sn-file-copy (at wrappers (- (- (size wrappers) 1) i)))))
      (dl-suffix (add prefix v) 0))))
(defun sn-file-macro-scope ((s node) (env node) (bindings node)) node
  (fold (i 0 (size bindings)) (scope env)
    (let* ((def (at bindings i)) (name (ci-car def))
           (fn (if (and (ci-ok s) (= (tag name) "sym"))
                 (sn-template s env name (ci-cdr def))
                 (ci-bad s "invalid local macro"))))
      (if (ci-ok s) (ci-env scope (cat "m:" (sx-name name)) fn) scope))))
(defun sn-file-local ((s node) (code node) (form node) (also bool) (depth i64)
                      (env node) (wrappers node)) unit
  (let* ((op (ci-key (ci-car form))) (args (ci-cdr form))
         (body (if (= op "locally") args (ci-cdr args)))
         (bindings (if (= op "locally") (node "args") (ci-pack s (ci-car args))))
         (specials (ce-let-specials s body))
         (scope (cond ((= op "macrolet") (sn-file-macro-scope s env bindings))
                      ((= op "symbol-macrolet")
                       (fold (i 0 (size bindings)) (e env)
                         (ce-symbol-macro-binding s e (at bindings i) specials)))
                      (else env)))
         (prefix (one "args" (ci-car form))) (rest (dl-box body)))
    (unless (= op "locally") (push! prefix (ci-car args)))
    (while (and (ci-more rest) (= (ci-key (ci-car (ci-car (at rest 0)))) "declare") (ci-ok s))
      (push! prefix (ci-pop rest)))
    (let ((next (add (sn-file-copy wrappers) prefix)) (local (ce-special-scope scope specials)))
      (each (ci-pack s (at rest 0)) (lambda ((part node)) unit
        (when (ci-ok s) (sn-file-scoped s code part also (+ 1 depth) local next)))))))
; A plain MACROLET scope must be compiled while compile-time data exists.
; Preserve the native lexical wrapper as well, because intrinsic forms and
; lambda-list initialization still evaluate operands in their own scope.
(defun sn-file-macro-only? ((wrappers node)) bool
  (and (> (size wrappers) 0)
       (fold (i 0 (size wrappers)) (ok true)
         (let ((prefix (at wrappers i)))
           (and ok (= (size prefix) 2) (= (ci-key (at prefix 0)) "macrolet"))))))
(defun sn-file-leaf ((s node) (code node) (form node) (also bool) (wrappers node)) unit
  (let* ((op (ci-key (ci-car form))) (wrapped (sn-file-wrap wrappers form))
         (component (cond ((= (cp-host-root s) "") (sx-toplevel s wrapped))
                          ; The host macro expander returns %SPECIAL:DEFUN.
                          ; Compile it while compile-time-only macro metadata
                          ; exists rather than persisting the unexpanded form.
                          ((or (and (= op "%special:defun") (= (size wrappers) 0))
                               (and (or (= op "defun") (= op "%special:defun"))
                                    (sn-file-macro-only? wrappers)))
                           (sx-toplevel s wrapped))
                          (else (fo-file-entry s wrapped)))))
    (when (ci-ok s)
      (when (or (= op "defun") (= op "%special:defun"))
        (cu-note-definition s (ci-first form 1)))
      (push! code component)
      (when (or also (ci-has " in-package defmacro defpackage defconstant deftype defstruct define-condition define-symbol-macro declaim " op))
        (sx-load s component) (progn0)))))
(defun sn-file-scoped ((s node) (code node) (form node) (also bool) (depth i64)
                       (env node) (wrappers node)) unit
  (let ((op (ci-key (ci-car form))) (args (ci-cdr form)))
    (cond
      ((> depth 128) (ci-bad s "top-level nesting") (progn0))
      ((= op "progn")
       (each (ci-pack s args) (lambda ((part node)) unit
         (when (ci-ok s) (sn-file-scoped s code part also (+ 1 depth) env wrappers)))))
      ((ci-has " macrolet symbol-macrolet locally " op)
       (if (and (/= op "locally") (not (ci-pair args)))
         (progn (ci-bad s op) (progn0))
         (sn-file-local s code form also depth env wrappers)))
      ((= op "eval-when")
       (unless (ci-pair args) (ci-bad s op) (progn0))
       (let* ((flags (sn-situations s (ci-car args)))
              (now (or (/= (logand flags 1) 0) (and also (/= (logand flags 4) 0))))
              (emit (/= (logand flags 2) 0)))
         (each (ci-pack s (ci-cdr args)) (lambda ((part node)) unit
           (when (ci-ok s)
             (if emit (sn-file-scoped s code part now (+ 1 depth) env wrappers)
               (when now (sx-load s (sn-file-wrap wrappers part)) (progn0))))))))
      ((and (ci-pair form) (found (ce-function s env (ci-car form) true)))
       (let* ((macro (ce-function s env (ci-car form) true))
              (expanded (dl-primary (sh-expand s env macro form))))
         (when (ci-ok s) (sn-file-scoped s code expanded also (+ depth 1) env wrappers))))
      (else (sn-file-leaf s code form also wrappers)))))
(defun sn-process-file ((s node) (code node) (form node) (also bool) (depth i64)) unit
  (sn-file-scoped s code form also depth (missing) (node "file-wrappers")))

; src/code/restart.lisp RESTART-CASE. Retain each clause as a native
; closure and use the restart identity as its dynamic escape target.
; See compiler/sbcl/COPYING. A clause runs outside its own restart set.
; Unlike the ephemeral hash-table implementation, this named, fixed-width
; record survives FASL round trips without confusing its shape with an integer.
(defun sn-restart-option-index ((key str)) i64
  (cond ((= key "report") 0) ((= key "test") 1) ((= key "interactive") 2) (else -1)))
(defun sn-restart-options ((s node) (body node)) node
  (let ((options (add (two "restart-options" (missing) (missing)) (missing))))
    (while (and (ci-ok s) (ci-more body)
                (>= (sn-restart-option-index (ci-kw (ci-car (at body 0)))) 0))
      (let ((index (sn-restart-option-index (ci-kw (ci-pop body)))))
        (if (and (ci-more body) (not (found (at options index))))
          (set-at! options index (ci-pop body))
          (progn (ci-bad s "invalid restart option") (progn0)))))
    options))
(defun sn-restart-clause ((s node) (env node) (clause node)) node
  (let* ((name (ci-car clause)) (args (ci-first clause 1))
         (body (dl-box (ci-cdr (ci-cdr clause)))) (options (sn-restart-options s body)))
    (if (and (dl-kind name "symbolp") (ci-pair (ci-cdr clause)) (dl-kind args "listp"))
      (add (two "clause" name (sn-runtime-template (sn-template s env (ci-nil) (dl-pair args (at body 0))))) options)
      (ci-bad s "invalid restart clause"))))
(defun sn-restart-case ((s node) (env node) (args node) (depth i64)) node
  (if (not (ci-pair args)) (sn-invalid s "empty restart-case")
    (let ((ir (one "restart-case" (sn-unit s (sx-convert s env (ci-car args) depth)))))
      (each (ci-pack s (ci-cdr args)) (lambda ((clause node)) unit
        (when (ci-ok s) (push! ir (sn-restart-clause s env clause)))))
      ir)))
(defun sn-open-restart ((s node) (env node) (clause node)) node
  (let ((options (at clause 2)))
    (if (or (/= (tag options) "restart-options") (/= (size options) 3))
      (ci-error s "file-error" "invalid persisted restart options; recompile source")
      (sn-open-valid-restart s env clause options))))
(defun sn-open-valid-restart ((s node) (env node) (clause node) (options node)) node
  (let* ((test (at options (sn-restart-option-index "test")))
         (predicate (if (found test) (ce-one s env test) (ci-nil)))
         (r (two "restart" (at clause 0) (ci-nil))))
    (add (add (add r (sn-closure (at clause 1) env)) predicate) options)))
(defun sn-restarted? ((s node) (active node)) bool
  (and (= (get s 5) "restart")
       (fold (i 0 (size active)) (hit false)
         (or hit (same-node? (at (at s 5) 0) (at active i))))))
(defun sn-with-restarts ((s node) (env node) (record node)) node
  (let* ((saved (at s 35)) (active (node "args")))
    (fold (i 1 (size record)) (k 0)
      (when (ci-ok s) (push! active (sn-open-restart s env (at record i)))) 0)
    (set-at! s 35 (fold (i 0 (size active)) (stack saved)
                     (dl-pair (at active (- (- (size active) 1) i)) stack)))
    (let ((v (sn-enter s (at record 0) env (missing) (at s 4))))
      (set-at! s 35 saved)
      (if (sn-restarted? s active)
        (let* ((restart (at (at s 5) 0)) (args (ci-take s)))
          (sx-run s (at restart 2) (if (ci-null args) (node "args") args)))
        v))))
