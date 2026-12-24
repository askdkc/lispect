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
    (if (found b) (set-at! b 0 v) (push! xs (one key v))) v))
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
(defun ci-local ((env node) (key str)) node
  (cond ((= (size env) 0) env) ((= (tag env) key) (at env 0))
        (else (ci-local (at env 1) key))))
 ; Lexical symbol macros compete with lexical variables at the same
; scope boundary. Global and dynamic values cannot shadow a nearer macro.
(defun ci-symbol-macro-cell ((s node) (env node) (key str)) node
  (let ((cur (dl-box env)) (macro-key (cat "symbol-macro:" key)) (answer (dl-box (missing))) (done (node "")))
    (while (and (> (size (dl-load cur)) 0) (not (found done)))
      (let ((frame (dl-load cur)))
        (cond ((= (tag frame) key) (set-tag! done "yes"))
              ((= (tag frame) macro-key) (dl-store answer (at frame 0)) (set-tag! done "yes"))
              (else (dl-store cur (at frame 1)) (progn0)))))
    (if (or (found done) (found (ci-local (at s 4) key))) (dl-load answer)
      (ci-get (at s 21) macro-key))))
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
  (let ((b (ci-cell s (missing) key))) (if (found b) (at b 0) (missing))))
(defun ci-store ((s node) (env node) (key str) (v node)) node
  (let ((b (ci-cell s env key)))
    (if (found b) (set-at! b 0 v) (progn (ci-global s key v) (progn0))) v))
(defun ci-ok ((s node)) bool (= (get s 5) ""))
(defun ci-exit ((s node) (kind str) (key node) (v node)) node
  (when (ci-ok s) (set-at! s 5 (two kind key v))) (ci-nil))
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
  (or (and (sh-bit-vector? a) (sh-bit-vector? b)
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
           (progn (dl-store pending (dl-pair (two "equal-task" (at x i) (at y i)) (at pending 0))) true)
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
(defun ci-print-symbol ((s node) (v node) (escape bool)) str
  (let ((raw (cs-spelling v)) (home (ci-package s (get v 2))) (current (ci-var s "*package*")))
    (cond ((not escape) raw)
          ((ci-keyword? v) (cat ":" (ci-print-token raw)))
          ((and (found current) (ci-eql v (cs-intern current raw false))) (ci-print-token raw))
          ((not (found home)) (cat "#:" (ci-print-token raw)))
          (else (cat3 (ci-print-token (dialect-upper (get home 0)))
                     (if (ci-eql v (cs-external home raw)) ":" "::") (ci-print-token raw))))))
(defun ci-print-value ((s node) (v node) (escape bool) (depth i64)) str
  (cond ((> depth 16) "#")
        ((= (tag v) "sym") (ci-print-symbol s v escape))
        ((ci-pair v)
         (let ((parts (node "")) (cur (dl-box v)))
           (while (and (ci-more cur) (< (size parts) 100))
             (push! parts (node (ci-print-value s (ci-pop cur) escape (+ depth 1)))))
           (unless (ci-null (at cur 0))
             (put parts (if (ci-more cur) "..." (cat ". " (ci-print-value s (at cur 0) escape (+ depth 1))))))
           (cat3 "(" (join parts " ") ")")))
        ((and (= (tag v) "array") (= (cq-element v) "nil")) "#<NIL-ARRAY>")
        ((ca-vector-view? v) (ci-print-value s (ca-convert s (cq-element v) (ca-view-sequence s v)) escape depth))
        ((= (tag v) "fill-vector") (ci-print-value s (sh-active v) escape depth))
        ((= (tag v) "vector")
         (let ((parts (node "")))
           (fold (i 0 (dt-min (size v) 100)) (n 0) (put parts (ci-print-value s (at v i) escape (+ depth 1))) 0)
           (cat3 "#(" (join parts " ") ")")))
        (else (ci-show v escape depth))))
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
(defun ci-image () node
  (let* ((s (node "image")) (globals (ci-table 2047)))
    (push! s globals) (push! s (ci-table 4095)) (push! s (ci-table 1023)) (push! s (ci-table 63))
    (push! s (missing)) (push! s (missing)) (put s "0") (push! s (missing)) (put s "1000000")
    (push! s (ci-table 255)) (put s "0") (put s "0") (push! s (ci-table 255)) (push! s (ci-table 255))
    (push! s (dl-random-state)) (put s "0") (put s "0") (put s "0") (push! s (ci-table 255))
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
    ; 38 active operand sites, 39 shared code shapes, 40 cache count,
    ; 41 nested compilation depth.
    (push! s (missing)) (push! s (ci-table 511)) (push! s (iv-num 0)) (push! s (iv-num 0))
    (push! s (missing)) ; 42 resumed arguments of an interrupted combination
    ; 43 optional budget for a single dynamic EVAL, 44 native components,
    ; 45 separately compiled lexical operands.
    (push! s (iv-num 0)) (push! s (iv-num 0)) (push! s (iv-num 0))
    (push! s (iv-num (cn-default-modes))) ; 46 ARM64 floating-point modes
    (push! s (dl-random-state)) ; 47 private HASH-LAYOUT-NAME random state
    (push! s (ci-table 31)) ; 48 function name syntax checkers
    (put s "") ; 49 optional trusted build directory
    (let ((cl (ci-new-pkg s "common-lisp")) (user (ci-new-pkg s "common-lisp-user")))
      (ci-new-pkg s "keyword") (ci-put (at s 3) "cl" cl) (ci-put (at s 3) "cl-user" user)
      (push! (at user 2) cl)
      (each (read-all (cat (ci-builtins) "")) (lambda ((n node)) unit (ci-intern cl (tag n)) (progn0)))
      (each (read-all "*package* *read-base* *read-default-float-format* *read-suppress* *debug-io* *query-io* *standard-input* *terminal-io* *readtable* *standard-output* *error-output* *trace-output* *print-circle* *print-pretty* *random-state* *gensym-counter*
              *default-pathname-defaults* *load-truename* *load-pathname* *compile-file-truename*
              *compile-file-pathname* *load-verbose* *load-print* *compile-print* *compile-verbose* *features*")
        (lambda ((n node)) unit
          (ci-intern cl (tag n)) (ci-put (at s 12) (tag n) (ci-yes)) (ci-global s (tag n) (ci-nil)) (progn0)))
      (ci-global s "*package*" user)
      (ci-global s "*read-base*" (iv-num 10))
      (ci-global s "*read-default-float-format*" (ci-intern cl "single-float"))
      (ci-global s "*random-state*" (at s 14))
      (ci-global s "*gensym-counter*" (iv-num 0))
      (ci-global s "*features*" (ci-two (ci-keyword s "lispect") (ci-keyword s "unix")))
      (ci-global s "*readtable*" (sh-readtable (ci-nil) (ci-keyword s "upcase")))
      (each (read-all "*debug-io* *query-io* *standard-input* *terminal-io* *trace-output*")
        (lambda ((x node)) unit (ci-global s (tag x) (node "stdin")) (progn0)))
      (ci-global s "*standard-output*" (node "stdout")) (ci-global s "*error-output*" (node "stderr"))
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
