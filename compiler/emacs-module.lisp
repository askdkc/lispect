; Hosted Emacs backend. Linked with the Lispect compiler by make emacs-module.
; The reader preserves original text for the host's literal reader. Neither
; macro bodies nor top-level forms run during compilation.
(defun em-space ((s str) (p node)) unit
  (move p (skip s (pos p))))
(defun em-advance ((p node) (n i64)) unit (move p (+ (pos p) n)))
(defun em-char ((s str) (p node)) unit
  (let ((b (peek s (pos p))))
    (require (>= b 0) "incomplete character")
    (em-advance p (cond ((< b 192) 1) ((< b 224) 2) ((< b 240) 3) (else 4)))
    (require (<= (pos p) (bytes s)) "truncated character")))
(defun em-character ((s str) (p node)) unit
  (when (= (peek s (pos p)) 92)
    (em-advance p 1)
    (let ((control (node "yes")))
    (while (and (found control) (= (peek s (+ 1 (pos p))) 45)
                (or (= (peek s (pos p)) 67) (= (peek s (pos p)) 77) (= (peek s (pos p)) 83)
                    (= (peek s (pos p)) 72) (= (peek s (pos p)) 115) (= (peek s (pos p)) 65)))
      (em-advance p 2)
      (if (= (peek s (pos p)) 92) (em-advance p 1) (set-tag! control "")))
    (let ((b (peek s (pos p))))
      (cond ((and (found control) (= b 94))
             (em-advance p 1) (when (= (peek s (pos p)) 92) (em-advance p 1)))
            ((and (= b 78) (= (peek s (+ (pos p) 1)) 123))
             (while (and (< (pos p) (bytes s)) (/= (peek s (pos p)) 125)) (em-advance p 1)))
            (else (progn0))))))
  (em-char s p)
  (while (and (not (delimiter (peek s (pos p)))) (/= (peek s (pos p)) 93)
              (/= (peek s (pos p)) 91)) (em-advance p 1)))
(defun em-read ((s str) (p node) (depth i64)) node
  ; comp--type-check-optim-block reaches depth 142 after expansion.
  (require (< depth 192) "Emacs reader depth exceeded")
  (let ((i (pos p)) (b (peek s (pos p))) (next (peek s (+ (pos p) 1))))
    (require (and (>= b 0) (/= b 41) (/= b 93)) (cat "unexpected delimiter at byte " (tag p)))
    (em-advance p 1)
    (cond
      ((or (= b 40) (= b 91))
       (let ((out (node "(")) (end (if (= b 40) 41 93)))
         (em-space s p)
         (while (/= (peek s (pos p)) end)
           (push! out (em-read s p (+ depth 1))) (em-space s p))
         (em-advance p 1)
         (if (= b 40) out (node (slice s i (pos p))))))
      ((= b 34)
       (while (/= (peek s (pos p)) 34)
         (when (= (peek s (pos p)) 92) (em-advance p 1))
         (em-char s p))
       (em-advance p 1) (node (slice s i (pos p))))
      ((and (= b 35) (= next 38))
       ; A #& bit vector with a length and string payload is one host literal. Escapes and
       ; delimiter bytes inside its payload follow string reader rules.
       (em-advance p 1)
       (let ((start (pos p)))
         (while (and (>= (peek s (pos p)) 48) (<= (peek s (pos p)) 57))
           (em-advance p 1))
         (require (and (> (pos p) start) (= (peek s (pos p)) 34)) "invalid bool vector"))
       (em-read s p (+ depth 1))
       (node (slice s i (pos p))))
      ((= b 63) (when (> next 32) (em-character s p)) (node (slice s i (pos p))))
      ((or (= b 39) (= b 96) (= b 44)
           (and (= b 35) (or (= next 39) (= next 40) (= next 91)
                              (and (= next 115) (= (peek s (+ i 2)) 40)))))
       (when (or (and (= b 44) (= next 64)) (and (= b 35) (or (= next 39) (= next 115)))) (em-advance p 1))
       (em-space s p) (em-read s p (+ depth 1)) (node (slice s i (pos p))))
      (else
       (when (= b 92) (em-char s p))
       (while (let ((ch (peek s (pos p)))) (and (not (delimiter ch)) (/= ch 91) (/= ch 93)))
         (when (= (peek s (pos p)) 92) (em-advance p 1))
         (em-char s p))
       (node (slice s i (pos p)))))))
(defun em-forms ((s str)) node
  (let ((p (node "0")) (forms (node "")))
    (when (begins s "#!") (move p (scan s 0 true)))
    (em-space s p)
    (while (< (pos p) (bytes s))
      (let* ((start (pos p)) (x (em-read s p 0)))
        (push! forms (one (slice s start (pos p)) x)))
      (em-space s p))
    forms))

; Escape all non-ASCII bytes for the intermediate C translation unit.
(defun em-string ((s str)) str
  (let* ((out (node "")) (start
    (fold (i 0 (bytes s)) (a 0)
      (let ((b (byte-at s i)))
        (if (and (>= b 32) (< b 127) (/= b 34) (/= b 92) (/= b 63)) a
          (progn
            (when (< a i) (put out (slice s a i)))
            (put out (cat4 "\\" (octal (shr b 6)) (octal (shr b 3)) (octal b))) (+ i 1)))))))
    (put out (slice s start (bytes s)))
    (cat3 "\"" (join out "") "\"")))
; Frame: instructions, literal pool, called names, bindings to guard,
; rejection, exit target, capture mode, nested definitions, function id.
(defun em-frame ((id str)) node
  (let ((f (two "0" (node "") (node ""))))
    (push! f (node "")) (push! f (node "")) (put f "") (put f "return NIL;")
    (put f "") (push! f (node "")) (put f id) f))
(defun em-line ((f node) (s str)) unit (put (at f 0) s))
; Native frames use eight-byte values. Keep the temporary array at or
; below 32 KiB, including the spare element emitted by en-function.
(defun em-frame-full ((f node)) bool
  (if (en-mode f) (>= (pos f) 4095) (> (pos f) 1024)))
(defun em-slot ((f node)) str
  ; Parameter binding and generated helpers can allocate slots outside em-expr.
  (if (em-frame-full f) (em-reject f "frame-size")
    (let ((v (cat3 "v[" (tag f) "]"))) (em-advance f 1) v)))
(defun em-save ((f node) (s str)) str
  (let ((v (em-slot f))) (em-line f (cat4 v "=" s ";")) v))
(defun em-reject ((f node) (reason str)) str
  (unless (found (at f 4)) (set-tag! (at f 4) reason)) "NIL")
