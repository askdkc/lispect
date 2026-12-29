; A live image owns its globals, function and macro cells, packages, dynamic
; bindings, pending nonlocal exit, reader, object identities and code cache.
; 0..3 globals, functions, macros, packages. 4..8 dynamic environment,
; transfer, symbol counter, read labels, remaining evaluation steps.
; 9..14 property lists, load errors, recursion depth, special variables,
; compiled units, PRNG. 15..19 recovery, load depth, file count, primitive
; dispatch, byte alphabet. 20..25 classes, definitions, catch targets,
; macro expansion environment, format templates, entry file result.
; 26..28 hold character names, warning handlers and their exit token.
; 29..32 are the Unicode range cache, load-time value cache, file overlay
; and an indicator of whether a custom reader has been installed.
; 33 is the Unicode direct cache; 34 is the configured top-level step limit.
; 35 is active restarts; 36 is the private GENTEMP counter.
; CL lists are the same mutable pairs as in standalone compiled programs.
(defun ci-nil () node (node "nil"))
(defun ci-yes () node (node "t"))
(defun ci-pair ((x node)) bool (= (tag x) "pair"))
(defun ci-null ((x node)) bool (= (tag x) "nil"))
(defun ci-car ((x node)) node (if (ci-pair x) (at x 0) (ci-nil)))
(defun ci-cdr ((x node)) node (if (ci-pair x) (at x 1) (ci-nil)))
(defun ci-next ((p node)) unit (set-at! p 0 (ci-cdr (at p 0))))
(defun ci-pop ((p node)) node (let ((v (ci-car (at p 0)))) (ci-next p) v))
(defun ci-more ((p node)) bool (ci-pair (at p 0)))
(defun ci-first ((xs node) (n i64)) node
  (ci-car (fold (i 0 n) (v xs) (ci-cdr v))))
(defun ci-one ((x node)) node (dl-pair x (ci-nil)))
(defun ci-two ((a node) (b node)) node (dl-pair a (ci-one b)))
(defun ci-has ((options str) (name str)) bool
  (and (> (bytes name) 0) (repl-contains options (cat3 " " name " "))))
(defun ci-table ((mask i64)) node
  (fold (i 0 (+ 1 mask)) (t (iv-num mask)) (add t (node ""))))
(defun ci-bucket ((t node) (key str)) node
  (let ((mask (- (size t) 1)))
    (at t (logand mask (sp-hmix (fold (i 0 (bytes key)) (h 5381) (+ (* h 33) (byte-at key i))))))))
(defun ci-find ((t node) (key str)) node (lookup (ci-bucket t key) key))
(defun ci-get ((t node) (key str)) node
  (let ((b (ci-find t key))) (if (found b) (at b 0) (missing))))
(defun ci-put ((t node) (key str) (v node)) node
  (let* ((xs (ci-bucket t key)) (b (lookup xs key)))
    (if (found b) (set-at! b 0 (share v)) (push! xs (one key (share v)))) v))
(defun ci-key ((v node)) str (if (= (tag v) "sym") (get v 1) (tag v)))
(defun ci-name ((v node)) str
  (cond ((= (tag v) "sym") (get v 0)) ((= (tag v) "text") (lower (get v 0)))
        ((= (tag v) "pkg") (get v 0)) (else (tag v))))
(defun ci-sym ((name str) (key str) (pkg str)) node
  (sb-symbol-raw (sb-string-raw (dialect-upper name)) (add (two "sym" (node name) (node key)) (node pkg))))
(defun ci-exact-sym ((name str) (key str) (pkg str) (spelling str)) node
  (sb-symbol-raw (sb-string-raw spelling)
    (add (add (two "sym" (node name) (node key)) (node pkg)) (node spelling))))
(defun ci-keyword? ((x node)) bool (and (= (tag x) "sym") (= (get x 2) "keyword")))
(defun ci-kw ((x node)) str (if (ci-keyword? x) (ci-name x) ""))
(defun ci-package ((s node) (name str)) node (ci-get (at s 3) name))
(defun ci-allocate-pkg ((name str)) node
  (add (add (two "pkg" (node name) (ci-table 2047)) (node "")) (node "args")))
(defun ci-new-pkg ((s node) (name str)) node
  (ci-put (at s 3) name (ci-allocate-pkg name)))
(defun ci-external ((pkg node) (name str)) node
  (let ((entry (ci-find (at pkg 1) (cat "." name)))) (if (found entry) (at entry 0) (missing))))
(defun ci-search ((pkg node) (name str)) node
  (let ((own (ci-get (at pkg 1) (cat "=" name))))
    (if (found own) own
      (fold (i 0 (size (at pkg 2))) (v (missing))
        (if (found v) v (ci-external (at (at pkg 2) i) name))))))
; Value/function cells are keyed by the stable symbol identity key. A name
; may be interned again after removal without inheriting the old cells.
(defun ci-intern-key ((pkg node) (slot str) (base str)) str
  (let ((version (ci-get (at pkg 1) (cat "generation:" slot))))
    (if (found version) (cat3 base "::generation:" (tag version)) base)))
(defun ci-retire-intern-key ((pkg node) (slot str)) unit
  (let* ((table (at pkg 1)) (key (cat "generation:" slot)) (old (ci-get table key)))
    (ci-put table key (iv-num (if (found old) (+ 1 (pos old)) 1))) (progn0)))
(defun ci-intern ((pkg node) (name str)) node
  (let ((v (ci-search pkg name)) (home (get pkg 0)))
    (if (found v) v
      (let* ((symbol (cond ((and (= home "common-lisp") (or (= name "nil") (= name "t"))) (node name))
                           (else (ci-sym name (ci-intern-key pkg (cat "=" name) (if (= home "common-lisp") name (cat3 home "::" name))) home))))
             (t (at pkg 1)))
        (when (or (= home "common-lisp") (= home "keyword")) (ci-put t (cat "." name) symbol))
        (ci-put t (cat "=" name) symbol)))))
(defun ci-export-name ((pkg node) (name str)) node
  (let ((sym (ci-intern pkg name)))
    (ci-put (at pkg 1) (cat "." name) sym) sym))
 ; Synthesized standard forms have a fixed COMMON-LISP symbol identity,
; independent of the caller's dynamic reader package.
(defun ci-cl-symbol ((s node) (name str)) node (ci-intern (ci-package s "common-lisp") name))
(defun ci-keyword ((s node) (name str)) node (ci-intern (ci-package s "keyword") name))
(defun ci-gen ((s node) (name str)) node
  (move (at s 6) (+ (pos (at s 6)) 1)) (ci-sym name (cat "#" (get s 6)) ""))
(defun ci-global ((s node) (name str) (v node)) node (ci-put (at s 0) name v))
(defun ci-env ((env node) (key str) (v node)) node (two key (sb-cell-raw v) env))
(defun ci-frame ((env node) (key str) (macros bool)) node
  (if (or (= (size env) 0) (= (tag env) key)
          (and macros (= (tag env) (cat "symbol-macro:" key))))
    env (ci-frame (at env 1) key macros)))
