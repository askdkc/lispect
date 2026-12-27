; Character names and case-sensitive symbol designators. The reader folds
; ordinary tokens, while INTERN and MAKE-SYMBOL preserve explicit spelling.
(defun cs-spelling ((sym node)) str
  (if (and (= (tag sym) "sym") (> (size sym) 3)) (get sym 3) (dialect-upper (ci-name sym))))
(defun cs-external-slot ((raw str)) str
  (if (= raw (dialect-upper raw)) (cat "." (lower raw)) (cat ".exact:" raw)))
(defun cs-external ((pkg node) (raw str)) node
  (ci-get (at pkg 1) (cs-external-slot raw)))
(defun cs-intern ((pkg node) (text str) (create bool)) node
  (let ((name (lower text)))
    (if (= text (dialect-upper text))
      (if create (ci-intern pkg name) (ci-search pkg name))
      (let* ((map (at pkg 1)) (slot (cat "exact:" text)) (own (ci-get map slot))
             (prev (if (found own) own
                     (fold (i 0 (size (at pkg 2))) (v (missing))
                       (if (found v) v (cs-external (at (at pkg 2) i) text))))))
        (if (or (found prev) (not create)) prev
          (let ((symbol (ci-exact-sym name (ci-intern-key pkg slot (cat3 (get pkg 0) "::|" (cat text "|"))) (get pkg 0) text)))
            (when (= (get pkg 0) "keyword") (ci-put map (cs-external-slot text) symbol) (progn0))
            (ci-put map slot symbol)))))))
 ; SBCL src/code/defpackage.lisp FIND-ALL-SYMBOLS. The Lispect package
; table stores the spelling key for both internal and exported names.
; Direct lookup excludes inherited symbols without walking every use-list.
(defun cs-present-key ((raw str)) str
  (if (= raw (dialect-upper raw)) (cat "=" (lower raw)) (cat "exact:" raw)))
(defun cs-find-all-symbols ((s node) (args node)) node
  (if (/= (size args) 1) (ci-bad s "find-all-symbols")
    (let* ((raw (get (sp-text s (at args 0)) 0)) (key (cs-present-key raw))
           (matches (node "args")))
      (when (ci-ok s)
        (each (at s 3) (lambda ((bucket node)) unit
          (each bucket (lambda ((entry node)) unit
            (let ((pkg (at entry 0)))
              (when (and (found pkg) (= (get pkg 0) (tag entry)))
                (let ((v (ci-get (at pkg 1) key)))
                  (when (and (found v) (= raw (cs-spelling v)) (not (fold (i 0 (size matches)) (hit false) (or hit (ci-eql v (at matches i))))))
                    (push! matches v))))))))))
      (dl-suffix matches 0))))
; Use the same character pairs as CHAR-EQUAL for non-ASCII names.
(defun cs-query-fold ((s node) (raw str)) str
  (if (fold (i 0 (bytes raw)) (ascii true) (and ascii (< (byte-at raw i) 128)))
    (dialect-upper raw)
    (get (sp-string-case s "string-upcase" (one "args" (dl-text raw))) 0)))
; On Darwin SBCL scans the live symbol tables. An EQ set eliminates the
; same symbol imported into several packages, preserving homographs.
(defun cs-query-package ((s node) (pkg node) (pattern str) (external bool) (visible node)
                         (seen node) (out node)) unit
  (let ((entries (node "args")))
    (sh-symbols pkg external entries)
    (each entries (lambda ((sym node)) unit
      (let ((raw (cs-spelling sym)))
        (when (and (repl-contains (cs-query-fold s raw) pattern)
                   (or (not (found visible)) (ci-eql (cs-intern visible raw false) sym))
                   (not (found (ci-get seen (ci-key sym)))))
          (ci-put seen (ci-key sym) sym)
          (push! out sym)))))))