(defun em-entry ((table node) (s str)) str
  (let ((entry (lookup table s)))
    (if (found entry) (get entry 0)
      (let ((id (decimal (size table)))) (push! table (one s (node id))) id))))
(defun em-ref ((f node) (s str)) str
  (if (and (en-mode f) (integer? s) (en-small (integer s)))
      (cat3 "FIX(" (decimal (integer s)) ")")
    (cat3 "k[" (em-entry (at f 1) s) "]")))
(defun em-check ((f node)) unit
  (unless (en-mode f) (em-line f (cat "if(BAD())" (get f 5)))))
(defun em-value ((f node) (s str)) str
  (let ((v (em-save f s))) (em-check f) v))
(defun em-poll ((f node)) unit
  (em-line f (if (en-mode f) "if((++ticks&63)==0)POLL();"
               (cat "if(e->process_input(e)==emacs_process_input_quit)" (get f 5))))
  (em-check f))
(defun em-call ((f node) (op str) (args node)) str
  (if (en-mode f) (en-call f op args)
    (let ((id (em-ref f op)))
    (em-entry (at f 2) op)
    (em-value f (cat4 "e->funcall(e," id (cat3 "," (decimal (size args)) ",")
                 (if (= (size args) 0) "NULL)" (cat3 "(V[]){" (join args ",") "})")))))))
(defun em-name? ((s str)) bool
  (let ((b (peek s 0)))
    (and (> b 32) (/= b 34) (/= b 39) (/= b 40) (/= b 63) (/= b 91) (/= b 35)
         (/= b 96) (/= b 44) (/= b 58) (/= s "nil") (/= s "t") (/= s ".")
         (not (integer? s)) (not (repl-contains s "\\")))))
(defun em-escaped-name ((f node) (x node)) bool
  (and (not (group? x)) (em-escaped-symbol f (tag x))))
(defun em-escaped-symbol ((f node) (s str)) bool
  (let ((b (peek s 0)))
    (and (en-mode f) (en-captured-mode) (repl-contains s "\\")
         (or (= b 92) (and (>= b 65) (<= b 90)) (and (>= b 97) (<= b 122))))))
(defun em-bind ((f node) (env node) (s str) (value str)) unit
  (if (or (not (em-name? s)) (begins s "&")) (progn (em-reject f "binding") (progn0))
    (progn
      (em-entry (at f 3) s) (em-ref f s)
      (push! env (one s (node (if (found (at f 6)) (em-two f "cons" value "NIL") (em-save f value))))))))
(defun em-seq ((f node) (env node) (x node) (start i64)) str
  ; Only the last value escapes. Bindings in env already precede mark.
  (let ((mark (pos f)))
    (fold (i start (size x)) (v "NIL")
      (let ((value (em-expr f env (at x i))))
        (when (< (+ i 1) (size x)) (en-reclaim f mark))
        value))))
(defun em-set ((f node) (dst str) (value str)) unit
  (em-line f (cat4 dst "=" value ";")))
(defun em-if ((f node) (env node) (x node)) str
  (let ((test (em-expr f env (at x 1))) (dst (em-slot f)) (op (head x)))
    (em-line f (cat4 "if(" (if (= op "unless") "!" "") "TRUTH(" (cat test ")){")))
    (em-set f dst (if (= op "if") (em-expr f env (at x 2)) (em-seq f env x 2)))
    (em-line f "}else{")
    (em-set f dst (if (= op "if") (em-seq f env x 3) "NIL"))
    (em-line f "}") dst))
(defun em-logic ((f node) (env node) (x node)) str
  (let* ((all (= (head x) "and")) (dst (em-save f (if all "TRUE" "NIL"))))
    (em-line f "do{")
    (fold (i 1 (size x)) (k 0)
      (em-set f dst (em-expr f env (at x i)))
      (em-line f (cat4 "if(" (if all "!" "") "TRUTH(" (cat dst "))break;"))) 0)
    (em-line f "}while(0);") dst))
(defun em-cond ((f node) (env node) (x node)) str
  (let ((dst (em-save f "NIL")))
    (em-line f "do{")
    (fold (i 1 (size x)) (k 0)
      (let ((cl (at x i)) (mark (pos f)))
        (if (and (group? cl) (> (size cl) 0))
          (progn (em-set f dst (em-expr f env (at cl 0)))
            (em-line f (cat3 "if(TRUTH(" dst ")){"))
            (when (> (size cl) 1) (em-set f dst (em-seq f env cl 1)))
            (em-line f "break;}")
            (en-reclaim f mark))
          (progn (em-reject f "cond") (progn0))) 0))
    (em-line f "}while(0);") dst))
(defun em-locals ((f node) (env node) (x node)) str
  (let ((inner (copy env)) (serial (= (head x) "let*")))
    (each (at x 1) (lambda ((p node)) unit
      (cond ((not (group? p)) (em-bind f inner (tag p) "NIL"))
            ((and (> (size p) 0) (<= (size p) 2))
             (em-bind f inner (head p) (if (= (size p) 2) (em-expr f (if serial inner env) (at p 1)) "NIL")))
            (else (em-reject f "let") (progn0)))))
    (em-seq f inner x 2)))
(defun em-assign ((f node) (env node) (x node)) str
  (if (= (rem (size x) 2) 0) (em-reject f "setq")
    (fold (i 0 (/ (size x) 2)) (last "NIL")
      (let* ((j (+ 1 (* i 2))) (name (get x j)) (b (lookup env name))
             (v (em-expr f env (at x (+ j 1)))))
        (cond ((and (found b) (> (size b) 1)) (en-local-store f b v))
              ((found b) (if (found (at f 6)) (em-two f "setcar" (get b 0) v)
                           (progn (em-set f (get b 0) v) v)))
              ((or (em-name? name) (em-escaped-symbol f name)) (em-call f "set" (two "" (node (em-ref f name)) (node v))))
              (else (em-reject f "setq")))))))
; Lower a single level of backquote. Evaluate unquotes in source order
; before linking the resulting list from the end.
(defun em-prefixed ((s str) (offset i64)) node
  (em-read s (node (decimal (skip s offset))) 0))