(defun ci-local ((env node) (key str)) node
  (let ((frame (ci-frame env key false)))
    (if (= (size frame) 0) frame (at frame 0))))
; The nearest lexical variable shadows outer symbol macros, and vice versa.
(defun ci-symbol-macro-cell ((s node) (env node) (key str)) node
  (let ((frame (ci-frame env key true)))
    (cond ((> (size frame) 0) (if (= (tag frame) key) (missing) (at frame 0)))
          ((found (ci-local (at s 4) key)) (missing))
          (else (ci-get (at s 21) (cat "symbol-macro:" key))))))
(defun ci-define-symbol-macro ((s node) (sym node) (expansion node)) node
  (let ((key (ci-key sym)))
    (if (or (/= (tag sym) "sym") (ci-keyword? sym)
            (found (ci-find (at s 12) key)) (found (ci-get (at s 21) (cat "constant:" key))))
      (ci-bad s "invalid global symbol macro")
      (progn (ci-put (at s 21) (cat "symbol-macro:" key) (sb-cell-raw expansion)) sym))))
(defun ci-bind ((s node) (env node) (key str) (v node)) node
  (if (found (ci-find (at s 12) key))
    (progn (set-at! s 4 (ci-env (at s 4) key v)) env)
    (ci-env env key v)))
; A local SPECIAL declaration hides any outer lexical cell without
; capturing the current dynamic cell in a closure.
(defun ci-special-reference ((env node) (key str)) node
  (two key (node "local-special-reference") env))
(defun ci-special-bind ((s node) (env node) (key str) (v node)) node
  (set-at! s 4 (ci-env (at s 4) key v))
  (ci-special-reference env key))
(defun ci-cell ((s node) (env node) (key str)) node
  (let ((l (ci-local env key)))
    (if (and (found l) (/= (tag l) "local-special-reference")) l
      (let ((d (ci-local (at s 4) key))) (if (found d) d (ci-find (at s 0) key))))))
(defun ci-var ((s node) (key str)) node
  ; This entry has no lexical scope. Look through dynamic bindings once.
  (let ((b (ci-local (at s 4) key)))
    (if (found b) (at b 0) (ci-get (at s 0) key))))
(defun ci-store ((s node) (env node) (key str) (v node)) node
  (let ((b (ci-cell s env key)))
    (if (found b) (set-at! b 0 v) (progn (ci-global s key v) (progn0))) v))
(defun ci-ok ((s node)) bool (= (get s 5) ""))
(defun ci-exit ((s node) (kind str) (key node) (v node)) node
  (when (ci-ok s) (set-at! s 5 (two kind key v))) (ci-nil))
; SBCL src/code/target-error.lisp, STREAM-ERROR and FILE-ERROR.
; Diagnostics are strings, but condition readers return the original object.
 ; SBCL target-error.lisp ARITHMETIC-ERROR. Keep the operator name
; private until the CL reader requests the interned function designator.
(defun ci-division-error ((s node) (op str) (x node) (y node)) node
  (ci-exit s "error" (node "division-by-zero")
    (add (add (two "condition" (node "division-by-zero") (node op))
              (one "arithmetic-operator" (node op))) (ci-two x y))))
(defun ci-io-error ((s node) (kind str) (msg str) (object node)) node
  (ci-exit s "error" (node kind) (add (two "condition" (node kind) (node msg)) object)))
(defun ci-error ((s node) (kind str) (msg str)) node
  (ci-exit s "error" (node kind) (two "condition" (node kind) (node msg))))
 ; A cell error carries the actual Lisp name, not merely its printable key.
(defun ci-cell-error ((s node) (kind str) (name node)) node
  (ci-exit s "error" (node kind)
    (add (two "condition" (node kind) (node (ci-key name))) name)))
(defun ci-unsupported ((s node) (msg str)) node (ci-error s "unsupported" msg))
(defun ci-type-error ((s node) (msg str)) node (ci-error s "type-error" msg))
(defun ci-bad ((s node) (msg str)) node (ci-error s "program-error" msg))
(defun ci-take ((s node)) node
  (let ((x (at s 5))) (set-at! s 5 (missing)) (at x 1)))
(defun ci-budget ((s node)) bool
  (when (ci-ok s)
    (let ((n (pos (at s 8))))
      (if (> n 0) (move (at s 8) (- n 1)) (progn (ci-unsupported s "evaluation step limit") (progn0)))))
  (ci-ok s))
 ; Traverse the finite spine, detecting circular identity rather than
; treating a legitimate list longer than 100,000 cells as improper.
(defun ci-pack ((s node) (x node)) node
  (let ((p (dl-box x)) (fast (dl-box x)) (xs (node "args")))
    (while (and (ci-more p) (ci-ok s))
      (push! xs (ci-pop p))
      (when (ci-more fast) (ci-next fast))
      (when (ci-more fast) (ci-next fast))
      (when (and (ci-more p) (same-node? (at p 0) (at fast 0)))
        (ci-type-error s "expected finite proper list") (progn0)))
    (when (and (ci-ok s) (not (ci-null (at p 0))))
      (ci-wrong s "expected finite proper list" (at p 0) "list") (progn0)) xs))
(defun ci-eql ((a node) (b node)) bool
  (or (same-node? a b)
    (and (= (tag a) (tag b))
      (or (ci-null a) (= (tag a) "t")
          (and (or (dl-numeric? a) (= (tag a) "char"))
               (cond ((or (cn-special? a) (cn-special? b))
                      (and (cn-special? a) (cn-special? b) (= (cn-float-bits a) (cn-float-bits b))))
                     ((= (tag a) "complex") (and (ci-eql (at a 0) (at b 0)) (ci-eql (at a 1) (at b 1))))
                     (else (and (= (cn-minus-zero a) (cn-minus-zero b)) (dl-equal a b)))))))))
(defun ci-equal-leaf? ((s node) (a node) (b node)) bool
  (or (and (or (cf-string-object? a) (and (ca-vector-view? a) (= (cq-element a) "nil")))
           (or (cf-string-object? b) (and (ca-vector-view? b) (= (cq-element b) "nil")))
           (let ((x (cf-text-view s a)) (y (cf-text-view s b)))
             (and (= (tag x) "text") (= (tag y) "text") (= (get x 0) (get y 0)))))
      (and (sh-bit-vector? a) (sh-bit-vector? b)
           (dl-vector-equal (if (ca-vector-view? a) (ca-view-sequence s a) (if (= (tag a) "bits") a (sh-active a)))
                            (if (ca-vector-view? b) (ca-view-sequence s b) (if (= (tag b) "bits") b (sh-active b)))))
      (and (= (tag a) (tag b))
        (cond ((or (= (tag a) "text") (= (tag a) "path")) (= (get a 0) (get b 0)))
              ((= (tag a) "array") (and (dl-vector-equal (at a 0) (at b 0)) (dl-vector-equal (ca-array-values s a) (ca-array-values s b))))
              ((= (tag a) "bits") (dl-vector-equal a b)) (else false)))))