(defun cs-apropos-list ((s node) (env node) (args node)) node
  (if (or (= (size args) 0) (> (size args) 3)) (ci-bad s "apropos-list")
    (let* ((pattern (cs-query-fold s (get (sp-text s (at args 0)) 0)))
           (designator (ci-arg args 1)) (external (dl-truth (ci-arg args 2)))
           (out (node "args")) (seen (ci-table 127)))
      (cond ((not (ci-ok s)) (progn0))
            ((ci-null designator)
             (each (ci-pack s (sh-packages s (ci-nil))) (lambda ((pkg node)) unit
               (cs-query-package s pkg pattern external (missing) seen out))))
            ((not (cf-package-designator? designator))
             (ci-wrong s "apropos-list" designator "package-designator") (progn0))
            (else
             (let ((pkg (cf-package-designator s designator)))
               (if (not (cf-package-live? s pkg)) (progn (cs-missing-package s designator) (progn0))
                 (progn
                   (cs-query-package s pkg pattern external (missing) seen out)
                   (unless external
                     (each (at pkg 2) (lambda ((used node)) unit
                       (cs-query-package s used pattern true pkg seen out)))))))))
      (if (ci-ok s)
        (cq-sort s env (two "args" (dl-suffix out 0) (ci-cl-symbol s "string-lessp")))
        (ci-nil)))))
