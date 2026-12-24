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
(defun ci-new-pkg ((s node) (name str)) node
  (let ((pkg (add (two "pkg" (node name) (ci-table 2047)) (node ""))))
    (ci-put (at s 3) name pkg)))
(defun ci-external ((pkg node) (name str)) node
  (let ((entry (ci-find (at pkg 1) (cat "." name)))) (if (found entry) (at entry 0) (missing))))
(defun ci-search ((pkg node) (name str)) node
  (let ((own (ci-get (at pkg 1) (cat "=" name))))
    (if (found own) own
      (fold (i 0 (size (at pkg 2))) (v (missing))
        (if (found v) v (ci-external (at (at pkg 2) i) name))))))
(defun ci-intern ((pkg node) (name str)) node
  (let ((v (ci-search pkg name)) (home (get pkg 0)))
    (if (found v) v
      (let* ((symbol (cond ((and (= home "common-lisp") (or (= name "nil") (= name "t"))) (node name))
                           (else (ci-sym name (if (= home "common-lisp") name (cat3 home "::" name)) home))))
             (t (at pkg 1)))
        (when (or (= home "common-lisp") (= home "keyword")) (ci-put t (cat "." name) symbol))
        (ci-put t (cat "=" name) symbol)))))
(defun ci-keyword ((s node) (name str)) node (ci-intern (ci-package s "keyword") name))
(defun ci-gen ((s node) (name str)) node
  (move (at s 6) (+ (pos (at s 6)) 1)) (ci-sym name (cat "#" (get s 6)) ""))
(defun ci-global ((s node) (name str) (v node)) node (ci-put (at s 0) name v))
(defun ci-env ((env node) (key str) (v node)) node (two key (sb-cell-raw v) env))
(defun ci-local ((env node) (key str)) node
  (cond ((= (size env) 0) env) ((= (tag env) key) (at env 0))
        (else (ci-local (at env 1) key))))
(defun ci-bind ((s node) (env node) (key str) (v node)) node
  (if (found (ci-find (at s 12) key))
    (progn (set-at! s 4 (ci-env (at s 4) key v)) env)
    (ci-env env key v)))
(defun ci-cell ((s node) (env node) (key str)) node
  (let ((l (ci-local env key)))
    (if (found l) l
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
(defun ci-pack ((s node) (x node)) node
  (let ((p (dl-box x)) (xs (node "args")))
    (while (and (ci-more p) (< (size xs) 100000) (ci-ok s)) (push! xs (ci-pop p)))
    (unless (ci-null (at p 0)) (ci-type-error s "expected finite proper list")) xs))
(defun ci-eql ((a node) (b node)) bool
  (or (same-node? a b)
    (and (= (tag a) (tag b))
      (or (ci-null a) (= (tag a) "t")
          (and (or (dl-numeric? a) (= (tag a) "char")) (= (cn-minus-zero a) (cn-minus-zero b)) (dl-equal a b))))))
(defun ci-equal ((a node) (b node) (depth i64)) bool
  (and (< depth 150)
    (or (ci-eql a b)
      (and (sh-bit-vector? a) (sh-bit-vector? b)
           (dl-vector-equal (if (= (tag a) "bits") a (sh-active a))
                            (if (= (tag b) "bits") b (sh-active b))))
      (and (= (tag a) (tag b))
        (cond ((ci-pair a) (and (ci-equal (at a 0) (at b 0) (+ depth 1)) (ci-equal (at a 1) (at b 1) (+ depth 1))))
              ((or (= (tag a) "text") (= (tag a) "path")) (= (get a 0) (get b 0)))
              ((= (tag a) "array") (and (dl-vector-equal (at a 0) (at b 0)) (dl-vector-equal (at a 1) (at b 1))))
              ((= (tag a) "bits") (dl-vector-equal a b)) (else false))))))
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
(defun ci-arg ((a node) (i i64)) node (if (< i (size a)) (at a i) (ci-nil)))
(defun ci-opt ((args node) (i i64) (name str) (default node)) node
  ; A repeated keyword uses its leftmost value.
  (let ((n (/ (dt-max 0 (- (size args) i)) 2)))
    (fold (j 0 n) (v default)
      (let ((k (+ i (* 2 (- (- n 1) j))))) (if (= (ci-kw (at args k)) name) (at args (+ k 1)) v)))))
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
    ; Optional trusted host build directory, empty for ordinary image execution.
    (put s "")
    ; Per-top-level-form evaluation budget, configurable for trusted bootstraps.
    (put s "100000000")
    ; Dynamically active RESTART-CASE / WITH-SIMPLE-RESTART targets.
    (push! s (ci-nil))
    (let ((cl (ci-new-pkg s "common-lisp")) (user (ci-new-pkg s "common-lisp-user")))
      (ci-new-pkg s "keyword") (ci-put (at s 3) "cl" cl) (ci-put (at s 3) "cl-user" user)
      (push! (at user 2) cl)
      (each (read-all (cat (ci-builtins) "")) (lambda ((n node)) unit (ci-intern cl (tag n)) (progn0)))
      (each (read-all "*package* *read-suppress* *debug-io* *query-io* *standard-input* *terminal-io* *readtable* *standard-output* *error-output* *trace-output* *print-circle* *print-pretty*
              *default-pathname-defaults* *load-truename* *load-pathname* *compile-file-truename*
              *compile-file-pathname* *load-verbose* *load-print* *compile-print* *compile-verbose* *features*")
        (lambda ((n node)) unit
          (ci-intern cl (tag n)) (ci-put (at s 12) (tag n) (ci-yes)) (ci-global s (tag n) (ci-nil)) (progn0)))
      (ci-global s "*package*" user)
      (ci-global s "*features*" (ci-two (ci-keyword s "lispect") (ci-keyword s "unix")))
      (ci-global s "*readtable*" (sh-readtable (ci-nil) (ci-keyword s "upcase")))
      (each (read-all "*debug-io* *query-io* *standard-input* *terminal-io* *trace-output*")
        (lambda ((x node)) unit (ci-global s (tag x) (node "stdin")) (progn0)))
      (ci-global s "*standard-output*" (node "stdout")) (ci-global s "*error-output*" (node "stderr"))
      (ci-global s "*default-pathname-defaults*" (one "path" (node "./")))
      (ci-global s "most-positive-fixnum" (node "4611686018427387903"))
      (ci-global s "most-negative-fixnum" (node "-4611686018427387904"))
      (ci-global s "array-rank-limit" (iv-num 64))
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