; Compare finite cons trees without a host recursion or length cap.
; The budget bounds traversal of distinct cyclic graphs, for which EQUAL
; has no required result. Shared identity can terminate a branch immediately.
(defun ci-equal ((s node) (a node) (b node)) bool
  (let ((pending (dl-box (dl-pair (two "equal-task" a b) (ci-nil))))
        (ok (node "yes")))
    (while (and (ci-more pending) (= (tag ok) "yes") (ci-ok s))
      (let* ((task (ci-pop pending)) (x (at task 0)) (y (at task 1)))
        (unless (ci-eql x y)
          (cond ((and (ci-pair x) (ci-pair y))
                 (when (ci-budget s)
                   (dl-store pending (dl-pair (two "equal-task" (ci-cdr x) (ci-cdr y)) (at pending 0)))
                   (dl-store pending (dl-pair (two "equal-task" (ci-car x) (ci-car y)) (at pending 0)))))
                ((not (ci-equal-leaf? s x y)) (set-tag! ok "no")) (else (progn0))))))
    (and (ci-ok s) (= (tag ok) "yes"))))
; EQUALP compares active vector elements (including fill pointers), or
; full row-major arrays of the same dimensions. Element types may differ.
(defun ci-equalp-items ((s node) (v node)) node
  (if (cf-type s v (node "vector")) (cf-sequence s v) (ca-array-values s v)))
(defun ci-equalp-push-array ((s node) (pending node) (x node) (y node)) bool
  (let ((vx (cf-type s x (node "vector"))) (vy (cf-type s y (node "vector"))))
    (if (or (/= vx vy) (and (not vx) (not (sa-equal-shape (cq-shape x) (cq-shape y))))) false
      (let ((a (ci-equalp-items s x)) (b (ci-equalp-items s y)))
        (if (or (not (ci-ok s)) (/= (size a) (size b))) false
          (progn
            (fold (i 0 (size a)) (ok true)
              (if (and ok (ci-budget s))
                (progn (dl-store pending (dl-pair (two "equal-task" (at a i) (at b i)) (at pending 0))) true)
                false))))))))
; Structure nodes store their definition key first, followed by slot values.
(defun ci-equalp-push-structure ((s node) (pending node) (x node) (y node)) bool
  (and (= (get x 0) (get y 0)) (= (size x) (size y))
       (fold (i 1 (size x)) (ok true)
         (if (and ok (ci-budget s))
           (progn (dl-store pending (dl-pair (two "equal-task" (sd-value x i) (sd-value y i)) (at pending 0))) true)
           false))))
(defun ci-equalp-push-hash ((s node) (pending node) (x node) (y node)) bool
  (if (or (/= (cf-hash-test-name x) (cf-hash-test-name y)) (/= (pos (at x 1)) (pos (at y 1)))) false
    (fold (i 0 (size (at x 0))) (ok true)
      (let ((bucket (at (at x 0) i)))
        (fold (j 0 (size bucket)) (valid ok)
          (let ((entry (at bucket j)))
            (cond ((not valid) false)
                  ((not (found (at entry 0))) true)
                  ((not (ci-budget s)) false)
                  (else (let ((v (cf-hash-value s y (at entry 1))))
                          (if (not (found v)) false
                            (progn (dl-store pending (dl-pair (two "equal-task" (at entry 0) v) (at pending 0))) true)))))))))))
(defun ci-equalp-leaf? ((s node) (x node) (y node)) bool
  (cond ((and (dl-numeric? x) (dl-numeric? y)) (cn-number-equal x y))
        ((and (= (tag x) "char") (= (tag y) "char"))
         (sp-two-char-equal s (pos (dl-char-code x)) (pos (dl-char-code y))))
        ((and (= (tag x) "path") (= (tag y) "path")) (ci-equal-leaf? s x y))
        (else false)))
(defun ci-equalp ((s node) (a node) (b node)) bool
  (let ((pending (dl-box (dl-pair (two "equal-task" a b) (ci-nil)))) (ok (node "yes")))
    (while (and (ci-more pending) (= (tag ok) "yes") (ci-ok s))
      (let* ((task (ci-pop pending)) (x (at task 0)) (y (at task 1)))
        (unless (ci-eql x y)
          (cond ((and (ci-pair x) (ci-pair y))
                 (when (ci-budget s)
                   (dl-store pending (dl-pair (two "equal-task" (ci-cdr x) (ci-cdr y)) (at pending 0)))
                   (dl-store pending (dl-pair (two "equal-task" (ci-car x) (ci-car y)) (at pending 0)))))
                ((and (cf-array? x) (cf-array? y))
                 (unless (ci-equalp-push-array s pending x y) (set-tag! ok "no")))
                ((and (= (tag x) "struct") (= (tag y) "struct"))
                 (unless (ci-equalp-push-structure s pending x y) (set-tag! ok "no")))
                ((and (= (tag x) "hash") (= (tag y) "hash"))
                 (unless (ci-equalp-push-hash s pending x y) (set-tag! ok "no")))
                ((not (ci-equalp-leaf? s x y)) (set-tag! ok "no"))
                (else (progn0))))))
    (and (ci-ok s) (= (tag ok) "yes"))))
(defun ci-show ((v node) (escape bool) (depth i64)) str
  (cond ((> depth 16) "#")
        ((= (tag v) "sym") (cat (if (and escape (ci-keyword? v)) ":" "") (cs-spelling v)))
        ((= (tag v) "condition") (cat4 "#<" (get v 0) " " (cat (get v 1) ">")))
        ((= (tag v) "text") (if escape (ci-quote-text (get v 0)) (get v 0)))
        ((= (tag v) "path") (if escape (cat "#P" (dl-quoted (get v 0))) (get v 0)))
        ((or (dl-float? v) (= (tag v) "complex")) (cn-show v))
        ((ci-pair v)
         (let ((parts (node "")) (cur (dl-box v)))
           (while (and (ci-more cur) (< (size parts) 100))
             (push! parts (node (ci-show (ci-pop cur) escape (+ depth 1)))))
           (unless (ci-null (at cur 0))
             (put parts (if (ci-more cur) "..." (cat ". " (ci-show (at cur 0) escape (+ depth 1))))))
           (cat3 "(" (join parts " ") ")")))
        ((= (tag v) "fill-vector") (ci-show (sh-active v) escape depth))
        ((= (tag v) "vector")
         (let ((parts (node "")))
           (fold (i 0 (dt-min (size v) 100)) (n 0) (put parts (ci-show (at v i) escape (+ depth 1))) 0)
           (cat3 "#(" (join parts " ") ")")))
        (else (dl-show v true escape))))