(defun cs-char-names () node
  (let ((out (fold (i 0 160) (v (node "")) (add v (missing)))))
    (su-base-names out)
    (each (read-all "(33 EXCLAMATION_MARK) (34 QUOTATION_MARK) (35 NUMBER_SIGN) (36 DOLLAR_SIGN) (37 PERCENT_SIGN)
        (38 AMPERSAND) (39 APOSTROPHE) (40 LEFT_PARENTHESIS) (41 RIGHT_PARENTHESIS)
        (42 ASTERISK) (43 PLUS_SIGN) (44 COMMA) (45 HYPHEN-MINUS) (46 FULL_STOP) (47 SOLIDUS)
        (58 COLON) (59 SEMICOLON) (60 LESS-THAN_SIGN) (61 EQUALS_SIGN) (62 GREATER-THAN_SIGN)
        (63 QUESTION_MARK) (64 COMMERCIAL_AT) (91 LEFT_SQUARE_BRACKET) (92 REVERSE_SOLIDUS)
        (93 RIGHT_SQUARE_BRACKET) (94 CIRCUMFLEX_ACCENT) (95 LOW_LINE) (96 GRAVE_ACCENT)
        (123 LEFT_CURLY_BRACKET) (124 VERTICAL_LINE) (125 RIGHT_CURLY_BRACKET) (126 TILDE)")
      (lambda ((spec node)) unit
        (set-at! out (pos (at spec 0)) (node (dialect-upper (get spec 1))))))
    (let ((abc "ABCDEFGHIJKLMNOPQRSTUVWXYZ"))
      (fold (i 0 26) (k 0)
        (let ((letter (slice abc i (+ 1 i))))
          (set-at! out (+ i 65) (node (cat "LATIN_CAPITAL_LETTER_" letter)))
          (set-at! out (+ i 97) (node (cat "LATIN_SMALL_LETTER_" letter))) 0)))
    (let ((digits (read-all "zero one two three four five six seven eight nine")))
      (fold (i 0 10) (k 0) (set-at! out (+ 48 i) (node (cat "DIGIT_" (dialect-upper (get digits i))))) 0)) out))
(defun cs-declaration ((s node) (spec node)) node
  (let ((op (ci-name (ci-car spec))) (store (at s 21)))
    (cond ((= op "declaration")
           (each (ci-pack s (ci-cdr spec)) (lambda ((sym node)) unit
             (let ((key (ci-key sym)))
               (if (or (found (ci-get store (cat "type:" key))) (found (ci-get (at s 20) key)))
                 (ci-error s "error" "declaration conflicts with type")
                 (ci-put store (cat "decl:" key) (ci-yes))) (progn0)))) (ci-nil))
          ((and (begins (ci-key (ci-car spec)) "#") (not (found (ci-get store (cat "decl:" (ci-key (ci-car spec)))))))
           (cs-warn s (one "args" (dl-text (cat "unknown declaration " op)))))
          (else (ci-nil)))))
; A proclamation is global, unlike a local DECLARE. Validate the complete
; declaration list before registering any SPECIAL binding.
(defun cs-proclaim ((s node) (spec node)) node
  (let ((parts (ci-pack s spec)))
    (cond ((not (ci-ok s)) (ci-nil))
          ((or (= (size parts) 0) (not (dl-kind (at parts 0) "symbolp")))
           (ci-wrong s "proclaim declaration" spec "cons"))
          ((= (ci-key (at parts 0)) "optimize") (po-proclaim s spec))
          ((= (ci-key (at parts 0)) "special")
           (fold (i 1 (size parts)) (ignore 0)
             (let ((symbol (at parts i)))
               (when (ci-ok s)
                 (cond ((not (dl-kind symbol "symbolp")) (ci-wrong s "special proclamation" symbol "symbol") (progn0))
                       ((found (ci-get (at s 21) (cat "symbol-macro:" (ci-key symbol))))
                        (ci-bad s "special proclamation conflicts with symbol macro") (progn0))
                       (else (progn0))))) 0)
           (when (ci-ok s)
             (fold (i 1 (size parts)) (ignore 0)
               (ci-put (at s 12) (ci-key (at parts i)) (ci-yes)) 0))
           (ci-nil))
          (else (cs-declaration s spec)))))
; SIGNAL notifies active handlers without unwinding the signaling context.
; While a handler runs, its whole handler-bind cluster is inactive for nested signals.
(defun cs-notify-condition ((s node) (condition node)) node
  (let ((handlers (dl-box (at s 27))) (saved (at s 27)))
    (while (and (ci-more handlers) (ci-ok s))
      (let ((h (ci-pop handlers)))
        (when (cf-type s condition (at h 0))
          (set-at! s 27 (at h 2))
          (if (= (tag h) "case-handler")
            (ci-exit s "handler-case" (at h 3) (two "case-choice" (at h 1) condition))
            (ce-call s (missing) (at h 1) (one "args" condition))) (progn0))))
    (set-at! s 27 saved)
    ; Like WARN, a live handler can leave an EVAL using its enclosing lexical block.
    (unless (ci-ok s) (set-at! s 28 (at s 5)))
    (ci-nil)))
; The package slot keeps its original designator, not the message text.
(defun cs-package-condition ((package node) (message node)) node
  (add (two "condition" (node "package-error") message) package))
(defun cs-package-error ((s node) (package node) (message str)) node
  (ci-exit s "error" (node "package-error") (cs-package-condition package (node message))))
(defun cs-package-name-designator ((s node) (name node)) node
  (cond ((cf-string-object? name) (cf-string-text s name))
        ((= (tag name) "char") (dl-text (get name 0)))
        (else (dl-text (cs-spelling name)))))
(defun cs-missing-package ((s node) (name node)) node
  (cs-package-error s (cs-package-name-designator s name) (ci-name name)))
 ; Keep the original FORMAT control and argument objects, independently
; of the diagnostic display string. SBCL target-error.lisp SIMPLE-CONDITION.
(defun cs-simple-condition ((kind str) (control node) (arguments node)) node
  (add (two "condition" (node kind) (node (if (ci-null control) "" (ci-show control false 0))))
       (two "simple-fields" control arguments)))
(defun cs-simple-condition-field ((s node) (op str) (args node)) node
  (let ((c (ci-arg args 0)) (control (= op "simple-condition-format-control")))
    (cond ((/= (size args) 1) (ci-bad s op))
          ((not (cf-type s c (node "simple-condition"))) (ci-wrong s op c "simple-condition"))
          ((and (> (size c) 4) (= (tag (at c 4)) "simple-fields"))
           (at (at c 4) (if control 0 1)))
          ((and (> (size c) 2) (= (tag (at c 2)) "simple-fields"))
           (at (at c 2) (if control 0 1)))
          ; Internal runtime errors synthesized from a literal diagnostic
          ; have a control string but no FORMAT arguments.
          ((= (tag c) "condition") (if control (dl-text (get c 1)) (ci-nil)))
          (else (ci-unsupported s "simple-condition inherited slots unavailable")))))
(defun cs-condition-value ((s node) (op str) (args node) (kind str) (index i64)) node
  (let ((c (ci-arg args 0)))
    (cond ((/= (size args) 1) (ci-bad s op))
          ((not (cf-type s c (node kind))) (ci-wrong s op c kind))
          ((and (= (tag c) "condition") (> (size c) index) (found (at c index))) (at c index))
          (else (ci-unsupported s (cat op " slot unavailable"))))))
(defun cs-make-condition ((s node) (args node)) node
  (let* ((designator (ci-arg args 0))
         (kind (if (= (tag designator) "class") (get designator 0) (ci-name designator)))
         (package (ci-opt args 1 "package" (missing))))
    (if (= (size args) 0) (ci-bad s "make-condition")
      (cond ((cf-condition-is kind "arithmetic-error")
             (add (add (two "condition" (node kind) (node ""))
                       (ci-opt args 1 "operation" (ci-nil)))
                  (ci-opt args 1 "operands" (missing))))
            ((= kind "print-not-readable")
             (add (two "condition" (node kind) (node "")) (ci-opt args 1 "object" (missing))))
            ((cf-condition-is kind "cell-error")
             (let ((c (add (two "condition" (node kind) (node "")) (ci-opt args 1 "name" (missing)))))
               (if (= kind "unbound-slot") (add c (ci-opt args 1 "instance" (missing))) c)))
            ((or (= kind "file-error") (cf-condition-is kind "stream-error"))
             (add (two "condition" (node kind) (node ""))
                  (ci-opt args 1 (if (= kind "file-error") "pathname" "stream") (missing))))
            ((cf-condition-is kind "type-error")
             (let ((c (add (add (two "condition" (node kind) (node ""))
                                (ci-opt args 1 "datum" (missing)))
                           (ci-opt args 1 "expected-type" (missing)))))
               (if (= kind "simple-type-error")
                 (add c (two "simple-fields" (ci-opt args 1 "format-control" (ci-nil))
                                             (ci-opt args 1 "format-arguments" (ci-nil)))) c)))
            ((and (= kind "package-error") (found package))
             (cs-package-condition package (node "")))
            ((ci-has " simple-condition simple-error simple-warning simple-style-warning " kind)
             (cs-simple-condition kind (ci-opt args 1 "format-control" (ci-nil))
                                      (ci-opt args 1 "format-arguments" (ci-nil))))
            (else (two "condition" (node kind) (node "")))))))
(defun cs-package-error-package ((s node) (args node)) node
  (let ((condition (ci-arg args 0)))
    (cond ((/= (size args) 1) (ci-bad s "package-error-package"))
          ((not (cf-type s condition (node "package-error"))) (ci-wrong s "package-error-package" condition "package-error"))
          ((< (size condition) 3) (ci-unsupported s "package-error package slot unavailable"))
          (else (at condition 2)))))
; A condition designator may be an existing condition, a format control
; string, or a condition class name with initargs. Keep its identity, class,
; and subclass slots rather than converting all errors to a printable name.
(defun cs-condition-designator ((s node) (op str) (default-kind str) (args node)) node
  (let ((datum (ci-arg args 0)))
    (cond ((= (size args) 0) (ci-bad s op))
          ((cf-type s datum (node "condition"))
           (if (= (size args) 1) datum (ci-wrong s op (dl-suffix args 1) "null")))
          ((or (cf-string-object? datum) (cf-type s datum (node "function"))) (cs-simple-condition default-kind datum (dl-suffix args 1)))
          ((= (tag datum) "sym") (cg-op s "make-condition" args datum (ci-nil)))
          (else (ci-wrong s op datum "condition designator")))))
(defun cs-signal ((s node) (args node)) node
  (let ((condition (cs-condition-designator s "signal" "simple-condition" args)))
    (if (ci-ok s) (cs-notify-condition s condition) (ci-nil))))
(defun cs-error ((s node) (args node)) node
  (let ((c (cs-condition-designator s "error" "simple-error" args)))
    (when (ci-ok s) (cs-notify-condition s c))
    (when (ci-ok s)
      ; HANDLER-BIND clusters have already seen this precise object.
      (set-at! s 5 (add (two "error" (at c 0) c) (node "notified"))))
    (ci-nil)))
; Decode WARN's condition designator without discarding the class, initargs
; or identity of an existing warning. The active restart belongs to that
; same condition and is removed even on a nonlocal handler exit.
(defun cs-warning-condition ((s node) (args node)) node
  (let ((c (cs-condition-designator s "warn" "simple-warning" args)))
    (if (and (ci-ok s) (not (cf-type s c (node "warning"))))
      (ci-wrong s "warn" c "warning") c)))
(defun cs-warning-report ((s node) (c node)) unit
  (let ((message (cond ((and (> (size c) 2) (= (tag (at c 2)) "simple-fields")
                              (= (tag (at (at c 2) 0)) "text"))
                       (get (cf-format s (ci-nil) (at (at c 2) 0) (ci-pack s (at (at c 2) 1))) 0))
                      ((= (tag c) "object") (ci-show (cf-type-of s c) false 0))
                      (else (get c 1)))))
    (when (ci-ok s) (ct-emit s (ci-var s "*error-output*") (cat3 "Warning: " message "\n")))) (progn0))
(defun cs-warn ((s node) (args node)) node
  (let* ((c (cs-warning-condition s args)) (saved (at s 35))
         (r (two "restart" (ci-cl-symbol s "muffle-warning") c)))
    (when (ci-ok s)
      (let ((warnings (ci-var s "%file-warnings")))
        (when (= (tag warnings) "compilation-warnings")
          (set-at! warnings 0 (ci-yes))
          (unless (cf-type s c (node "style-warning")) (set-at! warnings 1 (ci-yes)))))
      (set-at! s 35 (dl-pair r saved))
      (cs-notify-condition s c)
      (set-at! s 35 saved))
    (cond ((and (= (get s 5) "restart") (same-node? (at (at s 5) 0) r)) (ci-take s))
          ((ci-ok s) (cs-warning-report s c) (ci-nil))
          (else (ci-nil)))))
(defun cs-handlers ((s node) (env node) (xs node)) node
  (let* ((saved (at s 27)) (clauses (ci-pack s (ci-car xs)))
         (handlers (fold (i 0 (size clauses)) (v saved)
                     (let ((c (at clauses (- (- (size clauses) i) 1))))
                       (dl-pair (add (two "handler" (ci-car c) (ce-one s env (ci-first c 1))) saved) v)))))
    (set-at! s 27 handlers)
    (let ((v (ce-body s env (ci-cdr xs))))
      (set-at! s 27 saved) v)))

; SBCL src/code/restart.lisp RESTART-BIND evaluates the binding
; functions/options before installing the cluster. Unlike RESTART-CASE,
; invocation of a bound restart calls its function and may return.
(defun cs-bound-restart-option ((s node) (key node)) i64
  (let ((name (ci-kw key)))
    (cond ((= name "report-function") 0)
          ((= name "interactive-function") 1)
          ((= name "test-function") 2)
          (else (ci-bad s "invalid restart-bind option") -1))))
(defun cs-bound-restart-options ((s node) (env node) (forms node)) node
  (let ((p (dl-box forms)) (options (add (two "restart-options" (missing) (missing)) (missing))))
    (while (and (ci-ok s) (ci-more p))
      (let ((i (cs-bound-restart-option s (ci-pop p))))
        (if (and (ci-ok s) (>= i 0) (ci-more p) (not (found (at options i))))
          (set-at! options i (ce-one s env (ci-pop p)))
          (progn (ci-bad s "invalid restart-bind option list") (progn0)))))
    (when (and (ci-ok s) (not (ci-null (at p 0)))) (ci-bad s "improper restart-bind options") (progn0))
    options))
(defun cs-check-bound-options ((s node) (options node)) unit
  (fold (i 0 3) (k 0)
    (let ((v (at options i)))
      (when (and (ci-ok s) (found v) (or (= i 2) (not (ci-null v)))
                 (not (cf-type s v (node "function"))))
        (ci-wrong s "restart-bind option function" v "function") (progn0))) 0) (progn0))
(defun cs-bound-restart ((s node) (env node) (binding node)) node
  (let ((name (ci-car binding)) (body (ci-cdr binding)))
    (if (or (not (dl-kind name "symbolp")) (not (ci-pair body)))
      (ci-bad s "invalid restart-bind binding")
      (let* ((fn (ce-one s env (ci-car body)))
             (options (cs-bound-restart-options s env (ci-cdr body)))
             (test (if (found (at options 2)) (at options 2) (ci-nil))))
        (when (and (ci-ok s) (not (cf-type s fn (node "function"))))
          (ci-wrong s "restart-bind function" fn "function") (progn0))
        (cs-check-bound-options s options)
        (add (add (add (add (two "restart" name (ci-nil)) fn) test) options) (node "bound-restart"))))))
(defun cs-bound-restart? ((r node)) bool
  (and (= (tag r) "restart") (= (size r) 6) (= (tag (at r 5)) "bound-restart")))
(defun cs-restart-bind ((s node) (env node) (xs node)) node
  (let* ((saved (at s 35)) (bindings (ci-pack s (ci-car xs))) (active (node "args")))
    (each bindings (lambda ((binding node)) unit
      (when (ci-ok s) (push! active (cs-bound-restart s env binding)))))
    (if (not (ci-ok s)) (ci-nil)
      (progn
        (set-at! s 35 (fold (i 0 (size active)) (stack saved)
                         (dl-pair (at active (- (- (size active) 1) i)) stack)))
        (let ((v (ce-body s env (ci-cdr xs)))) (set-at! s 35 saved) v)))))
; A restart object has identity and belongs to its signaling condition.
; SBCL src/code/target-error.lisp FIND-RESTART. An unassociated
; restart is visible for all conditions subject to its test function.
(defun cs-restarts-without ((s node) (saved node) (r node)) node
  (let ((active (ci-pack s saved)))
    (fold (i 0 (size active)) (stack (ci-nil))
      (let ((item (at active (- (- (size active) 1) i))))
        (if (same-node? item r) stack (dl-pair item stack))))))
(defun cs-call-restart-test ((s node) (r node) (condition node)) bool
  (let ((saved (at s 35)))
    (set-at! s 35 (cs-restarts-without s saved r))
    (let ((answer (ce-call s (missing) (at r 3) (one "args" condition))))
      (set-at! s 35 saved)
      (and (ci-ok s) (dl-truth (dl-primary answer))))))
; SBCL src/code/restart.lisp WITH-CONDITION-RESTARTS pushes and pops
; the associations on the same restart object across UNWIND-PROTECT.
; Built-in restarts can begin with one directly stored condition.
(defun cs-restart-conditions ((s node) (args node) (value node)) node
  (let ((r (ci-arg args 0)))
    (cond ((/= (size args) 1) (ci-bad s "restart-associated-conditions"))
          ((/= (tag r) "restart") (ci-type-error s "expected restart"))
          ((found value) (set-at! r 1 value) value)
          ((or (ci-pair (at r 1)) (ci-null (at r 1))) (at r 1))
          (else (ci-one (at r 1))))))
(defun cs-restart-visible? ((r node) (condition node)) bool
  (let ((owners (at r 1)))
    (or (ci-null condition) (ci-null owners) (same-node? condition owners)
        (and (ci-pair owners) (co-member owners condition)))))
(defun cs-restart-applicable ((s node) (r node) (condition node)) bool
  (and (cs-restart-visible? r condition)
       (or (< (size r) 5) (ci-null (at r 3))
           (cs-call-restart-test s r condition))))
(defun cs-restart-matches ((r node) (designator node)) bool
  (or (same-node? r designator)
      (and (= (tag designator) "sym") (ci-eql (at r 0) designator))))
(defun cs-find-restart ((s node) (designator node) (condition node)) node
  (let ((p (dl-box (at s 35))) (out (dl-box (ci-nil))))
    (while (and (ci-more p) (ci-null (at out 0)))
      (let ((r (ci-pop p)))
        (when (and (cs-restart-applicable s r condition) (cs-restart-matches r designator))
          (dl-store out r) (progn0))))
    (at out 0)))
(defun cs-compute-restarts ((s node) (condition node)) node
  (let* ((p (dl-box (at s 35))) (out (node "args")))
    (while (ci-more p)
      (let ((r (ci-pop p)))
        (when (cs-restart-applicable s r condition) (push! out r) (progn0))))
    (dl-suffix out 0)))
 ; SBCL INVOKE-RESTART bypasses test functions when using an active
; restart object; the object may have been selected with a condition.
(defun cs-find-invokable-restart ((s node) (designator node)) node
  (if (/= (tag designator) "restart")
    (cs-find-restart s designator (ci-nil))
    (let ((p (dl-box (at s 35))) (out (dl-box (ci-nil))))
      (while (and (ci-more p) (ci-null (at out 0)))
        (let ((r (ci-pop p))) (when (same-node? r designator) (dl-store out r) (progn0))))
      (at out 0))))
(defun cs-restart-report ((s node) (r node)) str
  (let ((report (at (at r 4) 0)))
    (cond ((= (tag report) "text") (get report 0))
          ((and (found report) (not (ci-null report)))
           (let ((stream (one "output-stream" (node ""))))
             (ce-call s (missing) report (one "args" stream))
             (join (at stream 0) "")))
          ((ci-null (at r 0)) (ci-show r true 0))
          (else (ci-print-value s (at r 0) true 0)))))
(defun cs-invoke-interactive ((s node) (r node)) node
  (cond ((ci-null r) (ci-error s "control-error" "restart is not active"))
        ((or (cs-bound-restart? r) (= (size r) 5))
         (let ((fn (at (at r 4) (if (cs-bound-restart? r) 1 2))))
           (if (or (not (found fn)) (ci-null fn)) (cs-invoke-with-args s r (node "args"))
             (let ((actual (dl-primary (ce-call s (missing) fn (node "args")))))
               (cs-invoke-with-args s r (ci-pack s actual))))))
        (else (cs-invoke-with-args s r (node "args")))))
(defun cs-invoke-restart ((s node) (r node)) node
  (if (ci-null r) (ci-error s "control-error" "restart is not active")
    (if (cs-bound-restart? r) (ce-call s (missing) (at r 2) (node "args"))
      (ci-exit s "restart" r (ci-nil)))))
 ; A STORE-VALUE restart carries one replacement; other existing restarts
; accept no arguments.
(defun cs-invoke-with-args ((s node) (r node) (args node)) node
  (cond ((ci-null r) (ci-error s "control-error" "restart is not active"))
        ((cs-bound-restart? r) (ce-call s (missing) (at r 2) args))
        ((= (size r) 5) (ci-exit s "restart" r args))
        ((= (ci-key (at r 0)) "store-value")
         (if (= (size args) 1) (ci-exit s "restart" r (at args 0)) (ci-bad s "store-value restart arity")))
        ((= (size args) 0) (cs-invoke-restart s r))
        (else (ci-bad s "restart arity"))))
; SBCL src/code/target-error.lisp DEFINE-NIL-RETURNING-RESTART.
(defun cs-value-restart ((s node) (op str) (args node)) node
  (if (or (< (size args) 1) (> (size args) 2)) (ci-bad s op)
    (let ((r (cs-find-restart s (ci-cl-symbol s op) (ci-arg args 1))))
      (if (ci-null r) (ci-nil) (cs-invoke-with-args s r (one "args" (ci-arg args 0)))))))
 ; An ABORT restart must transfer control. Returning normally is an error.
(defun cs-abort ((s node) (args node)) node
  (if (> (size args) 1) (ci-bad s "abort")
    (let ((r (cs-find-restart s (ci-cl-symbol s "abort") (ci-arg args 0))))
      (cs-invoke-with-args s r (node "args"))
      (if (ci-ok s) (ci-error s "control-error" "ABORT restart returned") (ci-nil)))))
(defun cs-request-store-value ((s node) (condition node)) node
  (let* ((saved (at s 35)) (r (two "restart" (ci-cl-symbol s "store-value") condition)))
    (set-at! s 35 (dl-pair r saved))
    (cs-notify-condition s condition)
    (set-at! s 35 saved)
    (cond ((and (= (get s 5) "restart") (same-node? (at (at s 5) 0) r))
           (one "replacement" (ci-take s)))
          ((ci-ok s) (set-at! s 5 (add (two "error" (at condition 0) condition) (node "notified"))) (ci-nil))
          (else (ci-nil)))))
(defun cs-cerror-condition ((s node) (args node)) node
  (cs-condition-designator s "cerror" "simple-error" (dx-tail args 1)))
(defun cs-cerror ((s node) (args node)) node
  (if (< (size args) 2) (ci-bad s "cerror")
    (cs-continue-error s (cs-cerror-condition s args))))
(defun cs-continue-error ((s node) (c node)) node
  (let ((saved (at s 35)) (r (two "restart" (ci-cl-symbol s "continue") c)))
    (when (ci-ok s)
      (let ((warnings (ci-var s "%file-warnings")))
        (when (= (tag warnings) "compilation-warnings")
          (set-at! warnings 0 (ci-yes))
          (unless (cf-type s c (node "style-warning")) (set-at! warnings 1 (ci-yes)))))
      (set-at! s 35 (dl-pair r saved))
      (cs-notify-condition s c)
      (set-at! s 35 saved))
    (cond ((and (= (get s 5) "restart") (same-node? (at (at s 5) 0) r)) (ci-take s))
          ((ci-ok s)
           ; The active handler clusters have already been notified.
           (set-at! s 5 (add (two "error" (at c 0) c) (node "notified"))) (ci-nil))
          (else (ci-nil)))))

; Notify while both alternatives are live. The caller owns their effects.
(defun cs-choose-restart ((s node) (condition node) (a node) (b node)) node
  (let ((saved (at s 35)))
    (set-at! s 35 (dl-pair a (dl-pair b saved)))
    (cs-notify-condition s condition)
    (set-at! s 35 saved)
    (let ((status (at s 5)))
      (cond ((and (= (tag status) "restart")
                  (or (same-node? (at status 0) a) (same-node? (at status 0) b)))
             (ci-take s) (at status 0))
            ((ci-ok s)
             (set-at! s 5 (add (two "error" (at condition 0) condition) (node "notified"))) (ci-nil))
            (else (ci-nil))))))

; Install nonresumable HANDLER-CASE clauses at their true dynamic priority.
(defun cs-case-protected ((s node) (env node) (xs node) (token node)) node
  (let* ((saved (at s 27)) (clauses (ci-pack s (ci-cdr xs)))
         (handlers (fold (i 0 (size clauses)) (v saved)
                     (let ((c (at clauses (- (- (size clauses) i) 1))))
                       (if (= (ci-kw (ci-car c)) "no-error") v
                         (dl-pair (add (add (two "case-handler" (ci-car c) c) saved) token) v))))))
    (set-at! s 27 handlers)
    (let ((v (sn-operand s env (ci-car xs))))
      (set-at! s 27 saved) v)))