(defun em-template ((f node) (env node) (x node)) str
  (cond
    ((group? x)
     (let ((values (node "")) (tail (node "NIL")))
       (fold (i 0 (size x)) (k 0)
         (let* ((elem (at x i)) (s (tag elem)))
           (cond ((= s ".")
                  (if (= (+ i 2) (size x))
                    (set-tag! tail (em-template f env (at x (+ i 1))))
                    (progn (em-reject f "dotted-template") (progn0))))
                 ((and (> i 0) (= (get x (- i 1)) ".")) (progn0))
                 ((begins s ",@")
                  (push! values (one "append" (node (em-expr f env (em-prefixed s 2))))))
                 (else (push! values (one "cons" (node (em-template f env elem)))))) 0))
       (fold (j 0 (size values)) (v (tag tail))
         (let ((a (at values (- (- (size values) 1) j))))
           (em-two f (tag a) (get a 0) v)))))
    ((begins (tag x) ",") (em-expr f env (em-prefixed (tag x) 1)))
    ((or (= (peek (tag x) 0) 96) (and (begins (tag x) "[") (repl-contains (tag x) ",")))
     (em-reject f "nested-template"))
    (else (em-ref f (tag x)))))
(defun em-float-digits ((s str) (p node)) bool
  (let ((start (pos p)))
    (while (and (< (pos p) (bytes s)) (>= (peek s (pos p)) 48) (<= (peek s (pos p)) 57))
      (em-advance p 1))
    (> (pos p) start)))
; Negative numbers and ordinary symbol names can both start with a
; dash. Only admit the complete decimal spelling emitted by prin1.
(defun em-negative-float ((s str)) bool
  (let ((p (node "1")))
    (or (= s "-1.0e+INF")
        (and (begins s "-") (em-float-digits s p)
             (or (= (peek s (pos p)) 46) (= (peek s (pos p)) 101))
             (or (/= (peek s (pos p)) 46)
                 (progn (em-advance p 1) (em-float-digits s p)))
             (or (/= (peek s (pos p)) 101)
                 (progn
                   (em-advance p 1)
                   (when (or (= (peek s (pos p)) 43) (= (peek s (pos p)) 45)) (em-advance p 1))
                   (em-float-digits s p)))
             (= (pos p) (bytes s))))))
; Captured identifiers such as 5x5-grid are symbols, even when used
; as free variables. Leave the exponent marker to numeric literals.
(defun em-symbol-prefix ((s str)) bool
  (let ((p (node "0")))
    (while (and (>= (peek s (pos p)) 48) (<= (peek s (pos p)) 57))
      (em-advance p 1))
    (let ((dot (= (peek s 0) 46)))
      (when dot (em-advance p 1))
      (let ((ch (peek s (pos p))))
        (and (> (pos p) 0) (or dot (and (/= ch 69) (/= ch 101)))
             (or (and (>= ch 65) (<= ch 90)) (and (>= ch 97) (<= ch 122)) (= ch 95) (and (not dot) (= ch 45))))))))
(defun em-atom ((f node) (env node) (s str)) str
  (let ((b (lookup env s)) (first (peek s 0)))
    (cond ((and (found b) (> (size b) 1)) (en-local-read f b))
          ((found b) (if (found (at f 6)) (em-one f "car" (get b 0)) (em-save f (get b 0))))
          ((= s "nil") "NIL") ((= s "t") "TRUE")
          ((begins s "#'(") (em-lambda f env (em-read s (node "2") 0)))
          ((= first 96) (em-template f env (em-prefixed s 1)))
          ((or (= first 44) (= s ".")) (em-reject f "reader-expression"))
          ((= first 39) (em-ref f (slice s 1 (bytes s))))
          ((begins s "#'") (em-ref f (slice s 2 (bytes s))))
          ((and (en-mode f) (en-captured-mode)
                (or (= first 46) (and (>= first 48) (<= first 57))) (em-symbol-prefix s))
           (em-call f "symbol-value" (one "" (node (em-ref f s)))))
          ((or (= first 34) (= first 91) (= first 63) (= first 58) (= first 35)
               (integer? s) (and (>= first 48) (<= first 57)))
           (em-ref f s))
          ((and (= first 45) (em-negative-float s)) (em-ref f s))
          ((or (begins s "-.") (begins s "+.") (begins s ".")
               (and (or (= first 45) (= first 43)) (>= (peek s 1) 48) (<= (peek s 1) 57)))
           (em-reject f "numeric-literal"))
          ((or (em-name? s) (em-escaped-symbol f s)) (em-call f "symbol-value" (one "" (node (em-ref f s)))))
          (else (em-reject f "symbol")))))
(defun em-iteration ((f node) (env node) (x node)) str
  (let* ((spec (at x 1)) (counter (= (head x) "dotimes")) (inner (copy env)))
    (if (not (and (group? spec) (or (= (size spec) 2) (= (size spec) 3)))) (em-reject f "iteration")
      (let* ((limit (em-expr f env (at spec 1)))
             (cursor (em-save f (if counter (em-ref f "0") limit))))
        (em-line f "for(;;){")
        (let ((test (if counter (em-call f "<" (two "" (node cursor) (node limit))) cursor)))
          (em-line f (cat3 "if(!TRUTH(" test "))break;")))
        (em-poll f)
        (em-bind f inner (head spec) (if counter cursor (em-call f "car" (one "" (node cursor)))))
        (em-seq f inner x 2)
        (em-set f cursor (em-call f (if counter "1+" "cdr") (one "" (node cursor))))
        (em-line f "}")
        (if (= (size spec) 2) "NIL"
          (progn
            (when counter (em-bind f inner (head spec) cursor))
            (em-expr f (if counter inner env) (at spec 2))))))))
(defun em-update ((f node) (env node) (x node)) str
  (let* ((op (head x)) (place (at x (if (= op "push") 2 1))))
    (if (not (em-name? (tag place))) (em-reject f "generalized-place")
      (if (= op "pop")
        (let ((old (em-expr f env place)))
          (em-assign f env (iv-bin "setq" place (iv-binding "cdr" place)))
          (em-call f "car" (one "" (node old))))
        (let ((rhs (if (= op "push") (iv-bin "cons" (at x 1) place)
                     (iv-bin (if (= op "cl-incf") "+" "-") place (if (= (size x) 3) (at x 2) (iv-num 1))))))
          (em-assign f env (iv-bin "setq" place rhs)))))))
; Route exits through nested cleanups before propagating an error/throw.
; During a cleanup the pending exit is held in ordinary module handles.
(defun em-one ((f node) (op str) (arg1 str)) str
  (em-call f op (one "" (node arg1))))
(defun em-two ((f node) (op str) (arg1 str) (arg2 str)) str
  (em-call f op (two "" (node arg1) (node arg2))))