; Standard printer needs the active package; diagnostics remain state-free.
(defun ci-print-token ((raw str)) str
  (let ((plain (and (> (bytes raw) 0) (= raw (dialect-upper raw))
                    (not (dialect-digits? raw)) (/= raw ".")
                    (fold (i 0 (bytes raw)) (ok true)
                      (let ((c (peek raw i)))
                        (and ok (not (or (<= c 32) (= c 127) (= c 58) (= c 124) (= c 92)
                                         (= c 34) (= c 39) (= c 40) (= c 41) (= c 44)
                                         (= c 59) (= c 96) (= c 35)))))))))
    (if plain raw
      (cat3 "|" (fold (i 0 (bytes raw)) (out "")
        (let ((c (peek raw i)) (ch (slice raw i (+ i 1))))
          (cat out (if (or (= c 124) (= c 92)) (cat (slice (cat "|" "\\") 1 2) ch) ch)))) "|"))))
 ; The escaped spelling must not be case-folded; only ordinary
; unescaped uppercase reader tokens may take PRINT-CASE presentation.
 ; SBCL PRINT.LISP SYMBOL-QUOTEP finite-state scan and ASCII
; CHARACTER-ATTRIBUTES. The existing token printer separately checks
; case and escapes; this scan supplies its potential-number decision.
(defun ci-quote-letter? ((c i64)) bool (or (and (>= c 65) (<= c 90)) (and (>= c 97) (<= c 122))))
(defun ci-quote-sign? ((c i64)) bool (or (= c 43) (= c 45)))
(defun ci-quote-extension? ((c i64)) bool (or (= c 94) (= c 95)))
(defun ci-quote-other? ((c i64)) bool
  (or (= c 33) (= c 64) (= c 36) (= c 37) (= c 38) (= c 42) (= c 61) (= c 126)
      (= c 91) (= c 93) (= c 123) (= c 125) (= c 63) (= c 60) (= c 62)))
(defun ci-quote-state ((state str) (c i64) (base i64)) str
  (let ((letter (ci-quote-letter? c)) (digit (and (< c 128) (sh-int-digit? c base)))
        (number (and (>= c 48) (<= c 57)))
        (other (ci-quote-other? c)) (sign (ci-quote-sign? c))
        (extension (ci-quote-extension? c)) (dot (= c 46)) (slash (= c 47)))
    (cond
      ((= state "start")
       (cond (digit (if letter "last-alpha" "digit"))
             ((or letter number other slash) "other")
             (dot "dot-found") ((or sign extension) "start-stuff") (else "quote")))
      ((= state "dot-found")
       (cond (letter "start-dot-marker") (digit "dot-digit")
             ((or number other) "other") ((or sign extension slash) "start-dot-stuff")
             (dot "dot-found") (else "quote")))
      ((= state "start-stuff")
       (cond (digit (if letter "last-alpha" "digit"))
             ((or number other) "other") (letter "start-marker")
             (dot "start-dot-stuff") ((or sign extension slash) "start-stuff") (else "quote")))
      ((= state "start-marker") (if letter "other" (ci-quote-state "start-stuff" c base)))
      ((= state "start-dot-stuff")
       (cond (letter "start-dot-stuff") (digit "dot-digit")
             ((or sign extension dot slash) "start-dot-stuff") ((or number other) "other") (else "quote")))
      ((= state "start-dot-marker") (if letter "other" (ci-quote-state "start-dot-stuff" c base)))
      ((= state "dot-digit")
       (cond (letter "dot-marker") (digit "dot-digit") ((or number other) "other")
             ((or sign extension dot slash) "dot-digit") (else "quote")))
      ((= state "dot-marker") (if letter "other" (ci-quote-state "dot-digit" c base)))
      ((= state "last-alpha")
       (cond ((or digit sign slash) "alpha-digit")
             ((or letter number other dot) "other") (else "quote")))
      ((= state "alpha-digit")
       (cond ((or digit sign slash) (if letter "last-alpha" "alpha-digit"))
             (letter "alpha-marker") ((or number other dot) "other") (else "quote")))
      ((= state "alpha-marker") (if letter "other" (ci-quote-state "alpha-digit" c base)))
      ((= state "digit")
       (cond (digit (if letter "alpha-digit" "digit"))
             ((or number other) "other") (letter "marker")
             ((or extension slash sign) "digit") (dot "dot-digit") (else "quote")))
      ((= state "marker") (if letter "other" (ci-quote-state "digit" c base)))
      (else state))))
(defun ci-radix-token? ((s node) (raw str)) bool
  (let ((base (ci-var s "*print-base*")) (n (bytes raw)))
    (if (or (= n 0) (not (integer? (tag base))) (< (dl-cmp base (iv-num 2)) 0)
            (> (dl-cmp base (iv-num 36)) 0)) false
      (let ((state (fold (i 0 n) (mode "start") (ci-quote-state mode (peek raw i) (pos base)))))
        (or (= state "quote")
            (and (not (ci-has " other start-stuff start-marker start-dot-stuff start-dot-marker " state))
                 (not (ci-quote-sign? (peek raw (- n 1))))))))))
 ; SBCL OUTPUT-SYMBOL-CASE-DISPATCH handles the mixed-case and
; Unicode presentation rules. Escaped tokens retain their spelling.
(defun ci-print-case-token ((s node) (raw str) (escape bool)) str
  (let* ((plain (if escape (ci-print-token raw) raw))
         (token (if (and escape (= plain raw) (ci-radix-token? s raw)) (cat3 "|" raw "|") plain))
         (table (ci-var s "*readtable*")) (reader (at table 0))
         (mode (ci-var s "*print-case*")) (key (ci-kw reader)))
    (cond ((and escape (= plain raw) (= key "downcase") (/= (lower raw) raw))
           (cat3 "|" raw "|"))
          ((or (/= token raw) (= key "preserve") (= (ci-kw mode) key)) token)
          (else
           (let ((fn (ci-get (at s 1) "lispect-xc-print::output-symbol-case-dispatch")))
             (if (and (ci-ok s) (found fn))
               (let ((stream (one "output-stream" (node ""))))
                 (ce-call s (missing) fn (add (add (add (two "args" mode reader) (dl-text raw)) stream) table))
                 (join (at stream 0) ""))
               (if (= (ci-kw mode) "downcase") (lower raw) raw)))))))
(defun ci-print-symbol ((s node) (v node) (escape bool)) str
  (let ((raw (cs-spelling v)) (home (ci-package s (get v 2))) (current (ci-var s "*package*")))
    (cond ((not escape) (ci-print-case-token s raw false))
          ((ci-keyword? v) (cat ":" (ci-print-case-token s raw true)))
          ((and (found home) (found current) (ci-eql v (cs-intern current raw false))) (ci-print-case-token s raw true))
          ((not (found home)) (cat (if (or (dl-truth (ci-var s "*print-gensym*"))
                                            (dl-truth (ci-var s "*print-readably*"))) "#:" "")
                                   (ci-print-case-token s raw true)))
          (else (cat3 (ci-print-case-token s (dialect-upper (get home 0)) true)
                     (if (ci-eql v (cs-external home raw)) ":" "::") (ci-print-case-token s raw true))))))
; SBCL print.lisp: abbreviation uses dynamically bound PRINT-LENGTH and
; PRINT-LEVEL, unless PRINT-READABLY is true. Diagnostic limits in CI-SHOW
; are deliberately independent of serializable output.
(defun ci-print-bound ((s node) (key str)) i64
  (let ((readably (ci-var s "*print-readably*")) (x (ci-var s key)))
    (if (or (and (found readably) (dl-truth readably)) (not (found x)) (ci-null x)) -1
      (if (and (dl-number? x) (>= (dl-cmp x (iv-num 0)) 0))
        (if (> (dl-cmp x (iv-num 1000000)) 0) -1 (pos x))
        (progn (ci-type-error s "printer bound") -1)))))
(defun ci-print-aggregate? ((v node)) bool
  (or (ci-pair v) (ci-has " vector array fill-vector " (tag v))))
(defun ci-print-list-cycle? ((v node)) bool
  (let ((slow (dl-box v)) (fast (dl-box v)) (hit (node "no")))
    (while (and (= (tag hit) "no") (ci-more fast) (ci-pair (ci-cdr (at fast 0))))
      (set-at! slow 0 (ci-cdr (at slow 0)))
      (set-at! fast 0 (ci-cdr (ci-cdr (at fast 0))))
      (when (same-node? (at slow 0) (at fast 0)) (set-tag! hit "yes")))
    (= (tag hit) "yes")))
; Port from SBCL src/code/print.lisp CHECK-FOR-CIRCULARITY.
; Result contains replacement entry, counter, marker and secondary initiate value.
; A missing entry is "", assigned labels are positive decimal strings.
(defun pc-result ((entry str) (counter i64) (marker str) (init str)) node
  (let ((r (node entry)))
    (push! r (node (decimal counter))) (push! r (node marker)) (push! r (node init)) r))
(defun pc-transition ((enabled bool) (table bool) (second bool) (entry str)
                      (counter i64) (assign bool) (mode str)) node
  (cond ((not enabled) (pc-result entry counter "NIL" "NIL"))
        ((not table) (pc-result entry counter "NIL" ":INITIATE"))
        ((not second)
         (cond ((= entry "") (pc-result mode counter "NIL" "NIL"))
               ((= entry "logical") (pc-result "logical-circular" counter "T" "NIL"))
               ((= entry "ordinary")
                (if (= mode "logical") (pc-result "logical" counter "NIL" "NIL")
                  (pc-result "0" counter "T" "NIL")))
               ((or (= entry "0") (= entry "logical-circular")) (pc-result entry counter "T" "NIL"))
               (else (pc-result entry counter "INVALID" "NIL"))))
        ((or (= entry "") (= entry "ordinary") (= entry "logical"))
         (pc-result entry counter "NIL" "NIL"))
        ((= entry "logical-circular")
         (cond ((/= mode "logical") (pc-result entry counter "NIL" "NIL"))
               (assign (pc-result (decimal (+ counter 1)) (+ counter 1) (decimal (+ counter 1)) "NIL"))
               (else (pc-result entry counter "T" "NIL"))))
        ((= entry "0")
         (if assign (pc-result (decimal (+ counter 1)) (+ counter 1) (decimal (+ counter 1)) "NIL")
           (pc-result entry counter "T" "NIL")))
        ((and (integer? entry) (> (integer entry) 0))
         (pc-result entry counter (decimal (- 0 (integer entry))) "NIL"))
        (else (pc-result entry counter "INVALID" "NIL"))))

; Runtime context uses EQ table identity and two passes, as OUTPUT-OBJECT.
(defun ci-circle-on? ((s node)) bool
  (let ((flag (ci-var s "*print-circle*"))) (and (found flag) (dl-truth flag))))
(defun ci-circle-context ((s node)) node (ci-var s "%printer-circle-state"))
(defun ci-circle-new ((s node)) node
  (two "discover" (cf-hash-create s (node "args") "eq") (iv-num 0)))
(defun ci-circle-eligible? ((v node)) bool
  (not (or (ci-null v) (= (tag v) "t") (dl-numeric? v) (= (tag v) "char")
           (and (= (tag v) "sym") (/= (get v 2) "")))))
(defun ci-circle-compound? ((v node)) bool
  (or (ci-print-aggregate? v) (= (tag v) "struct")))
(defun ci-circle-check ((s node) (v node) (assign bool) (mode str)) str
  (let ((state (ci-circle-context s)))
    (if (or (not (ci-circle-on? s)) (not (found state)) (not (ci-circle-eligible? v))) "NIL"
      (let* ((table (at state 0)) (old (cf-hash-value s table v))
             (entry (if (found old) (tag old) ""))
             (next (pc-transition true true (= (tag state) "emit") entry
                          (pos (at state 1)) assign mode)))
        (when (/= entry (tag next)) (cf-hash-set s table v (node (tag next))) (progn0))
        (move (at state 1) (integer (tag (at next 0))))
        (tag (at next 1))))))
(defun ci-circle-label ((marker str)) str
  (if (integer? marker)
      (let ((value (integer marker)))
        (cat3 "#" (decimal (if (< value 0) (- 0 value) value)) (if (< value 0) "#" "=")))
      ""))
(defun ci-print-list ((s node) (v node) (escape bool) (depth i64)) str
  (ci-print-list-mode s v escape depth "ordinary"))
 ; SBCL's deferred logical marker is normally consumed by pretty dispatch.
; An ordinary, unbounded traversal of that unresolved marker is not safe.
(defun ci-circle-deferred-ordinary? ((s node) (obj node)) bool
  (let ((state (ci-circle-context s)))
    (and (ci-circle-on? s) (found state) (= (tag state) "emit")
         (not (dl-truth (ci-var s "*print-pretty*")))
         (= (tag (cf-hash-value s (at state 0) obj)) "logical-circular"))))