(defun em-handlers ((f node) (env node) (x node) (reason str) (key str) (data str) (dst str)) unit
  (em-line f (cat3 "if(" reason "==emacs_funcall_exit_signal){"))
  (let ((conditions (em-two f "get" key (em-ref f "error-conditions"))))
    (em-line f "do{")
    (fold (i 3 (size x)) (j 0)
      (let ((handler (at x i)) (inner (copy env)))
        (if (and (group? handler) (> (size handler) 0) (em-name? (head handler)))
          (let ((match (em-two f "memq" (em-ref f (head handler)) conditions)))
            (em-line f (cat3 "if(TRUTH(" match ")){"))
            (unless (= (get x 1) "nil") (em-bind f inner (get x 1) (em-two f "cons" key data)))
            (em-set f dst (em-seq f inner handler 1))
            (em-line f (cat reason "=0;break;}")))
          (progn (em-reject f "condition-clause") (progn0))) 0))
    (em-line f "}while(0);}")))
(defun em-protected ((f node) (env node) (x node)) str
  (let* ((op (head x)) (id (tag f)) (dst (em-save f "NIL")) (key (em-slot f)) (data (em-slot f))
         (outer (get f 5)) (reason (cat "reason" id)) (label (cat "cleanup" id))
         (catching (= op "catch")) (handlers (= op "condition-case")) (unwind (= op "unwind-protect"))
         (temp (= op "with-temp-buffer")) (position (= op "save-excursion"))
         (match (= op "save-match-data"))
         (old-match (if match (em-call f "match-data" (node "")) ""))
         (narrow (= op "save-restriction"))
         (limited (if narrow (em-call f "buffer-narrowed-p" (node "")) ""))
         (lo (if narrow (em-one f "copy-marker" (em-call f "point-min" (node ""))) ""))
         (hi (if narrow (em-two f "copy-marker" (em-call f "point-max" (node "")) "TRUE") ""))
         (buffer (not (or unwind catching handlers match)))
         (before (if buffer (em-call f "current-buffer" (node "")) ""))
         (marker (if position (em-call f "point-marker" (node "")) ""))
         (tag-value (if catching (em-expr f env (at x 1)) ""))
         (tmp (if temp (em-two f "generate-new-buffer" (em-ref f "\" *temp*\"") "TRUE") "")))
    (set-tag! (at f 5) (cat3 "goto " label ";"))
    (when temp (em-one f "set-buffer" tmp))
    (when (= op "with-current-buffer") (em-one f "set-buffer" (em-expr f env (at x 1))))
    (em-set f dst
      (cond (unwind (em-expr f env (at x 1)))
            (handlers (em-expr f env (at x 2)))
            (else (em-seq f env x (if (or catching (= op "with-current-buffer")) 2 1)))))
    (set-tag! (at f 5) outer)
    (em-line f (cat4 label ":;int " reason
      (cat4 "=e->non_local_exit_get(e,&" key ",&" (cat data ");e->non_local_exit_clear(e);"))))
    (cond
      (unwind (em-seq f env x 2) (progn0))
      (match (em-one f "set-match-data" old-match) (progn0))
      (handlers (em-handlers f env x reason key data dst))
      (catching
       (em-line f (cat4 "if(" reason "==emacs_funcall_exit_throw && e->eq(e,"
                  (cat4 key "," tag-value ")){")))
       (em-set f dst data) (em-line f (cat reason "=0;}")))
      (narrow
        (let ((after (em-call f "current-buffer" (node ""))))
          (em-line f (cat3 "if(TRUTH(" (em-one f "buffer-live-p" before) ")){"))
          (em-one f "set-buffer" before)
          (em-call f "widen" (node ""))
          (em-line f (cat3 "if(TRUTH(" limited ")){"))
          (em-two f "narrow-to-region" lo hi) (em-line f "}")
          (em-one f "set-buffer" after)
          (em-line f "}")
          (em-two f "set-marker" lo "NIL") (em-two f "set-marker" hi "NIL") (progn0)))
      (else
        (em-line f (cat3 "if(TRUTH(" (em-one f "buffer-live-p" before) ")){"))
        (em-one f "set-buffer" before)
        (when position (em-one f "goto-char" marker))
        (em-line f "}")
        (when position (em-two f "set-marker" marker "NIL"))
        (when temp
          (em-line f (cat3 "if(TRUTH(" (em-one f "buffer-live-p" tmp) ")){"))
          (em-one f "kill-buffer" tmp) (em-line f "}"))))
    (em-line f (cat4 "if(" reason "==emacs_funcall_exit_signal)e->non_local_exit_signal(e,"
                (cat4 key "," data ");")))
    (em-line f (cat4 "if(" reason "==emacs_funcall_exit_throw)e->non_local_exit_throw(e,"
                (cat4 key "," data ");")))
    (em-check f) dst))
(defun em-captures? ((x node)) bool
  (if (group? x)
    (fold (i 0 (size x)) (yes (= (head x) "lambda")) (or yes (em-captures? (at x i))))
    (begins (tag x) "#'(")))
; A closure and its creating function must see the very same bindings.
; The host owns the cons cells, so captured values survive the module call
; without keeping environment-local emacs_value handles in native memory.
(defun em-lambda ((f node) (env node) (x node)) str
  (let ((converted (and (en-mode f) (= (head x) "internal-make-closure"))))
    (if (or (and (not converted) (or (/= (head x) "lambda") (not (found (at f 6)))))
            (< (size x) (if converted 5 3))
            (not (or (group? (at x 1)) (= (get x 1) "nil")))
            (> (size env) 128)) (em-reject f "closure")
      (em-lambda-body f env x (if converted 4 2) false))))