(defun ci-print-list-mode ((s node) (v node) (escape bool) (depth i64) (mode str)) str
  (let ((bound (ci-print-bound s "*print-length*")) (parts (node "")) (cur (dl-box v)))
    (when (and (< bound 0) (not (and (ci-circle-on? s) (found (ci-circle-context s)))) (ci-print-list-cycle? v))
      (ci-error s "print-not-readable" "circular list without print-length") (progn0))
    (while (and (ci-ok s) (ci-more cur) (< (size parts) (if (< bound 0) 1000000 bound))
                (or (not (found (ci-circle-context s))) (ci-budget s)))
      (when (and (< bound 0) (= mode "ordinary") (ci-circle-deferred-ordinary? s (at cur 0)))
        (ci-unsupported s "unbounded ordinary print of deferred logical circle") (progn0))
      (when (ci-ok s) (push! parts (node (ci-print-value s (ci-pop cur) escape (+ depth 1)))))
      ; PRINT.LISP cons PRINT-OBJECT checks the cdr before advancing.
      (when (and (ci-ok s) (not (ci-null (at cur 0)))
                 (or (not (ci-more cur))
                     (and (or (/= mode "logical") (< bound 0) (< (size parts) bound))
                          (/= (ci-circle-check s (at cur 0) false mode) "NIL"))))
        (put parts (cat ". " (ci-print-value s (at cur 0) escape (+ depth 1))))
        (set-at! cur 0 (ci-nil))))
    (when (and (ci-ok s) (not (ci-null (at cur 0))))
      (cond ((not (ci-more cur)) (put parts (cat ". " (ci-print-value s (at cur 0) escape (+ depth 1)))))
            ((>= bound 0) (put parts "..."))
            (else (ci-error s "print-not-readable" "printer list resource limit") (progn0))))
    (cat3 "(" (join parts " ") ")")))
; SBCL src/code/print.lisp PRINT-OBJECT (VECTOR). Read numeric
; elements in place. Reconstructing the same specialized array here
; would re-enter the printer without advancing the element index.
(defun ci-print-vector ((s node) (v node) (escape bool) (depth i64)) str
  (let* ((view (ca-vector-view? v)) (readable (and view (dl-truth (ci-var s "*print-readably*"))))
         (length0 (cond (readable (pos (at (at v 0) 0))) (view (pos (ca-view-length v))) (else (size v))))
         (bound (ci-print-bound s "*print-length*")) (parts (node ""))
         (n (dt-min length0 (if (< bound 0) 1000000 bound))))
    (when (and (< bound 0) (< n length0))
      (ci-error s "print-not-readable" "printer vector resource limit") (progn0))
    (when readable
      (put parts (ci-print-value s (ci-one (at (at v 0) 0)) true (+ depth 1)))
      (put parts (ci-print-value s (ca-element-form s (cq-element v)) true (+ depth 1))))
    (fold (i 0 n) (unused 0)
      (when (ci-ok s)
        (let ((item (if view (ca-linear-read s v (iv-num i)) (at v i))))
          (put parts (ci-print-value s item escape (+ depth 1))))) 0)
    (when (and (ci-ok s) (< n length0)) (put parts "..."))
    (cat3 (if readable "#A(" "#(") (join parts " ") ")")))
; SBCL src/code/print.lisp SUB-OUTPUT-ARRAY-GUTS. A truncated axis
; still advances the row-major index by the full size of each subarray.
(defun ci-print-axis ((s node) (v node) (escape bool) (depth i64)
                      (axis i64) (start i64) (length i64) (level i64)) str
  (let ((shape (at v 0)))
    (cond ((= axis (size shape))
           (ci-print-value s (ca-linear-read s v (iv-num start)) escape depth))
          ((and (>= level 0) (>= depth level)) "#")
          (else
            (let* ((parts (node "parts")) (n (pos (at shape axis)))
                   (stop (if (< length 0) n (dt-min length n)))
                   (stride (fold (j (+ axis 1) (size shape)) (k 1) (* k (pos (at shape j))))))
              (fold (i 0 stop) (unused 0)
                (when (ci-ok s)
                  (put parts (ci-print-axis s v escape (+ depth 1) (+ axis 1)
                               (+ start (* i stride)) length level))) 0)
              (when (< stop n) (put parts "..."))
              (cat3 "(" (join parts " ") ")"))))))
(defun ci-print-array ((s node) (v node) (escape bool) (depth i64)) str
  (let* ((shape (at v 0)) (rank (size shape)) (readable (dl-truth (ci-var s "*print-readably*")))
         (extended (and readable (or (/= (cq-element v) "t")
                          (fold (i 1 rank) (lost false)
                            (or lost (and (= (get shape (- i 1)) "0") (/= (get shape i) "0")))))))
         (body (ci-print-axis s v escape depth 0 0 (ci-print-bound s "*print-length*")
                              (ci-print-bound s "*print-level*"))))
    (if extended
      (let ((dims (if (= rank 0) "()" (ci-print-value s (dl-suffix shape 0) true (+ depth 1))))
            (element (ci-print-value s (ca-element-form s (cq-element v)) true (+ depth 1))))
        (cat4 "#A(" dims " " (cat4 element " . " body ")")))
      (cat4 "#" (decimal rank) "A" body))))
; Render an instance through its installed PRINT-OBJECT primary method.
; The caller's printer owns the output buffer and dynamically bound escape flag.
(defun ci-print-structure ((s node) (v node) (escape bool) (depth i64)) str
  (let* ((g (ci-get (at s 1) "print-object"))
         (stream (one "output-stream" (node "")))
         (args (two "args" v stream))
         (m (if (= (tag g) "generic") (cg-select s g args) (missing))))
    (if (not (found m))
      (if (= (tag v) "struct") (sd-print-default s v escape depth)
        (cat3 "#<" (ci-show (cf-type-of s v) false 0) ">"))
      (let ((saved (at s 4)))
        (set-at! s 4 (ci-env saved "*print-escape*" (dl-bool escape)))
        (ce-call s (missing) g args)
        (set-at! s 4 saved)
        (join (at stream 0) "")))))
 ; SBCL PRINT.LISP DESCEND-INTO has a separate dynamically scoped current
; printer level; the public *PRINT-LEVEL* binding is never decremented.
(defun ci-pretty-depth ((s node)) i64
  (let ((depth (ci-var s "%pretty-depth"))) (if (found depth) (pos depth) 0)))
 ; Ordinary OUTPUT-OBJECT may dispatch conses through a logical block.
; The default list representation here retains the existing string printer,
; with the source's separate logical-block marker mode.
(defun ci-circle-pretty-cons ((s node) (v node) (escape bool) (depth i64)) str
  (let ((marker (ci-circle-check s v true "logical")) (level (ci-print-bound s "*print-level*")))
    (cond ((= marker "T") "")
          ((and (integer? marker) (< (integer marker) 0)) (ci-circle-label marker))
          (else (cat (ci-circle-label marker)
            (if (and (>= level 0) (>= (+ depth (ci-pretty-depth s)) level)) "#"
              (ci-print-list-mode s v escape depth "logical")))))))
(defun ci-circle-print ((s node) (v node) (escape bool) (depth i64)) str
  (let ((marker (ci-circle-check s v true "ordinary")))
    (cond ((= marker "T") "")
          ((and (integer? marker) (< (integer marker) 0)) (ci-circle-label marker))
          (else (cat (ci-circle-label marker)
            (if (and (ci-pair v) (dl-truth (ci-var s "*print-pretty*")))
                (ci-circle-pretty-cons s v escape depth)
                (ci-print-plain s v escape depth)))))))
(defun ci-circle-root ((s node) (v node) (escape bool) (depth i64)) str
  (let* ((saved (at s 4)) (state (ci-circle-new s)))
    (set-at! s 4 (ci-env saved "%printer-circle-state" state))
    (ci-circle-print s v escape depth)
    (set-tag! state "emit")
    (move (at state 1) 0)
    (let ((output (if (ci-ok s) (ci-circle-print s v escape depth) "")))
      (set-at! s 4 saved) output)))
(defun ci-print-value ((s node) (v node) (escape bool) (depth i64)) str
  (cond ((or (not (ci-circle-on? s)) (not (ci-circle-eligible? v)))
         (ci-print-plain s v escape depth))
        ((found (ci-circle-context s)) (ci-circle-print s v escape depth))
        ((ci-circle-compound? v) (ci-circle-root s v escape depth))
        (else (ci-print-plain s v escape depth))))
 ; SBCL PRINT.LISP OUTPUT-INTEGER / %OUTPUT-RADIX and ratio printing.
(defun ci-radix-prefix ((base i64)) str
  (cond ((= base 2) "#b") ((= base 8) "#o") ((= base 16) "#x") (else (cat3 "#" (decimal base) "r"))))
(defun ci-base-integer ((v node) (base i64)) str
  (if (= base 10) (tag v)
    (cat (if (dl-neg? (tag v)) "-" "") (ct-base-digits v base false "" 1))))
(defun ci-print-rational ((s node) (v node)) str
  (let ((base (ci-var s "*print-base*")) (radix (dl-truth (ci-var s "*print-radix*"))))
    (if (not (and (integer? (tag base)) (>= (dl-cmp base (iv-num 2)) 0)
                  (<= (dl-cmp base (iv-num 36)) 0)))
      (progn (ci-type-error s "print-base") "")
      (let ((b (pos base)))
        (if (= (tag v) "ratio")
          (cat4 (if radix (ci-radix-prefix b) "") (ci-base-integer (dl-num v) b) "/" (ci-base-integer (dl-den v) b))
          (cat3 (if (and radix (/= b 10)) (ci-radix-prefix b) "") (ci-base-integer v b)
                (if (and radix (= b 10)) "." "")))))))
(defun ci-print-array-allowed? ((s node)) bool
  (or (dl-truth (ci-var s "*print-array*")) (dl-truth (ci-var s "*print-readably*"))))
(defun ci-print-plain ((s node) (v node) (escape bool) (depth i64)) str
  (let ((level (ci-print-bound s "*print-level*")))
    (cond ((> depth 256) (ci-error s "print-not-readable" "printer depth resource limit") "#")
          ((and (>= level 0) (>= (+ depth (ci-pretty-depth s)) level) (or (= (tag v) "struct") (ci-print-aggregate? v))) "#")
          ((ci-has " nil t " (tag v))
           (ci-print-case-token s (dialect-upper (tag v)) (or escape (dl-truth (ci-var s "*print-readably*")))))
          ((= (tag v) "sym") (ci-print-symbol s v (or escape (dl-truth (ci-var s "*print-readably*")))))
          ((and (not escape) (not (dl-truth (ci-var s "*print-readably*"))) (= (tag v) "restart") (>= (size v) 5))
           (cs-restart-report s v))
          ((and (= (tag v) "char") (or escape (dl-truth (ci-var s "*print-readably*"))))
           (cat "#\\" (if (= (get v 0) " ") " " (ct-character s v true false))))
          ((= (tag v) "path") (cp-print-path s v escape))
          ((dl-rational? v) (ci-print-rational s v))
          ((and (dl-float? v) (not (cn-special? v))) (ct-print-finite s v))
          ((= (tag v) "complex") (cat4 "#C(" (ci-print-value s (at v 0) escape (+ depth 1))
                                        " " (cat (ci-print-value s (at v 1) escape (+ depth 1)) ")")))
          ((and (cf-array? v) (not (cf-string-object? v))
                (not (ci-print-array-allowed? s)))
           (cat3 "#<" (dialect-upper (cf-builtin-type-name v)) ">"))
          ((ci-pair v) (ci-print-list s v escape depth))
          ((and (= (tag v) "array") (= (cq-element v) "nil"))
           (cond ((and (ca-vector-view? v) (= (pos (ca-view-length v)) 0)
                       (not (dl-truth (ci-var s "*print-readably*"))))
                  (if escape "\"\"" ""))
                 ((not (dl-truth (ci-var s "*print-readably*"))) "#<NIL-ARRAY>")
                 ((= (ca-total v) 0) (ci-print-array s v true depth))
                 (else (ci-error s "print-not-readable" "array has no readable elements") "")))
          ((and (ca-vector-view? v) (sa-numeric-kind? (cq-element v))) (ci-print-vector s v escape depth))
          ((ca-vector-view? v) (ci-print-value s (ca-convert s (cq-element v) (ca-view-sequence s v)) escape depth))
          ((= (tag v) "array") (ci-print-array s v escape depth))
          ((= (tag v) "fill-vector") (ci-print-value s (sh-active v) escape depth))
          ((= (tag v) "vector") (ci-print-vector s v escape depth))
          ((mt-ready? v) (mt-print s v))
          ((ci-has " struct object " (tag v)) (ci-print-structure s v escape depth))
          (else (ci-show v escape 0)))))
(defun ci-arg ((a node) (i i64)) node (if (< i (size a)) (at a i) (ci-nil)))
(defun ci-opt ((args node) (i i64) (name str) (default node)) node
  ; A repeated keyword uses its leftmost value.
  (let ((n (/ (dt-max 0 (- (size args) i)) 2)))
    (fold (j 0 n) (v default)
      (let ((k (+ i (* 2 (- (- n 1) j))))) (if (= (ci-kw (at args k)) name) (at args (+ k 1)) v)))))
(defun ci-native-depth ((s node)) node (at s 37))
; Native callbacks consume more host frames. Count each twice against the
; mixed evaluator budget, in addition to the dedicated native-depth limit.
(defun ci-eval-depth-allowed? ((s node)) bool
  (< (+ (pos (at s 11)) (pos (ci-native-depth s))) 256))
 ; SBCL src/code/stream.lisp WITH-STANDARD-IO-SYNTAX.
; Fresh standard tables isolate mutations from the caller and later reads.
(defun ci-standard-io-bindings ((s node) (saved node)) node
  (let* ((base (ci-env saved "*package*" (ci-package s "cl-user")))
         (reader (ci-env (ci-env (ci-env base "*read-base*" (iv-num 10))
                   "*read-default-float-format*" (ci-cl-symbol s "single-float"))
                   "*readtable*" (sh-readtable (ci-nil) (ci-keyword s "upcase"))))
         (printer (ci-env (ci-env (ci-env reader "*print-base*" (iv-num 10))
                    "*print-case*" (ci-keyword s "upcase")) "*print-pprint-dispatch*" (pp-dispatch-table)))
         (enabled (read-all "*print-array* *print-escape* *print-gensym* *print-readably* *read-eval*"))
         (disabled (read-all "*print-circle* *print-length* *print-level* *print-lines* *print-miser-width* *print-pretty* *print-radix* *print-right-margin* *read-suppress*"))
         (scope (fold (i 0 (size enabled)) (env printer) (ci-env env (get enabled i) (ci-yes)))))
    (fold (i 0 (size disabled)) (env scope) (ci-env env (get disabled i) (ci-nil)))))