(defun em-lambda-body ((f node) (env node) (x node) (start i64) (literal bool)) str
  (let* ((id (cat4 (get f 8) "_" (en-position f) "_l")) (child (em-frame id))
         (inner (node "")) (actuals (node "")))
    (fold (i 1 5) (j 0) (set-at! child i (at f i)) 0)
    (when (en-mode f)
      (en-attach child (at f 9) (get f 10))
      (set-at! child 12 (at f 12)))
    (set-tag! (at child 6) "cells")
    (fold (i 0 (size env)) (j 0)
      (let ((b (copy (at env i))))
        (set-at! b 0 (node (cat3 "a[" (decimal i) "]"))) (push! inner b) 0))
    (let* ((ps (em-params child inner (at x 1))) (spec (at x start))
           (converted (and (en-mode f) (en-captured-mode) (= (head x) "internal-make-closure")))
           (command (and converted (= (head spec) "interactive")))
           (v (em-seq child inner x (if command (+ 1 start) start))))
      (when command
        (cond
          ((= (size spec) 1) (put ps "nil"))
          ((/= (size spec) 2) (em-reject f "closure-interactive") (progn0))
          ((group? (at spec 1))
           ; Resolve the argument thunk before assigning the command slot.
           (put ps "") (put ps "nil") (put ps "")
           (put ps (en-interactive child (at spec 1))))
          ((or (= (get spec 1) "nil") (begins (get spec 1) "\""))
           (put ps (get spec 1)))
          (else (em-reject f "closure-interactive") (progn0))))
      (when (and converted (begins (get x 3) "\""))
        (when (= (size ps) 2) (put ps ""))
        (when (= (size ps) 3) (put ps "nil") (put ps ""))
        (set-at! ps 3 (at x 3)))
      (em-line child (cat3 "return " v ";"))
      (unless (en-mode f) (put (at f 7) (em-emit-fn child id)))
      (let ((fn (if (en-mode f)
                  (if literal
                    (progn (em-advance (at f 14) 1) (en-lambda child ps))
                    (em-save f (en-lambda child ps)))
                  (em-value f (cat4 "e->make_function(e," (get ps 0) ","
                       (cat4 (get ps 1) ",f" id ",NULL,k)"))))))
        (let ((documented (and converted (iv-arity (at x 3) ":lispect-doc" 2))))
          (if (and (= (size env) 0) (not documented)) fn
            (progn (put actuals fn)
              (when documented
                (put actuals (tag env))
                (put actuals (em-ref f (iv-text (at x 1))))
                (put actuals (em-ref f (iv-text (at (at x 3) 2)))))
              (each env (lambda ((b node)) unit (put actuals (get b 0))))
              (em-call f (cond (documented "lispect--documented")
                               ((and (en-mode f) (en-captured-mode)) "lispect--partial")
                               (else "apply-partially")) actuals))))))))
; cconv already boxes mutable variables. Pass the actual Lisp values,
; in order, as the hidden prefix of the native function's argument list.
(defun em-closure ((f node) (env node) (x node)) str
  (let ((captured (node "")))
    (if (not (and (>= (size x) 5)
                  (or (= (get x 3) "nil")
                      (and (en-captured-mode) (iv-arity (at x 3) ":lispect-doc" 2))
                      (and (en-captured-mode) (= (size (at x 2)) 0) (begins (get x 3) "\"")))
                  (or (group? (at x 2)) (= (get x 2) "nil")) (<= (size (at x 2)) 128)))
      (em-reject f "closure-layout")
      (progn
        (each (at x 2) (lambda ((expr node)) unit
          (push! captured (one "#closed" (node (em-save f (em-expr f env expr)))))))
        ; cconv evaluates the documentation in the enclosing scope,
        ; after the captures. Keep it separate from the indexed prefix.
        (when (iv-arity (at x 3) ":lispect-doc" 2)
          (set-tag! captured (em-save f (em-expr f env (at (at x 3) 1)))))
        (em-lambda f captured x)))))
(defun em-closed-ref ((f node) (env node) (x node)) str
  (if (not (and (= (size x) 2) (integer? (get x 1)))) (em-reject f "closure-index")
    (let ((i (pos (at x 1))))
      (if (and (>= i 0) (< i (size env)) (= (get env i) "#closed"))
        (em-save f (get (at env i) 0)) (em-reject f "closure-index")))))
(defun em-pattern ((f node) (env node) (test node) (val str)) str
  (let ((s (tag test)))
    (cond ((or (= s "_") (= s "t")) "TRUE")
          ((and (= (peek s 0) 96) (not (repl-contains s ",")))
           (em-two f "equal" val (em-ref f (slice s 1 (bytes s)))))
          ((or (begins s "'") (begins s "\"") (begins s ":") (integer? s))
           (em-two f "equal" val (em-atom f (node "") s)))
          ((and (iv-arity test "pred" 1) (em-name? (get test 1))) (em-one f (get test 1) val))
          ((iv-arity test "guard" 1) (em-expr f env (at test 1)))
          ((= (head test) "or")
           (let ((dst (em-save f "NIL")))
             (em-line f "do{")
             (fold (i 1 (size test)) (k 0)
               (em-set f dst (em-pattern f env (at test i) val))
               (em-line f (cat3 "if(TRUTH(" dst "))break;")) 0)
             (em-line f "}while(0);") dst))
          (else (em-reject f "pcase-pattern")))))
(defun em-pcase ((f node) (env node) (x node)) str
  (let ((v (em-expr f env (at x 1))) (dst (em-save f "NIL")))
    (em-line f "do{")
    (fold (i 2 (size x)) (k 0)
      (let ((cl (at x i)))
        (if (and (group? cl) (> (size cl) 0))
          (let ((pass (em-pattern f env (at cl 0) v)))
            (em-line f (cat3 "if(TRUTH(" pass ")){"))
            (em-set f dst (em-seq f env cl 1)) (em-line f "break;}"))
          (progn (em-reject f "pcase-clause") (progn0))) 0))
    (em-line f "}while(0);") dst))
(defun em-expr ((f node) (env node) (x node)) str
  (cond ((found (at f 4)) "NIL")
        ((and (en-mode f) (group? x) (= (size (lookup (at (at f 9) 6) (head x))) 2))
         (en-expanded f env x (lookup (at (at f 9) 6) (head x))))
        ((and (en-mode f) (en-projection? x) (iv-arity (at x 1) "cons" 2)
              (en-primitive? f (head x)) (en-primitive? f "cons"))
         (en-immediate-pair f env x))
        ((and (en-mode f) (en-prefix? x)) (en-prefix f env x))
        ((and (en-mode f) (en-scalar-op (head x)) (> (size x) 1)
              (or (group? (at x 1)) (and (> (size x) 2) (group? (at x 2)))))
         (en-inline f env x))
        (else (em-plain f env x))))
(defun em-plain ((f node) (env node) (x node)) str
  (let ((op (head x)) (n (size x)))
    (cond
      ((found (at f 4)) "NIL")
      ((em-frame-full f) (em-reject f "frame-size"))
      ((not (group? x)) (em-atom f env (tag x)))
      ((= n 0) "NIL")
      ((and (en-mode f) (en-captured-mode) (= op ":lispect-function-pair"))
       (en-function-pair f x))
      ((and (en-mode f) (en-captured-mode) (= op ":lispect-catch-tag"))
       ; Older staged units have just the slot, without the source name.
       (if (and (or (= n 2) (and (= n 3) (begins (get x 2) "\"")))
                (integer? (get x 1)) (>= (pos (at x 1)) 0))
         (let* ((key (cat "#:lispect-catch-" (get x 1))) (ref (em-ref f key))
                (entry (lookup (at f 1) key)))
           (when (= n 3)
             (if (= (size entry) 1) (put entry (get x 2))
               (unless (= (get entry 1) (get x 2)) (em-reject f "catch-tag-name"))))
           ref)
         (em-reject f "catch-tag")))
      ((and (en-mode f) (= op "internal-make-closure")) (em-closure f env x))
      ((and (en-mode f) (= op "internal-get-closed-var")) (em-closed-ref f env x))
      ((= op "lambda") (em-lambda f env x))
      ((and (iv-arity x "function" 1) (group? (at x 1))) (em-lambda f env (at x 1)))
      ((or (iv-arity x "quote" 1) (and (iv-arity x "function" 1) (not (group? (at x 1)))))
       (em-ref f (iv-text (at x 1))))
      ((= op "progn") (em-seq f env x 1))
      ((and (= op "prog1") (> n 1))
       (let ((v (em-expr f env (at x 1)))) (em-seq f env x 2) v))
      ((or (and (= op "if") (>= n 3)) (and (or (= op "when") (= op "unless")) (>= n 2)))
       (em-if f env x))
      ((or (= op "and") (= op "or")) (em-logic f env x))
      ((= op "cond") (em-cond f env x))
      ((and (= op "pcase") (> n 1)) (em-pcase f env x))
      ((and (en-mode f) (en-captured-mode)
            (or (= op ":lispect-dlet") (= op ":lispect-dlet*")) (>= n 2) (group? (at x 1)))
       (en-locals f env x))
      ; The Emacs printer writes empty binding lists as nil.
      ((and (or (= op "let") (= op "let*")) (>= n 2) (= (get x 1) "nil"))
       (em-seq f env x 2))
      ((and (or (= op "let") (= op "let*")) (>= n 2) (group? (at x 1)))
       (if (en-mode f) (en-owned-let f env x) (em-locals f env x)))
      ((and (en-mode f) (or (= op "ignore-errors") (= op "ignore-error")))
       (en-ignore f env x))
      ((= op "setq") (em-assign f env x))
      ((and (en-mode f) (or (= op "pcase-let") (= op "pcase-let*"))
            (>= n 2) (group? (at x 1))) (en-pcase-let f env x))
      ((and (en-mode f) (= op "cl-loop") (>= n 7)) (en-loop f env x))
      ((and (en-mode f)
            (or (iv-arity x "setf" 2) (and (iv-arity x "pop" 1) (group? (at x 1)))
                (and (iv-arity x "push" 2) (group? (at x 2)))
                (and (or (= op "cl-incf") (= op "cl-decf")) (or (= n 2) (= n 3)) (group? (at x 1)))))
       (en-setf f env x))
      ((and (en-mode f) (= (head (at x 0)) "lambda"))
       (em-expr f env (fold (i 0 n) (y (one "(" (node "funcall"))) (add y (at x i)))))
      ((and (or (= op "dolist") (= op "dotimes")) (>= n 2)) (em-iteration f env x))
      ((or (iv-arity x "push" 2) (iv-arity x "pop" 1)
           (and (or (= op "cl-incf") (= op "cl-decf")) (or (= n 2) (= n 3)))) (em-update f env x))
      ((and (= op "while") (>= n 2))
       (when (en-mode f) (en-batch f env x))
       (em-line f "for(;;){")
       (let ((test (em-expr f env (at x 1))))
         (em-line f (cat3 "if(!TRUTH(" test "))break;"))
         (em-poll f)
         (em-seq f env x 2) (em-line f "}") "NIL"))
      ((or (and (>= n 2) (or (= op "unwind-protect") (= op "catch") (= op "with-current-buffer")))
           (and (>= n 3) (= op "condition-case")) (= op "save-current-buffer") (= op "save-excursion")
           (= op "save-restriction") (= op "save-match-data") (= op "with-temp-buffer"))
       (if (en-mode f) (en-protect f env x) (em-protected f env x)))
      ((or (= op "lambda") (= op "function")
           (= op "pcase") (= op "pcase-let") (= op "pcase-let*")
           (= op "cl-loop") (= op "cl-labels") (= op "cl-flet") (= op "defvar")
           (= op "defconst") (= op "declare") (= op "interactive"))
       (em-reject f op))
      ((or (> n 160) (not (or (em-name? op) (em-escaped-name f (at x 0)))))
       (em-reject f "computed-call"))
      ((and (en-mode f) (found (lookup (at (at f 9) 10) op)))
       (en-private-call f env x (lookup (at (at f 9) 10) op)))
      (else (let ((args (node "")))
              (fold (i 1 n) (k 0) (put args (em-expr f env (at x i))) 0)
              (em-call f op args))))))
; Required, optional and rest arguments enter the same lexical environment.
(defun em-params ((f node) (env node) (ps node)) node
  (let ((lo (iv-num (size env))) (hi (iv-num (size env))) (mode (node "required")))
    (each ps (lambda ((p node)) unit
      (cond
        ((and (= (tag p) "&optional") (= (tag mode) "required")) (set-tag! mode "optional"))
        ((and (= (tag p) "&rest") (/= (tag mode) "done")) (set-tag! mode "rest"))
        ((= (tag mode) "rest")
         (let ((v (em-value f (cat4 (if (en-mode f) "R(1125,V(*)(I,V*))(" "e->funcall(e,")
                 (if (en-mode f) "" (cat (em-ref f "list") ",")) "n>" (cat4 (tag hi)
                 (cat3 "?n-" (tag hi) ":0,n>") (tag hi) (cat3 "?a+" (tag hi) ":NULL)"))))))
           (em-bind f env (tag p) v) (set-tag! mode "done") (set-tag! hi "emacs_variadic_function")))
        ((= (tag mode) "done") (em-reject f "rest") (progn0))
        (else
          (em-bind f env (tag p) (cat4 "n>" (tag hi) "?a[" (cat (tag hi) "]:NIL")))
          (when (= (tag mode) "required") (em-advance lo 1))
          (em-advance hi 1)))))
    (when (= (tag mode) "rest") (em-reject f "rest"))
    (two "" lo hi)))