(defun ci-image () node
  (let* ((s (node "image")) (globals (ci-table 2047)))
    (push! s globals) (push! s (ci-table 4095)) (push! s (ci-table 1023)) (push! s (ci-table 63))
    (push! s (missing)) (push! s (missing)) (put s "0") (push! s (missing)) (put s "1000000")
    (push! s (ci-table 255)) (put s "0") (put s "0") (push! s (ci-table 255)) (push! s (ci-table 255))
    (push! s (mt-seed 5489)) (put s "0") (put s "0") (put s "0") (push! s (ci-table 255))
    (push! s (ca-alphabet)) (push! s (ci-table 255)) (push! s (ci-table 255)) (push! s (ci-nil)) (push! s (missing))
    (push! s (ci-table 255)) (push! s (ci-nil))
    (push! s (cs-char-names)) (push! s (ci-nil)) (push! s (missing))
    ; SBCL Unicode character ranges, including decimal digits and case mappings.
    (push! s (sp-unicode)) (push! s (node "load-time-values")) (push! s (ci-table 255)) (push! s (ci-nil))
    ; Direct-mapped cache of the most recently used Unicode ranges.
    (push! s (ci-table 255))
    (put s "100000000")
    ; Active dynamically scoped restarts, most recent first.
    (push! s (ci-nil))
    (push! s (iv-num 0))
    ; Native callback count; slot 11 remains total evaluator nesting.
    (push! s (iv-num 0))
    ; 38 active operand sites, 39 shared code shapes, 40 cache count (source host also tracks retained bytes),
    ; 41 nested compilation depth.
    (push! s (missing)) (push! s (ci-table 511)) (push! s (iv-num 0)) (push! s (iv-num 0))
    (push! s (missing)) ; 42 resumed arguments of an interrupted combination
    ; 43 optional budget for a single dynamic EVAL, 44 native components,
    ; 45 separately compiled lexical operands.
    (push! s (iv-num 0)) (push! s (iv-num 0)) (push! s (iv-num 0))
    (push! s (iv-num (cn-default-modes))) ; 46 ARM64 floating-point modes
    (push! s (mt-copy (at s 14))) ; 47 private HASH-LAYOUT-NAME random state
    (push! s (ci-table 31)) ; 48 function name syntax checkers
    (put s "") ; 49 optional trusted build directory
    (push! s (missing)) ; 50 active compilation unit
    (put s "") ; 51 optional retry point before a disk source read
    (push! s (sx-native-signature)) ; 52 immutable ARM64 entry metadata
    (push! s (missing)) ; 53 rolling LOAD checkpoint, independent of stream reads
    (push! s (iv-num 0)) ; 54 code emission requests on cache misses
    (push! s (missing)) ; 55 active named trace hooks
    (let ((cl (ci-new-pkg s "common-lisp")) (user (ci-new-pkg s "common-lisp-user")))
      (ci-new-pkg s "keyword") (ci-put (at s 3) "cl" cl) (ci-put (at s 3) "cl-user" user)
      (push! (at user 2) cl)
      (each (read-all (cat (ci-builtins) "")) (lambda ((n node)) unit (ci-intern cl (tag n)) (progn0)))
      (sv-bind-specials s cl)
      (ci-global s "*package*" user)
      (ci-global s "*read-base*" (iv-num 10))
      (ci-global s "*read-eval*" (ci-yes))
      (ci-global s "*print-escape*" (ci-yes))
      (ci-global s "*print-base*" (iv-num 10))
      (ci-global s "*print-case*" (ci-keyword s "upcase"))
      (ci-global s "*print-array*" (ci-yes))
      (ci-global s "*print-gensym*" (ci-yes))
      (ci-global s "*print-pprint-dispatch*" (pp-dispatch-table))
      (ci-global s "*read-default-float-format*" (ci-intern cl "single-float"))
      (ci-global s "*random-state*" (at s 14))
      (ci-global s "*gensym-counter*" (iv-num 0))
      (ci-global s "*features*" (ci-two (ci-keyword s "lispect") (ci-keyword s "unix")))
      (ci-global s "*readtable*" (sh-readtable (ci-nil) (ci-keyword s "upcase")))
      (let* ((input (two "stdin" (dl-text "") (iv-num 0)))
             (output (one "stdout" (ci-nil)))
             (terminal (two "two-way-stream" (two "args" input output) (ci-yes))))
        (ci-global s "*standard-input*" input)
        (ci-global s "*standard-output*" output)
        (each (read-all "*debug-io* *query-io* *terminal-io*")
          (lambda ((x node)) unit (ci-global s (tag x) terminal) (progn0))))
      (ci-global s "*error-output*" (one "stderr" (ci-nil)))
      (ci-global s "*default-pathname-defaults*" (one "path" (node "./")))
      (let ((keys (node "args")) (internal (ci-new-pkg s "sb-int")))
        (each (read-all (sp-lambda-keys)) (lambda ((name node)) unit
          (let ((symbol (ci-intern (if (= (tag name) "&more") internal cl) (tag name))))
            (when (= (tag name) "&more") (ci-put (at internal 1) ".&more" symbol) (progn0))
            (push! keys symbol))))
        (ci-global s "lambda-list-keywords" (dl-suffix keys 0)))
      (ci-global s "internal-time-units-per-second" (iv-num (sp-ticks)))
      (ci-global s "most-positive-fixnum" (node "4611686018427387903"))
      (ci-global s "most-negative-fixnum" (node "-4611686018427387904"))
      (ci-global s "array-rank-limit" (iv-num 64))
      (ci-global s "array-dimension-limit" (iv-num (ca-size-limit)))
      (ci-global s "array-total-size-limit" (iv-num (ca-size-limit)))
      (ci-global s "char-code-limit" (iv-num (ca-code-limit)))
      (each (read-all "call-arguments-limit multiple-values-limit lambda-parameters-limit")
        (lambda ((x node)) unit (ci-global s (tag x) (iv-num 1024)) (progn0)))) s))

(defun ci-quote-text ((text str)) str
  (let ((out (one "" (node "\""))))
    (let ((tail (fold (i 0 (bytes text)) (start 0)
                  (if (or (= (byte-at text i) 34) (= (byte-at text i) 92))
                    (progn (put out (slice text start i)) (put out "\\") i) start))))
      (put out (slice text tail (bytes text))) (put out "\"") (join out ""))))
(defun ci-wrong ((s node) (op str) (v node) (expected str)) node
  (ci-exit s "error" (node "type-error")
    (add (add (two "condition" (node "type-error") (node op)) v) (ci-intern (ci-package s "cl") expected))))