(defun em-function ((form node) (f node)) node
  (let* ((ps (at form 2)) (env (node "")) (arity-pair (em-params f env ps))
         (doc (and (> (size form) 4) (begins (get form 3) "\"")))
         (start (node (if doc "4" "3"))) (interactive (node "")) (modes (node "")) (computed (node "")))
    ; Escaped names enter the Lisp reader as relocations, never C identifiers.
    (unless (and (group? ps)
                 (or (em-name? (get form 1)) (em-escaped-name f (at form 1))))
      (em-reject f "signature"))
    (while (and (< (pos start) (size form)) (= (head (at form (pos start))) "declare"))
      (when (en-mode f) (en-declaration f (at form (pos start))))
      (em-advance start 1))
    (when (and (< (pos start) (size form)) (= (head (at form (pos start))) "interactive"))
      (let ((it (at form (pos start))))
        (cond ((= (size it) 1) (set-tag! interactive "nil"))
              (else
               (if (and (en-mode f) (iv-arity (at it 1) "lispect--compute-args" 1))
                 (set-tag! computed (en-interactive f (at (at it 1) 1)))
                 (set-tag! interactive (iv-text (at it 1))))
               (when (> (size it) 2)
                 (set-tag! modes (iv-text (fold (i 2 (size it)) (xs (node "(")) (add xs (at it i)))))))))
      (em-advance start 1))
    (let ((value (if (en-mode f) (en-body f env form (pos start) arity-pair)
                   (em-seq f env form (pos start)))))
      (em-line f (cat3 "return " value ";")))
    (push! arity-pair interactive)
    (put arity-pair (if doc (get form 3) "nil")) (push! arity-pair modes)
    (when (found computed) (push! arity-pair computed))
    arity-pair))

; Emit the module ABI and a per-file constant pool. Pool values are global
; references, argument and temporary handles live in the Emacs call frame.
(defun em-header () str
  "#include <emacs-module.h>
#include <string.h>
typedef emacs_value V;
typedef emacs_env E;
#define TRUTH(x) e->is_not_nil(e,x)
int plugin_is_GPL_compatible;
static V NIL, TRUE, shorthand_reader;
#define BAD() (e->non_local_exit_check(e)!=emacs_funcall_exit_return)
#define CHECK() do{if(BAD())return NIL;}while(0)
static V call(E*e,const char*op,int n,V*args){
  V fn=e->intern(e,op); CHECK();
  return e->funcall(e,fn,n,args);
}
static V read_one(E*e,const char*s){
  V text=e->make_string(e,s,strlen(s)); CHECK();
  if(shorthand_reader)return e->funcall(e,shorthand_reader,1,&text);
  return call(e,\"read\",1,&text);
}
static V host(E*e,const char*s,V lexical){
  V form=read_one(e,s); CHECK();
  return call(e,\"eval\",2,(V[]){form,lexical});
}
static int pred(E*e,const char*s,V v){
  V r=call(e,s,1,&v);
  return !BAD() && e->is_not_nil(e,r);
}
typedef struct {
  const char *source, *name, *doc, *interactive, *modes;
  int macro;
  emacs_function fn;
  ptrdiff_t lo,hi;
  const char **literals;
  V *pool;
  const int *checks;
} Entry;
static int install(E*e, const Entry*d, int strict, V lexical){
  if(d->fn){
    int ok=1;
    for(int j=0;d->literals[j];++j){
      V val=read_one(e,d->literals[j]); if(BAD())return 1;
      d->pool[j]=val;
      if((d->checks[j]&1) && (pred(e,\"macrop\",val)||pred(e,\"special-form-p\",val)))ok=0;
      if(BAD())return 1;
      if((d->checks[j]&2) && pred(e,\"special-variable-p\",val))ok=0;
      if(BAD())return 1;
    }
    if(ok){
      for(int j=0;d->literals[j];++j){
        d->pool[j]=e->make_global_ref(e,d->pool[j]); if(BAD())return 1;
      }
      if(!d->name){
        d->fn(e,0,NULL,d->pool);
        return BAD();
      }
      V fn=e->make_function(e,d->lo,d->hi,d->fn,NULL,d->pool);
      if(BAD())return 1;
      if(d->interactive){
        V spec=read_one(e,d->interactive); if(BAD())return 1;
        e->make_interactive(e,fn,spec); if(BAD())return 1;
      }
      V name=read_one(e,d->name); if(BAD())return 1;
      V doc=read_one(e,d->doc); if(BAD())return 1;
      if(d->macro){
        V marker=e->intern(e,\"macro\"); if(BAD())return 1;
        fn=call(e,\"cons\",2,(V[]){marker,fn}); if(BAD())return 1;
      }
      call(e,\"defalias\",3,(V[]){name,fn,doc});
      if(BAD())return 1;
      if(d->modes){
        V modes=read_one(e,d->modes); if(BAD())return 1;
        V prop=e->intern(e,\"command-modes\"); if(BAD())return 1;
        call(e,\"put\",3,(V[]){name,prop,modes});
      }
      return BAD();
    }
  }
  if(strict)return 2;
  host(e,d->source,lexical);
  return BAD();
}
")
(defun em-shorthand-pairs ((src str)) str
  (let* ((p (node "0")) (prefix ";; read-symbol-shorthands: ")
         (n (bytes prefix)) (text (slice src (dt-max 0 (- (bytes src) 4096)) (bytes src))))
    (while (and (<= (+ (pos p) n) (bytes text))
                (not (and (or (= (pos p) 0) (= (byte-at text (- (pos p) 1)) 10))
                          (= (slice text (pos p) (+ (pos p) n)) prefix))))
      (em-advance p 1))
    (if (> (+ (pos p) n) (bytes text)) ""
      (let* ((start (+ (pos p) n)) (raw (slice text start (scan text start true)))
             (pairs (read-all raw)))
        (require (and (= (size pairs) 1) (group? (at pairs 0))) "invalid shorthands")
        (each (at pairs 0) (lambda ((pair node)) unit
          (require (and (group? pair) (= (size pair) 3) (= (get pair 0) "\"") (= (get pair 1) ".")
                        (= (get pair 2) "\"")) "invalid shorthand pair")))
        (repl-source pairs)))))
(defun em-shorthands ((src str)) str
  (let ((pairs (em-shorthand-pairs src)))
    (if (= pairs "") ""
      (cat3 "shorthand_reader=read_one(e,"
        (em-string (cat3 "(lambda (text) (let ((read-symbol-shorthands '" pairs ")) (read text)))"))
        "); if(BAD())return 1;\n"))))
(defun em-loader ((strict bool) (lexical bool) (reader str)) str
  (cat4 (cat3 "int emacs_module_init(struct emacs_runtime *r){
  if(r->size < sizeof(*r))return 1;
  E*e=r->get_environment(r);
  if(e->size<sizeof(struct emacs_env_28))return 1;
  NIL=e->make_global_ref(e,e->intern(e,\"nil\"));
  TRUE=e->make_global_ref(e,e->intern(e,\"t\"));
  if(BAD())return 1;
  " reader "for(const Entry*d=entries;d->source;++d){
    int status=install(e,d,") (if strict "1," "0,") (if lexical "TRUE" "NIL")
  ");
    if(status)return status;
  }
  return 0;
}
"))
(defun em-emit-fn ((f node) (id str)) str
  (cat (join (at f 7) "")
    (cat4 (cat4 "static V f" id "(E*e,ptrdiff_t n,V*a,void*data){V*k=data; V v[" (decimal (+ 1 (pos f))))
          "];\n" (join (at f 0) "\n") "\n}\n")))
(defun em-table ((f node) (form node) (id str) (ps node)) str
  (let ((lits (node "")) (flags (node "")))
    (each (at f 1) (lambda ((k node)) unit
      (put lits (em-string (tag k)))
      (put flags (decimal (+ (if (found (lookup (at f 2) (tag k))) 1 0)
                             (if (found (lookup (at f 3) (tag k))) 2 0))))))
    (put lits "NULL") (put flags "0")
    (let ((fields (node "")))
      (put fields (if (em-directive? (head form)) "NULL" (em-string (get form 1))))
      (put fields (em-string (get ps 3)))
      (put fields (if (= (get ps 2) "") "NULL" (em-string (get ps 2))))
      (put fields (if (or (< (size ps) 5) (= (get ps 4) "")) "NULL" (em-string (get ps 4))))
      (put fields (if (= (head form) "defmacro") "1" "0"))
      (put fields (cat "f" id)) (put fields (get ps 0)) (put fields (get ps 1))
      (put fields (cat3 "(const char*[]){" (join lits ",") "}"))
      (put fields (cat3 "(V[" (decimal (size lits)) "]){0}"))
      (put fields (cat3 "(const int[]){" (join flags ",") "}"))
      (join fields ","))))
(defun em-lexical ((s str)) bool
  (let* ((head-line (slice s 0 (scan s 0 true))) (parts (node "")))
    (fold (i 0 (bytes head-line)) (n 0)
      (when (> (byte-at head-line i) 32) (put parts (slice head-line i (+ 1 i)))) 0)
    (repl-contains (join parts "") "lexical-binding:t")))
(defun em-directive? ((op str)) bool
  (or (= op "provide") (= op "require") (= op "put") (= op "add-hook")
      (= op "autoload") (= op "defalias") (= op "define-key") (= op "setq")
      (= op "custom-autoload") (= op "register-definition-prefixes")
      (= op "make-obsolete") (= op "make-obsolete-variable")))
(defun em-top ((x node) (f node)) node
  (let ((v (em-expr f (node "") x)))
    (em-line f (cat3 "return " v ";"))
    (add (add (two "" (node "0") (node "0")) (node "")) (node "nil"))))
(defun em-unit ((s str) (stats node) (strict bool) (report bool)) str
  (let* ((forms (em-forms s)) (lexical (em-lexical s)) (defs (node "")) (entries (node ""))
         (total (node "0")) (native (node "0")) (direct (node "0")))
    (each forms (lambda ((entry node)) unit
      (let* ((x (at entry 0)) (id (decimal (size entries))) (f (em-frame id))
             (fun (and (= (head x) "defun") (>= (size x) 4)))
             (extra (and (or (= (head x) "defmacro") (= (head x) "defsubst")) (>= (size x) 4)))
             (ps (progn
                   (when (em-captures? x) (set-tag! (at f 6) "cells"))
                   (cond ((and lexical (or fun extra)) (em-function x f))
                       ((and lexical (em-directive? (head x))) (em-top x f))
                       (else (node "")))))
             (ok (and (> (size ps) 0) (not (found (at f 4))))))
        (when fun
          (em-advance total 1)
          (when report (print (cat4 (if ok "candidate" "host") "\t" (get x 1)
                              (cat "\t" (if lexical (get f 4) "dynamic-binding"))))))
        (when ok (em-advance (if fun native direct) 1) (push! defs (node (if report "" (em-emit-fn f id)))))
        (when strict (require ok (cat "E_EMACS: host form required: " (if fun (get x 1) (head x)))))
        (put entries (if report "" (cat4 "{" (em-string (tag entry))
                    (if ok (cat "," (em-table f x id ps)) "") "},"))))))
    (put stats (decimal (size entries))) (put stats (tag total)) (put stats (tag native))
    (put stats (decimal (- (pos total) (pos native))))
    (put stats (decimal (- (- (size entries) (pos total)) (pos direct)))) (put stats (tag direct))
    (cat4 (em-header) (join defs "") (cat3 "static const Entry entries[]={\n" (join entries "\n") "\n{0}};\n")
      (em-loader strict lexical (em-shorthands s)))))
(defun em-build ((source str) (output str) (include str) (code str) (opt str)) unit
  (require (and (/= output source) (dialect-suffix output ".dylib")) "expected distinct .dylib output")
  (let ((cmd (node "clang")))
    (put cmd "-arch") (put cmd "arm64") (put cmd "-std=c11") (put cmd "-dynamiclib")
    (put cmd opt) (put cmd "-I") (put cmd include)
    (put cmd "-x") (put cmd "c") (put cmd "-") (put cmd "-o") (put cmd output)
    (let ((r (run-process cmd code)))
      (console "stderr" (get r 1))
      (require (= (tag r) "0") "E_EMACS: module build failed"))))
(defun em-main () unit
  (require (>= (argc) 2) "usage: lispect-emacs report|emit|build|mixed FILE.el [OUT.dylib INCLUDE [-O0]]")
  (let* ((op (arg 0)) (src (arg 1)) (stats (node "")) (report (= op "report")))
    (diagnostic-at src 0 false)
    (let ((code (em-unit (read-file src) stats (= op "build") report)))
      (cond ((= op "emit") (write code))
            (report (print (join stats "\t")))
            (else
              (require (and (or (= op "build") (= op "mixed")) (>= (argc) 4)) "bad module command")
              (em-build src (arg 2) (arg 3) code (if (and (= (argc) 5) (= (arg 4) "-O0")) "-O0" "-O2"))
              (print (cat3 src "\t" (join stats "\t"))))))))
(defun em-cli () unit
  (if (and (> (argc) 0) (en-check-mode)) (en-check-main)
  (if (and (> (argc) 0) (or (= (arg 0) "eln-batch") (= (arg 0) "eln-library-batch"))) (en-batch-files)
  (if (and (> (argc) 0) (= (arg 0) "abi"))
    (print (en-abi-id (en-probe (en-target))))
  (if (and (> (argc) 0) (or (= (arg 0) "eln") (= (arg 0) "eln-strict") (= (arg 0) "eln-preload") (= (arg 0) "eln-library")
                              (= (arg 0) "emit-eln") (= (arg 0) "report-eln")))
    (en-main) (em-main))))))
(em-cli)
