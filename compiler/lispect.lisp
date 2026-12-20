; Lispect compiler. Primitive rows give source name, runtime name, return
; type, then argument types. Only this table may select a C runtime symbol.
(defun builtins () str
  "(+ add i64 i64 i64) (- sub i64 i64 i64) (* mul i64 i64 i64)
   (/ div i64 i64 i64) (rem rem i64 i64 i64)
   (< lt bool i64 i64) (> gt bool i64 i64)
   (<= le bool i64 i64) (>= ge bool i64 i64) (not not bool bool)
   (logand band i64 i64 i64) (logior bor i64 i64 i64)
   (logxor xor i64 i64 i64) (shr shr i64 i64 i64) (shl shl i64 i64 i64)
   (argc argc i64) (arg arg str i64) (arg-int argint i64 i64)
   (arg-int-or argor i64 i64 i64) (assert assert unit bool)
   (cons cons list i64 list) (car car i64 list) (cdr cdr list list)
   (endp endp bool list) (length length i64 list)
   (node node node str) (tag tag str node) (set-tag! retag unit node str)
   (size size i64 node) (at at node node i64) (same-node? same bool node node)
   (push! push unit node node) (set-at! set unit node i64 node)
   (join join str node str) (cat cat str str str)
   (byte-at byte i64 str i64) (bytes bytes i64 str) (slice slice str str i64 i64)
   (lower lower str str) (decimal decimal str i64) (integer integer i64 str)
   (integer? numeric bool str) (read-file read str str)
   (write write unit str) (error error unit str)
   (gc gc unit) (gc-live live i64) (gc-count cycles i64)
   (probe-z3 probe str str) (root20 root20 i64 i64) (z3-query z3 str str) (native-build build unit str str str) (native-run run unit str i64)
   (native-assemble assemble bool str str str str (fn (i64) i64))
   (native-step step i64 i64 i64 i64) (native-arm64? isarm bool)
   (run-process process node node str) (console console str str str)
   (diagnostic-at location unit str i64 bool)")

(defun cat3 ((a str) (b str) (c str)) str (cat a (cat b c)))
(defun cat4 ((a str) (b str) (c str) (d str)) str (cat (cat a b) (cat c d)))
(defun fail ((msg str)) node (error msg) (node ""))
(defun add ((xs node) (x node)) node (push! xs x) xs)
(defun one ((key str) (x node)) node (add (node key) x))
(defun two ((key str) (x node) (y node)) node (add (one key x) y))
(defun get ((x node) (i i64)) str (tag (at x i)))
(defun put ((x node) (s str)) unit (push! x (node s)))
(defun each ((xs node) (visit (fn (node) unit))) unit
  (fold (i 0 (size xs)) (state 0) (funcall visit (at xs i)) 0)
  (progn0))
(defun progn0 () unit (assert true))
(defun require ((ok bool) (msg str)) unit (if ok (progn0) (error msg)))
(defun missing () node (node ""))
(defun found ((x node)) bool (not (= (tag x) "")))
(defun lookup ((xs node) (key str)) node
  (fold (i 0 (size xs)) (best (missing))
    (if (= (get xs i) key) (at xs i) best)))
(defun copy ((xs node)) node
  (let* ((out (node (tag xs))))
    (each xs (lambda ((x node)) unit (push! out x)))
    out))

; Reader. The cursor is a mutable byte offset. List nodes are tagged "(",
; string nodes carry an unmodified byte string in child zero.
(defun pos ((p node)) i64 (integer (tag p)))
(defun move ((p node) (i i64)) unit (set-tag! p (decimal i)))
(defun peek ((s str) (i i64)) i64
  (if (< i (bytes s)) (byte-at s i) -1))
(defun delimiter ((b i64)) bool
  (or (<= b 32) (= b 40) (= b 41) (= b 34) (= b 59) (= b 39) (= b 96) (= b 44)))
(defun unescape ((b i64)) str
  (cond ((= b 110) "\n") ((= b 116) "\t") ((= b 114) "\r")
        ((= b 34) "\"") ((= b 92) "\\")
        (else (error "bad string escape") "")))
(defun read-string ((s str) (p node) (out node)) node
  (while (not (= (peek s (pos p)) 34))
    (let* ((i (pos p)) (b (peek s i)))
      (require (>= b 0) "E_INCOMPLETE: unclosed string")
      (if (= b 92)
        (progn (put out (unescape (peek s (+ i 1)))) (move p (+ i 2)))
        (progn
          (while (let* ((c (peek s (pos p)))) (and (>= c 0) (not (= c 34)) (not (= c 92))))
            (move p (+ 1 (pos p))))
          (put out (slice s i (pos p)))))))
  (move p (+ 1 (pos p)))
  (one "\"" (node (join out ""))))
(defun scan ((s str) (i i64) (comment bool)) i64
  (let* ((p (node (decimal i))))
    (while (let* ((b (peek s (pos p))))
             (and (>= b 0) (not (if comment (= b 10) (delimiter b)))))
      (invariant (and (integer? (tag p))
                      (>= (integer (tag p)) i)
                      (<= (integer (tag p)) (bytes s))))
      (decreases (- (bytes s) (integer (tag p))))
      (move p (+ 1 (pos p))))
    (pos p)))
(defun skip ((s str) (i i64)) i64
  (let* ((p (node (decimal i))))
    (while (let* ((b (peek s (pos p)))) (and (>= b 0) (or (<= b 32) (= b 59))))
      (move p (if (= (peek s (pos p)) 59) (scan s (pos p) true) (+ 1 (pos p)))))
    (pos p)))
(defun read-one ((s str) (p node) (depth i64)) node
  (let* ((i (skip s (pos p))) (b (peek s i)))
    (require (< depth 128) "reader nesting exceeds 128")
    (require (and (>= b 0) (not (= b 41))) (cat "expected expression at byte " (decimal i)))
    (move p (+ i 1))
    (cond ((= b 40) (read-many s p (+ depth 1) (node "(")))
          ((= b 34) (read-string s p (node "")))
          ((or (= b 39) (= b 96) (= b 44))
           (two "(" (node (cond ((= b 39) "quote") ((= b 96) "quasiquote") (else "unquote")))
             (read-one s p (+ depth 1))))
          (else (let* ((end (scan s i false)))
                  (require (not (= b 64)) "reserved generated name")
                  (move p end) (node (lower (slice s i end))))))))
(defun read-many ((s str) (p node) (depth i64) (out node)) node
  (move p (skip s (pos p)))
  (while (let* ((b (peek s (pos p)))) (and (>= b 0) (not (= b 41))))
    (push! out (read-one s p depth))
    (move p (skip s (pos p))))
  (if (= (peek s (pos p)) -1)
    (require (= depth 0) "E_INCOMPLETE: unclosed list")
    (progn (require (> depth 0) (cat "unexpected ) at byte " (tag p)))
           (move p (+ (pos p) 1))))
  out)
(defun read-all ((s str)) node
  (let* ((start (if (and (= (peek s 0) 35) (= (peek s 1) 33)) (scan s 0 true) 0)))
    (read-many s (node (decimal start)) 0 (node "("))))
(defun group? ((x node)) bool (= (tag x) "("))
(defun head ((x node)) str (if (and (group? x) (> (size x) 0)) (get x 0) ""))
(defun arity ((x node) (n i64)) unit
  (require (= (size x) (+ n 1)) (cat "E_ARITY: wrong arity for " (head x))))

; Type syntax is retained as a tree so higher-order results stay typed.
(defun scalar? ((s str)) bool
  (or (= s "str") (= s "node") (= s "bool") (= s "unit") (= s "i64") (= s "list")))
(defun type-name ((t node)) str
  (if (scalar? (tag t)) (tag t)
    (let* ((parts (node "")))
      (require (and (= (head t) "fn") (= (size t) 3) (group? (at t 1))) "invalid type")
      (each (at t 1) (lambda ((x node)) unit (put parts (type-name x))))
      (cat4 "(fn (" (join parts " ") ") " (cat (type-name (at t 2)) ")")))))
(defun check-type ((t node)) unit (type-name t) (progn0))
(defun expect ((v node) (ty node)) unit
  (let* ((actual (type-name (at v 0))) (wanted (type-name ty)))
    (require (= actual wanted) (cat4 "E_TYPE: expected " wanted ", got " actual))))
(defun symbol? ((s str)) bool
  (and (> (bytes s) 0) (not (integer? s))
       (not (or (= s "true") (= s "false") (= s "nil") (= s "result")))
       (fold (i 0 (bytes s)) (ok true)
        (let* ((c (byte-at s i)))
          (and ok (or (and (>= c 97) (<= c 122)) (= c 95)
            (and (> i 0) (or (and (>= c 48) (<= c 57)) (= c 33) (= c 63)
              (= c 45) (= c 43) (= c 42) (= c 47) (= c 60) (= c 61) (= c 62)))))))))
(defun name-ok ((s str)) unit (require (or (= (peek s 0) 64) (symbol? s)) (cat "invalid identifier " s)))
(defun signature ((ps node) (ret node)) node
  (let* ((types (node "(")) (seen (node "")))
    (require (group? ps) "expected parameter list")
    (each ps (lambda ((p node)) unit
      (require (and (group? p) (= (size p) 2)) "E_SYNTAX: expected (name type)")
      (name-ok (get p 0))
      (require (not (found (lookup seen (get p 0)))) "duplicate parameter")
      (push! seen (at p 0)) (push! types (at p 1))))
    (add (two "(" (node "fn") types) ret)))
; Generated names alone enter C. Escape every literal byte, including '?'.
(defun octal ((n i64)) str (decimal (logand n 7)))
(defun c-string ((s str)) str
  (let* ((parts (node "")))
    (fold (i 0 (bytes s)) (dummy 0)
      (let* ((b (byte-at s i)))
        (put parts (cat4 "\\" (octal (shr b 6)) (octal (shr b 3)) (octal b))) 0))
    (cat3 "lit(\"" (join parts "") "\")")))

; Module slots hold builtins, named functions, declarations and bodies.
; Frame slots hold the module, statement buffer and lexical bindings.
; A compiled expression pairs a C slot name with its static type.
(defun line ((f node) (s str)) unit (put (at f 1) s))
(defun scope ((f node)) node (at f 2))
(defun local ((f node) (name str) (v node)) unit (push! (scope f) (one name v)))
(defun fresh ((f node) (ty node)) node
  (let* ((s (cat3 "s[" (tag f) "]")))
    (move f (+ (pos f) 1)) (one s ty)))
(defun store ((f node) (dst node) (rhs str)) unit (line f (cat4 (tag dst) "=" rhs ";")))
(defun value ((f node) (ty node) (rhs str)) node
  (let* ((dst (fresh f ty))) (store f dst rhs) dst))
(defun scalar ((f node) (ty str) (rhs str)) node (value f (node ty) rhs))
(defun literal ((f node) (x node)) node
  (let* ((s (tag x)))
    (cond ((= s "\"") (arm-string f (get x 0)))
          ((= s "true") (arm-number f "bool" 1))
          ((= s "false") (arm-number f "bool" 0))
          ((= s "nil") (arm-number f "list" 0))
          ((integer? s) (arm-number f "i64" (integer s)))
          (else (let* ((binding (lookup (scope f) s)))
            (require (or (found binding) (symbol? s) (= (peek s 0) 64) (= s "result")) "E_SYNTAX: invalid literal")
            (require (found binding) (cat "E_NAME: unbound variable " s))
            (at binding 0))))))
; Clear temporary roots as soon as a discarded expression or lexical scope
; finishes. A returned value gets a slot outside the discarded interval.
(defun release ((f node) (base i64)) unit
  (if (< base (pos f))
    (progn (arm-clear f base)
      (line f (cat4 "clear(s+" (decimal base) "," (cat (decimal (- (pos f) base)) ");"))))
    (progn0)))
(defun sequence ((f node) (x node) (start i64) (tail node)) node
  (require (< start (size x)) "missing body")
  (fold (i start (- (size x) 1)) (unused 0)
    (let* ((base (pos f))) (script-where (at f 0) x (at x i)) (expr f (at x i)) (release f base) 0))
  (expr-at f (at x (- (size x) 1)) tail))
(defun branch ((f node) (x node) (tail node)) node
  (arity x 3)
  (let* ((test (expr f (at x 1))))
    (expect test (node "bool"))
    (line f (cat3 "if(" (tag test) ".n){"))
    (let* ((skip (arm-test f test false)) (yes (expr-at f (at x 2) tail)) (out (fresh f (at yes 0))))
      (store f out (tag yes)) (arm-copy f out yes) (line f "}else{")
      (let* ((done (arm-hole f)) (patched (arm-here f skip)) (no (expr-at f (at x 3) tail)))
        (expect no (at yes 0)) (store f out (tag no)) (arm-copy f out no) (arm-here f done) (line f "}") out))))
(defun cond-tree ((x node) (i i64)) node
  (require (< i (size x)) "cond needs else")
  (let* ((clause (at x i)) (body (one "(" (node "progn"))))
    (require (and (group? clause) (>= (size clause) 2)) "bad cond clause")
    (fold (j 1 (size clause)) (dst body) (add dst (at clause j)))
    (if (= (+ i 1) (size x))
      (progn (require (= (head clause) "else") "cond needs else") body)
      (add (add (two "(" (node "if") (at clause 0)) body) (cond-tree x (+ i 1))))))
(defun bind-form ((f node) (x node) (serial bool) (tail node)) node
  (let* ((outer (scope f)) (inner (copy outer)) (pairs (at x 1)) (seen (node ""))
         (dest (fresh f (missing))) (base (pos f)))
    (require (group? pairs) "expected bindings")
    (each pairs (lambda ((pair node)) unit
      (require (and (group? pair) (= (size pair) 2)) "expected binding")
      (let* ((key (get pair 0)) (v (expr f (at pair 1))))
        (name-ok key)
        (require (or serial (not (found (lookup seen key)))) "duplicate binding")
        (put seen key)
        (push! inner (one key v))
        (if serial (set-at! f 2 inner) (progn0)))))
    (set-at! f 2 inner)
    (let* ((out (sequence f x 2 tail)))
      (store f dest (tag out)) (arm-copy f dest out) (set-at! dest 0 (at out 0))
      (release f base) (set-at! f 2 outer) dest)))

; Parallel reduction analysis. Only total scalar operations can enter a
; worker. In particular, a call through a closure may allocate or fail.
(defun scalar-op? ((op str)) bool
  (or (= op "if") (= op "+") (= op "-") (= op "*") (= op "=") (= op "/=")
      (= op "<") (= op "<=") (= op ">") (= op ">=") (= op "and") (= op "or")
      (= op "not") (= op "logand") (= op "logior") (= op "logxor")
      (= op "shl") (= op "shr") (= op "root20")))
(defun independent? ((x node) (acc str)) bool
  (cond ((not (group? x))
         (not (or (= (tag x) acc) (= (tag x) "\"") (= (tag x) "nil"))))
        ((or (= (head x) "let") (= (head x) "let*"))
         (and (safe-bindings? x acc) (independent? (at x 2) acc)))
        (else (and (scalar-op? (head x))
          (fold (i 1 (size x)) (ok true) (and ok (independent? (at x i) acc)))))))
(defun safe-bindings? ((x node) (acc str)) bool
  (and (= (size x) 3) (group? (at x 1))
    (fold (i 0 (size (at x 1))) (ok true)
      (let* ((pair (at (at x 1) i)))
        (and ok (group? pair) (= (size pair) 2) (not (= (head pair) acc))
             (independent? (at pair 1) acc))))))
(defun reduction ((body node) (acc str)) str
  (let* ((op (head body)))
    (cond
      ((or (= op "let") (= op "let*"))
        (if (safe-bindings? body acc) (reduction (at body 2) acc) ""))
      ((and (= (size body) 3)
         (or (= op "+") (= op "*") (= op "logand") (= op "logior") (= op "logxor"))
         (or (and (= (get body 1) acc) (independent? (at body 2) acc))
             (and (= (get body 2) acc) (independent? (at body 1) acc)))) op)
      (else ""))))
(defun scalar-scope? ((f node) (body node)) bool
  (fold (i 0 (size (scope f))) (safe true)
    (let* ((b (at (scope f) i)) (ty (get (at b 0) 0)))
      (and safe (or (= ty "i64") (= ty "bool") (not (mentions? body (tag b))))))))
(defun worker-code ((f node) (x node) (body node) (op str) (captures node)) str
  (let* ((m (at f 0)) (w (add (two "0" m (node "")) (node "")))
         (small (and (> (size m) 6) (same-node? body (at m 6))))
         (name (cat "reduce" (decimal (size (at m 3)))))
         (decl (cat3 "static void *" name "(void *ptr)"))
         (id (cond ((= op "*") "1") ((= op "logand") "-1") (else "0"))))
    (set-tag! m "parallel")
    (each (scope f) (lambda ((b node)) unit
      (if (mentions? body (tag b))
        (progn
          (local w (tag b) (one (cat3 (if small "w_num(task->env[" "task->env[") (decimal (size captures)) (if small "].n)" "]")) (at (at b 0) 0)))
          (push! captures (at b 0)))
        (progn0))))
    (local w (head (at x 1)) (one "idx" (node "i64")))
    (local w (head (at x 2)) (one "sum" (node "i64")))
    (line w (cat3 "V sum=num(" id ");"))
    (line w "for(V idx=num(task->lo); idx.n<task->hi; ++idx.n){")
    (let* ((step (expr w body)))
      (expect step (node "i64"))
      (line w (cat3 "sum=" (tag step) ";}")))
    (line w "task->value=sum.n; return NULL;}")
    (if small
      (let* ((lines (at w 1)))
        (fold (i 0 (size lines)) (n 0)
          (set-at! lines i (node (word-line (get lines i)))) 0)
        (progn0))
      (progn0))
    (put (at m 3) (cat4 decl (if small "{Task *task=ptr; W s[" "{Task *task=ptr; V s[") (tag w) (cat "]={0};\n" (join (at w 1) "\n"))))
    name))
(defun parallel-fold ((f node) (x node) (body node) (op str) (lo node) (hi node) (acc node)) unit
  (let* ((m (at f 0)) (jobs (get m 5)) (captures (node ""))
         (worker (worker-code f x body op captures))
         (combine (get (lookup (at m 0) op) 0)))
    (line f (cat4 "if(" (tag lo) ".n<" (cat (tag hi) ".n){")))
    (line f (cat4 "uint64_t len=(uint64_t)" (tag hi) ".n-(uint64_t)" (cat (tag lo) ".n;")))
    (line f (cat3 "Task tasks[" jobs (if (mentions? body "root20")
      "]; uint64_t limit=len/16384;" "]; uint64_t limit=len/262144;")))
    (line f (cat4 "unsigned n=limit<" jobs " ? (limit?limit:1) : " (cat jobs ";")))
    (line f (cat3 "const V *env=" (c-array captures) ";"))
    (line f (cat3 "uint64_t stride=len/n, start=(uint64_t)" (tag lo) ".n;"))
    (line f "for(unsigned j=0;j<n;++j){tasks[j].env=env;tasks[j].lo=start;")
    (line f (cat3 "tasks[j].hi=(j+1==n)?" (tag hi) ".n:(int64_t)(start+=stride);}"))
    (line f (cat3 "dispatch(" worker ",tasks,n);"))
    (line f (cat4 "for(unsigned j=0;j<n;++j)" (tag acc) "="
      (cat4 combine "(" (tag acc) ",num(tasks[j].value));}")))))
(defun fold-form ((f node) (x node)) node
  (let* ((range (at x 1)) (seed (at x 2)) (outer (scope f)))
    (require (and (group? range) (= (size range) 3) (group? seed) (= (size seed) 2)) "bad fold")
    (name-ok (head range)) (name-ok (head seed))
    (require (not (= (head seed) (head range))) "fold name collision")
    (let* ((lo (expr f (at range 1))) (hi (expr f (at range 2)))
           (init (expr f (at seed 1))) (ty (at init 0))
           (i (scalar f "i64" (tag lo))) (acc (value f ty (tag init)))
           (has-inv (and (> (size x) 3) (= (head (at x 3)) "invariant")))
           (start (if has-inv 4 3))
           ; A single chunk uses the same private, allocation-free frame.
           ; Keeping these temporaries off the GC stack lets Clang promote them.
           (op (if (and (not (arm? f)) (= (tag ty) "i64")
                        (= (size x) (+ start 1)) (scalar-scope? f (at x start)))
                   (reduction (at x start) (head seed)) "")))
      (expect lo (node "i64")) (expect hi (node "i64"))
      (set-at! f 2 (copy outer))
      (arm-copy f i lo) (arm-copy f acc init)
      (local f (head range) i) (local f (head seed) acc)
      (if has-inv (obligation f (at x 3) "bool" false) (progn0))
      (if (= op "")
        (progn
          (line f (cat4 "for(;" (tag i) ".n<" (cat4 (tag hi) ".n;" (tag i) ".n++){")))
          (let* ((begin (arm-mark f)) (end (arm-loop f i hi)) (step (sequence f x start (missing))))
            (expect step ty) (store f acc (tag step)) (arm-copy f acc step) (arm-next f i begin end))
          (line f "}") (set-at! f 2 outer))
        (progn (set-at! f 2 outer) (parallel-fold f x (at x start) op lo hi acc)))
      acc)))

(defun bool-chain ((f node) (x node) (all bool) (tail node)) node
  (let* ((out (arm-number f "bool" (if all 1 0))))
    (fold (i 1 (size x)) (dst out)
      (line f (cat4 "if(" (if all "" "!") (tag dst) ".n){"))
      (let* ((skip (arm-test f dst (not all)))
             (v (expr-at f (at x i) (if (= (+ i 1) (size x)) tail (missing)))))
        (expect v (node "bool")) (store f dst (tag v)) (arm-copy f dst v) (arm-here f skip))
      (line f "}") dst)
    out))

; Closure conversion. Generate an ordinary function for each lambda, with a
; hidden environment. Values in a capture vector are traced by the collector.
(defun c-array ((vs node)) str
  (if (= (size vs) 0) "NULL" (cat3 "(V[]){" (join vs ",") "}")))
; Conservative syntactic use test. A shadowed occurrence can keep an extra
; binding alive but an unused variable never needs a capture slot.
(defun mentions? ((x node) (key str)) bool
  (if (group? x)
    (fold (i 0 (size x)) (yes false) (or yes (mentions? (at x i) key)))
    (= (tag x) key)))
(defun lambda-form ((f node) (x node)) node
  (let* ((m (at f 0)) (ps (at x 1)) (sig (signature ps (at x 2)))
         (name (cat "lambda" (decimal (size (at m 2))))) (captures (node "")) (bindings (node "")))
    (check-type sig)
    (each (scope f) (lambda ((b node)) unit
      (if (or (> (size (at m 4)) 0) (mentions? x (tag b)))
        (progn (push! bindings b) (push! captures (at b 0)))
        (progn0))))
    (emit-function m name ps (at x 2) x 3 bindings)
    (arm-call f (value f sig (cat4 "closure(" name "," (cat4 (decimal (size captures)) "," (c-array captures) ")")))
              "closure" name captures)))
(defun call-args ((f node) (x node) (start i64) (types node)) node
  (let* ((vs (node "")))
    (require (= (- (size x) start) (size types)) (cat "E_ARITY: wrong arity for " (head x)))
    (fold (i 0 (size types)) (dst vs)
      (let* ((v (expr f (at x (+ i start)))))
        (expect v (at types i)) (add dst v))) vs))
(defun invoke ((f node) (x node)) node
  (let* ((fnval (expr f (at x 1))) (sig (at fnval 0)) (v (tag fnval)))
    (require (= (head sig) "fn") "funcall requires a closure")
    (let* ((args (call-args f x 2 (at sig 1))))
      (arm-call f (value f (at sig 2) (cat4 v ".o->code(" v (cat3 "," (c-array args) ")")))
                "indirect" v args))))
(defun equal-form ((f node) (x node)) node
  (arity x 2)
  (let* ((a (expr f (at x 1))) (b (expr f (at x 2))) (ty (at a 0))
         (op (if (= (tag ty) "str") "p_streq(" "p_eq(")))
    (require (or (= (tag ty) "str") (= (tag ty) "bool") (= (tag ty) "i64")) "bad equality type")
    (expect b ty)
    (let* ((rhs (cat4 op (tag a) "," (cat (tag b) ")"))))
      (let ((dst (scalar f "bool" (if (= (head x) "=") rhs (cat3 "p_not(" rhs ")")))))
        (when (arm? f)
          (arm-primitive f dst (if (= (tag ty) "str") "p_streq" "p_eq") (two "" a b))
          (when (= (head x) "/=") (arm-primitive f dst "p_not" (one "" dst))))
        dst))))
(defun output ((f node) (v node)) node
  (let* ((ty (tag (at v 0)))
         (op (cond ((= ty "str") "print") ((= ty "i64") "showint")
                   ((= ty "list") "showlist") ((= ty "bool") "showbool")
                   ((= ty "unit") "showunit") ((= ty "node") "shownode") (else "showfn"))))
    (arm-prim-value f "unit" (cat "p_" op) (one "" v))))
; Module declarations are immutable after the first pass. Preserve the
; order within each bucket so full-name comparisons still resolve shadows.
(defun name-bucket ((table node) (key str)) node
  (at table (fold (i 0 (bytes key)) (h 0)
              (logand (+ (* h 33) (byte-at key i)) 255))))
(defun name-index ((keys node)) node
  (let ((table (fold (i 0 256) (t (node "")) (add t (node "")))))
    (each keys (lambda ((b node)) unit (push! (name-bucket table (tag b)) b)))
    table))
(defun named-lookup ((table node) (key str)) node (lookup (name-bucket table key) key))
; The caller's argument vector is neither owned nor traced by this frame.
; Stage all arguments before changing a, including bare parameter references.
; A private suffix of s holds the next iteration's roots across allocations.
(defun self-jump ((f node) (x node) (tail node)) node
  (let* ((binding (named-lookup (at (at f 0) 7) (head x))) (sig (at binding 1))
         (args (call-args f x 1 (at sig 1))) (staged (node "")))
    (each args (lambda ((v node)) unit
      (let ((tmp (value f (at v 0) (tag v))))
        (arm-copy f tmp v) (push! staged tmp))))
    (line f "a=next;")
    (put tail (decimal (arm-mark f)))
    (when (arm? f) (arm-word f 0) (arm-word f 0))
    (fold (i 0 (size staged)) (n 0)
      (let ((dst (node (cat3 "a[" (decimal i) "]"))) (v (at staged i)))
        (store f dst (tag v)) (arm-copy f dst v) 0))
    (release f 0)
    (line f "goto tail;") (arm-back f (pos (at tail 0)))
    ; Unreachable, but enclosing joins still need a typed location.
    (fresh f (at sig 2))))

(defun ordinary ((f node) (x node)) node
  (let* ((m (at f 0)) (op (head x)) (binding (named-lookup (at m 7) op)))
    (require (/= op "\"") "E_SYNTAX: expected operator")
    (require (found binding) (cat "E_NAME: unknown function " op))
    (let* ((sig (at binding 1)) (args (call-args f x 1 (at sig 1)))
           (prim (= (size binding) 2)) (params (if prim (join args ",") (cat "num(0)," (c-array args)))))
      (let ((dst (value f (at sig 2) (cat4 (get binding 0) "(" params ")"))))
        (if prim
          (progn (arm-primitive f dst (get binding 0) args) dst)
          (arm-call f dst "direct" (get binding 0) args))))))

(defun arithmetic ((f node) (x node)) node
  (let* ((mul (= (head x) "*")) (op (if mul "p_mul(" "p_add(")))
    (fold (i 1 (size x)) (a (arm-number f "i64" (if mul 1 0)))
      (let* ((b (expr f (at x i))))
        (expect b (node "i64"))
        (let ((dst (scalar f "i64" (cat4 op (tag a) "," (cat (tag b) ")")))))
          (when (arm? f) (arm-primitive f dst (if mul "p_mul" "p_add") (two "" a b))) dst)))))
(defun list-form ((f node) (x node) (start i64) (quoted bool)) node
  (let* ((elems (node "")))
    (require (group? x) "quote expects an integer list")
    (fold (i start (size x)) (vs elems)
      (require (or (not quoted) (integer? (get x i))) "quoted lists contain integers")
      (let* ((v (expr f (at x i)))) (expect v (node "i64")) (add vs v)))
    (fold (i 0 (size elems)) (xs (arm-number f "list" 0))
      (arm-prim-value f "list" "p_cons" (two "" (at elems (- (- (size elems) i) 1)) xs)))))
(defun guard-form ((f node) (x node) (tail node)) node
  (let* ((test (expr f (at x 1))))
    (expect test (node "bool"))
    (line f (cat4 "if(" (if (= (head x) "unless") "!" "") (tag test) ".n){"))
    (let ((skip (arm-test f test (= (head x) "unless")))) (sequence f x 2 tail) (arm-here f skip)) (line f "}") (arm-number f "unit" 0)))

; Contract expressions can read heap state. Safety of partial reads is a proof obligation.
(defun total ((x node) (callbacks bool)) unit
  (if (and (group? x) (> (size x) 0))
    (let* ((op (head x)))
      (cond ((or (= op "let") (= op "let*"))
             (each (at x 1) (lambda ((b node)) unit (total (at b 1) callbacks)))
             (fold (i 2 (size x)) (dummy 0) (total (at x i) callbacks) 0) (progn0))
            ((= op "cond") (total (cond-tree x 1) callbacks))
            (else
              (require (or (and callbacks (= op "funcall")) (scalar-op? op)
                           (= op "progn") (= op "length") (= op "endp") (= op "implies")
                           (= op "tag") (= op "size") (= op "at") (= op "same-node?") (= op "argc")
                           (= op "integer") (= op "integer?") (= op "bytes")
                           (= op "cat") (= op "decimal") (= op "slice") (= op "byte-at"))
                (cat "E_EFFECT: invalid contract operator " op))
              (fold (i 1 (size x)) (dummy 0) (total (at x i) callbacks) 0)
              (progn0))))
    (progn0)))
(defun check-observer ((f node) (x node) (callbacks bool)) unit
  (let* ((m (at f 0)))
    (require (not (and (mentions? x "size")
        (or (found (lookup (at m 1) "size")) (found (lookup (at m 4) "size")))))
      "E_EFFECT: shadowed size in observation"))
  (total x callbacks))
(defun obligation ((f node) (clause node) (ty str) (runtime bool)) unit
  (arity clause 1)
  (check-observer f (at clause 1) (= (head clause) "ensures"))
  ; Typecheck proof-only expressions in a detached statement buffer.
  (let* ((scratch (add (two (tag f) (at f 0) (node "")) (scope f))))
    (let* ((v (expr (if runtime f scratch) (at clause 1))))
    (expect v (node ty))
    (when runtime (arm-guard f v (= (head clause) "requires")))
    (if runtime (line f (cat4 "if(!" (tag v) ".n)LP_FAIL(" (cat (c-string (cat (head clause) " failed")) ");")))
      (progn0)))))
(defun clause? ((op str)) bool
  (or (= op "requires") (= op "ensures") (= op "decreases") (= op "emits")))
(defun body-value ((f node) (x node) (start i64) (tail node)) node
  (let* ((cursor (node (decimal start))) (seen (node "")))
    (while (and (< (pos cursor) (size x)) (clause? (head (at x (pos cursor)))))
      (let* ((c (at x (pos cursor))) (op (head c)))
        (require (not (found (lookup seen op))) "duplicate contract clause")
        (push! seen (one op c))
        (cond ((= op "requires") (obligation f c "bool" true))
              ((= op "decreases") (obligation f c "i64" false))
              ((= op "emits") (obligation f c "str" false))
              (else (progn0)))
        (move cursor (+ (pos cursor) 1))))
    (let* ((post (lookup seen "ensures"))
           (v (sequence f x (pos cursor) (if (found post) (missing) tail))))
      (if (found post)
        (progn (local f "result" v) (obligation f (at post 0) "bool" true))
        (progn0))
      v)))

; Templates are data. Replace unquoted formals with syntax, never by
; evaluating host code. Reserve '@' so generated names cannot collide.
(defun reserved? ((s str)) bool
  (or (= s "defun") (= s "defthm") (= s "defmacro") (= s "if") (= s "let")
      (= s "let*") (= s "cond") (= s "when") (= s "unless") (= s "progn")
      (= s "fold") (= s "while") (= s "lambda") (= s "function") (= s "funcall") (= s "list")
      (= s "implies") (= s "and") (= s "or") (= s "requires") (= s "ensures")
      (= s "decreases") (= s "invariant") (= s "print") (= s "quote")
      (= s "quasiquote") (= s "unquote")))
(defun available ((m node) (key str)) unit
  (name-ok key)
  (require (not (or (reserved? key) (and (not (= key "size")) (found (lookup (at m 0) key)))
                (found (lookup (at m 1) key)) (found (lookup (at m 4) key))))
    (cat "duplicate or reserved definition " key)))
(defun declare-macro ((m node) (x node)) unit
  (arity x 3)
  (let* ((key (get x 1)) (ps (at x 2)) (template (at x 3)) (seen (node "")))
    (available m key)
    (require (and (group? ps) (= (head template) "quasiquote")) "expected a macro template")
    (arity template 1)
    (each ps (lambda ((p node)) unit
      (name-ok (tag p))
      (require (not (found (lookup seen (tag p)))) "duplicate macro parameter")
      (push! seen p)))
    (substitute (at template 1) (fold (i 0 (size ps)) (env (node "")) (add env (one (get ps i) (at ps i)))) "@" (node "0"))
    (push! (at m 4) (two key ps (at template 1)))))
(defun substitute ((x node) (env node) (prefix str) (budget node)) node
  (move budget (+ (pos budget) 1))
  (require (< (pos budget) 100000) "E_LIMIT: macro expansion limit exceeded")
  (cond ((= (head x) "unquote")
         (arity x 1)
         (let* ((b (lookup env (get x 1))))
           (require (found b) "unknown macro parameter") (at b 0)))
        ((= (head x) "quasiquote") (fail "nested quasiquote"))
        ((group? x)
         (fold (i 0 (size x)) (out (node "("))
           (add out (substitute (at x i) env prefix budget))))
        ((and (> (bytes (tag x)) 2) (= (slice (tag x) 0 2) "#:"))
         (node (cat prefix (slice (tag x) 2 (bytes (tag x))))))
        (else x)))
(defun expand-form ((m node) (x node) (macro node)) node
  (let* ((params (at macro 0)) (env (node ""))
         (budget (at m 4)) (prefix (cat3 "@" (tag budget) "-")))
    (arity x (size params))
    (fold (i 0 (size params)) (bindings env)
      (add bindings (one (get params i) (at x (+ i 1)))))
    (substitute (at macro 1) env prefix budget)))

; Only the last value of a body can transfer control back to its entry.
; Conditions, operands, initializers, loops and nested lambdas start afresh.
(defun expr ((f node) (x node)) node (expr-at f x (missing)))
(defun expr-at ((f node) (x node) (tail node)) node
  (let* ((op (head x)) (macro (lookup (at (at f 0) 4) op)))
    (cond ((not (group? x)) (literal f x))
          ((= (size x) 0) (arm-number f "list" 0))
          ((found macro) (expr-at f (expand-form (at f 0) x macro) tail))
          ((= op "if") (branch f x tail))
          ((= op "implies") (arity x 2)
           (branch f (add (add (two "(" (node "if") (at x 1)) (at x 2)) (node "true")) tail))
          ((or (= op "when") (= op "unless")) (guard-form f x tail))
          ((or (= op "+") (= op "*")) (arithmetic f x))
          ((and (= op "-") (= (size x) 2)) (ordinary f (add (two "(" (node "-") (node "0")) (at x 1))))
          ((= op "list") (list-form f x 1 false))
          ((= op "quote") (arity x 1) (list-form f (at x 1) 0 true))
          ((= op "cond") (expr-at f (cond-tree x 1) tail))
          ((= op "progn") (if (= (size x) 1) (arm-number f "unit" 0) (sequence f x 1 tail)))
          ((or (= op "let*") (= op "let")) (bind-form f x (= op "let*") tail))
          ((= op "fold") (fold-form f x))
          ((= op "while") (compile-while f x))
          ((or (= op "and") (= op "or")) (bool-chain f x (= op "and") tail))
          ((= op "lambda") (lambda-form f x))
          ((= op "funcall") (invoke f x))
          ((= op "function")
           (arity x 1)
           (let* ((fn (lookup (at (at f 0) 1) (get x 1))))
             (require (found fn) "function expects a defun name")
             (arm-call f (value f (at fn 1) (cat3 "closure(" (get fn 0) ",0,NULL)"))
                       "closure" (get fn 0) (node ""))))
          ((or (= op "=") (= op "/=")) (equal-form f x))
          ((= op "%echo") (arity x 1)
            (let* ((v (expr f (at x 1))))
              (if (= (get v 0) "unit") v (output f v))))
          ((= op "print") (arity x 1) (output f (expr f (at x 1))))
          ((and (found tail) (= op (tag tail))) (self-jump f x tail))
          (else (ordinary f x)))))

; Only first-order numeric leaves can omit the GC frame. Keep the bound
; small even when the caller is recursive. The checker re-derives purity.
(defun numeric-type? ((t str)) bool (or (= t "i64") (= t "bool")))
(defun stack-leaf? ((d node) (slots i64)) bool
  (and (= (head d) "defun") (<= slots 256) (numeric-type? (get d 3))
       (fold (i 0 (size (at d 2))) (ok true)
         (and ok (numeric-type? (get (at (at d 2) i) 1))))
       (fold (i 4 (size d)) (ok true)
         (let ((x (at d i)))
           (and ok (if (or (= (head x) "requires") (= (head x) "ensures"))
                     (independent? (at x 1) "") (independent? x "")))))))

(defun emit-function ((m node) (name str) (params node) (ret node)
                 (body node) (start i64) (captures node)) unit
  (let* ((f (add (two "0" m (node "")) (node "")))
         (decl (cat3 "static V " name "(V self,V *a)")))
    (when (= (tag m) "arm64") (arm-begin f name))
    (put (at m 2) (cat decl ";"))
    (fold (i 0 (size captures)) (dummy 0)
      (let* ((b (at captures i)) (ty (at (at b 0) 0)))
        (local f (tag b) (one (cat3 "self.o->items[" (decimal i) "]") ty)) 0))
    (fold (i 0 (size params)) (dummy 0)
      (let* ((p (at params i)))
        (local f (get p 0) (one (cat3 "a[" (decimal i) "]") (at p 1))) 0))
    (let* ((tail (one (if (= start 4) (get body 1) "") (node (decimal (arm-mark f)))))
           (v (if (= name "entry") (sequence f body start (missing)) (body-value f body start tail)))
           (looping (> (size tail) 1))
           (prefix (if looping (cat3 "V *next=s+" (tag f) ";\ntail:;\n") "")))
      (when looping
        (arm-tail-patches f tail)
        (move f (+ (pos f) (size params))))
      (expect v ret)
      (let* ((stack (and (not looping) (= start 4) (stack-leaf? body (pos f))))
             (frame (if stack
                        (cat3 "{V s[" (if (= (pos f) 0) "1" (tag f)) "]={0};")
                        (cat3 "{V *s=enter(" (tag f) ");"))))
        (when (arm? f) (arm-end f v stack))
        (if (and (= start 4) (> (size (at m 5)) 0))
          (require stack (cat "E_UNSUPPORTED: not a bounded numeric leaf: " (get body 1))) (progn0))
        (line f (if stack (cat3 "return " (tag v) ";}") (cat3 "return leave(s," (tag v) ");}")))
        (put (at m 3) (cat4 decl frame (cat "\n" prefix) (join (at f 1) "\n")))))))
(defun library () node
  (let* ((table (node "")))
    (each (read-all (builtins)) (lambda ((row node)) unit
      (let* ((ps (node "(")))
        (fold (i 3 (size row)) (dst ps) (add dst (at row i)))
        (push! table (two (head row) (node (cat "p_" (get row 1)))
          (add (two "(" (node "fn") ps) (at row 2)))))))
    table))
(defun declare-fn ((m node) (x node)) unit
  (let* ((name (get x 1)) (table (at m 1)) (sig (signature (at x 2) (at x 3))))
    (available m name) (check-type sig)
    (push! table (add (two name (node (cat "f" (decimal (size table)))) sig) x))))

; Symbolic execution. A proof owns a private SMT context, numbered symbols,
; diagnostics, interned strings, a shared obligation counter and a visit budget.
; A path pairs a guard with that proof, lexical values and active calls.
(defun proof ((c node)) node (at c 0))
(defun module ((c node)) node (at (proof c) 0))
(defun vars ((c node)) node (at c 1))
(defun active ((c node)) node (at c 2))
(defun inputs ((c node)) node (at (proof c) 2))
(defun with-vars ((c node) (e node)) node
  (add (two (tag c) (proof c) e) (active c)))
(defun issue ((c node) (code str) (msg str)) unit
  (error (cat4 code ": " (get (proof c) 6) (cat ": " msg))))
(defun unsupported ((c node) (msg str)) node
  (issue c "E_UNSUPPORTED" msg) (missing))
(defun concat ((xs node)) str (join xs ""))
(defun smt1 ((op str) (a str)) str (cat4 "(" op " " (cat a ")")))
(defun smt2 ((op str) (a str) (b str)) str (smt1 op (cat3 a " " b)))
(defun smt3 ((op str) (a str) (b str) (d str)) str (smt2 op a (cat3 b " " d)))
(defun bv ((n i64)) str
  (cond ((= n -9223372036854775808) "#x8000000000000000")
        ((< n 0) (smt1 "bvneg" (bv (- 0 n))))
        (else (cat3 "(_ bv" (decimal n) " 64)"))))
(defun sort-of ((ty node)) str
  (cond ((or (= (tag ty) "bool") (= (tag ty) "unit")) "Bool")
        ((= (tag ty) "node") "Int")
        ((= (tag ty) "str") "String")
        ((or (= (tag ty) "i64") (= (tag ty) "list")) "(_ BitVec 64)")
        (else (error (cat "E_UNSUPPORTED: symbolic type " (type-name ty))) "")))
(defun emit-smt ((c node) (s str)) unit (put (at (proof c) 1) s))
(defun assume ((c node) (s str)) unit (emit-smt c (smt1 "assert" s)))
(defun unique ((c node)) str
  (let* ((q (proof c))) (move q (+ 1 (pos q))) (cat "v" (tag q))))
(defun scalar-val ((ty str) (term str)) node (one term (node ty)))
(defun truth ((s str)) node (scalar-val "bool" s))
(defun integer-val ((s str)) node (scalar-val "i64" s))
(defun void-val () node (scalar-val "unit" "true"))
(defun ty-of ((v node)) node (at v 0))
(defun fn? ((ty node)) bool (= (head ty) "fn"))
(defun declare-value ((c node) (ty node)) node
  (let* ((id (unique c)))
    (emit-smt c (smt2 "declare-const" id (sort-of ty))) (one id ty)))
(defun term ((c node) (ty node) (rhs str)) node
  (if (= (tag (active c)) "inline") (one rhs ty)
    (let* ((v (declare-value c ty)))
      (assume c (smt2 "=" (tag v) rhs)) v)))
(defun condition ((c node) (s str)) node (term c (node "bool") s))
(defun under ((c node) (guard str)) node
  (let* ((branch (copy c)))
    (set-tag! branch (tag (condition c (smt2 "and" (tag c) guard)))) branch))
(defun callback-range ((ty node) (sorts node)) node
  ; Flatten curried calls into a single uninterpreted function of all
  ; arguments. Partial applications retain the prefix until the final call.
  (if (fn? ty)
    (progn
      (each (at ty 1) (lambda ((t node)) unit
        (require (not (or (= (tag t) "list") (= (tag t) "node"))) "E_UNSUPPORTED: abstract callback over lists")
        (put sorts (if (fn? t) (sort-of (node "i64")) (sort-of t)))))
      (callback-range (at ty 2) sorts))
    ty))
(defun arbitrary ((c node) (ty node)) node
  (cond ((= (tag ty) "unit") (void-val))
        ((fn? ty)
         ; Symbolic callbacks are total, pure mathematical functions.
         ; Scalar arguments use congruence. List lengths are
         ; insufficient to identify a list's contents.
         (let* ((id (unique c)) (sorts (node "")) (ret (callback-range ty sorts)))
           (require (not (= (tag ret) "node")) "E_UNSUPPORTED: abstract graph callback")
           (emit-smt c (smt3 "declare-fun" id (cat3 "(" (join sorts " ") ")") (sort-of ret)))
           (one id ty)))
        ((= (tag ty) "node")
         (require (not (= (tag (active c)) "pure")) "E_UNSUPPORTED: abstract graph parameters")
         (let* ((v (declare-value c ty)))
           (assume c (node-domain c (tag v))) v))
        (else (let* ((v (declare-value c ty)))
          (if (= (tag ty) "list") (assume c (smt2 "bvsge" (tag v) (bv 0))) (progn0))
          v))))
(defun witness ((c node) (key str) (v node)) unit
  (if (or (fn? (ty-of v)) (= (get v 0) "unit")) (progn0)
    (push! (inputs c) (one (if (= (get v 0) "list") (cat3 "length(" key ")") key) v))))
(defun hex-number ((s str)) i64
  (fold (i 2 (bytes s)) (n 0)
    (let* ((b (byte-at s i))) (+ (* n 16) (- b (if (>= b 97) 87 48))))))
(defun display-model ((c node) (item node) (raw str)) str
  (if (and (= (peek raw 0) 35) (= (peek raw 1) 120))
    (let* ((n (hex-number raw)) (strings (at (proof c) 3)))
      (if (and (= (get (at item 0) 0) "str") (>= n 0) (< n (size strings)))
        (cat3 "\"" (get strings n) "\"") (if (= (get (at item 0) 0) "str") "<other string>" (decimal n)))) raw))
(defun counterexample ((c node) (query str)) str
  (let* ((items (inputs c)) (keys (node "")) (parts (node "")) (aliases (node "")))
    ; Render string witnesses via literal indices, never by parsing arbitrary
    ; model bytes as Lispect syntax.
    (each items (lambda ((v node)) unit
      (let* ((value (at v 0)) (lits (at (proof c) 3)))
        (if (= (get value 0) "str")
          (let* ((key (unique c))
                 (code (fold (i 0 (size lits)) (id (bv -1))
                   (smt3 "ite" (smt2 "=" (tag value) (quoted-bytes (get lits i))) (bv i) id))))
            (put aliases (cat4 "(define-fun " key " () (_ BitVec 64) " (cat code ")")))
            (put keys key))
          (put keys (tag value))))))
    (if (= (size keys) 0) ""
      (let* ((prefix (slice query 0 (- (bytes query) (bytes (solve-command)))))
             (full (cat4 prefix "\n" (join aliases "\n") (solve-command)))
             (request (cat4 full "\n(get-value (" (join keys " ") "))\n"))
             (answer (read-all (z3-query request))) (model (at answer 1)))
        (require (and (= (get answer 0) "sat") (= (size model) (size items)))
          "E_SOLVER: unexpected model")
        (fold (i 0 (size items)) (dummy 0)
          (let* ((binding (at items i)) (raw (get (at model i) 1)))
            (put parts (cat3 (tag binding) "=" (display-model c binding raw))) 0))
        (cat3 " (counterexample to obligation: " (join parts ", ") ")")))))
(defun solve-command () str
  "\n(check-sat-using (then simplify solve-eqs (using-params simplify :som true) smt))\n")
(defun query ((c node) (extra str)) str
  (cat4 (join (at (proof c) 1) "\n") "\n" extra (solve-command)))
(defun sat? ((c node) (request str)) bool
  (let* ((answer (z3-query request)))
    (require (or (= answer "sat\n") (= answer "unsat\n"))
      (cat "E_SOLVER: inconclusive or invalid response " answer))
    (= answer "sat\n")))
(defun counted ((c node)) unit
  (let* ((n (at (proof c) 4))) (move n (+ 1 (pos n)))))
(defun prove ((c node) (goal str) (msg str)) unit
  (let* ((neg (smt2 "and" (tag c) (smt1 "not" goal)))
         (request (query c (smt1 "assert" neg))))
    (if (sat? c request) (issue c "E_PROOF" (cat msg (counterexample c request)))
      (counted c))))
(defun consistent ((c node) (pre str)) unit
  (if (sat? c (query c (smt1 "assert" (smt2 "and" (tag c) pre))))
    (counted c)
    (if (sat? c (query c (smt1 "assert" (tag c))))
      (issue c "E_CONTRADICTION" "unsatisfiable precondition") (progn0))))
(defun context ((m node) (label str) (count node) (mode str)) node
  (let* ((q (node "0")) (c (add (two "true" q (node "")) (node ""))))
    (push! q m) (push! q (node "")) (push! q (node "")) (push! q (node ""))
    (push! q count) (put q "0") (put q label) (push! q (node "")) (set-tag! (active c) mode)
    (emit-smt c "(set-logic ALL)\n(set-option :timeout 5000)")
    (emit-smt c "(declare-const argc (_ BitVec 64))")
    (assume c (smt2 "bvsge" "argc" (bv 0))) (begin-state c) c))
(defun merge-values ((c node) (test str) (yes node) (no node)) node
  (if (fn? (ty-of yes))
    (add (add (two "choice" (ty-of yes) (node test)) yes) no)
    (term c (ty-of yes) (smt3 "ite" test (tag yes) (tag no)))))
(defun read-symbol ((c node) (x node)) node
  (let* ((s (tag x)))
    (cond ((= s "\"")
           (let* ((strings (at (proof c) 3)) (v (get x 0))
                  (id (fold (i 0 (size strings)) (n (size strings)) (if (= v (get strings i)) i n))))
             (if (= id (size strings)) (put strings v) (progn0))
             (known-string c v)))
          ((integer? s) (integer-val (bv (integer s))))
          ((or (= s "true") (= s "false")) (truth s))
          ((= s "nil") (scalar-val "list" (bv 0)))
          (else (at (lookup (vars c) s) 0)))))
(defun symbolic-seq ((c node) (x node) (start i64)) node
  (fold (i start (size x)) (v (void-val)) (script-where (module c) x (at x i)) (symbolic c (at x i))))
(defun symbolic-args ((c node) (x node) (start i64)) node
  (fold (i start (size x)) (args (node "")) (add args (symbolic c (at x i)))))
(defun symbolic-bind ((c node) (x node)) node
  (let* ((e (copy (vars c))) (inner (with-vars c e)) (serial (= (head x) "let*")))
    (each (at x 1) (lambda ((pair node)) unit
      (push! e (one (head pair) (symbolic (if serial inner c) (at pair 1))))))
    (symbolic-seq inner x 2)))
(defun symbolic-bool ((c node) (x node)) node
  (let* ((all (= (head x) "and")) (op (head x)))
    (fold (i 1 (size x)) (v (truth (if all "true" "false")))
      (let* ((guard (if all (tag v) (smt1 "not" (tag v))))
             (next (symbolic (under c guard) (at x i))))
        (condition c (smt2 op (tag v) (tag next)))))))

; A concrete function keeps its syntax and lexical environment. Applications
; are beta-reduced at the call site, including applications in postconditions.
(defun named-value ((c node) (name str)) node
  (let* ((binding (lookup (at (module c) 1) name)))
    (add (two name (at binding 1) (at binding 2)) (node ""))))
(defun fresh-params ((c node) (ps node)) node
  (fold (i 0 (size ps)) (vs (node ""))
    (let* ((p (at ps i)) (v (arbitrary c (at p 1))))
      (witness c (get p 0) v) (add vs v))))
; A function that escapes into an unknown consumer can be called on any
; input. Check concrete arguments for totality, including curried results.
(defun check-total ((c node) (v node)) unit
  (if (and (fn? (ty-of v)) (> (size v) 2))
    (let* ((ps (at (ty-of v) 1))
           (args (fold (i 0 (size ps)) (vs (node "")) (add vs (arbitrary c (at ps i))))))
      (check-total c (apply-symbolic c v args)))
    (progn0)))

; Give the same opaque token to a reused symbol or concrete closure. A
; partial application may have different argument prefixes, so give it
; a fresh token. No extensional equality is assumed between distinct tokens.
(defun callback-key ((c node) (v node)) node
  (let* ((keys (at (proof c) 7))
         (key (cond ((= (size v) 1) (cat "symbol-" (tag v)))
                    ((= (size v) 3) (cat "closure-" (tag v)))
                    (else (unique c))))
         (existing (lookup keys key)))
    (if (found existing) (at existing 0)
      (let* ((id (integer-val (bv (size keys)))))
        (push! keys (one key id)) id))))
(defun abstract-call ((c node) (fnval node) (args node)) node
  (let* ((ty (at (ty-of fnval) 2))
         (all (if (= (size fnval) 2) (copy (at fnval 1)) (node ""))))
    (each args (lambda ((argval node)) unit
      (if (fn? (ty-of argval))
        (progn (check-total c argval) (push! all (callback-key c argval)))
        (push! all argval))))
    (cond ((fn? ty) (two (tag fnval) ty all))
          ((= (tag ty) "unit") (void-val))
          (else
            (let* ((rhs (if (= (size all) 0) (tag fnval) (smt1 (tag fnval) (join all " "))))
                   (v (term c ty rhs)))
              (if (= (tag ty) "list") (assume c (smt2 "bvsge" (tag v) (bv 0))) (progn0))
              (witness c (cat "callback " rhs) v)
              v)))))

; For every reachable capture environment, there must be some admissible
; argument tuple. Bind just the lambda's inputs. The precondition is inlined
; so its temporaries cannot escape the existential quantifier.
(defun closure-domain ((c node) (args node) (pre node)) unit
  (let* ((names (node "")) (bounds (node "")) (inline (copy c)))
    (set-at! inline 2 (node "inline"))
    (each args (lambda ((v node)) unit
      (let* ((ty (ty-of v)))
        (if (or (fn? ty) (= (tag ty) "unit")) (progn0)
          (put names (smt1 (tag v) (sort-of ty))))
        (if (= (tag ty) "list") (put bounds (smt2 "bvsge" (tag v) (bv 0))) (progn0)))))
    (put bounds (tag (symbolic inline pre)))
    (let* ((pred (smt1 "and" (join bounds " ")))
           (goal (if (= (size names) 0) pred
              (smt2 "exists" (cat3 "(" (join names " ") ")") pred)))
           (test (smt2 "and" (tag c) (smt1 "not" goal)))
           (request (query c (smt1 "assert" test))))
      (if (sat? c request)
        (issue c "E_CONTRADICTION" (cat "empty closure domain" (counterexample c request)))
        (counted c)))))
(defun check-call ((c node) (fnval node) (args node) (root bool)) node
  (let* ((form (at fnval 1)) (name (tag fnval)) (named (= (head form) "defun"))
         (ps (at form (if named 2 1))) (e (copy (at fnval 2)))
         (inner (with-vars c e)) (start (node (if named "4" "3")))
         (contracts (node "")) (stack (active c)))
    (fold (i 0 (size ps)) (dummy 0)
      (push! e (one (get (at ps i) 0) (at args i))) 0)
    (while (and (< (pos start) (size form)) (clause? (head (at form (pos start)))))
      (let* ((cl (at form (pos start))))
        (push! contracts (one (head cl) (at cl 1))) (move start (+ (pos start) 1))))
    (let* ((pre (lookup contracts "requires")) (post (lookup contracts "ensures"))
           (dec (lookup contracts "decreases"))
           (condition-v (if (found pre) (tag (symbolic inner (at pre 0))) "true"))
           (body (under inner condition-v))
           (measure (if (found dec) (symbolic body (at dec 0)) (missing)))
           (emits (lookup contracts "emits")) (before (state-at c 4))
           (previous (lookup stack name)))
      (if (found emits) (mark-state c "effects") (progn0))
      (if (found pre)
        (if root
          (if named (consistent c condition-v) (closure-domain inner args (at pre 0)))
          (prove c condition-v (cat "precondition of " name)))
        (progn0))
      (if (found measure)
        (prove body (smt2 "bvsge" (tag measure) (bv 0)) "nonnegative measure") (progn0))
      (if (found previous)
        (progn
          (mark-state c "recursion")
          (require (and named (= (get stack (- (size stack) 1)) name) (found measure))
            "E_TERMINATION: recursion needs a strictly decreasing self-call")
          (each args (lambda ((v node)) unit (check-total body v)))
          (require (not (fn? (at (ty-of fnval) 2))) "E_UNSUPPORTED: recursive closure result")
          (prove body (smt2 "bvslt" (tag measure) (get previous 0)) "strictly decreasing measure")
          (let* ((v (arbitrary body (at (ty-of fnval) 2))))
            (push! e (one "result" v))
            (if (found post)
              (assume c (smt2 "=>" (tag body) (tag (symbolic body (at post 0)))))
              (progn0)) v))
        (progn
          (set-at! body 2 (add (copy stack) (one name measure)))
          (let* ((v (symbolic-seq body form (pos start))))
            (push! e (one "result" v))
            (if (found emits)
              (let* ((payload (symbolic body (at emits 0))))
                (prove body (smt2 "=" (state-at c 4) (smt2 "str.++" before (tag payload))) "output transcript"))
              (progn0))
            (if (found post)
              (prove body (tag (symbolic body (at post 0))) (cat "postcondition of " name))
              (progn0))
            v))))))
(defun apply-symbolic ((c node) (fnval node) (args node)) node
  (let* ((inner (copy c)) (stack (copy (active c))))
    (set-tag! stack "pure") (set-at! inner 2 stack)
    (cond ((<= (size fnval) 2) (abstract-call inner fnval args))
          ((= (size fnval) 4)
           (let* ((test (get fnval 1))
                  (yes (apply-symbolic (under inner test) (at fnval 2) args))
                  (no (apply-symbolic (under inner (smt1 "not" test)) (at fnval 3) args)))
             (merge-values c test yes no)))
          (else (check-call inner fnval args false)))))
(defun symbolic-lambda ((c node) (x node)) node
  (let* ((ps (at x 1)) (sig (signature ps (at x 2)))
         (fnval (add (two (cat "@lambda" (unique c)) sig x) (copy (vars c))))
         (inner (copy c)) (stack (copy (active c))))
    (set-tag! stack "pure") (set-at! inner 2 stack)
    ; Even a returned or unused lambda must be safe for admissible inputs.
    (check-call inner fnval (fresh-params c ps) true) fnval))

(defun fold-env ((c node) (x node) (i node) (acc node)) node
  (with-vars c (add (add (copy (vars c)) (one (head (at x 1)) i)) (one (head (at x 2)) acc))))
(defun invariant-at ((c node) (x node) (inv node) (i node) (acc node)) str
  (if (found inv) (tag (symbolic (fold-env c x i acc) inv)) "true"))
(defun symbolic-fold ((c node) (x node)) node
  (let* ((range (at x 1)) (lo (symbolic c (at range 1))) (hi (symbolic c (at range 2)))
         (seed (symbolic c (at (at x 2) 1))) (ty (ty-of seed))
         (inv (if (= (head (at x 3)) "invariant") (at (at x 3) 1) (missing))))
    (check-total c seed)
    (if (found inv) (prove c (invariant-at c x inv lo seed) "initial fold invariant") (progn0))
    (let* ((entry-state (copy (world c))) (reset (havoc c)) (head-state (copy (world c)))
           (i (arbitrary c (node "i64"))) (a (arbitrary c ty))
           (bounds (smt2 "and" (smt2 "bvsle" (tag lo) (tag i)) (smt2 "bvslt" (tag i) (tag hi))))
           (step (under c (smt2 "and" bounds (invariant-at c x inv i a)))))
      (witness c (cat "fold." (head range)) i)
      (witness c (cat "fold." (head (at x 2))) a)
      (let* ((updated (symbolic-seq (fold-env step x i a) x (if (found inv) 4 3)))
             (next (integer-val (smt2 "bvadd" (tag i) (bv 1))))
             (nonempty (smt2 "bvslt" (tag lo) (tag hi))))
        (check-total step updated)
        (if (found inv) (prove step (invariant-at step x inv next updated) "fold invariant preservation") (progn0))
        (let* ((stable (unchanged? c head-state)))
          (set-at! (proof c) 8 entry-state)
          (if stable (progn0) (havoc (under c nonempty))))
        (let* ((out (arbitrary c ty)))
          (if (found inv)
          (progn
            (assume c (smt2 "=>" (smt2 "and" (tag c) nonempty) (invariant-at c x inv hi out))))
          (progn0))
        (merge-values c nonempty out seed))))))

(defun binary-op ((op str)) str
  (cond ((= op "-") "bvsub") ((= op "/") "bvsdiv") ((= op "rem") "bvsrem")
        ((= op "<") "bvslt") ((= op ">") "bvsgt") ((= op "<=") "bvsle") ((= op ">=") "bvsge")
        ((= op "=") "=") ((= op "/=") "distinct")
        ((= op "logand") "bvand") ((= op "logior") "bvor") ((= op "logxor") "bvxor")
        ((= op "shr") "bvashr") ((= op "shl") "bvshl")
        (else "")))

; SMT strings represent bytes, one code point per byte. Only generated
; escapes enter the solver, even for quotes, control characters and UTF-8.
(defun hex-digit ((i i64)) str (slice "0123456789abcdef" i (+ i 1)))
(defun quoted-bytes ((s str)) str
  (let* ((pieces (node "")))
    (fold (i 0 (bytes s)) (unused 0)
      (let* ((b (byte-at s i)))
        (put pieces (cat4 "\\u{" (hex-digit (shr b 4)) (hex-digit (logand b 15)) "}")) 0))
    (cat3 "\"" (join pieces "") "\"")))
(defun byte-string ((c node) (rhs str)) node (term c (node "str") rhs))
(defun natural ((x str)) str (smt1 "ubv_to_int" x))
(defun bits ((x str)) str (smt1 "(_ int_to_bv 64)" x))
(defun byte-length ((x str)) str (smt1 "str.len" x))
(defun byte-size ((x str)) str (smt2 "bvand" (bits (byte-length x)) (bv 9223372036854775807)))
(defun decimal-term ((x str)) str (smt1 "format64" x))
(defun decimal-parts ((s str)) node
  (two "" (node (smt1 "valid64" s)) (node (smt1 "parse64" s))))
; Trust the runtime's signed decimal round trip, not arbitrary concatenated
; strings. Supply ground facts for every literal and formatter application.
(defun known-string ((c node) (s str)) node
  (let* ((v (quoted-bytes s)) (parts (decimal-parts v)))
    (if (integer? s)
      (let* ((n (integer s)))
        (assume c (get parts 0))
        (assume c (smt2 "=" (get parts 1) (bv n)))
        (if (= s (decimal n)) (assume c (smt2 "=" (decimal-term (bv n)) v)) (progn0)))
      (assume c (smt1 "not" (get parts 0))))
    (fold (i 0 (bytes s)) (unused 0)
      (assume c (smt2 "=" (smt2 "byteFrom" v (bv i)) (bv (byte-at s i)))) 0)
    (scalar-val "str" v)))
(defun format-term ((c node) (a str)) node
  (let* ((v (decimal-term a)) (parts (decimal-parts v)))
    (if (= (tag (active c)) "inline") (progn0)
      (progn (assume c (get parts 0)) (assume c (smt2 "=" (get parts 1) a))
             (assume c (smt2 ">" (byte-length v) "0"))))
    (byte-string c v)))
(defun check-index ((c node) (i str) (n str) (msg str)) unit
  (prove c (smt2 "bvult" i n) msg))
(defun symbolic-text ((c node) (op str) (args node)) node
  (let* ((a (get args 0)))
    (cond ((= op "cat") (byte-string c (smt2 "str.++" a (get args 1))))
          ((= op "lower") (byte-string c (smt1 "asciiLower" a)))
          ((= op "bytes") (integer-val (byte-size a)))
          ((= op "decimal") (format-term c a))
          ((= op "integer?") (condition c (get (decimal-parts a) 0)))
          ((= op "integer")
           (let* ((parts (decimal-parts a)))
             (prove c (get parts 0) "valid decimal i64")
             (term c (node "i64") (get parts 1))))
          ((= op "byte-at")
           (let* ((i (get args 1)))
             (check-index c i (byte-size a) "byte index in bounds")
             (let* ((v (term c (node "i64") (smt2 "byteFrom" a i))))
               (assume c (smt2 "=>" (tag c) (smt2 "bvult" (tag v) (bv 256)))) v)))
          (else
           (let* ((lo (get args 1)) (hi (get args 2)))
             (prove c (smt2 "and" (smt2 "bvule" lo hi) (smt2 "bvule" hi (byte-size a))) "slice in bounds")
             (byte-string c (smt3 "str.substr" a (natural lo) (natural (smt2 "bvsub" hi lo)))))))))

; Shared SSA state for each proof. Fields are the next unused identity,
; child counts, labels, adjacency rows and the abstract stdout transcript.
(defun world ((c node)) node (at (proof c) 8))
(defun field ((i i64)) str
  (cond ((= i 0) "Int")
        ((= i 1) "(Array Int (_ BitVec 64))")
        ((= i 2) "(Array Int String)")
        ((= i 3) "(Array Int (Array (_ BitVec 64) Int))")
        (else "String")))
(defun unknown-field ((c node) (i i64)) str
  (let* ((id (unique c))) (emit-smt c (smt2 "declare-const" id (field i))) id))
(defun state-at ((c node) (i i64)) str (get (world c) i))
(defun set-field ((c node) (i i64) (rhs str)) unit
  (let* ((id (unknown-field c i)) (old (state-at c i)))
    (assume c (smt2 "=" id (smt3 "ite" (tag c) rhs old)))
    (put-state c i id)))
(defun put-state ((c node) (i i64) (id str)) unit (set-at! (world c) i (node id)))
(defun begin-state ((c node)) unit
  (push! (proof c) (node ""))
  (push! (proof c) (node ""))
  (push! (proof c) (node ""))
  (fold (i 0 5) (unused 0) (put (world c) (unknown-field c i)) 0)
  (assume c (smt2 ">=" (state-at c 0) "1"))
  (assume c (smt2 "=" (state-at c 4) "\"\""))
  (emit-smt c "(declare-fun valid64 (String) Bool)")
  (emit-smt c "(declare-fun parse64 (String) (_ BitVec 64))")
  (emit-smt c "(declare-fun format64 ((_ BitVec 64)) String)")
  (emit-smt c "(declare-fun byteFrom (String (_ BitVec 64)) (_ BitVec 64))")
  (emit-smt c "(declare-fun asciiLower (String) String)")
  (emit-smt c "(declare-fun argv ((_ BitVec 64)) String)"))
(defun mark-state ((c node) (kind str)) unit
  (let* ((flag (at (proof c) 9)))
    (if (and (found flag) (not (= (tag flag) kind)))
      (issue c "E_UNSUPPORTED" "recursion combined with mutable state or I/O") (set-tag! flag kind))))
(defun node-domain ((c node) (id str)) str
  (smt2 "and" (smt2 ">=" id "0") (smt2 "<" id (state-at c 0))))
(defun select-at ((c node) (i i64) (a str)) str (smt2 "select" (state-at c i) a))
(defun store-at ((c node) (i i64) (a str) (v str)) unit
  (set-field c i (smt3 "store" (state-at c i) a v)))
(defun symbolic-graph ((c node) (op str) (args node)) node
  (require (not (= (tag (active c)) "pure")) "E_EFFECT: heap access in abstract callback")
  (mark-state c "effects")
  (let* ((a (get args 0)) (n (smt2 "bvand" (select-at c 1 a) (bv 9223372036854775807))))
    (cond
      ((= op "node")
       (let* ((id (state-at c 0)))
         (store-at c 1 id (bv 0)) (store-at c 2 id a)
         (set-field c 0 (smt2 "+" id "1")) (scalar-val "node" id)))
      ((= op "same-node?") (condition c (smt2 "=" a (get args 1))))
      ((= op "size") (term c (node "i64") n))
      ((= op "tag") (byte-string c (select-at c 2 a)))
      ((= op "set-tag!") (store-at c 2 a (get args 1)) (void-val))
      ((= op "join") (arbitrary c (node "str")))
      (else
       (let* ((append? (= op "push!")) (i (if append? n (get args 1)))
              (row (select-at c 3 a)))
         (if append?
           (prove c (smt2 "bvult" n (bv 9223372036854775807)) "child count fits i64")
           (check-index c i n "child index in bounds"))
         (if (= op "at")
           (let* ((v (term c (node "node") (smt2 "select" row i))))
             (assume c (smt2 "=>" (tag c) (node-domain c (tag v)))) v)
           (progn
             (store-at c 3 a (smt3 "store" row i (get args (if append? 1 2))))
             (if append? (store-at c 1 a (smt2 "bvadd" n (bv 1))) (progn0))
             (void-val))))))))

; I/O is modeled as requests and successful replies. Verification never
; executes program-supplied files, C or solver requests.
(defun stdout-text ((c node) (v node)) str
  (let* ((ty (get v 0)) (s (tag v)))
    (cond ((= ty "str") s)
          ((= ty "bool") (smt3 "ite" s "\"true\"" "\"false\""))
          ((= ty "i64") (decimal-term s))
          ((= ty "unit") "\"()\"")
          (else (tag (arbitrary c (node "str")))))))
(defun symbolic-io ((c node) (op str) (args node)) node
  (require (= (tag (active c)) "normal") "E_EFFECT: I/O in abstract callback or theorem")
  (let* ((a (get args 0)))
    (cond
      ((= op "arg")
       (check-index c a "argc" "argument index in bounds")
       (byte-string c (smt1 "argv" a)))
      ((or (= op "read-file") (= op "z3-query"))
       (prove c (smt2 "distinct" a "\"\"") (cat op " nonempty request"))
       (arbitrary c (node "str")))
      ((= op "native-build")
       (let* ((src (get args 1)) (dest (get args 2)))
         (prove c (smt2 "distinct" a "\"\"") "nonempty C source")
         (prove c (smt2 "distinct" src "\"\"") "nonempty source path")
         (prove c (smt2 "distinct" dest "\"\"") "nonempty output path")
         (prove c (smt2 "distinct" dest src) "output would overwrite source")
         (void-val)))
      ((= op "native-run")
       (prove c (smt2 "distinct" a "\"\"") "nonempty C source")
       (prove c (smt2 "bvule" (get args 1) "argc") "argument offset in bounds")
       (set-field c 4 (tag (arbitrary c (node "str")))) (void-val))
      (else
       (let* ((chunk (if (= op "write") a
                       (smt2 "str.++" (stdout-text c (at args 0)) (quoted-bytes "\n")))))
         (set-field c 4 (smt2 "str.++" (state-at c 4) chunk)) (void-val))))))


; General loop cutpoint. Forget the heap, retaining only object validity,
; the invariant and the path condition. No loop is proved by finite unrolling.
(defun havoc ((c node)) unit
  (let* ((before (state-at c 0)))
    (fold (i 0 5) (dummy 0) (set-field c i (unknown-field c i)) 0)
    (assume c (smt2 ">=" (state-at c 0) before))))
(defun unchanged? ((c node) (snapshot node)) bool
  (fold (i 0 5) (ok true) (and ok (= (get snapshot i) (state-at c i)))))
(defun guard-value ((c node) (guard node)) str
  (let* ((flag (at (proof c) 10)))
    (set-tag! flag "reading")
    (let* ((test (symbolic c guard)))
      (set-tag! flag "") (tag test))))
(defun symbolic-while ((c node) (x node)) node
  (require (and (> (size x) 4) (= (head (at x 2)) "invariant")
                (= (head (at x 3)) "decreases"))
    "E_TERMINATION: while requires invariant and decreases")
  (mark-state c "effects")
  (let* ((guard (at x 1)) (inv (at (at x 2) 1)) (rank (at (at x 3) 1)))
    (prove c (tag (symbolic c inv)) "initial while invariant")
    (havoc c)
    (let* ((head-state (copy (world c))) (ok (tag (symbolic c inv)))
           (head-path (under c ok)) (go (guard-value head-path guard))
           (step (under head-path go)) (old (tag (symbolic step rank))))
      (prove step (smt2 "bvsge" old (bv 0)) "nonnegative while measure")
      (symbolic-seq step x 4)
      (prove step (tag (symbolic step inv)) "while invariant preservation")
      (let* ((again (under step (guard-value step guard))))
        (prove again (smt2 "bvslt" (tag (symbolic again rank)) old) "strictly decreasing while measure"))
      (set-at! (proof c) 8 head-state)
      (assume c (smt2 "=>" (tag c) (smt2 "and" ok (smt1 "not" go))))
      (void-val))))

(defun compile-while ((f node) (x node)) node
  (let* ((annotated (and (> (size x) 2) (= (head (at x 2)) "invariant"))))
    (if annotated
      (progn
        (require (and (> (size x) 4) (= (head (at x 3)) "decreases"))
          "E_TERMINATION: expected decreases after invariant")
        (obligation f (at x 2) "bool" false)
        (obligation f (at x 3) "i64" false))
      (progn0))
    (line f "for(;;){")
    (let* ((begin (arm-mark f)) (test (expr f (at x 1))) (skip (arm-test f test false)))
      (expect test (node "bool"))
      (line f (cat3 "if(!" (tag test) ".n)break;"))
      (sequence f x (if annotated 4 2) (missing))
      (arm-back f begin) (arm-here f skip))
    (line f "}") (arm-number f "unit" 0)))


(defun symbolic-primitive ((c node) (op str) (args node) (ty node)) node
  (let* ((a (if (> (size args) 0) (get args 0) ""))
         (b (if (> (size args) 1) (get args 1) "")) (pure (not (= (tag (active c)) "normal"))))
    (cond
      ((and pure (or (= op "print") (= op "argc") (= op "arg-int-or") (= op "gc")))
       (issue c "E_EFFECT" (cat "effect in proof or callback: " op)) (missing))
      ((= op "gc") (void-val))
      ((= op "print") (symbolic-io c op args))
      ((= op "assert") (prove c a "assertion") (void-val))
      ((= op "argc") (integer-val "argc"))
      ((= op "arg-int-or")
       (let* ((test (smt2 "and" (smt2 "bvsge" a (bv 0)) (smt2 "bvslt" a "argc")))
              (v (merge-values c test (arbitrary c ty) (at args 1))))
         (witness c "arg-int-or" v) v))
      ((= op "length") (integer-val a))
      ((= op "endp") (condition c (smt2 "=" a (bv 0))))
      ((= op "cons")
       (prove c (smt2 "bvslt" b (bv 9223372036854775807)) "list length fits i64")
       (term c ty (smt2 "bvadd" b (bv 1))))
      ((or (= op "car") (= op "cdr"))
       (prove c (smt2 "bvsgt" a (bv 0)) "nonempty list")
       (if (= op "car") (arbitrary c ty) (term c ty (smt2 "bvsub" a (bv 1)))))
      ((= op "not") (condition c (smt1 "not" a)))
      ((and (= op "-") (= (size args) 1)) (term c ty (smt1 "bvneg" a)))
      ((or (= op "+") (= op "*"))
       (let* ((plus (= op "+")))
         (fold (i 0 (size args)) (v (integer-val (bv (if plus 0 1))))
           (term c ty (smt2 (if plus "bvadd" "bvmul") (tag v) (get args i))))))
      ((not (= (binary-op op) ""))
       (if (or (= op "/") (= op "rem"))
         (prove c (smt2 "distinct" b (bv 0)) "nonzero divisor") (progn0))
       (term c ty (smt2 (binary-op op) a
         (if (or (= op "shl") (= op "shr")) (smt2 "bvand" b (bv 63)) b))))
      ((or (= op "cat") (= op "slice") (= op "byte-at") (= op "bytes")
           (= op "lower") (= op "integer") (= op "integer?") (= op "decimal"))
       (symbolic-text c op args))
      ((or (= op "node") (= op "size") (= op "push!") (= op "set-at!")
           (= op "tag") (= op "set-tag!") (= op "same-node?") (= op "at") (= op "join"))
       (symbolic-graph c op args))
      ((or (= op "read-file") (= op "native-run") (= op "native-build")
           (= op "write") (= op "arg") (= op "z3-query"))
       (symbolic-io c op args))
      ((= op "error") (prove c "false" "explicit error reachable") (void-val))
      (else (unsupported c (cat "cannot verify " op))))))
(defun symbolic ((c node) (x node)) node
  (let* ((steps (at (proof c) 5)) (op (head x)) (m (module c))
         (macro (lookup (at m 4) op)) (fn (lookup (at m 1) op)))
    ; A repeated guard may call ordinary helpers. Check the expanded
    ; computation for effects, even in a short-circuited subexpression.
    (if (and (found (at (proof c) 10)) (group? x)
             (or (= op "while") (= op "fold") (= op "node") (= op "set-tag!")
                 (= op "set-at!") (= op "push!") (= op "join") (= op "gc")
                 (= op "print") (= op "write") (= op "arg-int-or") (= op "arg")
                 (= op "read-file") (= op "native-build") (= op "native-run")
                 (= op "native-assemble") (= op "native-step")
                 (= op "z3-query")))
      (issue c "E_EFFECT" (cat "effect in while guard: " op)) (progn0))
    (move steps (+ 1 (pos steps)))
    (require (< (pos steps) 100000) "E_UNSUPPORTED: proof expansion limit")
    (cond ((not (group? x)) (read-symbol c x))
          ((= (size x) 0) (scalar-val "list" (bv 0)))
          ((found macro) (symbolic c (expand-form m x macro)))
          ((= op "lambda") (symbolic-lambda c x))
          ((= op "function") (named-value c (get x 1)))
          ((= op "funcall")
           (apply-symbolic c (symbolic c (at x 1)) (symbolic-args c x 2)))
          ((found fn) (check-call c (named-value c op) (symbolic-args c x 1) false))
          ((= op "if")
           (let* ((test (tag (symbolic c (at x 1))))
                  (yes (symbolic (under c test) (at x 2)))
                  (no (symbolic (under c (smt1 "not" test)) (at x 3))))
             (merge-values c test yes no)))
          ((= op "implies")
           (symbolic c (add (add (two "(" (node "if") (at x 1)) (at x 2)) (node "true"))))
          ((= op "cond") (symbolic c (cond-tree x 1)))
          ((or (= op "when") (= op "unless"))
           (let* ((test (tag (symbolic c (at x 1)))))
             (symbolic-seq (under c (if (= op "when") test (smt1 "not" test))) x 2) (void-val)))
          ((or (= op "let") (= op "let*")) (symbolic-bind c x))
          ((or (= op "and") (= op "or")) (symbolic-bool c x))
          ((= op "progn") (symbolic-seq c x 1))
          ((= op "%echo") (symbolic c (at x 1)) (void-val))
          ((= op "while") (symbolic-while c x))
          ((= op "fold") (symbolic-fold c x))
          ((= op "list") (symbolic-args c x 1) (scalar-val "list" (bv (- (size x) 1))))
          ((= op "quote") (scalar-val "list" (bv (size (at x 1)))))
          (else (let* ((binding (lookup (at m 0) op)))
            (symbolic-primitive c op (symbolic-args c x 1)
              (if (found binding) (at (at binding 1) 2) (node "bool"))))))))
(defun verify-all ((m node) (claims node) (script node)) i64
  (let* ((count (node "0")))
    ; Check solver availability even for a source with no obligations.
    (require (= (z3-query "(check-sat)\n") "sat\n") "E_SOLVER: solver unavailable")
    (each (at m 1) (lambda ((fn node)) unit
      (compiler-where (at m 8) (at fn 2))
      (let* ((c (context m (tag fn) count "normal")) (ps (at (at fn 2) 2)))
        (check-call c (named-value c (tag fn)) (fresh-params c ps) true)
        (progn0))))
    (each claims (lambda ((x node)) unit
      (compiler-where (at m 8) x)
      (let* ((c (context m (get x 1) count "claim")) (ps (at x 2)) (args (fresh-params c ps)))
        (fold (i 0 (size args)) (dummy 0)
          (push! (vars c) (one (get (at ps i) 0) (at args i))) 0)
        (if (= (size x) 5)
          (let* ((pre (tag (symbolic c (at (at x 3) 1)))))
            (consistent c pre) (assume c pre))
          (progn0))
        (prove c (tag (symbolic c (at x (- (size x) 1)))) "theorem"))))
    (symbolic-seq (context m "script" count "normal") script 0)
    (pos count)))

(defun theorem ((m node) (x node) (claims node)) unit
  (let* ((n (size x)) (ps (at x 2)) (id (get x 1)))
    (available m id)
    (each claims (lambda ((other node)) unit
      (require (not (= (get other 1) id)) "duplicate theorem")))
    (require (or (= n 4) (and (= n 5) (= (head (at x 3)) "requires"))) "bad theorem")
    (require (not (clause? (head (at x (- n 1))))) "missing claim")
    (check-type (signature ps (node "bool")))
    (emit-function m (cat "thm" (decimal (size claims))) ps (node "bool") x 3 (node ""))
    (push! claims x)))

; Shared builds expose only checked numeric leaves. Batch layouts are data,
; never raw C. All offsets, element sizes and names are regenerated here.
(defun ffi-name ((name str)) str
  (let ((parts (node "")))
    (fold (i 0 (bytes name)) (n 0)
      (let ((b (byte-at name i)))
        (require (or (and (>= b 97) (<= b 122)) (and (>= b 48) (<= b 57))
                     (= b 95) (= b 45)) (cat "unsupported export name " name))
        (put parts (if (= b 45) "_" (slice name i (+ i 1)))) 0))
    (join parts "")))
(defun ffi-call ((fn node) (args node)) str
  (cat4 "V v=" (get fn 0) "(num(0)," (cat (c-array args) ");if(v.literal)return 2;")))
(defun ffi-params ((fn node)) node (at (at fn 2) 2))
(defun ffi-scalar ((fn node) (name str)) str
  (let* ((params (node "")) (args (node "")) (ps (ffi-params fn)))
    (fold (i 0 (size ps)) (n 0)
      (let ((id (cat "x" (decimal i))))
        (put params (cat "int64_t " id))
        (put args (cat3 "num(" (if (= (get (at ps i) 1) "bool") (cat "!!" id) id) ")")) 0))
    (put params "int64_t *out")
    (cat4 "int lispect_call_" name (cat3 "(" (join params ",") "){if(!out)return 1;")
          (cat (ffi-call fn args) "*out=v.n;return 0;}"))))
(defun ffi-number ((s str) (limit i64)) i64
  (require (integer? s) "expected integer in batch layout")
  (let ((i (integer s)))
    (require (and (>= i 0) (< i limit)) "batch layout out of range") i))
(defun ffi-input ((spec node) (id str) (args node) (loads node) (checks node)) unit
  (require (and (group? spec) (>= (size spec) 3)) "expected (word stride lane ...)")
  (let* ((kind (head spec))
         (width (cond ((= kind "u16") 2) ((= kind "u32") 4) ((= kind "i64") 8) (else 0)))
         (ty (cond ((= width 2) "uint16_t") ((= width 4) "uint32_t") (else "int64_t")))
         (stride (ffi-number (get spec 1) 65537))
         (step (decimal (* stride width))))
    (require (and (> width 0) (> stride 0)) "expected u16/u32/i64 and a positive stride")
    (put checks (cat4 "if((n&&!b" id (cat3 ")||n>z" id "/") (cat step ")return 1;")))
    (fold (i 2 (size spec)) (unused 0)
      (let* ((offset (decimal (* width (ffi-number (get spec i) stride))))
             (x (cat "v" (decimal (size args)))))
        (put loads (cat4 ty " " x (cat3 ";memcpy(&" x ",buffers[")))
        (put loads (cat4 id "]+i*" step (cat4 "+" offset ",sizeof " (cat x ");"))))
        (put args (cat3 "num(" x ")")) 0))
    (progn0)))
(defun ffi-batch ((table node) (spec node) (jobs str)) str
  (require (and (group? spec) (>= (size spec) 3) (<= (size spec) 34)
                (or (= (head spec) "sum") (= (head spec) "any"))) "invalid batch operation")
  (let* ((fn (lookup table (get spec 1))) (any (= (head spec) "any"))
         (name (cat4 "lispect_" (head spec) "_" (ffi-name (get spec 1))))
         (params (node "")) (pointers (node "")) (args (node "")) (loads (node "")) (checks (node "")))
    (require (found fn) "unknown batch function")
    (require (= (get (at fn 2) 3) (if any "bool" "i64")) "wrong batch result type")
    (each (ffi-params fn) (lambda ((p node)) unit (require (= (get p 1) "i64") "expected i64 batch argument")))
    (fold (i 2 (size spec)) (n 0)
      (let ((id (decimal (- i 2))))
        (put params (cat4 "const unsigned char *b" id ",size_t z" id))
        (put pointers (cat "b" id))
        (ffi-input (at spec i) id args loads checks) 0))
    (require (= (size args) (size (ffi-params fn))) "wrong batch argument count")
    (let ((out (node "")))
      (put out (cat3 "static int " name "_range(const unsigned char *const *buffers,size_t lo,size_t hi,uint64_t *out){"))
      (put out "uint64_t total=0;for(size_t i=lo;i<hi;++i){")
      (put out (join loads "")) (put out (ffi-call fn args))
      (put out (if any "if(v.n){total=1;break;}" "total+=(uint64_t)v.n;"))
      (put out "}*out=total;return 0;}")
      (put out (cat4 "int " name "(size_t n," (cat (join params ",") ",uint64_t *out){")))
      (put out "if(!out)return 1;")
      (put out (join checks "\n"))
      (put out (cat3 "const unsigned char *buffers[]={" (join pointers ",") "};"))
      (put out (if (or any (= jobs "1"))
                  (cat3 "return " name "_range(buffers,0,n,out);}")
                  (cat4 "return lp_sum_ranges(" name "_range,buffers,n,out," (cat jobs ");}"))))
      (join out "\n"))))
(defun shared-source ((m node) (code str) (opts node)) str
  (let* ((table (at m 1)) (names (node "")) (out (node "")))
    (require (> (size table) 0) "no functions to export")
    (put out "#define LISPECT_SHARED") (put out code)
    (each table (lambda ((fn node)) unit
      (let ((name (ffi-name (tag fn))))
        (require (not (found (lookup names name))) "duplicate export name")
        (put names name) (put out (ffi-scalar fn name)))))
    (each (read-all (get (at opts 0) 0)) (lambda ((spec node)) unit
      (put out (ffi-batch table spec (get opts 0)))))
    (join out "\n")))

; Keep diagnostic locations separate from the syntax checked by both backends.
(defun compiler-where ((lines node) (x node)) unit
  (when (= (tag lines) "json")
    (fold (i 0 (size lines)) (n 0)
      (let ((entry (at lines i)))
        (when (same-node? x (at entry 0)) (diagnostic-at "" (pos entry) true)) 0))
    (progn0)))
(defun script-where ((m node) (body node) (x node)) unit
  (when (and (> (size m) 9) (same-node? body (at m 9)))
    (compiler-where (at m 8) (if (= (head x) "%echo") (at x 1) x))))

(defun compile-file ((src str) (forms node) (op str) (opts node)) str
  (let* ((m (add (add (two "" (library) (node "")) (node "")) (node "")))
         (script (node "(")) (claims (node "")))
    (push! m (node "0"))
    (push! m (at opts 0))
    (when (= (get opts 6) "arm64")
      (set-tag! m "arm64") (push! m (arm-unit)))
    (if (> (size opts) 7) (push! m (at opts 7)) (progn0))
    (each forms (lambda ((x node)) unit
      (compiler-where (at opts 5) x)
      (cond ((= (head x) "defmacro") (declare-macro m x))
            ((= (head x) "defun") (declare-fn m x))
            ((= (head x) "defthm") (progn0))
            ((= op "emit-eval") (push! script (two "(" (node "%echo") x)))
            (else (push! script x)))))
    (when (= (size m) 6) (push! m (missing)))
    (let ((table (name-index (at m 0))))
      (each (at m 1) (lambda ((b node)) unit (push! (name-bucket table (tag b)) b)))
      (push! m table))
    (push! m (at opts 5)) (push! m script)
    (each forms (lambda ((x node)) unit
      (compiler-where (at opts 5) x)
      (cond ((= (head x) "defun")
             (emit-function m (get (named-lookup (at m 7) (get x 1)) 0) (at x 2) (at x 3) x 4 (node "")))
            ((= (head x) "defthm") (theorem m x claims))
            (else (progn0)))))
    (push! script (one "(" (node "progn")))
    (emit-function m "entry" (node "(") (node "unit") script 0 (node ""))
    (if (or (= op "verify") (= (get opts 1) "yes")
            (and (> (size claims) 0) (not (= op "check"))))
      (move opts (verify-all m claims script)) (progn0))
    (move (at opts 2) (size (at m 1))) (move (at opts 3) (size claims))
    (move (at opts 4) (- (size script) 1))
    (let* ((code (cat4 (if (= (tag m) "parallel") "#define LISPECT_PARALLEL\n" "")
      "#include \"lispect.h\"\n" (join (at m 2) "\n") (cat "\n" (join (at m 3) "\n")))))
      (validate-mode src (cat code "\n") (get opts 0) (= op "emit-eval") (> (size opts) 7))
      (cond ((= (tag m) "arm64") (arm-link (at m 6)))
            ((> (size (at opts 0)) 0)
             (require (= (size script) 1) "scripts cannot be exported")
             (shared-source m code opts))
            (else code)))))

; BEGIN PACKED FRONTEND
; Streaming typed lowering. Token indices name subtrees, locations include
; both the type and the frame offset. The runtime checks every operand and
; emits the same words as arm64.lisp. A rejected operation restarts using
; the general translator. See the numeric service table in arm64-packed.h.
(defun pack-child ((x i64) (i i64)) i64 (native-step 1 x i))
(defun pack-end ((x i64)) i64 (native-step 2 x 0))
(defun pack-count ((x i64)) i64 (native-step 3 x 0))
(defun pack-check ((ok bool)) i64 (if ok 0 (native-step 99 0 0)))
(defun pack-sequence ((start i64) (end i64) (tail bool)) i64
  (pack-check (< start end))
  (let ((next (pack-end start)))
    (if (= next end) (pack-at start tail)
      (let ((base (native-step 9 0 0)))
        (pack-expr start)
        (native-step 10 base 0)
        (pack-sequence next end tail)))))
(defun pack-args ((x i64) (start i64)) i64
  (fold (i start (pack-count x)) (arg (pack-child x start))
    (native-step 5 (pack-expr arg) 0) (pack-end arg)))
(defun pack-branch ((x i64) (end i64) (multi bool) (tail bool)) i64
  (pack-check (if multi (>= (pack-count x) 2) (= (pack-count x) 4)))
  (if (and multi (= (pack-end x) end))
    (progn (native-step 20 x 0) (pack-sequence (pack-child x 1) end tail))
    (let* ((test (pack-expr (pack-child x (if multi 0 1))))
           (skip (native-step 11 test 0))
           (yes (if multi (pack-sequence (pack-child x 1) (pack-end x) tail)
                          (pack-at (pack-child x 2) tail)))
           (slot (native-step 12 0 0))
           (dst (native-step 13 slot yes))
           (done (native-step 14 skip 0))
           (no (if multi (pack-branch (pack-end x) end true tail)
                         (pack-at (pack-child x 3) tail))))
      (native-step 13 dst no)
      (native-step 15 done 0)
      dst)))
(defun pack-bind ((x i64) (serial bool) (tail bool)) i64
  (let* ((pairs (pack-child x 1)) (saved (native-step 16 0 0))
         (slot (native-step 12 0 0)) (base (native-step 9 0 0)))
    (fold (i 0 (pack-count pairs)) (pair (+ pairs 1))
      (pack-check (= (pack-count pair) 2))
      (native-step 17 (+ pair 1) (pack-expr (pack-child pair 1)))
      (when serial (native-step 18 0 0))
      (pack-end pair))
    (native-step 18 0 0)
    (let ((dst (native-step 13 slot (pack-sequence (pack-end pairs) (pack-end x) tail))))
      (native-step 10 base 0) (native-step 19 saved 0) dst)))
(defun pack-fold ((x i64)) i64
  (let* ((r (pack-child x 1)) (a (pack-child x 2)))
    (pack-check (and (= (pack-count r) 3) (= (pack-count a) 2)))
    (let* ((lo (pack-expr (pack-child r 1))) (hi (pack-expr (pack-child r 2)))
           (init (pack-expr (pack-child a 1))) (saved (native-step 16 0 0))
           (idx (native-step 13 (native-step 12 0 0) lo))
           (acc (native-step 13 (native-step 12 0 0) init)))
      (native-step 17 (+ r 1) idx) (native-step 17 (+ a 1) acc) (native-step 18 0 0)
      (let* ((test (native-step 21 idx hi))
             (updated (pack-sequence (pack-end a) (pack-end x) false)))
        (native-step 13 acc updated) (native-step 22 idx test)
        (native-step 19 saved 0) acc))))
(defun pack-while ((x i64)) i64
  (let* ((plain (native-step 23 x 0))
         (body (if (/= plain 0) plain
                 (progn
                   (native-step 35 (pack-expr (pack-child (pack-child x 2) 1))
                                   (pack-expr (pack-child (pack-child x 3) 1)))
                   (pack-child x 4))))
         (begin (native-step 24 0 0))
         (guard (pack-expr (pack-child x 1))) (stop (native-step 11 guard 0)))
    (pack-sequence body (pack-end x) false)
    (native-step 25 begin stop)
    (native-step 7 0 5)))
(defun pack-expr ((x i64)) i64 (pack-at x false))
; Only a direct call in a result position can reuse the named frame.
; The workspace checks the target and signature before emitting a jump.
(defun pack-at ((x i64) (tail bool)) i64
  (let ((op (native-step 0 x 0)))
    (cond
      ((= op 0) (native-step 4 x 0))
      ((= op 1) (pack-args x 1) (native-step (if tail 37 6) x 0))
      ((or (= op 2) (= op 3)) (pack-bind x (= op 3) tail))
      ((= op 4) (pack-branch x (pack-end x) false tail))
      ((= op 5) (pack-branch (pack-child x 1) (pack-end x) true tail))
      ((or (= op 6) (= op 7))
       (let ((dst (native-step 7 (if (= op 6) 1 0) 2)))
         (fold (i 1 (pack-count x)) (p (+ x 2))
           (let ((done (native-step 11 dst (- op 6))))
             (native-step 13 dst (pack-at p (and tail (= (pack-end p) (pack-end x)))))
             (native-step 15 done 0) (pack-end p)))
         dst))
      ((or (= op 8) (= op 9))
       (fold (i 1 (pack-count x)) (a (native-step 7 (- op 8) 1))
         (native-step (if (= op 8) 26 27) a (pack-expr (pack-child x i)))))
      ((or (= op 10) (= op 11))
       (pack-check (= (pack-count x) 3))
       (native-step (+ op 18) (pack-expr (pack-child x 1)) (pack-expr (pack-child x 2))))
      ((= op 12) (pack-fold x))
      ((= op 13) (pack-while x))
      ((= op 14)
       (let ((body (native-step 30 x 0)))
         (native-step 31 (pack-sequence body (pack-end x) false) 0)))
      ((= op 15)
       (let ((fn (pack-expr (pack-child x 1))))
         (pack-args x 2) (native-step 6 x fn)))
      ((= op 16) (native-step 32 x 0))
      ((= op 17)
       (if (= (pack-count x) 1) (native-step 7 0 5)
           (pack-sequence (pack-child x 1) (pack-end x) tail)))
      ((or (= op 18) (= op 19))
       (let ((done (native-step 11 (pack-expr (pack-child x 1)) (- op 18))))
         (pack-sequence (pack-child x 2) (pack-end x) tail)
         (native-step 15 done 0) (native-step 7 0 5)))
      ((= op 20) (pack-check (= (pack-count x) 2)) (native-step 33 (pack-expr (+ x 2)) 0))
      ((= op 21) (native-step 36 (native-step 7 0 1) (pack-expr (+ x 2))))
      (else (native-step 99 0 0)))))
(defun pack-body ((x i64)) i64
  (pack-sequence (native-step 34 x 0) (pack-end x) true))
; END PACKED FRONTEND
; BEGIN ARM64 BACKEND
; Apple AArch64. All instruction selection, branch patching and relocation
; are here. The image writer only packs the resolved little-endian words.
; x19 = root frame, x20 = parameters, x21 = captures, x22 = result address,
; x23 = runtime service vector. x9..x12 and x16 are caller-saved scratch.
(defun arm? ((f node)) bool (> (size f) 3))
(defun arm-unit () node
  (two "arm64" (read-all "enter leave clear closure requires ensures p_node p_same p_tag p_retag p_size p_at p_push p_set p_cons p_car p_cdr p_endp p_length p_showlist p_bytes p_byte p_slice p_cat p_join p_lower p_decimal p_numeric p_integer p_streq p_div p_rem p_print p_write p_showint p_showbool p_shownode p_showfn p_showunit p_assert p_argc p_arg p_argint p_argor p_read p_gc p_live p_cycles p_root20 p_z3 p_probe p_build p_run p_error p_assemble p_step p_isarm p_process p_console p_location") (node "")))
(defun arm-word ((f node) (w i64)) unit (put (at f 3) (decimal w)))
(defun arm-pc ((f node)) i64 (size (at f 3)))
(defun arm-patch ((f node) (pc i64) (word i64)) unit
  (set-at! (at f 3) pc (node (decimal word))))
(defun arm-imm ((f node) (rd i64) (v i64)) unit
  ; MOVZ, followed by only the nonzero MOVK halfwords.
  (arm-word f (+ 3531603968 (shl (logand v 65535) 5) rd)) ; 0xd2800000
  (fold (i 1 4) (n 0)
    (let ((h (logand (shr v (* i 16)) 65535)))
      (when (/= h 0) (arm-word f (+ 4068474880 (shl i 21) (shl h 5) rd))) 0)) ; 0xf2800000
  (progn0))
(defun arm-add ((f node) (rd i64) (rn i64) (offset i64)) unit
  (require (and (>= offset 0) (< offset 16777216)) "ARM64 slot offset")
  (arm-word f (+ 2432696320 (shl (logand offset 4095) 10) (shl rn 5) rd)) ; 0x91000000
  (when (>= offset 4096)
    (arm-word f (+ 2436890624 (shl (shr offset 12) 10) (shl rd 5) rd)))) ; 0x91400000
(defun arm-base ((s str)) i64
  (cond ((begins s "s[") 19) ((begins s "a[") 20)
        ((begins s "self.o->items[") 21) (else (error "ARM64 invalid operand") 0)))
(defun arm-offset ((s str)) i64
  (* 24 (integer (slice s (if (= (peek s 1) 91) 2 14) (- (bytes s) 1)))))
(defun arm-addr ((f node) (rd i64) (s str)) unit (arm-add f rd (arm-base s) (arm-offset s)))
(defun arm-mem ((f node) (load bool) (reg i64) (s str)) unit
  (let ((op (if load 4181721088 4177526784)) (base (arm-base s)) (off (arm-offset s))) ; 0xf9400000, 0xf9000000
    (if (< off 32768)
      (arm-word f (+ op (shl off 7) (shl base 5) reg))
      (progn (arm-add f 12 base off) (arm-word f (+ op (shl 12 5) reg))))))
(defun arm-copy-to ((f node) (dst i64) (src str)) unit
  (arm-addr f 12 src)
  (arm-word f 2839554441) ; ldp x9,x10,[x12]
  (arm-word f 4181723531) ; ldr x11,[x12,#16]
  (arm-word f (+ 2835359753 (shl dst 5))) ; 0xa9002809
  (arm-word f (+ 4177528843 (shl dst 5)))) ; 0xf900080b
(defun arm-copy ((f node) (dst node) (src node)) unit
  (when (arm? f)
    (if (numeric-type? (get src 0))
      (progn (arm-mem f true 9 (tag src)) (arm-mem f false 9 (tag dst)))
      (progn (arm-addr f 0 (tag dst)) (arm-copy-to f 0 (tag src))))))
(defun arm-service ((f node) (id i64)) unit
  (arm-word f (+ 4181721840 (shl id 10))) ; ldr x16,[x23,#8*id]
  (arm-word f 3594453504)) ; blr x16
(defun arm-begin ((f node) (name str)) unit
  (push! f (node name)) (push! f (node ""))
  (arm-word f 2847702013) ; stp fp,lr,[sp,#-64]!
  (arm-word f 2432697341) ; mov fp,sp
  (arm-word f 2835436531) (arm-word f 2835504117) (arm-word f 4177533943) ; 0xa90153f3, 0xa9025bf5, 0xf9001bf7
  (arm-add f 22 0 0) (arm-add f 20 1 0) (arm-add f 21 2 0) (arm-add f 23 3 0)
  (arm-word f 0) (arm-word f 0) ; slots patched at end
  (arm-service f 0) (arm-add f 19 0 0))
; The final scratch extent is known only after both arms have been lowered.
; Patch each tail transfer with add x20,x19,#lo and add x20,x20,#hi,lsl #12.
(defun arm-tail-patches ((f node) (tail node)) unit
  (when (arm? f)
    (let ((off (* (pos f) 24)))
      (require (< off 16777216) "ARM64 tail argument offset")
      (fold (i 1 (size tail)) (n 0)
        (let ((pc (pos (at tail i))))
          (arm-patch f pc (+ 2432696320 (shl (logand off 4095) 10) (shl 19 5) 20))
          (arm-patch f (+ pc 1) (+ 2436890624 (shl (shr off 12) 10) (shl 20 5) 20)) 0))
      (progn0))))
(defun arm-end ((f node) (v node) (stack bool)) unit
  (let ((count (pos f)))
    (require (<= count 1048576) "ARM64 root frame too large")
    (arm-patch f 9 (+ 3531603968 (shl (logand count 65535) 5))) ; 0xd2800000
    (arm-patch f 10 (+ 4070572032 (shl (shr count 16) 5)))) ; 0xf2a00000
  (if stack
    (let ((bytes (logand (+ (* (pos f) 24) 15) -16)))
      ; Only numeric leaves qualify. No references, allocation or user calls.
      (arm-patch f 9 (+ 3531603977 (shl bytes 5))) ; movz x9,bytes
      (arm-patch f 10 3408487423) ; sub sp,sp,x9
      (arm-patch f 11 2432697331) ; mov x19,sp
      (arm-patch f 12 3573751839) (arm-patch f 13 3573751839) ; nop
      (arm-mem f true 9 (tag v))
      (arm-word f 2835381961) ; stp x9,xzr,[x22]
      (arm-word f 4177529567) ; str xzr,[x22,#16]
      (arm-word f 2432697279)) ; mov sp,fp
    (progn (arm-copy-to f 22 (tag v)) (arm-add f 0 19 0) (arm-service f 1)))
  (arm-word f 4181728247) (arm-word f 2839698421) (arm-word f 2839630835) ; 0xf9401bf7, 0xa9425bf5, 0xa94153f3
  (arm-word f 2831449085) (arm-word f 3596551104) ; 0xa8c47bfd, 0xd65f03c0
  (push! (at (at (at f 0) 6) 1) (one (tag (at f 3)) (two "0" (at f 3) (at f 4)))))
(defun arm-fix ((f node) (name str) (op str)) unit
  (push! (at f 4) (two (decimal (arm-pc f)) (node name) (node op)))
  (arm-word f 0))
(defun arm-link ((unit node)) str
  (let* ((funcs (at unit 1)) (labels (name-index funcs)) (text (node ""))
         (words (fold (i 0 (size funcs)) (pc 1)
           (let ((fn (at (at funcs i) 0)))
             (move fn pc) (+ pc (size (at fn 0)))))))
    (require (<= words 1048576) "ARM64 code exceeds 4 MiB")
    (put text "// lispect-arm64-v1")
    (put text (decimal (+ 335544320 (pos (at (lookup funcs "entry") 0))))) ; 0x14000000
    (each funcs (lambda ((item node)) unit
      (let* ((fn (at item 0)) (code (at fn 0)))
        (each (at fn 1) (lambda ((fix node)) unit
          (let* ((pc (pos fix)) (target (named-lookup labels (get fix 0)))
                 (delta (- (pos (at target 0)) (+ (pos fn) pc))))
            (if (= (get fix 1) "bl")
              (set-at! code pc (node (decimal (+ 2483027968 (logand delta 67108863))))) ; 0x94000000
              (let ((dist (* 4 (if (< delta 0) (- delta) delta))))
                ; ADR x3, . then add/sub a full section-relative byte displacement.
                (set-at! code pc (node "268435459"))
                (set-at! code (+ pc 1) (node (decimal (+ 3531603977 (shl (logand dist 65535) 5))))) ; 0xd2800009
                (set-at! code (+ pc 2) (node (decimal (+ 4070572041 (shl (shr dist 16) 5))))) ; 0xf2a00009
                (set-at! code (+ pc 3) (node (decimal (if (< delta 0) 3406364771 2332622947))))))))) ; 0xcb090063, 0x8b090063
        (put text (join code "\n")))))
    (join text "\n")))

; CBZ/CBNZ and B. Conditional jumps skip an unrestricted forward B, so a
; large function never silently truncates a 19-bit conditional displacement.
(defun arm-mark ((f node)) i64 (if (arm? f) (arm-pc f) 0))
(defun arm-hole ((f node)) i64
  (let ((pc (arm-mark f))) (when (arm? f) (arm-word f 0)) pc))
(defun arm-test ((f node) (test node) (invert bool)) i64
  (when (arm? f)
    (arm-mem f true 9 (tag test))
    (arm-word f (if invert 3019898953 3036676169))) ; 0xb4000049, 0xb5000049
  (arm-hole f))
(defun arm-here ((f node) (pc i64)) unit
  (when (arm? f) (arm-patch f pc (+ 335544320 (- (arm-pc f) pc))))) ; 0x14000000
(defun arm-back ((f node) (pc i64)) unit
  (when (arm? f) (arm-word f (+ 335544320 (logand (- pc (arm-pc f)) 67108863))))) ; 0x14000000
(defun arm-number ((f node) (ty str) (n i64)) node
  (let ((v (scalar f ty (if (= n -9223372036854775808) "num(INT64_MIN)" (cat3 "num(" (decimal n) ")")))))
    (when (arm? f) (arm-imm f 9 n) (arm-mem f false 9 (tag v))) v))
(defun arm-string ((f node) (s str)) node
  (let ((v (scalar f "str" (c-string s))))
    (when (arm? f)
      (let ((n (+ 1 (/ (bytes s) 4))))
        (arm-addr f 0 (tag v))
        (arm-word f 268435561) ; adr x9, .+12
        (arm-word f 4177528841) ; str x9,[x0,#16]
        (arm-word f (+ 335544321 n)) ; 0x14000001
        (fold (i 0 n) (unused 0)
          (arm-word f (fold (j 0 4) (word 0)
            (let ((c (peek s (+ (* 4 i) j))))
              (if (< c 0) word (+ word (shl c (* j 8))))))) 0)
        (progn0))) v))
(defun arm-clear ((f node) (base i64)) unit
  (when (arm? f)
    (arm-add f 0 19 (* base 24)) (arm-imm f 1 (- (pos f) base)) (arm-service f 2)))
(defun arm-loop ((f node) (i node) (hi node)) i64
  (when (arm? f)
    (arm-mem f true 9 (tag i)) (arm-mem f true 10 (tag hi))
    (arm-word f 3943301439) ; cmp x9,x10
    (arm-word f 1409286219)) ; b.lt .+8
  (arm-hole f))
(defun arm-next ((f node) (i node) (start i64) (end i64)) unit
  (when (arm? f)
    (arm-mem f true 9 (tag i)) (arm-word f 2432697641) (arm-mem f false 9 (tag i)) ; 0x91000529
    (arm-back f start) (arm-here f end)))
(defun arm-guard ((f node) (v node) (pre bool)) unit
  (when (arm? f)
    (arm-mem f true 9 (tag v)) (arm-word f 3036676201) ; cbnz x9, .+12
    (arm-service f (if pre 4 5))))

; Typed i64 and Boolean operations. These instructions need no tag tests.
(defun arm-alu ((op str)) i64
  (cond ((= op "p_add") 2332688681) ((= op "p_sub") 3406430505) ; 0x8b0a0129, 0xcb0a0129
        ((= op "p_mul") 2601155881) ((= op "p_band") 2315911465) ; 0x9b0a7d29, 0x8a0a0129
        ((= op "p_bor") 2852782377) ((= op "p_xor") 3389653289) ; 0xaa0a0129, 0xca0a0129
        ((= op "p_shl") 2596938025) ((= op "p_shr") 2596940073) ; 0x9aca2129, 0x9aca2929
        ((= op "p_not") 3527409961) ; 0xd2400129
        ; Inverse condition code for CSET (CSINC X9,XZR,XZR,cond).
        ((= op "p_eq") 1) ((= op "p_lt") 10) ((= op "p_le") 12)
        ((= op "p_gt") 13) ((= op "p_ge") 11) (else -1)))
(defun arm-primitive ((f node) (dst node) (op str) (args node)) unit
  (when (arm? f)
    (let ((ins (arm-alu op)))
      (if (>= ins 0)
        (progn
          (arm-mem f true 9 (get args 0))
          (when (= (size args) 2) (arm-mem f true 10 (get args 1)))
          (if (< ins 16)
            (progn (arm-word f 3943301439) (arm-word f (+ 2594113513 (shl ins 12)))) ; 0xeb0a013f, 0x9a9f07e9
            (arm-word f ins))
          (arm-mem f false 9 (tag dst)))
        (let* ((names (at (at (at f 0) 6) 0))
               (id (fold (i 0 (size names)) (k -1) (if (= (get names i) op) i k))))
          (require (>= id 0) (cat "ARM64 missing service " op))
          (arm-addr f 0 (tag dst))
          (fold (i 0 (size args)) (n 0) (arm-addr f (+ i 1) (get args i)) 0)
          (arm-service f id))))))
(defun arm-prim-value ((f node) (ty str) (op str) (args node)) node
  (let ((dst (scalar f ty (cat4 op "(" (join args ",") ")"))))
    (arm-primitive f dst op args) dst))
(defun arm-args ((f node) (vs node)) i64
  ; All originals are still in traced caller slots. Keep SP 16-byte aligned.
  (let ((n (logand (+ (* (size vs) 24) 15) -16)))
    (require (< n 65536) "ARM64 argument vector too large")
    (when (> n 0)
      (arm-imm f 9 n) (arm-word f 3408487423) ; sub sp,sp,x9
      (fold (i 0 (size vs)) (k 0)
        (arm-add f 0 31 (* i 24)) (arm-copy-to f 0 (get vs i)) 0))
    (arm-add f 1 31 0) n))
(defun arm-call ((f node) (dst node) (kind str) (callee str) (args node)) node
  (when (arm? f)
    (let ((n (arm-args f args)))
      (arm-addr f 0 (tag dst))
      (cond ((= kind "closure")
             (arm-imm f 2 (size args))
             (arm-fix f callee "adr") (arm-word f 0) (arm-word f 0) (arm-word f 0)
             (arm-service f 3))
            ((= kind "indirect")
             (arm-addr f 12 callee) (arm-word f 4181722505) ; object
             (arm-word f 4181731618) (arm-word f 4181732656) ; items, code
             (arm-add f 3 23 0) (arm-word f 3594453504)) ; 0xd63f0200
            (else (arm-imm f 2 0) (arm-add f 3 23 0) (arm-fix f callee "bl")))
      (when (> n 0) (arm-imm f 9 n) (arm-word f 2334745599)))) ; add sp,sp,x9
  dst)
; END ARM64 BACKEND
; BEGIN TRANSLATION KERNEL (generated from proof/translation.lisp)
; Translation validation for the standalone C backend. This file has its
; own reader, type and ABI tables, and worker recognizer. It never executes
; the target. Validation consumes all instructions, including error paths.
(defun reject ((why str)) unit (error (cat "E_TRANSLATION: " why)))
(defun demand ((ok bool) (why str)) unit (if ok (assert true) (reject why)))
(defun surround ((a str) (b str) (c str)) str (cat a (cat b c)))
(defun part ((x node) (i i64)) str (tag (at x i)))
(defun number ((x node)) i64 (integer (tag x)))
(defun tick ((x node)) unit (set-tag! x (decimal (+ (number x) 1))))
(defun include-one ((xs node) (x node)) node (push! xs x) xs)
(defun pair ((s str) (v node)) node (include-one (node s) v))
(defun copy-env ((xs node)) node
  (fold (i 0 (size xs)) (dst (node "")) (include-one dst (at xs i))))
(defun find-last ((xs node) (key str)) node
  (fold (i 0 (size xs)) (r (node "")) (if (= (part xs i) key) (at xs i) r)))

; Source reader for byte strings, case-folded identifiers, integers,
; lists and semicolon comments. No dependency on the compiler reader.
(defun current ((s str) (p node)) i64
  (if (< (number p) (bytes s)) (byte-at s (number p)) -1))
(defun escaped ((b i64)) str
  (cond ((= b 110) "\n") ((= b 116) "\t") ((= b 114) "\r")
        ((= b 92) "\\") ((= b 34) "\"") (else (reject "string escape") "")))
(defun read-text ((s str) (p node)) node
  (let* ((parts (node "")))
    (tick p)
    (while (not (= (current s p) 34))
      (demand (>= (current s p) 0) "unclosed text")
      (if (= (current s p) 92)
        (progn (tick p) (push! parts (node (escaped (current s p)))))
        (push! parts (node (slice s (number p) (+ (number p) 1)))))
      (tick p))
    (tick p) (pair "\"" (node (join parts "")))))
(defun parse-list ((s str) (p node) (outer bool)) node
  (let* ((result-list (node "(")))
    (while (and (>= (current s p) 0) (not (= (current s p) 41)))
      (let* ((b (current s p)) (begin (number p)))
        (cond ((<= b 32) (tick p))
              ((= b 59)
               (while (and (>= (current s p) 0) (not (= (current s p) 10))) (tick p)))
              ((= b 40) (tick p) (push! result-list (parse-list s p false)))
              ((= b 34) (push! result-list (read-text s p)))
              ((or (= b 39) (= b 44) (= b 96))
               (tick p)
               (push! result-list (node (cond ((= b 39) "'") ((= b 44) ",") (else "@backquote")))))
              (else
                (while (let* ((ch (current s p)))
                  (and (> ch 32) (not (= ch 40)) (not (= ch 41)) (not (= ch 59)) (not (= ch 34)) (not (= ch 39)) (not (= ch 44)) (not (= ch 96))))
                  (tick p))
                (let* ((word (slice s begin (number p))))
                  (demand (not (= (byte-at word 0) 64)) "reserved name")
                  (push! result-list (node (lower word))))))))
    (if outer (demand (= (current s p) -1) "unexpected closing parenthesis")
      (progn (demand (= (current s p) 41) "unclosed form") (tick p)))
    (let* ((out (node "(")) (prefixes (node "0")))
      (fold (i 0 (size result-list)) (n 0)
        (let* ((v (at result-list i)) (key (tag v)))
          (if (or (= key "'") (= key ",") (= key "@backquote"))
            (push! prefixes (node (cond ((= key "'") "quote") ((= key ",") "unquote") (else "quasiquote"))))
            (progn
              (push! out (fold (j 0 (pending-prefixes prefixes)) (item v)
                (include-one (pair "(" (at prefixes (- (size prefixes) (+ j 1)))) item)))
              (set-tag! prefixes (decimal (size prefixes))))) 0))
      (demand (= (pending-prefixes prefixes) 0) "dangling prefix") out)))
(defun pending-prefixes ((xs node)) i64
  (- (size xs) (number xs)))
(defun source ((s str)) node
  (let* ((p (node "0")))
    (if (begins s "#!")
      (while (and (>= (current s p) 0) (not (= (current s p) 10))) (tick p)) (assert true))
    (parse-list s p true)))
(defun split-lines ((s str)) node
  (let* ((out (node "")))
    (let* ((end (fold (i 0 (bytes s)) (start 0)
                 (if (= (byte-at s i) 10)
                   (progn (push! out (node (slice s start i))) (+ 1 i)) start))))
      (demand (= end (bytes s)) "trailing partial line") out)))
(defun begins ((s str) (prefix str)) bool
  (and (>= (bytes s) (bytes prefix)) (= (slice s 0 (bytes prefix)) prefix)))
(defun function-key ((s str)) str
  (let* ((p (node "9")))
    (demand (begins s "static V ") "function header")
    (while (not (= (current s p) 40))
      (demand (> (current s p) 0) "unterminated header") (tick p))
    (slice s 9 (number p))))
(defun header ((key str)) str (surround "static V " key "(V self,V *a)"))
(defun c-index ((lines node) (jobs str)) node
  ; [declarations, bodies, signatures, judgement count, macros, workers,
  ;  consumed worker count, next body ordinal, expected jobs]
  (let* ((decls (node "")) (bodies (node "")) (workers (node ""))
         (parallel (= (part lines 0) "#define LISPECT_PARALLEL"))
         (pos (node (if parallel "2" "1"))) (last (node "")) (idx (node "0")))
    (demand (= (part lines (- (number pos) 1)) "#include \"lispect.h\"") "unexpected preamble")
    (push! idx decls) (push! idx bodies) (push! idx (node "")) (push! idx (node "0"))
    (push! idx (node "0")) (push! idx workers) (push! idx (node "0")) (push! idx (node "0"))
    (push! idx (node jobs))
    (demand (and (>= (number (at idx 8)) 1) (<= (number (at idx 8)) 64)
                 (= (part idx 8) (decimal (number (at idx 8))))) "worker count")
    (while (< (number pos) (size lines))
      (let* ((line (part lines (number pos))))
        (cond
          ((begins line "static V ")
           (let* ((key (function-key line)) (prefix (header key)))
             (cond ((= line (cat prefix ";"))
                    (demand (= (size last) 0) "late declaration")
                    (push! decls (node key)))
                   (else
                    (demand (= (tag (find-last bodies key)) "") "duplicate body")
                    (let* ((b (pair key (node line)))) (push! bodies b) (push! last b))))))
          ((begins line "static void *reduce")
           (let* ((w (pair (cat "reduce" (decimal (size last))) (node line))))
             (push! workers w) (push! last w)))
          (else (push! (at last (- (size last) 1)) (node line)))))
      (tick pos))
    (demand (= parallel (> (size workers) 0)) "worker preamble")
    (demand (= (size bodies) (size decls)) "body count") idx))
(defun op-name ((x node)) str
  (if (and (= (tag x) "(") (> (size x) 0)) (part x 0) ""))

; Trusted primitive typing and ABI, independent of the source's builtins table.
(defun primitives () node
  (source "((+ p_add i64 i64 i64) (- p_sub i64 i64 i64) (* p_mul i64 i64 i64)
    (/ p_div i64 i64 i64) (rem p_rem i64 i64 i64)
    (>= p_ge bool i64 i64) (> p_gt bool i64 i64) (< p_lt bool i64 i64) (<= p_le bool i64 i64)
    (not p_not bool bool) (logior p_bor i64 i64 i64)
    (logxor p_xor i64 i64 i64) (shl p_shl i64 i64 i64)
    (same-node? p_same bool node node) (write p_write unit str)
    (gc p_gc unit) (gc-live p_live i64) (gc-count p_cycles i64)
    (cons p_cons list i64 list) (car p_car i64 list) (cdr p_cdr list list)
    (endp p_endp bool list) (length p_length i64 list)
    (arg-int-or p_argor i64 i64 i64) (logand p_band i64 i64 i64) (shr p_shr i64 i64 i64)
    (node p_node node str) (at p_at node node i64) (tag p_tag str node)
    (push! p_push unit node node) (set-at! p_set unit node i64 node)
    (set-tag! p_retag unit node str) (size p_size i64 node) (join p_join str node str)
    (cat p_cat str str str) (slice p_slice str str i64 i64) (bytes p_bytes i64 str)
    (lower p_lower str str) (byte-at p_byte i64 str i64)
    (decimal p_decimal str i64) (integer p_integer i64 str) (integer? p_numeric bool str)
    (print p_print unit str) (error p_error unit str) (assert p_assert unit bool)
    (argc p_argc i64) (arg p_arg str i64) (arg-int p_argint i64 i64)
    (native-assemble p_assemble bool str str str str (fn (i64) i64))
    (native-step p_step i64 i64 i64 i64) (native-arm64? p_isarm bool)
    (run-process p_process node node str) (console p_console str str str)
    (diagnostic-at p_location unit str i64 bool)
    (native-run p_run unit str i64) (native-build p_build unit str str str)
    (probe-z3 p_probe str str) (root20 p_root20 i64 i64) (z3-query p_z3 str str) (read-file p_read str str))"))
(defun register ((idx node) (forms node)) unit
  (let* ((table (at idx 2)) (ops (at (primitives) 0)))
    (fold (i 0 (size ops)) (dummy 0)
      (let* ((sig (at ops i)))
        (push! table (include-one (pair (part sig 0) (at sig 1)) sig)) 0))
    (fold (i 0 (size forms)) (n 0)
      (let* ((def (at forms i)))
        (cond ((= (op-name def) "defun")
               (let* ((key (part def 1)))
                 (demand (or (and (= key "size") (= (part (find-last table key) 0) "p_size"))
                             (= (tag (find-last table key)) "")) "name collision")
                 (push! table (include-one (pair key (node (cat "f" (decimal n)))) def)) (+ n 1)))
              ((= (op-name def) "defmacro")
               (push! (at idx 4) (pair (part def 1) def)) n)
              (else n))))
    ; Build an independent index after checking declaration order and collisions.
    (let ((buckets (fold (j 0 256) (out (node "")) (include-one out (node "")))))
      (fold (j 0 (size table)) (n 0)
        (let ((item (at table j))) (push! (signature-bucket buckets (tag item)) item) 0))
      (set-at! idx 2 buckets))))
(defun signature-bucket ((buckets node) (key str)) node
  (at buckets (fold (j 0 (bytes key)) (h 17)
                (logand (logxor (* 31 h) (byte-at key j)) 255))))
(defun find-signature ((idx node) (key str)) node
  (find-last (signature-bucket (at idx 2) key) key))
(defun render-types ((ps node) (param bool)) str
  (let* ((ts (node "")))
    (fold (i 0 (size ps)) (dummy 0)
      (let* ((x (at ps i)))
        (push! ts (node (type-of (if param (at x 1) x)))) 0))
    (join ts " ")))
(defun signature-text ((ps node) (ret str)) str
  (surround "(fn (" (render-types ps true) (surround ") " ret ")")))
(defun ty ((v node)) str (part v 0))
(defun type-of ((x node)) str
  (if (= (tag x) "(")
    (progn
      (demand (and (= (size x) 3) (= (op-name x) "fn")) "function type")
      (surround "(fn (" (render-types (at x 1) false) (surround ") " (type-of (at x 2)) ")")))
    (tag x)))
(defun typed ((v node) (expected str)) unit
  (demand (= (ty v) expected) (surround "expected " expected (cat " at " (tag v)))))

; A judgement consumes a prefix of target code. Its conclusion gives a
; typed location, with all previously live bindings unchanged.
(defun book ((k node)) node (at k 0))
(defun env ((k node)) node (at k 2))
(defun slot ((i i64)) str (surround "s[" (decimal i) "]"))
(defun reserve ((k node) (t str)) node
  (let* ((v (pair (slot (number k)) (node t)))) (tick k) v))

; Retarget just the closed scalar worker vocabulary. The caller and the
; fallback worker keep the full V ABI. Captures are converted at entry.
(defun word-line ((s str)) str
  (cond ((= s "V sum=num(0);") "W sum=w_num(0);")
        ((= s "for(V idx=num(task->lo); idx.n<task->hi; ++idx.n){")
         "for(W idx=w_num(task->lo); idx.n<task->hi; ++idx.n){")
        ((begins s "clear(") (cat "w_" s))
        ((begins s "s[")
         (let* ((eq (fold (j 0 (bytes s)) (n 0) (if (= (byte-at s j) 61) (+ j 1) n)))
                (rhs (slice s eq (bytes s))) (lhs (slice s 0 eq)))
           (cond ((begins rhs "p_") (surround lhs "w_" (slice rhs 2 (bytes rhs))))
                 ((begins rhs "num(") (surround lhs "w_" rhs))
                 (else s))))
        (else s)))

(defun consume ((k node) (instruction str)) unit
  (let* ((expected (if (> (size k) 3) (word-line instruction) instruction)))
  (let* ((code (at k 1)) (seen (part code (number code))))
    (demand (= expected seen)
      (cat (cat (tag code) " in body, expected ") (surround expected " got " seen)))
    (tick code))))
(defun assign ((k node) (v node) (rhs str)) unit
  (consume k (surround (tag v) "=" (cat rhs ";"))))
(defun derive ((k node) (t str) (rhs str)) node
  (let* ((v (reserve k t))) (assign k v rhs) v))
(defun drop-range ((k node) (lo i64)) unit
  (if (= lo (number k)) (assert true)
    (consume k (surround "clear(s+" (decimal lo)
      (surround "," (decimal (- (number k) lo)) ");")))))
(defun derive-seq ((k node) (x node) (i i64) (tail node)) node
  (demand (< i (size x)) "empty sequence")
  (fold (j i (- (size x) 1)) (unused 0)
    (let* ((lo (number k))) (judge k (at x j)) (drop-range k lo) 0))
  (judge-at k (at x (- (size x) 1)) tail))
(defun bind-loc ((k node) (key str) (v node)) unit
  (push! (env k) (pair key v)))
(defun derive-let ((k node) (x node) (tail node)) node
  (let* ((old (env k)) (dst (reserve k "?")) (base (number k)) (bindings (at x 1)))
    (let* ((inner (copy-env old)))
    (fold (i 0 (size bindings)) (unused 0)
      (let* ((b (at bindings i)))
        (demand (= (size b) 2) "invalid binding")
        (push! inner (pair (part b 0) (judge k (at b 1))))
        (if (= (op-name x) "let*") (set-at! k 2 inner) (assert true)) 0))
    (set-at! k 2 inner))
    (let* ((v (derive-seq k x 2 tail)))
      (set-at! k 2 old) (assign k dst (tag v)) (drop-range k base)
      (pair (tag dst) (node (ty v))))))
(defun derive-if ((k node) (x node) (i i64) (tail node)) node
  ; i=0 for a direct if. Positive indices walk cond without expanding it.
  (let* ((branch (if (= i 0) x (at x i))))
    (if (and (> i 0) (= (+ i 1) (size x)))
      (progn (demand (= (part branch 0) "else") "missing final else") (derive-seq k branch 1 tail))
      (let* ((test (judge k (at branch (if (= i 0) 1 0)))))
        (typed test "bool")
        (consume k (surround "if(" (tag test) ".n){"))
        (let* ((yes (if (= i 0) (judge-at k (at x 2) tail) (derive-seq k branch 1 tail)))
               (dst (reserve k (ty yes))))
          (assign k dst (tag yes)) (consume k "}else{")
          (let* ((no (if (= i 0) (judge-at k (at x 3) tail) (derive-if k x (+ 1 i) tail))))
            (typed no (ty yes)) (assign k dst (tag no)) (consume k "}") dst))))))
(defun derive-fold ((k node) (x node)) node
  (let* ((r (at x 1)) (a (at x 2)) (old (env k))
         (lo (judge k (at r 1))) (hi (judge k (at r 2))) (init (judge k (at a 1)))
         (idx (derive k "i64" (tag lo))) (sum (derive k (ty init) (tag init))))
    (typed lo "i64") (typed hi "i64")
    (let* ((code (at k 1)) (start (if (= (op-name (at x 3)) "invariant") 4 3)))
      (if (begins (part code (number code)) "if(")
        (check-worker k x start lo hi sum)
        (progn
    (consume k (cat (surround "for(;" (tag idx) ".n<")
                    (surround (tag hi) ".n;" (cat (tag idx) ".n++){"))))
    (set-at! k 2 (copy-env old))
    (bind-loc k (part r 0) idx) (bind-loc k (part a 0) sum)
    (let* ((step (derive-seq k x start (node ""))))
      (typed step (ty sum)) (assign k sum (tag step)) (consume k "}")
      (set-at! k 2 old) sum))))))
(defun derive-while ((k node) (x node)) node
  (consume k "for(;;){")
  (let* ((test (judge k (at x 1))))
    (typed test "bool") (consume k (surround "if(!" (tag test) ".n)break;"))
    ; The two leading loop clauses are ghost syntax and have no target steps.
    (let* ((first (at x 2)) (annotated (and (= (tag first) "(") (= (part first 0) "invariant"))))
      (if annotated
        (demand (and (= (size first) 2) (= (part (at x 3) 0) "decreases")
                     (= (size (at x 3)) 2)) "loop annotation shape")
        (assert true))
      (derive-seq k x (if annotated 4 2) (node "")))
    (consume k "}") (derive k "unit" "num(0)")))
(defun derive-bool ((k node) (x node) (all bool) (tail node)) node
  (let* ((dst (derive k "bool" (if all "num(1)" "num(0)"))))
    (fold (i 1 (size x)) (unused 0)
      (consume k (surround (if all "if(" "if(!") (tag dst) ".n){"))
      (let* ((v (judge-at k (at x i) (if (= i (- (size x) 1)) tail (node "")))))
        (typed v "bool") (assign k dst (tag v)))
      (consume k "}") 0) dst))
(defun derive-ring ((k node) (x node) (sum bool)) node
  (fold (i 1 (size x)) (v (derive k "i64" (if sum "num(0)" "num(1)")))
    (let* ((right (judge k (at x i))))
      (typed right "i64")
      (derive k "i64" (cat (if sum "p_add(" "p_mul(") (surround (tag v) "," (cat (tag right) ")")))))))


(defun vector-text ((args node)) str
  (if (= (size args) 0) "NULL" (surround "(V[]){" (join args ",") "}")))
(defun occurrence ((x node) (key str)) bool
  (if (= (tag x) "(")
    (fold (i 0 (size x)) (matched false)
      (or matched (occurrence (at x i) key)))
    (= (tag x) key)))
(defun derive-lambda ((k node) (x node)) node
  (let* ((idx (book k)) (id (cat "lambda" (tag idx))) (local (node ""))
         (slots (node "")) (bindings (env k)) (ps (at x 1)))
    (demand (= (tag ps) "(") "lambda parameters")
    (fold (i 0 (size bindings)) (unused 0)
      (let* ((binding (at bindings i)) (v (at binding 0)))
        (if (or (> (size (at idx 4)) 0) (occurrence x (tag binding)))
          (progn
            (push! local (pair (tag binding)
              (pair (surround "self.o->items[" (decimal (size slots)) "]") (node (ty v)))))
            (push! slots v))
          (assert true)) 0))
    (prove-function idx id ps (type-of (at x 2)) x 3 local)
    (derive k (signature-text ps (type-of (at x 2))) (cat (surround "closure(" id ",")
      (surround (decimal (size slots)) "," (cat (vector-text slots) ")"))))))
(defun derive-apply ((k node) (x node)) node
  (let* ((f (judge k (at x 1))) (sig (at (source (ty f)) 0))
         (ts (at sig 1)) (args (node "")))
    (demand (and (= (op-name sig) "fn") (= (size x) (+ 2 (size ts)))) "callback signature")
    (fold (i 0 (size ts)) (dummy 0)
      (let* ((v (judge k (at x (+ 2 i)))))
        (typed v (type-of (at ts i))) (push! args v) 0))
    (derive k (type-of (at sig 2)) (cat (surround (tag f) ".o->code(" (tag f))
                          (surround "," (vector-text args) ")")))))
(defun derive-eq ((k node) (x node)) node
  (demand (= (size x) 3) "equality arity")
  (let* ((lhs (judge k (at x 1))) (rhs (judge k (at x 2))) (t (ty lhs)))
    (typed rhs t)
    (demand (or (= t "i64") (= t "str") (= t "bool")) "bad equality")
    (let* ((rhs (cat (if (= t "str") "p_streq(" "p_eq(")
                    (surround (tag lhs) "," (cat (tag rhs) ")")))))
      (derive k "bool" (if (= (op-name x) "=") rhs (surround "p_not(" rhs ")"))))))
(defun derive-call ((k node) (x node) (tail node)) node
  (let* ((binding (find-signature (book k) (part x 0))))
    (demand (> (size binding) 0) (cat "unknown call " (part x 0)))
    (let* ((id (part binding 0)) (sig (at binding 1)) (prim (begins id "p_"))
           (arity (if prim (- (size sig) 3) (size (at sig 2))))
           (ret (if prim (part sig 2) (type-of (at sig 3)))) (args (node "")))
      (demand (= (size x) (+ arity 1)) "argument count")
      (fold (i 0 arity) (unused 0)
        (let* ((v (judge k (at x (+ i 1)))))
          (typed v (if prim (type-of (at sig (+ i 3))) (type-of (at (at (at sig 2) i) 1))))
          (push! args v) 0))
      (if (= id (tag tail))
        (let ((first (number k)))
          ; Each argument must be preserved before any parameter is replaced.
          (fold (j 0 arity) (n 0)
            (derive k (ty (at args j)) (part args j)) 0)
          (consume k "a=next;")
          (fold (j 0 arity) (n 0)
            (consume k (surround "a[" (decimal j) (surround "]=" (slot (+ first j)) ";"))) 0)
          (drop-range k 0) (consume k "goto tail;")
          (push! tail x) (reserve k ret))
        (derive k ret (surround id "("
          (cat (if prim (join args ",") (cat "num(0)," (vector-text args))) ")")))))))
(defun oct ((s str) (i i64)) i64
  (let* ((n (- (byte-at s i) 48)))
    (demand (and (>= n 0) (< n 8)) "expected octal digit") n))
(defun derive-string ((k node) (s str)) node
  (let* ((v (reserve k "str")) (code (at k 1)) (line (part code (number code)))
         (prefix (cat (tag v) "=lit(\"")) (n (bytes prefix)))
    (demand (and (begins line prefix)
                 (= (bytes line) (+ n (* 4 (bytes s)) 3))
                 (= (slice line (- (bytes line) 3) (bytes line)) "\");")) "bad literal layout")
    (fold (i 0 (bytes s)) (unused 0)
      (let* ((j (+ n (* i 4))))
        (demand (and (= (byte-at line j) 92)
          (= (byte-at s i) (+ (* 64 (oct line (+ j 1))) (* 8 (oct line (+ j 2))) (oct line (+ j 3)))))
          "literal byte mismatch") 0))
    (tick code) v))

(defun checked-guard ((k node) (clause node) (pre bool)) unit
  (let* ((v (judge k (at clause 1))))
    (typed v "bool")
    (consume k (surround "if(!" (tag v)
      (if pre
        ".n)LP_FAIL(lit(\"\\162\\145\\161\\165\\151\\162\\145\\163\\040\\146\\141\\151\\154\\145\\144\"));"
        ".n)LP_FAIL(lit(\"\\145\\156\\163\\165\\162\\145\\163\\040\\146\\141\\151\\154\\145\\144\"));")))))
(defun checked-body ((k node) (x node) (start i64) (tail node)) node
  (let* ((pos (node (decimal start))) (post (node "")))
    (while (let* ((op (op-name (at x (number pos)))))
             (or (= op "ensures") (= op "requires") (= op "emits") (= op "decreases")))
      (let* ((c (at x (number pos))))
        (cond ((= (op-name c) "requires") (checked-guard k c true))
              ((= (op-name c) "ensures") (push! post c))
              (else (assert true)))
        (tick pos)))
    (let* ((v (derive-seq k x (number pos) (if (= (size post) 0) tail (node "")))))
      (if (> (size post) 0)
        (progn (bind-loc k "result" v) (checked-guard k (at post 0) false))
        (assert true))
      v)))
(defun macro-tree ((x node) (scope node) (counter node) (prefix str)) node
  (tick counter)
  (cond ((= (op-name x) "unquote") (at (find-last scope (part x 1)) 0))
        ((= (tag x) "(")
         (fold (i 0 (size x)) (out (node "("))
           (include-one out (macro-tree (at x i) scope counter prefix))))
        ((and (> (bytes (tag x)) 2) (begins (tag x) "#:"))
         (node (cat prefix (slice (tag x) 2 (bytes (tag x))))))
        (else x)))
(defun instantiate ((k node) (d node) (call node)) node
  (let* ((args (at d 2)) (counter (at (book k) 4)) (scope (node "")))
    (demand (= (+ (size args) 1) (size call)) "macro arity")
    (fold (i 0 (size args)) (n 0)
      (push! scope (pair (part args i) (at call (+ i 1)))) 0)
    (macro-tree (at (at d 3) 1) scope counter (surround "@" (tag counter) "-"))))
(defun derive-print ((k node) (v node)) node
  (let* ((t (ty v))
         (name (cond ((= t "str") "p_print") ((= t "i64") "p_showint")
                     ((= t "unit") "p_showunit") ((= t "bool") "p_showbool")
                     ((= t "list") "p_showlist") ((= t "node") "p_shownode")
                     (else "p_showfn"))))
    (derive k "unit" (cat name (surround "(" (tag v) ")")))))
(defun derive-list ((k node) (x node) (start i64)) node
  (let* ((args (node "")))
    (fold (i start (size x)) (n 0)
      (let* ((v (judge k (at x i)))) (typed v "i64") (push! args v) 0))
    (fold (i 0 (size args)) (xs (derive k "list" "num(0)"))
      (derive k "list" (surround "p_cons(" (part args (- (size args) (+ i 1)))
                         (surround "," (tag xs) ")"))))))

; Check a reduction independently: inspect free accumulator use, whitelist
; total terms, re-derive the private worker frame and consume the launcher.
(defun pure-term ((x node) (acc str)) unit
  (if (= (tag x) "(")
    (let* ((op (op-name x)))
      (cond ((or (= op "let") (= op "let*"))
             (pure-bindings x acc) (pure-term (at x 2) acc))
            (else
             (demand (or (= op "if") (= op "+") (= op "-") (= op "*") (= op "=")
                         (= op "/=") (= op "not") (= op "and") (= op "or")
                         (= op "<") (= op ">") (= op "<=") (= op ">=")
                         (= op "shl") (= op "shr") (= op "root20") (= op "logxor") (= op "logior")
                         (= op "logand")) "effect or trap in worker")
             (fold (i 1 (size x)) (n 0) (pure-term (at x i) acc) 0)
             (assert true))))
    (demand (not (or (= (tag x) acc) (= (tag x) "\"") (= (tag x) "nil"))) "invalid worker leaf")))
(defun pure-bindings ((x node) (acc str)) unit
  (demand (= (size x) 3) "worker sequence")
  (fold (i 0 (size (at x 1))) (n 0)
    (let* ((b (at (at x 1) i)))
      (demand (not (= (part b 0) acc)) "shadowed accumulator")
      (pure-term (at b 1) acc) 0))
  (assert true))
(defun monoid ((x node) (acc str)) str
  (let* ((op (op-name x)))
    (demand (= (size x) 3) "worker shape")
    (if (or (= op "let") (= op "let*"))
      (progn (pure-bindings x acc) (monoid (at x 2) acc))
      (progn
        (demand (or (= (part x 1) acc) (= (part x 2) acc)) "no accumulator")
        (pure-term (at x (if (= (part x 1) acc) 2 1)) acc)
        (cond ((= op "+") "p_add") ((= op "*") "p_mul") ((= op "logand") "p_band")
              ((= op "logior") "p_bor") ((= op "logxor") "p_xor")
              (else (reject "invalid reduction operator") ""))))))
(defun check-worker ((k node) (x node) (start i64) (lo node) (hi node) (sum node)) node
  (let* ((idx (book k)) (jobs (part idx 8)) (worker-id (cat "reduce" (part idx 7)))
         (small (and (> (size (at idx 8)) 0) (= (number (at idx 6)) 0)))
         (body (find-last (at idx 5) worker-id)) (cursor (copy-env body))
         (w (include-one (include-one (pair "0" idx) cursor) (node "")))
         (step (at x start)) (e (env k)) (captured (node ""))
         (acc (part (at x 2) 0)) (op (monoid step acc))
         (identity (cond ((= op "p_mul") "1") ((= op "p_band") "-1") (else "0"))))
    (if small (push! w (node "word")) (assert true))
    (typed sum "i64")
    (demand (= (+ start 1) (size x)) "extra worker step")
    (set-tag! cursor "1")
    (fold (j 0 (size e)) (n 0)
      (let* ((b (at e j)) (v (at b 0)))
        (if (occurrence step (tag b))
          (progn
            (demand (or (= (ty v) "bool") (= (ty v) "i64")) "non-scalar capture")
            (bind-loc w (tag b) (pair (surround (if small "w_num(task->env[" "task->env[") (decimal (size captured)) (if small "].n)" "]"))
                                     (node (ty v))))
            (push! captured v)) (assert true)) 0))
    (bind-loc w (part (at x 1) 0) (pair "idx" (node "i64")))
    (bind-loc w acc (pair "sum" (node "i64")))
    (consume w (surround "V sum=num(" identity ");"))
    (consume w "for(V idx=num(task->lo); idx.n<task->hi; ++idx.n){")
    (let* ((v (judge w step))) (typed v "i64") (consume w (surround "sum=" (tag v) ";}")))
    (consume w "task->value=sum.n; return NULL;}")
    (demand (= (number cursor) (size cursor)) "worker trailer")
    (demand (= (part body 0)
      (cat (surround "static void *" worker-id (if small "(void *ptr){Task *task=ptr; W s[" "(void *ptr){Task *task=ptr; V s["))
           (cat (tag w) "]={0};"))) "worker frame")
    (tick (at idx 6)) (tick (at idx 7))
    (consume k (cat (surround "if(" (tag lo) ".n<") (cat (tag hi) ".n){")))
    (consume k (cat (surround "uint64_t len=(uint64_t)" (tag hi) ".n-(uint64_t)") (cat (tag lo) ".n;")))
    (consume k (surround "Task tasks[" jobs (if (occurrence step "root20")
      "]; uint64_t limit=len/16384;" "]; uint64_t limit=len/262144;")))
    (consume k (cat (surround "unsigned n=limit<" jobs " ? (limit?limit:1) : ") (cat jobs ";")))
    (consume k (surround "const V *env=" (vector-text captured) ";"))
    (consume k (surround "uint64_t stride=len/n, start=(uint64_t)" (tag lo) ".n;"))
    (consume k "for(unsigned j=0;j<n;++j){tasks[j].env=env;tasks[j].lo=start;")
    (consume k (surround "tasks[j].hi=(j+1==n)?" (tag hi) ".n:(int64_t)(start+=stride);}"))
    (consume k (surround "dispatch(" worker-id ",tasks,n);"))
    (consume k (cat (surround "for(unsigned j=0;j<n;++j)" (tag sum) "=")
                    (surround op "(" (cat (tag sum) ",num(tasks[j].value));}"))))
    sum))


(defun judge ((k node) (x node)) node (judge-at k x (node "")))
(defun judge-at ((k node) (x node) (tail node)) node
  (tick (at (book k) 3))
  (let* ((key (tag x)))
    (cond ((= key "(")
           (let* ((op (op-name x)))
             (let* ((mac (find-last (at (book k) 4) op)))
             (cond ((> (size mac) 0) (judge-at k (instantiate k (at mac 0) x) tail))
                   ((= (size x) 0) (derive k "list" "num(0)"))
                   ((or (= op "let*") (= op "let")) (derive-let k x tail))
                   ((= op "function")
                    (let* ((b (find-signature (book k) (part x 1))) (sig (at b 1)))
                      (demand (= (op-name sig) "defun") "expected function")
                      (derive k (signature-text (at sig 2) (type-of (at sig 3)))
                        (surround "closure(" (part b 0) ",0,NULL)"))))
                   ((= op "print") (derive-print k (judge k (at x 1))))
                   ((= op "%echo") (let* ((v (judge k (at x 1))))
                     (if (= (ty v) "unit") v (derive-print k v))))
                   ((= op "implies")
                    (derive-if k (include-one (include-one (include-one (pair "(" (node "if"))
                      (at x 1)) (at x 2)) (node "true")) 0 tail))
                   ((or (= op "when") (= op "unless"))
                    (let* ((test (judge k (at x 1))))
                      (typed test "bool")
                      (consume k (surround (if (= op "when") "if(" "if(!") (tag test) ".n){"))
                      (derive-seq k x 2 tail) (consume k "}") (derive k "unit" "num(0)")))
                   ((and (= op "-") (= (size x) 2))
                    (derive-call k (include-one (include-one (pair "(" (node "-")) (node "0")) (at x 1)) (node "")))
                   ((= op "/=") (derive-eq k x))
                   ((= op "list") (derive-list k x 1))
                   ((= op "quote") (derive-list k (at x 1) 0))
                   ((and (= op "progn") (= (size x) 1)) (derive k "unit" "num(0)"))
                   ((= op "if") (demand (= (size x) 4) "if arity") (derive-if k x 0 tail))
                   ((= op "cond") (derive-if k x 1 tail))
                   ((= op "and") (derive-bool k x true tail))
                   ((= op "or") (derive-bool k x false tail))
                   ((= op "while") (derive-while k x))
                   ((= op "fold") (derive-fold k x))
                   ((= op "progn") (derive-seq k x 1 tail))
                   ((= op "lambda") (derive-lambda k x))
                   ((= op "funcall") (derive-apply k x))
                   ((= op "=") (derive-eq k x))
                   ((= op "+") (derive-ring k x true))
                   ((= op "*") (derive-ring k x false))
                   (else (derive-call k x tail))))))
          ((= key "nil") (derive k "list" "num(0)"))
          ((= key "\"") (derive-string k (part x 0)))
          ((= key "true") (derive k "bool" "num(1)"))
          ((= key "false") (derive k "bool" "num(0)"))
          ((integer? key)
           (derive k "i64" (if (= (integer key) -9223372036854775808) "num(INT64_MIN)"
                              (surround "num(" (decimal (integer key)) ")"))))
          (else (let* ((binding (find-last (env k) key)))
                  (demand (> (size binding) 0) (cat "unbound " key)) (at binding 0))))))

; All functions are checked under their signatures, including all recursive
; call sites. The entry derivation checks the top-level effect and unit return.
(defun prove-function ((idx node) (key str) (ps node) (ret str) (x node) (start i64) (scope node)) unit
  (let* ((body (find-last (at idx 1) key)) (cursor (copy-env body))
         (k (include-one (include-one (pair "0" idx) cursor) scope))
         (tail (node (if (= start 4) key "")))
         (looping (and (> (size body) 2) (begins (part body 1) "V *next="))))
    (demand (> (size body) 0) "missing body")
    (demand (= (part (at idx 0) (number idx)) key) (cat "prototype mismatch " key))
    (tick idx)
    (set-tag! cursor (if looping "3" "1"))
    (fold (i 0 (size ps)) (unused 0)
      (let* ((p (at ps i)))
        (demand (= (size p) 2) "parameter shape")
        (bind-loc k (part p 0) (pair (surround "a[" (decimal i) "]") (node (type-of (at p 1))))) 0))
    (let* ((v (if (= key "entry") (derive-seq k x start (node "")) (checked-body k x start tail))))
      (tick (at idx 7)) (typed v ret)
      (demand (= looping (> (size tail) 0)) "tail entry mismatch")
      (when looping
        (demand (and (= (part body 1) (surround "V *next=s+" (tag k) ";"))
                     (= (part body 2) "tail:;")) "invalid tail parameter area")
        (set-tag! k (decimal (+ (number k) (size ps)))))
      (let* ((stack (begins (part body 0) (cat (header key) "{V s["))))
        (if stack
          (progn
            (demand (and (not looping) (= start 4) (= (op-name x) "defun") (<= (number k) 256)
                         (or (= ret "bool") (= ret "i64"))) "invalid stack frame")
            (fold (i 0 (size ps)) (n 0)
              (let ((t (part (at ps i) 1)))
                (demand (or (= t "bool") (= t "i64")) "managed stack argument") 0))
            (fold (i 4 (size x)) (n 0)
              (let ((term (at x i)))
                (pure-term (if (or (= (op-name term) "ensures") (= (op-name term) "requires"))
                             (at term 1) term) "") 0))
            (demand (= (part body 0) (cat (header key)
              (surround "{V s[" (if (= (number k) 0) "1" (tag k)) "]={0};"))) "stack extent mismatch")
            (consume k (surround "return " (tag v) ";}")))
          (progn
            (demand (= (part body 0) (cat (header key) (surround "{V *s=enter(" (tag k) ");")))
                    (cat "frame extent mismatch " key))
            (consume k (surround "return leave(s," (tag v) ");}"))))
        (demand (= (number cursor) (size cursor)) (cat "extra instructions " key))))))
(defun validate-mode ((src str) (code str) (jobs str) (echo bool) (small bool)) node
  (let* ((forms (source src)) (index (c-index (split-lines code) jobs))
         (n (node "0")) (th (node "0")) (script (node "(")))
    (if small (push! (at index 8) (node "word")) (assert true))
    (register index forms)
    (fold (i 0 (size forms)) (unused 0)
      (let* ((d (at forms i)) (op (op-name d)))
        (cond ((= op "defun")
               (prove-function index (cat "f" (tag n)) (at d 2) (type-of (at d 3)) d 4 (node "")) (tick n))
              ((= op "defthm")
               (prove-function index (cat "thm" (tag th)) (at d 2) "bool" d 3 (node "")) (tick th))
              ((= op "defmacro") (assert true))
              (else (push! script (if echo (include-one (pair "(" (node "%echo")) d) d)))) 0))
    (push! script (pair "(" (node "progn")))
    (prove-function index "entry" (node "(") "unit" script 0 (node ""))
    (demand (= (number index) (size (at index 0))) "unchecked function")
    (demand (= (number (at index 6)) (size (at index 5))) "unchecked worker")
    (push! index n) (push! index th) index))
(defun validate ((src str) (code str) (jobs str) (echo bool)) node
  (validate-mode src code jobs echo false))
; END TRANSLATION KERNEL

; BEGIN METAL BACKEND
; The Metal dialect is deliberately closed. User names are resolved to
; generated identifiers. No source fragment can inject MSL or solver commands.
; Values carry type, MSL, signed interval and an optional bit-vector term.
(defun gpu-val ((t str) (code str) (lo i64) (hi i64) (term-text str)) node
  (require (and (<= -2147483648 lo) (<= lo hi) (<= hi 2147483647))
    (cat "E_PROOF: possible i32 overflow in " code))
  (let* ((v (node t)))
    (put v code) (put v (decimal lo)) (put v (decimal hi)) (put v term-text) v))
(defun gpu-code ((v node)) str (get v 0))
(defun gpu-lo ((v node)) i64 (integer (get v 1)))
(defun gpu-hi ((v node)) i64 (integer (get v 2)))
(defun gpu-term ((v node)) str
  (require (not (= (get v 3) "")) "E_UNSUPPORTED: proof requires an integer or Boolean expression")
  (get v 3))
(defun gpu-bv ((x i64)) str (cat3 "(_ bv" (decimal (logand x 4294967295)) " 32)"))
(defun gpu-scalar ((t str) (s str)) node (gpu-val t s 0 0 ""))
(defun gpu-bool ((s str) (e str)) node (gpu-val "bool" s 0 1 e))
(defun gpu-expect ((v node) (t str)) unit
  (require (= (tag v) t) (cat4 "E_TYPE: expected " t ", got " (tag v))))
(defun gpu-msl ((t str)) str (if (= t "i32") "int" t))
(defun gpu-words? ((t str)) bool (or (= t "int2") (= t "int4")))
(defun gpu-dim ((t str)) i64
  (cond ((or (= t "int2") (= t "float2") (= t "float2x2")) 2)
        ((or (= t "float3") (= t "float3x3")) 3)
        ((or (= t "int4") (= t "float4") (= t "float4x4")) 4)
        (else 1)))
(defun gpu-matrix? ((t str)) bool
  (or (= t "float2x2") (= t "float3x3") (= t "float4x4")))
(defun gpu-vector? ((t str)) bool
  (or (= t "float2") (= t "float3") (= t "float4")))
(defun gpu-layout ((t str)) str
  (require (or (= t "i32") (gpu-words? t) (= t "float") (gpu-vector? t) (gpu-matrix? t))
    (cat "E_TYPE: invalid GPU element " t))
  (let* ((d (decimal (gpu-dim t))))
    (cat4 "{" d (if (gpu-matrix? t) (cat "," d) ",1") (if (or (= t "i32") (gpu-words? t)) ",true}" ",false}"))))
(defun gpu-min ((x i64) (y i64)) i64 (if (< x y) x y))
(defun gpu-max ((x i64) (y i64)) i64 (if (> x y) x y))
(defun gpu-min4 ((a i64) (b i64) (c i64) (d i64)) i64 (gpu-min (gpu-min a b) (gpu-min c d)))
(defun gpu-max4 ((a i64) (b i64) (c i64) (d i64)) i64 (gpu-max (gpu-max a b) (gpu-max c d)))
(defun gpu-infix ((a node) (op str) (b node)) str
  (cat4 "(" (gpu-code a) (cat3 " " op " ") (cat (gpu-code b) ")")))
(defun gpu-op ((op str)) str
  (cond ((= op "=") "==") ((= op "/=") "!=") ((= op "logand") "&")
        ((= op "shl") "<<") ((= op "shr") ">>") ((= op "and") "&&")
        ((= op "or") "||") (else op)))
(defun gpu-int-op ((op str) (a node) (b node)) node
  (let* ((x (gpu-lo a)) (y (gpu-hi a)) (u (gpu-lo b)) (v (gpu-hi b))
         (code (gpu-infix a (gpu-op op) b))
         (sop (cond ((= op "+") "bvadd") ((= op "*") "bvmul") (else (binary-op op))))
         (expr-bv (smt2 sop (gpu-term a) (gpu-term b))))
    (cond ((= op "+") (gpu-val "i32" code (+ x u) (+ y v) expr-bv))
          ((= op "-") (gpu-val "i32" code (- x v) (- y u) expr-bv))
          ((= op "*")
           (gpu-val "i32" code
             (if (and (< x 0) (> y 0) (= (gpu-code a) (gpu-code b))) 0 (gpu-min4 (* x u) (* y u) (* x v) (* y v)))
             (gpu-max4 (* x u) (* y u) (* x v) (* y v)) expr-bv))
          ((= op "logand")
           (require (>= u 0) "E_PROOF: expected nonnegative bit mask")
           (gpu-val "i32" code 0 v expr-bv))
          ((or (= op "shr") (= op "shl"))
           (require (and (>= x 0) (>= u 0) (<= v 30)) "E_PROOF: unsafe shift")
           (if (= op "shr")
             (gpu-val "i32" code (shr x v) (shr y u) expr-bv)
             (gpu-val "i32" code (shl x u) (shl y v) expr-bv)))
          (else (require (or (= op "<=") (= op "<") (= op ">") (= op ">=") (= op "=") (= op "/="))
                    (cat "E_TYPE: unknown i32 operation " op))
                (gpu-bool code expr-bv)))))
(defun gpu-binary ((op str) (a node) (b node)) node
  (let* ((ta (tag a)) (tb (tag b)) (code (gpu-infix a (gpu-op op) b)))
    (cond ((or (= op "and") (= op "or"))
           (gpu-expect a "bool") (gpu-expect b "bool")
           (gpu-bool code (smt2 op (gpu-term a) (gpu-term b))))
          ((and (= ta "i32") (= tb "i32")) (gpu-int-op op a b))
          ((and (or (= op "+") (= op "-") (= op "*"))
                (or (gpu-vector? ta) (= ta "float") (gpu-matrix? ta)) (= ta tb))
           (gpu-scalar ta code))
          ((and (= op "*") (gpu-matrix? ta) (gpu-vector? tb) (= (gpu-dim ta) (gpu-dim tb)))
           (gpu-scalar tb code))
          ((and (= op "*") (= ta "float") (or (gpu-vector? tb) (gpu-matrix? tb)))
           (gpu-scalar tb code))
          ((and (= op "*") (= tb "float") (or (gpu-vector? ta) (gpu-matrix? ta)))
           (gpu-scalar ta code))
          ((and (= op "dot") (gpu-vector? ta) (= ta tb))
           (gpu-scalar "float" (cat4 "dot(" (gpu-code a) "," (cat (gpu-code b) ")"))))
          ((and (= op "cross") (= ta "float3") (= ta tb))
           (gpu-scalar ta (cat4 "cross(" (gpu-code a) "," (cat (gpu-code b) ")"))))
          (else (fail (cat4 "E_TYPE: " op (cat " " ta) (cat " " tb)))))))

; Context: bindings, statements, SMT prelude, obligations, uniform ranges,
; input layouts, input declarations, grid, phase. Expressions are strict,
; including both operands of a select. Every load must be independently safe.
(defun gpu-assertion ((g node) (formula str)) unit
  (put (at g 2) (smt1 "assert" formula)))
(defun gpu-goal ((g node) (formula str) (msg str)) unit
  (push! (at g 3) (one msg (node formula))))
(defun gpu-name ((g node)) str
  (move g (+ (pos g) 1)) (cat "v" (tag g)))
(defun gpu-bind ((g node) (key str) (v node)) unit
  (push! (at g 0) (one key v)))
(defun gpu-lookup ((g node) (name str)) node
  (let* ((b (lookup (at g 0) name)))
    (require (found b) (cat "E_NAME: unknown GPU variable " name)) (at b 0)))
(defun gpu-save ((g node) (v node)) node
  (let* ((id (gpu-name g)) (t (tag v)) (s (get v 3)))
    (require (not (begins t "buffer:")) "E_TYPE: buffers can only be loaded")
    (put (at g 1) (cat4 "  const " (gpu-msl t) (cat3 " " id " = ") (cat (gpu-code v) ";")))
    (if (= s "") (progn0)
      (put (at g 2) (cat4 "(define-fun " id (if (= t "bool") " () Bool " " () (_ BitVec 32) ") (cat s ")"))))
    (gpu-val t id (gpu-lo v) (gpu-hi v) (if (= s "") "" id))))
(defun gpu-constant ((x node)) node
  (require (and (= (size x) 0) (integer? (tag x))) "E_TYPE: expected i32 literal")
  (let ((n (integer (tag x))))
    (gpu-val "i32" (if (= n -2147483648) "(-2147483647-1)" (decimal n)) n n (gpu-bv n))))
(defun gpu-construct ((g node) (op str) (x node)) node
  (let* ((dim (gpu-dim op)) (pieces (node ""))
         (argty (if (gpu-matrix? op) (cat "float" (decimal dim)) "float")))
    (arity x dim)
    (fold (i 1 (size x)) (unused 0)
      (let* ((v (gpu-expr g (at x i))))
        (gpu-expect v argty) (put pieces (gpu-code v)) 0))
    (gpu-scalar op (cat4 op "(" (join pieces ",") ")"))))
; Raw integer words (including packed pixel channels) have no assumed range.
(defun gpu-word ((g node) (code str)) node
  (let ((id (gpu-name g)))
    (put (at g 2) (cat3 "(declare-const " id " (_ BitVec 32))"))
    (gpu-val "i32" code -2147483648 2147483647 id)))
(defun gpu-load ((g node) (x node)) node
  (arity x 2)
  (require (= (get g 8) "body") "E_TYPE: buffer read outside kernel body")
  (let* ((buf (gpu-lookup g (get x 1))) (t (tag buf))
         (index (gpu-expr g (at x 2))))
    (require (begins t "buffer:") "E_TYPE: load requires a buffer")
    (gpu-expect index "i32")
    (gpu-goal g (smt2 "bvult" (gpu-term index) "extent") "buffer index out of range")
    (let* ((element (slice t 7 (bytes t))) (code (cat4 (gpu-code buf) "[" (gpu-code index) "]")))
      (if (= element "i32")
        (gpu-word g code)
        (gpu-scalar element code)))))
(defun gpu-choice ((g node) (x node)) node
  (arity x 3)
  (let* ((test (gpu-expr g (at x 1))) (yes (gpu-expr g (at x 2))) (no (gpu-expr g (at x 3))))
    (gpu-expect test "bool") (gpu-expect no (tag yes))
    (let ((code (cat4 "(" (gpu-code test) (cat3 "?" (gpu-code yes) ":") (cat (gpu-code no) ")"))))
      (require (not (begins (tag yes) "buffer:")) "E_TYPE: cannot select buffers")
      (gpu-val (tag yes) code (gpu-min (gpu-lo yes) (gpu-lo no)) (gpu-max (gpu-hi yes) (gpu-hi no))
        (if (= (get yes 3) "") "" (smt3 "ite" (gpu-term test) (gpu-term yes) (gpu-term no)))))))
; Only finite, bounded decimal syntax enters the generated MSL literal.
(defun gpu-real? ((s str)) bool
  (let* ((start (if (= (peek s 0) 45) 1 0)) (n (bytes s)))
    (and (>= (- n start) 3) (<= n 32)
      (= (fold (i start n) (dots 0)
           (let* ((b (byte-at s i)))
             (cond ((and (> i start) (< i (- n 1)) (= b 46)) (+ dots 1))
                   ((and (>= b 48) (<= b 57)) dots)
                   (else 100)))) 1))))
; Universal iteration index for load safety. The nonempty minimum lies in
; the body's interval. Do not equate it to a particular symbolic iteration.
(defun gpu-min-over ((g node) (x node)) node
  (arity x 2)
  (require (= (get g 8) "body") "E_TYPE: min-over requires a kernel body")
  (require (not (found (at g 11))) "E_LIMIT: nested min-over")
  (set-tag! (at g 11) "loop")
  (let* ((pair (at x 1)) (old (at g 0)) (i (gpu-name g)) (best (gpu-name g)))
    (require (and (group? pair) (= (size pair) 2)) "E_TYPE: expected (index limit)")
    (name-ok (get pair 0))
    (let ((limit (gpu-expr g (at pair 1))))
      (gpu-expect limit "i32")
      (require (and (>= (gpu-lo limit) 1) (<= (gpu-hi limit) 4096))
               "E_PROOF: min-over requires 1..4096 iterations")
      (put (at g 2) (cat3 "(declare-const " i " (_ BitVec 32))"))
      (gpu-assertion g (smt2 "bvult" i (gpu-term limit)))
      (put (at g 1) (cat3 "  int " best " = 2147483647;"))
      ; Expose independent loads and minima to the Apple GPU scheduler.
      (if (>= (gpu-hi limit) 8) (put (at g 1) "  #pragma clang loop unroll_count(8)") (progn0))
      (put (at g 1) (cat4 "  for(int " i (cat4 "=0; " i "<" (gpu-code limit)) (cat3 "; ++" i "){")))
      (set-at! g 0 (copy-env old))
      (gpu-bind g (get pair 0) (gpu-val "i32" i 0 (- (gpu-hi limit) 1) i))
      (let* ((v (gpu-expr g (at x 2))) (lo (gpu-lo v)) (hi (gpu-hi v)))
        (gpu-expect v "i32")
        (set-tag! (at g 11) "")
        (set-at! g 0 old)
        (put (at g 1) (cat4 "    " best (cat4 " = min(" best ", " (gpu-code v)) ");\n  }"))
        (put (at g 2) (cat3 "(declare-const " best " (_ BitVec 32))"))
        (gpu-assertion g (smt2 "bvsle" (gpu-bv lo) best))
        (gpu-assertion g (smt2 "bvsle" best (gpu-bv hi)))
        (gpu-val "i32" best lo hi best)))))
(defun gpu-expr ((g node) (x node)) node
  (let* ((op (head x)))
    (cond ((not (group? x))
           (cond ((integer? (tag x)) (gpu-constant x))
                 ((gpu-real? (tag x)) (gpu-scalar "float" (cat (tag x) "f")))
                 ((or (= (tag x) "true") (= (tag x) "false")) (gpu-bool (tag x) (tag x)))
                 (else (gpu-lookup g (tag x)))))
          ((= op "let*")
           (require (not (= (get g 8) "grid")) "E_TYPE: grid must be a scalar expression")
           (arity x 2)
           (let* ((old (at g 0)) (pairs (at x 1)))
             (require (group? pairs) "E_TYPE: expected bindings")
             (set-at! g 0 (copy-env old))
             (each pairs (lambda ((b node)) unit
               (require (and (group? b) (= (size b) 2)) "E_TYPE: bad binding")
               (name-ok (get b 0))
               (gpu-bind g (get b 0) (gpu-save g (gpu-expr g (at b 1))))))
             (let ((v (gpu-expr g (at x 2)))) (set-at! g 0 old) v)))
          ((= op "load") (gpu-load g x))
          ((= op "min-over") (gpu-min-over g x))
          ((= op "if") (gpu-choice g x))
          ((or (gpu-matrix? op) (gpu-vector? op)) (gpu-construct g op x))
          ((= op "lane")
           (arity x 2)
           (let* ((v (gpu-expr g (at x 1))) (i (gpu-lo (gpu-constant (at x 2)))) (t (tag v)))
             (require (and (> (gpu-dim t) 1) (>= i 0) (< i (gpu-dim t))) "E_TYPE: component out of range")
             (let ((code (cat4 "(" (gpu-code v) ")[" (cat (decimal i) "]"))))
               (if (gpu-words? t) (gpu-word g code)
                 (gpu-scalar (if (gpu-matrix? t) (cat "float" (decimal (gpu-dim t))) "float") code)))))
          ((= op "transpose")
           (arity x 1)
           (let ((matrix (gpu-expr g (at x 1))))
             (require (gpu-matrix? (tag matrix)) "E_TYPE: transpose requires a matrix")
             (gpu-scalar (tag matrix) (cat3 "transpose(" (gpu-code matrix) ")"))))
          ((= op "float")
           (arity x 1)
           (let ((v (gpu-expr g (at x 1))))
             (gpu-expect v "i32") (gpu-scalar "float" (cat3 "float(" (gpu-code v) ")"))))
          ((= op "isqrt")
           (arity x 1)
           (require (= (get g 8) "body") "E_TYPE: isqrt is only available in a kernel body")
           (let* ((v (gpu-expr g (at x 1))) (id (gpu-name g)))
             (gpu-expect v "i32")
             (require (and (>= (gpu-lo v) 0) (< (gpu-hi v) 1048576)) "E_PROOF: isqrt domain")
             (set-tag! (at g 9) "root")
             (put (at g 2) (cat3 "(declare-const " id " (_ BitVec 32))"))
             (gpu-assertion g (smt2 "bvule" id (gpu-bv 1023)))
             (gpu-val "i32" (cat3 "lp_isqrt(" (gpu-code v) ")") 0 1023 id)))
          ((or (= op "min") (= op "max"))
           (arity x 2)
           (let* ((a (gpu-expr g (at x 1))) (b (gpu-expr g (at x 2))) (small (= op "min")))
             (gpu-expect a "i32") (gpu-expect b "i32")
             (gpu-val "i32" (cat4 "lp_" op "(" (cat4 (gpu-code a) "," (gpu-code b) ")"))
               (if small (gpu-min (gpu-lo a) (gpu-lo b)) (gpu-max (gpu-lo a) (gpu-lo b)))
               (if small (gpu-min (gpu-hi a) (gpu-hi b)) (gpu-max (gpu-hi a) (gpu-hi b)))
               (smt3 "ite" (smt2 "bvslt" (gpu-term a) (gpu-term b))
                 (gpu-term (if small a b)) (gpu-term (if small b a))))))
          (else
            (require (>= (size x) 3) (cat "E_TYPE: invalid GPU operation " op))
            (require (or (= (size x) 3) (= op "+") (= op "*") (= op "and") (= op "or"))
                     "E_TYPE: binary operation")
            (fold (i 2 (size x)) (a (gpu-expr g (at x 1)))
              (gpu-binary op a (gpu-expr g (at x i))))))))


(defun gpu-uniform ((g node) (x node)) unit
  (require (= (size x) 4) "E_TYPE: uniform needs a lower and upper bound")
  (let* ((lo (gpu-lo (gpu-constant (at x 2)))) (hi (gpu-hi (gpu-constant (at x 3))))
         (slot (decimal (size (at g 4)))) (id (cat "u" slot)))
    (gpu-bind g (get x 0) (gpu-val "i32" (cat3 "p[" slot "]") lo hi id))
    (put (at g 4) (cat4 "{" (decimal lo) "," (cat (decimal hi) "}")))
    (put (at g 2) (cat3 "(declare-const " id " (_ BitVec 32))"))
    (gpu-assertion g (smt2 "bvsle" (gpu-bv lo) id))
    (gpu-assertion g (smt2 "bvsle" id (gpu-bv hi)))))
(defun gpu-parameter ((g node) (x node)) unit
  (require (and (group? x) (>= (size x) 2)) "E_TYPE: expected kernel parameter")
  (let* ((key (get x 0)) (t (at x 1)))
    (name-ok key)
    (require (not (or (= key "gid") (= key "count") (found (lookup (at g 0) key))))
      (cat "E_NAME: reserved or duplicate kernel parameter " key))
    (if (= (tag t) "i32")
      (progn
        (require (= (size (at g 5)) 0) "E_TYPE: list uniforms before buffers")
        (gpu-uniform g x))
      (progn
        (require (and (= (size x) 2) (= (head t) "buffer") (= (size t) 2)) "E_TYPE: expected (buffer T)")
        (let* ((elem (get t 1)) (bindings (at g 5)) (id (cat "in" (decimal (size bindings)))))
          (require (< (size bindings) 29) "E_LIMIT: too many Metal buffers")
          (put bindings (gpu-layout elem))
          (put (at g 6) (cat4 "device const " (gpu-msl elem) (cat3 "* " id " [[buffer(")
                             (cat (decimal (+ 1 (size bindings))) ")]]")))
          (gpu-bind g key (gpu-scalar (cat "buffer:" elem) id)))))))
(defun gpu-prove ((g node) (opts node) (reduce bool)) unit
  (let* ((decls (join (at g 2) "\n")) (goals (at g 3))
         (base (cat "(set-option :timeout 5000)\n(set-logic QF_BV)\n" (cat decls "\n"))))
    (require (= (z3-query (cat base "(check-sat)\n")) "sat\n") "E_SOLVER: kernel domain inconclusive or empty")
    (each goals (lambda ((goal node)) unit
      (let ((reply (z3-query (cat4 base "(assert (not " (get goal 0) "))\n(check-sat)\n"))))
        (require (= reply "unsat\n") (if (= reply "sat\n") (cat "E_PROOF: " (tag goal))
                                         "E_SOLVER: GPU proof inconclusive")))))
    ; For positive SIMD width, each active group has a unique leader.
    ; The host allocates ceil(n/width) slots; padding can't own a slot.
    (if reduce
      (require (= (z3-query
        "(set-option :timeout 5000)
         (declare-const n Int) (declare-const w Int)
         (declare-const i Int) (declare-const j Int)
         (assert (and (> n 0) (<= n 268435456) (> w 0) (<= w 1024)
                      (<= 0 i) (< i n) (<= 0 j) (< j n)))
         (assert (or (>= (div i w) (div (+ n (- w 1)) w))
                     (and (= 0 (mod i w)) (= 0 (mod j w)) (= (div i w) (div j w)) (distinct i j))
                     (> (* 4194303 w) 4294967295) (> (* n 4194303) 9223372036854775807)))
         (check-sat)") "unsat\n") "E_SOLVER: SIMD reduction obligations failed")
      (progn0))
    (if (found (at g 9))
      (require (= (z3-query "(set-option :timeout 5000)
(set-logic QF_NIA)
(declare-const x Int) (declare-const r Int) (declare-const b Int)
(define-fun t () Int (+ r b))
(define-fun next () Int (ite (<= (* t t) x) t r))
(assert (and (<= 0 x) (< x 1048576) (<= 0 r) (<= r 1023) (<= 1 b) (<= b 512)
 (<= (* r r) x) (< x (* (+ r (* 2 b)) (+ r (* 2 b))))))
(check-sat)
(assert (not (and (<= (* next next) x) (< x (* (+ next b) (+ next b))) (<= next 1023) (< (* t t) 2147483648))))
(check-sat)
") "sat\nunsat\n") "E_SOLVER: isqrt step not established")
      (progn0))
    ; Array byte offsets are evaluated by the host and Metal as size_t.
    ; Prove separation for all layouts (4 to 64 bytes of Metal storage).
    (require (= (z3-query "(set-option :timeout 5000)
      (declare-const i Int) (declare-const j Int) (declare-const n Int) (declare-const s Int)
      (assert (and (<= 0 i) (< i j) (< j n) (<= n 268435456) (<= 4 s) (<= s 64)))
      (check-sat)
      (assert (or (> (+ (* i s) s) (* j s)) (> (+ (* j s) s) (* n s)) (> (* n s) 17179869184)))
      (check-sat)") "sat\nunsat\n") "E_SOLVER: overlapping map elements")
    (move opts (+ (size goals) 1 (if reduce 1 0) (if (found (at g 9)) 1 0) (if (found (at g 10)) 1 0)))))
(defun gpu-aligned? ((g node)) bool
  (let* ((query (cat3 "(set-logic QF_BV)\n(set-option :timeout 5000)\n" (join (at g 2) "\n")
                   "\n(assert (distinct (bvand extent #x000000ff) #x00000000))\n(check-sat)\n")))
    (= (z3-query query) "unsat\n")))
(defun gpu-shader ((g node) (reduce bool) (v node)) str
  (let* ((parts (node "")) (params (node "")) (aligned (gpu-aligned? g)))
    (if aligned (set-tag! (at g 10) "aligned") (progn0))
    (put parts "#include <metal_stdlib>\nusing namespace metal;")
    (put parts "inline int lp_min(int a,int b){return min(a,b);}\ninline int lp_max(int a,int b){return max(a,b);}")
    (put parts "inline int lp_isqrt(int x){ int r=0; for(int b=512;b;b>>=1){int t=r+b; r=t*t<=x?t:r;} return r; }")
    (put params "constant int *p [[buffer(0)]]")
    (put params (cat3 "device " (if reduce "uint" (gpu-msl (tag v))) " *out [[buffer(1)]]"))
    (each (at g 6) (lambda ((s node)) unit (push! params s)))
    (put params "uint tid [[thread_position_in_grid]]")
    (if reduce
      (progn (put params "uint lane [[thread_index_in_simdgroup]]")
             (put params "uint width [[threads_per_simdgroup]]")) (progn0))
    (put parts (cat3 "kernel void lp_main(" (join params ",\n    ") "){"))
    (put parts (cat3 "  const int count=p[" (decimal (size (at g 4))) "];"))
    (if reduce (put parts "  uint contribution=0;") (progn0))
    (if aligned (put parts "  {") (put parts "  if(tid<uint(count)){"))
    (put parts "  const int gid=int(tid);")
    (put parts (join (at g 1) "\n"))
    (if reduce
      (progn
        (put parts (cat3 "  contribution=uint(" (gpu-code v) ");\n  }"))
        (put parts "  uint subtotal=simd_sum(contribution);")
        (put parts (if aligned "  if(!lane) out[tid/width]=subtotal;"
          "  if(!lane && tid<uint(count)) out[tid/width]=subtotal;")))
      (put parts (cat3 "  out[tid]=" (gpu-code v) ";\n  }")))
    (put parts "}") (join parts "\n")))
(defun gpu-host ((g node) (reduce bool) (t str) (shader str)) str
  (let* ((out (node "")))
    (put out "// lispect-metal\n#include \"lispect-metal.h\"")
    (put out "static lp::Program LP_PROGRAM(){return {")
    (put out (cat3 "R\"LP(" shader ")LP\","))
    (put out (cat3 "{" (join (at g 4) ",") "},"))
    (put out (cat3 "{" (join (at g 5) ",") "},"))
    (put out (cat (gpu-layout t) (if reduce ",true," ",false,")))
    (put out (cat3 "[](const int *p){return " (get g 7) ";}};}"))
    (put out "#ifndef LP_LIBRARY\nint main(int argc,char **argv){return lp::cli(LP_PROGRAM(),argc,argv);}\n#endif")
    (join out "\n")))
(defun gpu-compile ((forms node) (op str) (opts node)) str
  (require (and (= (size forms) 1) (= (head (at forms 0)) "defkernel")) "E_TYPE: one defkernel per GPU module")
  (let* ((x (at forms 0)) (g (node "0")))
    (require (or (= (size x) 6) (= (size x) 7)) "E_TYPE: expected defkernel name parameters output grid [ensures] body")
    (name-ok (get x 1))
    (require (= (get opts 0) "1") "E_USAGE: --jobs is a CPU option")
    (fold (i 0 12) (dummy 0) (put g "") 0)
    (set-tag! (at g 8) "grid")
    (require (<= (size (at x 2)) 128) "E_LIMIT: maximum 128 parameters")
    (require (group? (at x 2)) "E_TYPE: kernel parameters must be a list")
    (each (at x 2) (lambda ((param node)) unit (gpu-parameter g param)))
    (let* ((output-type (at x 3)) (mode (head output-type)) (reduce (= mode "sum"))
           (t (get output-type 1)) (grid (at x 4)))
      (require (and (= (size output-type) 2) (or (= mode "map") (and reduce (= t "i32"))))
        "E_TYPE: expected (map T) or (sum i32)")
      (gpu-layout t)
      (require (and (= (head grid) "grid") (= (size grid) 2)) "E_TYPE: expected (grid extent)")
      (let* ((n (gpu-expr g (at grid 1))))
        (gpu-expect n "i32")
        (require (and (> (gpu-lo n) 0) (<= (gpu-hi n) 268435456)) "E_PROOF: grid must be in 1..268435456")
        (set-tag! (at g 7) (gpu-code n))
        (put (at g 2) (cat3 "(define-fun extent () (_ BitVec 32) " (gpu-term n) ")"))
        (put (at g 2) "(declare-const gid (_ BitVec 32))")
        (gpu-assertion g "(bvult gid extent)")
        (gpu-bind g "gid" (gpu-val "i32" "gid" 0 (- (gpu-hi n) 1) "gid"))
        (gpu-bind g "count" (gpu-val "i32" "count" (gpu-lo n) (gpu-hi n) "extent"))
        (set-tag! (at g 8) "body")
        (let* ((v (gpu-expr g (at x (- (size x) 1)))))
          (gpu-expect v t)
          (gpu-goal g "(and (bvsgt extent #x00000000) (bvule extent #x10000000))" "invalid extent")
          (if reduce
            (gpu-goal g (smt2 "bvule" (gpu-term v) (gpu-bv 4194303)) "sum contribution outside 0..4194303")
            (progn0))
          (let* ((shader (gpu-shader g reduce v)))
            (if (= (size x) 7)
              (let* ((post (at x 5)))
                (require (= (head post) "ensures") "E_TYPE: expected ensures")
                (arity post 1)
                (gpu-bind g "result" v)
                (set-tag! (at g 8) "proof")
                (let* ((test (gpu-expr g (at post 1))))
                  (gpu-expect test "bool") (gpu-goal g (gpu-term test) "kernel postcondition failed")))
              (progn0))
            (gpu-prove g opts reduce)
            (if (= op "emit-metal") shader (gpu-host g reduce t shader))))))))

; END METAL BACKEND

; BEGIN INTERVAL PASS
; Project a counted predicate onto its low coordinate fields. This pass
; never matches filenames, function names, radii or a specific arrangement
; of quadrics. Unsupported shapes yield an empty candidate.
(defun iv-bin ((op str) (a node) (b node)) node (add (two "(" (node op) a) b))
(defun iv-if ((test node) (yes node) (no node)) node (add (iv-bin "if" test yes) no))
(defun iv-num ((n i64)) node (node (decimal n)))
(defun iv-text ((x node)) str
  (if (group? x)
    (let ((pieces (node "")))
      (each x (lambda ((a node)) unit (put pieces (iv-text a))))
      (cat3 "(" (join pieces " ") ")"))
    (tag x)))
(defun iv-same ((x node) (y node)) bool (= (iv-text x) (iv-text y)))
(defun iv-binding ((name str) (rhs node)) node (two "(" (node name) rhs))
(defun iv-var ((i i64)) str (cat "u" (decimal i)))
(defun iv-arity ((x node) (name str) (n i64)) bool
  (and (= (head x) name) (= (size x) (+ n 1))))
(defun iv-fits ((x node) (budget node)) bool
  (if (<= (pos budget) 0) false
    (progn
      (move budget (- (pos budget) 1))
      (fold (i 0 (size x)) (ok true) (and ok (iv-fits (at x i) budget))))))
(defun iv-compare? ((op str)) bool
  (or (= op "<") (= op "<=") (= op ">") (= op ">=")))
(defun iv-math? ((op str)) bool (or (= op "+") (= op "-") (= op "*")))
(defun iv-expand ((x node) (env node) (outer bool)) node
  (let ((op (head x)))
    (cond
      ((not (group? x))
       (let ((ref (lookup env (tag x))))
         (cond ((found ref) (at ref 0))
               ((integer? (tag x)) (iv-num (integer (tag x))))
               (else (missing)))))
      ((and (or (= op "let") (= op "let*")) (= (size x) 3))
       (let* ((pairs (at x 1)) (local-env (copy-env env))
              (ok (fold (i 0 (size pairs)) (ok true)
                (let* ((b (at pairs i))
                       (val (iv-expand (at b 1) (if (= op "let") env local-env) false)))
                  (push! local-env (one (get b 0) val))
                  (and ok (found val))))))
         (if ok (iv-expand (at x 2) local-env outer) (missing))))
      ((and outer (iv-arity x "fold" 3))
       (let* ((r (at x 1)) (a (at x 2)) (e (copy-env env))
              (n (iv-expand (at r 2) env false)))
         (push! e (one (get r 0) (node "it")))
         (push! e (one (get a 0) (node "acc")))
         (if (and (= (get r 1) "0") (= (get a 1) "0") (found n))
           (iv-bin "fold" n (iv-expand (at x 3) e false)) (missing))))
      ((or (iv-math? op) (iv-compare? op) (= op "and") (= op "if")
           (= op "logand") (= op "shl") (= op "shr"))
       (let* ((out (one "(" (node op)))
              (ok (fold (i 1 (size x)) (ok true)
                     (let ((v (iv-expand (at x i) env false)))
                       (push! out v) (and ok (found v))))))
         (if ok out (missing))))
      (else (missing)))))

; Recognize the radix and strip each coordinate selector. The bit-vector
; obligation checks both directions of this index map for the chosen rank.
(defun iv-scale ((x node) (n i64)) bool
  (or (and (= n 1) (= (tag x) "u0"))
      (and (iv-arity x "+" n)
           (fold (i 1 (size x)) (ok true) (and ok (= (get x i) "u0"))))
      (and (iv-arity x "*" 2)
        (or (and (= (get x 1) "u0") (= (get x 2) (decimal n)))
            (and (= (get x 2) "u0") (= (get x 1) (decimal n)))))))
(defun iv-side? ((x node)) bool
  (and (iv-arity x "shl" 2) (= (get x 1) "1") (= (get x 2) "u0")))
(defun iv-coordinate ((x node) (rank i64)) node
  (let ((op (head x)))
    (cond
      ((not (group? x))
       (if (or (= (tag x) "it") (= (tag x) "acc")) (missing) x))
      ((iv-side? x) (node "side"))
      ((and (iv-arity x "shr" 2) (iv-side? (at x 1)) (= (get x 2) "1")) (node "mid"))
      ((and (iv-arity x "shr" 2) (= (get x 1) "it") (iv-scale (at x 2) (- rank 1))) (node "z"))
      ((and (iv-arity x "logand" 2) (iv-arity (at x 2) "-" 2)
            (iv-side? (at (at x 2) 1)) (= (get (at x 2) 2) "1"))
       (let ((index (at x 1)))
         (cond ((= (tag index) "it") (node "x"))
               ((and (iv-arity index "shr" 2) (= (get index 1) "it")
                     (iv-scale (at index 2) 1)) (node (if (= rank 3) "y" "z")))
               (else (missing)))))
      ((or (and (iv-math? op) (>= (size x) 3))
           (iv-compare? op) (= op "and"))
       (let* ((out (one "(" (node op)))
              (ok (fold (i 1 (size x)) (ok true)
                    (let ((v (iv-coordinate (at x i) rank)))
                      (push! out v) (and ok (found v))))))
         (if ok out (missing))))
      (else (missing)))))

; Refuse reassociation when signed thresholds could observe wraparound.
; All intermediate endpoints are within i32 before the next operation,
; so endpoint arithmetic itself fits i64.
(defun iv-bounds ((lo i64) (hi i64)) node
  (if (and (>= lo -2147483647) (<= hi 2147483647))
    (two "range" (iv-num lo) (iv-num hi)) (missing)))
(defun iv-range ((x node)) node
  (let ((s (tag x)) (op (head x)))
    (cond ((integer? s) (iv-bounds (integer s) (integer s)))
          ((= s "side") (iv-bounds 2 512))
          ((= s "mid") (iv-bounds 1 256))
          ((= s "u0") (iv-bounds 1 9))
          ((begins s "u") (iv-bounds -256 256))
          ((or (= s "x") (= s "y") (= s "z")) (iv-bounds 0 511))
          ((not (iv-math? op)) (missing))
          (else
            (fold (i 2 (size x)) (a (iv-range (at x 1)))
              (let ((b (iv-range (at x i))))
                (if (and (found a) (found b))
                  (let* ((l (pos (at a 0))) (h (pos (at a 1))) (u (pos (at b 0))) (v (pos (at b 1))))
                    (cond ((= op "+") (iv-bounds (+ l u) (+ h v)))
                          ((= op "-") (iv-bounds (- l v) (- h u)))
                          (else (iv-bounds
                            (if (and (= (size x) 3) (iv-same (at x 1) (at x 2))) 0
                              (gpu-min4 (* l u) (* l v) (* h u) (* h v)))
                            (gpu-max4 (* l u) (* l v) (* h u) (* h v))))))
                  (missing))))))))
(defun iv-flatten ((x node) (op str) (out node)) unit
  (if (= (head x) op)
    (progn (fold (i 1 (size x)) (n 0) (iv-flatten (at x i) op out) 0) (progn0))
    (push! out x)))
(defun iv-minus ((a node) (b node)) node
  (cond ((= (tag b) "0") a)
        ((and (= (tag a) "0") (iv-arity b "-" 2) (= (get b 1) "0")) (at b 2))
        (else (iv-bin "-" a b))))
(defun iv-plus ((a node) (b node)) node
  (cond ((= (tag a) "0") b) ((= (tag b) "0") a) (else (iv-bin "+" a b))))
; Infer the center by isolating one occurrence of the projected variable.
(defun iv-center ((x node)) node
  (cond ((= (tag x) "z") (iv-num 0))
        ((and (= (size x) 3) (or (= (head x) "+") (= (head x) "-")))
         (let* ((a (at x 1)) (b (at x 2)) (left (mentions? a "z"))
                (rest (if left b a)) (c (iv-center (if left a b))))
           (if (and (found c) (not (mentions? rest "z")))
             (cond ((= (head x) "+") (iv-minus c rest))
                   (left (iv-plus c rest))
                   (else (missing))) (missing))))
        (else (missing))))
(defun iv-reverse ((op str)) str
  (cond ((= op "<") ">") ((= op "<=") ">=") ((= op ">") "<") (else "<=")))
; The descriptor is [inside/outside, center, squared-radius budget, source].
(defun iv-classify ((p node)) node
  (if (not (and (= (size p) 3) (iv-compare? (head p))
                (found (iv-range (at p 1))) (found (iv-range (at p 2))))) (missing)
    (if (not (mentions? p "z")) (one "guard" p)
      (let* ((lhs (mentions? (at p 1) "z")) (left (at p (if lhs 1 2))) (right (at p (if lhs 2 1)))
             (op (if lhs (head p) (iv-reverse (head p))))
             (pieces (node "")) (squares (node "")))
        (iv-flatten left "+" pieces)
        (let* ((other (fold (i 0 (size pieces)) (sum (iv-num 0))
                         (let ((a (at pieces i)))
                           (if (mentions? a "z") (progn (push! squares a) sum) (iv-plus sum a)))))
               (sq (if (= (size squares) 1) (at squares 0) (missing)))
               (tight (or (= op "<") (= op ">=")))
               (budget (iv-minus (iv-minus right other) (iv-num (if tight 1 0))))
               (range (iv-range budget)))
          (if (and (iv-arity sq "*" 2) (iv-same (at sq 1) (at sq 2))
                   (not (mentions? right "z")) (found range) (< (pos (at range 1)) 1048576))
            (let* ((c (iv-center (at sq 1))) (cr (iv-range c)))
              (if (and (found cr) (>= (pos (at cr 0)) -1048576) (<= (pos (at cr 1)) 1048576))
                (add (two (if (or (= op "<") (= op "<=")) "in" "out") c budget) p)
                (missing)))
            (missing)))))))


; Intersect interiors with min; unite concentric exclusions with max.
; Reject nonconcentric exclusions, whose union can be disconnected.
(defun iv-groups ((pred node)) node
  (let* ((terms (node "")) (groups (node "")) (guards (node "")))
    (iv-flatten pred "and" terms)
    (let* ((valid
      (fold (i 0 (size terms)) (ok true)
        (let* ((d (iv-classify (at terms i))) (kind (tag d)))
          (cond ((not (found d)) false)
                ((= kind "guard") (push! guards (at d 0)) ok)
                (else
                 (let* ((key (cat kind (iv-text (at d 0)))) (g (lookup groups key)))
                   (if (found g) (set-at! g 2 (iv-bin (if (= kind "in") "min" "max") (at g 2) (at d 1)))
                     (push! groups (add (two key (node kind) (at d 0)) (at d 1))))
                   ok))))))
      (holes (fold (i 0 (size groups)) (n 0) (+ n (if (= (get (at groups i) 0) "out") 1 0)))))
      (if (and valid (> (size groups) 0) (<= (size groups) 6) (<= holes 1))
          (two "project" groups guards) (missing)))))
(defun iv-class ((x node)) i64
  (cond ((and (= (head x) "*") (or (= (size x) 3) (= (size x) 4))
              (fold (i 1 (size x)) (ok true) (and ok (iv-side? (at x i)))))
         (- (size x) 1))
        ((not (and (iv-arity x "shl" 2) (= (get x 1) "1"))) 0)
        ((iv-scale (at x 2) 3) 3)
        ((iv-scale (at x 2) 2) 2)
        (else 0)))
(defun iv-match ((d node)) node
  (let* ((ps (at d 2)) (env (node ""))
         (ints (fold (i 0 (size ps)) (ok true)
                (push! env (one (get (at ps i) 0) (node (iv-var i))))
                (and ok (= (get (at ps i) 1) "i64"))))
         (body (if (and ints (> (size ps) 0) (<= (size ps) 12))
                     (iv-expand (at d 4) env true) (missing))))
    (if (and (iv-arity body "fold" 2) (iv-fits body (node "1800")))
      (let* ((dim (iv-class (at body 1))) (step (at body 2)))
        (if (and (> dim 0) (iv-arity step "+" 2) (or (= (get step 1) "acc") (= (get step 2) "acc")))
          (let ((test (at step (if (= (get step 1) "acc") 2 1))))
            (if (and (iv-arity test "if" 3) (= (get test 2) "1") (= (get test 3) "0"))
              (let* ((pred (iv-coordinate (at test 1) dim)) (plan (iv-groups pred)))
                (if (found plan)
                  (add (add (add (add (add plan pred) (iv-num dim)) d) (at body 1)) (at test 1))
                  (missing)))
              (missing))) (missing)))
      (missing))))

; Core interval formula for [0,end). Centers, radii and budgets are fixed
; for the whole column. Both code generation and induction use this tree.
(defun iv-key ((kind str) (i i64)) node (node (cat kind (decimal i))))
(defun iv-both ((a node) (b node)) node (iv-bin "and" a b))
(defun iv-length ((lo node) (hi node)) node
  (iv-bin "max" (iv-num 0) (iv-plus (iv-num 1) (iv-minus hi lo))))
(defun iv-core ((plan node) (end node)) node
  (let* ((groups (at plan 0))
         (bounds (add (two "" (iv-num 0) (iv-minus end (iv-num 1))) (node "enabled")))
         (hole (node "")))
    (fold (i 0 (size groups)) (n 0)
      (let* ((c (iv-key "center" i)) (r (iv-key "reach" i)) (t (iv-key "limit" i))
             (low (iv-minus c r)) (high (iv-plus c r)) (ok (iv-bin ">=" t (iv-num 0))))
        (if (= (get (at groups i) 0) "out")
          (progn (push! hole low) (push! hole high) (push! hole ok))
          (progn
            (set-at! bounds 0 (iv-bin "max" (at bounds 0) low))
            (set-at! bounds 1 (iv-bin "min" (at bounds 1) high))
            (set-at! bounds 2 (iv-both (at bounds 2) ok)))) 0))
    (let* ((lo (at bounds 0)) (hi (at bounds 1)) (full (iv-length lo hi))
           (removed (if (= (size hole) 0) (iv-num 0)
             (iv-if (at hole 2)
               (iv-length (iv-bin "max" lo (at hole 0)) (iv-bin "min" hi (at hole 1)))
               (iv-num 0)))))
      (iv-if (at bounds 2) (iv-minus full removed) (iv-num 0)))))
(defun iv-guards ((plan node)) node
  (let ((tests (at plan 1)))
    (fold (i 0 (size tests)) (ok (node "true")) (iv-both ok (at tests i)))))

; SMT reification only sees alpha-renamed leaves and fixed operators.
(defun iv-smt ((x node)) str
  (if (not (group? x))
    (if (and (integer? (tag x)) (< (integer (tag x)) 0))
        (smt1 "-" (decimal (- 0 (integer (tag x))))) (tag x))
    (let* ((op (head x)) (args (node "")))
      (fold (i 1 (size x)) (n 0) (put args (iv-smt (at x i))) 0)
      (smt1 (cond ((= op "min") "mn") ((= op "max") "mx") ((= op "if") "ite") (else op))
            (join args " ")))))
(defun iv-int-defs () str
  "(define-fun mn ((a Int) (b Int)) Int (ite (< a b) a b))
   (define-fun mx ((a Int) (b Int)) Int (ite (> a b) a b))
   (declare-const z Int)
   (declare-const side Int)\n")
(defun iv-proof ((queries node) (label str) (defs str) (pre str) (goal str)) unit
  (let* ((lines (node "")))
    (put lines (cat "; " label))
    (put lines "(reset)\n(set-option :timeout 4000)")
    (put lines defs)
    (put lines (smt1 "assert" pre))
    (put lines "(check-sat)")
    (put lines (smt1 "assert" (smt1 "not" goal)))
    (put lines "(check-sat-using (then simplify solve-eqs (using-params simplify :som true) smt))")
    (put queries (join lines "\n"))))


; Reify the actual source field operations, not just a canonical layout.
; Only the width and fold index may occur in a replaced coordinate subtree.
(defun iv-field-bv ((x node)) str
  (let* ((op (head x)) (s (tag x)))
    (cond ((= s "it") "i") ((= s "u0") "b")
          ((integer? s) (bv (integer s)))
          ((or (iv-math? op) (= op "shl") (= op "shr") (= op "logand"))
           (fold (i 2 (size x)) (value (iv-field-bv (at x 1)))
             (let* ((name (cond ((= op "+") "bvadd") ((= op "*") "bvmul") (else (binary-op op))))
                    (arg-bv (iv-field-bv (at x i))))
               (smt2 name value (if (or (= op "shl") (= op "shr"))
                                   (smt2 "bvand" arg-bv (bv 63)) arg-bv)))))
          (else (error "E_TRANSLATION: unexpected coordinate expression") ""))))
(defun iv-correspond ((old node) (new node) (facts node)) unit
  (if (group? new)
    (progn (require (and (= (head old) (head new)) (= (size old) (size new)))
                    "E_TRANSLATION: expression shape changed")
           (fold (i 1 (size old)) (unused 0)
             (iv-correspond (at old i) (at new i) facts) 0) (progn0))
    (if (group? old)
      (let* ((s (tag new))
             (expected (cond ((= s "side") "side")
                             ((= s "mid") "(bvlshr side one)")
                             ((= s "x") "(bvand (low i) mask)")
                             ((= s "y") "(bvand (bvlshr (low i) b) mask)")
                             ((= s "z") "(high i)")
                             (else (error "E_TRANSLATION: unknown coordinate") ""))))
        (put facts (smt2 "=" (iv-field-bv old) expected)))
      (require (= (tag old) (tag new)) "E_TRANSLATION: leaf changed"))))
(defun iv-fields-proof ((plan node) (qs node) (layout str)) unit
  (let* ((facts (node "")) (range (at plan 5)) (old (at plan 6)))
    (put facts (smt2 "=" (iv-field-bv range) "total"))
    (put facts (smt2 "=" (iv-field-bv (iv-offset (pos (at plan 3)))) "stride"))
    (iv-correspond old (at plan 2) facts)
    (iv-proof qs "source shifts, masks, loop bound and projected stride" layout
        "(and (bvuge b one) (bvule b (_ bv9 64)) (bvult i total))"
        (smt1 "and" (join facts " ")))))

(defun iv-index-proof ((plan node) (qs node)) unit
  (let* ((rank (pos (at plan 3))) (plane-bits (if (= rank 2) "b" "(bvadd b b)"))
         (layout (cat3
          "(set-logic QF_BV)
           (define-sort W () (_ BitVec 64))
           (declare-const b W) (declare-const i W) (declare-const k W) (declare-const j W)
           (define-fun one () W (_ bv1 64))
           (define-fun h () W " plane-bits ")
           (define-fun side () W (bvshl one b))
           (define-fun stride () W (bvshl one h))
           (define-fun total () W (bvshl one (bvadd b h)))
           (define-fun mask () W (bvsub side one))
           (define-fun low ((v W)) W (bvand v (bvsub stride one)))
           (define-fun high ((v W)) W (bvlshr v h))
           (define-fun pack ((p W) (q W)) W (bvor p (bvshl q h)))"))
         (extra (if (= rank 2)
            "(= (bvand (bvlshr i b) mask) (high i))"
            "(= (bvand (bvlshr i b) mask) (bvand (bvlshr (low i) b) mask))")))
    (iv-fields-proof plan qs layout)
    (iv-proof qs "two-sided index bijection, field projection and count bound" layout
      "(and (bvuge b one) (bvule b (_ bv9 64)) (bvult i total) (bvult j stride) (bvult k side))"
      (cat3 "(and (= (pack (low i) (high i)) i) (= (low (pack j k)) j) (= (high (pack j k)) k)
                 (bvult (pack j k) total) (bvult (low i) stride) (bvult (high i) side)
                 (bvule total (_ bv134217728 64)) (= total (bvmul stride side))
                 (= (bvand i mask) (bvand (low i) mask)) " extra ")"))))

(defun iv-proofs ((plan node)) node
  (let* ((groups (at plan 0)) (qs (node "")) (decls (node "")) (geometry (node ""))
         (pred (at plan 2)) (ps (at (at plan 4) 2)))
    (iv-index-proof plan qs)
    (put decls (iv-int-defs))
    (put decls "(declare-const x Int) (declare-const y Int) (declare-const mid Int)")
    (fold (i 0 (size ps)) (n 0)
      (put decls (cat3 "(declare-const " (iv-var i) " Int)")) 0)
    (put geometry (iv-int-defs))
    (put geometry "(declare-const enabled Bool)")
    (let* ((gates (node "")) (raw (node "")) (ranges (node "")))
      (put gates "(> side 0)")
      (put raw (iv-smt (iv-guards plan))) (put ranges "enabled")
      (fold (i 0 (size groups)) (n 0)
        (let* ((g (at groups i)) (inside (= (get g 0) "in"))
               (center (iv-smt (at g 1))) (budget (iv-smt (at g 2)))
               (delta (smt2 "-" "z" center)) (square (smt2 "*" delta delta))
               (c (tag (iv-key "center" i))) (d (tag (iv-key "reach" i))) (t (tag (iv-key "limit" i)))
               (member-test (smt1 "and" (cat4 (smt2 ">=" t "0") " "
                        (smt2 "<=" (smt2 "-" c d) "z") (cat " " (smt2 "<=" "z" (smt2 "+" c d)))))))
          (put raw (smt2 (if inside "<=" ">") square budget))
          (put ranges (if inside member-test (smt1 "not" member-test)))
          (put geometry (cat3 "(declare-const " c " Int)"))
          (put geometry (cat3 "(declare-const " d " Int)"))
          (put geometry (cat3 "(declare-const " t " Int)"))
          (put gates (smt2 ">=" d "0")) 0))
      (iv-proof qs "original normalized predicate equals the discovered grouped constraints"
        (join decls "\n") "true" (smt2 "=" (iv-smt pred) (smt1 "and" (join raw " "))))
      (iv-proof qs "ten-step integer square root invariant"
        "(declare-const x Int) (declare-const r Int) (declare-const bit Int)
         (define-fun trial () Int (+ r bit))
         (define-fun next () Int (ite (<= (* trial trial) x) trial r))"
        "(and (<= 0 x) (< x 1048576) (<= 0 r) (<= r 1023) (<= 1 bit) (<= bit 512)
              (<= (* r r) x) (< x (* (+ r (* 2 bit)) (+ r (* 2 bit)))))"
        "(and (<= (* next next) x) (< x (* (+ next bit) (+ next bit))) (<= next 1023) (< (* trial trial) 2147483648))")
      ; Radicands are exactly representable. Distinct integral squares
      ; differ by at least one. Require correctly rounded binary32 sqrt.
      (iv-proof qs "rounding cannot change the integral part of the CPU root"
        "(set-logic QF_NRA)
         (declare-const floor Real) (declare-const exact Real) (declare-const fp Real)
         (define-fun sq ((v Real)) Real (* v v))"
        "(and (<= 0 floor) (<= floor 1023) (<= floor exact) (< exact (+ floor 1))
              (<= (+ (sq exact) 1) (sq (+ floor 1)))
              (or (and (= exact floor) (= fp exact)) (<= (+ (sq floor) 1) (sq exact)))
              (<= (- exact (/ 1 8192)) fp) (<= fp (+ exact (/ 1 8192))))"
        "(and (<= floor fp) (< fp (+ 1 floor)))")
      (iv-proof qs "squared distance is exactly the inclusive integer interval"
        "(declare-const k Int) (declare-const d Int) (declare-const z Int) (declare-const c Int)"
        "(and (>= d 0) (<= (* d d) (ite (< k 0) 0 k)) (< (ite (< k 0) 0 k) (* (+ d 1) (+ d 1))))"
        "(= (<= (* (- z c) (- z c)) k) (and (>= k 0) (<= (- c d) z) (<= z (+ c d))))")
      (let* ((defs (join geometry "\n")) (domain (smt1 "and" (join gates " ")))
             (prefix (iv-smt (iv-core plan (node "z"))))
             (next (iv-smt (iv-core plan (iv-plus (node "z") (iv-num 1))))))
        (iv-proof qs "prefix base" defs domain (smt2 "=" (iv-smt (iv-core plan (iv-num 0))) "0"))
        (iv-proof qs "each prefix step contributes the original membership bit" defs
          (smt2 "and" domain "(and (<= 0 z) (< z side))")
          (smt2 "=" (smt2 "-" next prefix) (smt3 "ite" (smt1 "and" (join ranges " ")) "1" "0")))
        (iv-proof qs "actual final column expression is bounded by side" defs domain
          (let ((v (iv-smt (iv-core plan (node "side")))))
            (smt2 "and" (smt2 "<=" "0" v) (smt2 "<=" v "side")))))
      qs)))


; Share repeated subexpressions. Only total scalar expressions reach this
; point. Each named operation has the same operands on both backends.
(defun iv-emit ((bindings node) (table node) (x node) (gpu bool)) node
  (if (not (group? x)) x
    (let* ((key (iv-text x)) (old (lookup table key)))
      (if (found old) (at old 0)
        (let* ((op (head x)) (rhs (one "(" (node op))))
          (fold (i 1 (size x)) (n 0)
            (push! rhs (iv-emit bindings table (at x i) gpu)) 0)
          (let* ((name (cat "temp" (decimal (size table))))
                 (expr (cond
                   ((and (not gpu) (= op "isqrt")) (two "(" (node "root20") (at rhs 1)))
                   ((and (not gpu) (or (= op "min") (= op "max")))
                    (iv-if (iv-bin (if (= op "min") "<" ">") (at rhs 1) (at rhs 2))
                           (at rhs 1) (at rhs 2)))
                   (else rhs))))
            (push! bindings (iv-binding name expr))
            (push! table (one key (node name)))
            (node name)))))))
(defun iv-offset ((rank i64)) node
  (iv-bin "shl" (iv-num 1) (iv-bin "*" (iv-num (- rank 1)) (node "u0"))))
(defun iv-step ((plan node) (gpu bool)) node
  (let* ((groups (at plan 0)) (bs (node "(")) (table (node "")) (rank (pos (at plan 3)))
         (gid (node "gid")) (side (node "side")) (bits (node "u0")))
    (push! bs (iv-binding "side" (iv-bin "shl" (iv-num 1) bits)))
    (push! bs (iv-binding "mid" (iv-bin "shr" side (iv-num 1))))
    (push! bs (iv-binding "mask" (iv-minus side (iv-num 1))))
    (push! bs (iv-binding "x" (iv-bin "logand" gid (node "mask"))))
    (if (= rank 3)
      (push! bs (iv-binding "y" (iv-bin "logand" (iv-bin "shr" gid bits) (node "mask"))))
      (progn0))
    (push! bs (iv-binding "enabled" (iv-emit bs table (iv-guards plan) gpu)))
    (fold (i 0 (size groups)) (n 0)
      (let* ((g (at groups i)) (t (iv-key "limit" i)) (d (iv-key "reach" i)) (c (iv-key "center" i)))
        (push! bs (two "(" c (iv-emit bs table (at g 1) gpu)))
        (push! bs (two "(" t (iv-emit bs table (at g 2) gpu)))
        (push! bs (two "(" d (iv-emit bs table (two "(" (node "isqrt") (iv-bin "max" (iv-num 0) t)) gpu))) 0))
    (let* ((answer (iv-emit bs table (iv-core plan side) gpu)))
      (iv-bin "let*" bs (if gpu answer (iv-plus (node "total") answer))))))
(defun iv-minimum ((i i64)) i64 (if (= i 0) 1 -256))
(defun iv-maximum ((i i64)) i64 (if (= i 0) 9 256))
(defun iv-kernel ((plan node)) node
  (let* ((params (at (at plan 4) 2)) (ps (node "(")) (rank (pos (at plan 3)))
         (kernel (two "(" (node "defkernel") (node "projected"))))
    (fold (i 0 (size params)) (n 0)
      (push! ps (add (two "(" (node (iv-var i)) (node "i32")) (iv-num (iv-minimum i))))
      (push! (at ps i) (iv-num (iv-maximum i))) 0)
    (push! kernel ps)
    (push! kernel (two "(" (node "sum") (node "i32")))
    (push! kernel (two "(" (node "grid") (iv-offset rank)))
    (push! kernel (two "(" (node "ensures")
      (iv-both (iv-bin ">=" (node "result") (iv-num 0))
               (iv-bin "<=" (node "result") (iv-bin "shl" (iv-num 1) (node "u0"))))))
    (push! kernel (iv-checked-step plan (iv-step plan true) true))
    (iv-check-grid plan (at (at kernel 4) 1))
    (iv-check-domain ps)
    kernel))
(defun iv-version ((plan node)) node
  (let* ((d (at plan 4)) (ps (at d 2)) (renames (node "(")) (test (one "(" (node "and")))
         (range (two "(" (node "gid") (iv-num 0))) (out (copy d)))
    (fold (i 0 (size ps)) (n 0)
      (let ((key (at (at ps i) 0)))
        (push! renames (iv-binding (iv-var i) key))
        (push! test (iv-bin ">=" key (iv-num (iv-minimum i))))
        (push! test (iv-bin "<=" key (iv-num (iv-maximum i)))) 0))
    (push! range (iv-offset (pos (at plan 3))))
    (let* ((counted (add (iv-bin "fold" range (iv-binding "total" (iv-num 0))) (iv-checked-step plan (iv-step plan false) false))))
      (set-at! out 4 (iv-if test (iv-bin "let" renames counted) (at d 4)))
      (iv-check-version plan out) out)))
(defun iv-candidate ((forms node) (export bool)) node
  ; One entry and, optionally, its exact script argument adapter. Do not
  ; silently erase other top-level effects when exporting a Metal module.
  (if (and (> (size forms) 0) (<= (size forms) 2)
           (iv-arity (at forms 0) "defun" 4) (= (get (at forms 0) 3) "i64"))
    (let* ((d (at forms 0)) (ps (at d 2))
           (adapter (if (= (size forms) 1) true
             (let ((script (at forms 1)))
               (and (iv-arity script "print" 1) (iv-arity (at script 1) (get d 1) (size ps))
                    (fold (i 0 (size ps)) (ok true)
                      (let ((a (at (at script 1) (+ 1 i))))
                        (and ok (iv-arity a "arg-int" 1) (= (get a 1) (decimal i))))))))))
      (if (or adapter
              (and (not export) (iv-arity (at forms 1) "print" 1)
                   (iv-arity (at (at forms 1) 1) (get d 1) (size ps))
                   (fold (i 1 (+ 1 (size ps))) (ok true)
                     (and ok (integer? (get (at (at forms 1) 1) i))))))
        (iv-match d) (missing)))
    (missing)))
(defun iv-queries ((plan node)) str (cat (join (iv-proofs plan) "\n") "\n"))
(defun iv-authorized ((proofs str)) bool
  (let* ((expected (fold (i 0 9) (s "") (cat s "sat\nunsat\n"))))
    (= (probe-z3 proofs) expected)))
(defun iv-dispatch ((src str) (forms node) (op str) (opts node)) str
  (let* ((ordinary (compile-file src forms op opts))
         (export (or (= op "emit-metal") (= op "emit-metal-host") (= op "emit-kernel")))
         (strict (or export (= op "emit-proof") (= op "optimize")))
         (plan (if (or strict (and (not (= (get opts 6) "off"))
                         (or (= op "build") (= op "run") (= op "emit-c"))))
                 (iv-candidate forms export) (missing))))
    (if (not (found plan))
      (progn (require (not strict) "E_UNSUPPORTED: no eligible pure interval reduction") ordinary)
      (let* ((proofs (iv-queries plan)))
        (cond ((= op "emit-proof") proofs)
              ((not (iv-authorized proofs))
               (require (not strict) "E_PROOF: interval rewrite not established") ordinary)
              (export
               (let* ((kernel (iv-kernel plan)) (code (gpu-compile (one "(" kernel) op opts)))
                 (if (= op "emit-kernel") (iv-text kernel) code)))
              (else
               (let* ((optimized (copy-env forms)))
                 (set-at! optimized 0 (iv-version plan))
                 (let* ((text (join-forms optimized))
                        (lower-opts (copy-env opts))
                        (cleared (set-at! lower-opts 1 (node "no")))
                        (version (at (at optimized 0) 4))
                        (fast-fold (at (at version 2) 2))
                        (authorized (push! lower-opts (at fast-fold 3)))
                        (code (compile-file text optimized op lower-opts)))
                   (if (= op "optimize") text code)))))))))
(defun join-forms ((forms node)) str
  (let ((lines (node "")))
    (each forms (lambda ((f node)) unit (put lines (iv-text f)))) (join lines "\n")))


; Check the target's actual let* bindings against the proved column IR.
; Reconstitute expression trees by substitution. Only recognize a CPU
; min/max select when the comparison and both arms use the same operands.
(defun iv-recover ((x node) (table node)) node
  (if (not (group? x))
    (let ((b (lookup table (tag x)))) (if (found b) (at b 0) x))
    (let* ((op (head x)) (args (one "(" (node (if (= op "root20") "isqrt" op)))))
      (fold (i 1 (size x)) (n 0) (push! args (iv-recover (at x i) table)) 0)
      (if (and (= op "if") (or (= (head (at args 1)) "<") (= (head (at args 1)) ">"))
               (iv-same (at (at args 1) 1) (at args 2)) (iv-same (at (at args 1) 2) (at args 3)))
        (iv-bin (if (= (head (at args 1)) "<") "min" "max") (at args 2) (at args 3))
        args))))
(defun iv-checked-step ((plan node) (step node) (gpu bool)) node
  (let* ((bs (at step 1)) (temps (node "")) (values (node "")) (groups (at plan 0))
         (rank (pos (at plan 3))) (check "E_TRANSLATION: interval specialization mismatch"))
    (fold (i 0 (size bs)) (n 0)
      (let* ((key (get (at bs i) 0)) (val (iv-recover (at (at bs i) 1) temps)))
        (if (begins key "temp") (push! temps (one key val)) (push! values (one key val))) 0))
    (require (= (iv-text (at (lookup values "side") 0)) "(shl 1 u0)") check)
    (require (= (iv-text (at (lookup values "mid") 0)) "(shr side 1)") check)
    (require (= (iv-text (at (lookup values "mask") 0)) "(- side 1)") check)
    (require (= (iv-text (at (lookup values "x") 0)) "(logand gid mask)") check)
    (if (= rank 3)
      (require (= (iv-text (at (lookup values "y") 0)) "(logand (shr gid u0) mask)") check)
      (progn0))
    (require (iv-same (at (lookup values "enabled") 0) (iv-guards plan)) check)
    (fold (i 0 (size groups)) (n 0)
      (let* ((g (at groups i)) (c (tag (iv-key "center" i))) (t (iv-key "limit" i))
             (r (tag (iv-key "reach" i))))
        (require (iv-same (at (lookup values c) 0) (at g 1)) check)
        (require (iv-same (at (lookup values (tag t)) 0) (at g 2)) check)
        (require (= (iv-text (at (lookup values r) 0))
                    (cat3 "(isqrt (max 0 " (tag t) "))")) check) 0))
    (let ((core (iv-core plan (node "side"))))
      (require (iv-same (iv-recover (at step 2) temps)
                        (if gpu core (iv-bin "+" (node "total") core))) check))
    step))


; Audit the range check and grid independently from the emitter. The proof
; covers exactly these bounds. No other code path may opt into W slots.
(defun iv-check-grid ((plan node) (grid node)) unit
  (require (= (iv-text grid)
              (if (= (get plan 3) "3") "(shl 1 (* 2 u0))" "(shl 1 (* 1 u0))"))
    "E_TRANSLATION: unexpected projected grid"))
(defun iv-check-domain ((ps node)) unit
  (fold (i 0 (size ps)) (n 0)
    (require (= (iv-text (at ps i))
                (cat3 "(" (iv-var i) (if (= i 0) " i32 1 9)" " i32 -256 256)")))
      "E_TRANSLATION: kernel input outside proof domain") 0)
  (progn0))
(defun iv-check-version ((plan node) (output node)) unit
  (let* ((d (at plan 4)) (ps (at d 2)) (choice (at output 4)) (bounds (at choice 1))
         (fast (at choice 2)) (params (at fast 1)) (loop (at fast 2)) (r (at loop 1))
         (error-text "E_TRANSLATION: interval entry or fallback changed"))
    (require (and (iv-arity choice "if" 3) (iv-same (at d 4) (at choice 3))
                  (iv-arity bounds "and" (* 2 (size ps))) (iv-arity fast "let" 2)
                  (= (size params) (size ps)) (iv-arity loop "fold" 3)
                  (= (get r 0) "gid") (= (get r 1) "0") (= (iv-text (at loop 2)) "(total 0)"))
      error-text)
    (iv-check-grid plan (at r 2))
    (fold (i 0 (size ps)) (n 0)
      (let ((param (at (at ps i) 0)))
        (require (and (iv-same (at params i) (iv-binding (iv-var i) param))
                      (iv-same (at bounds (+ 1 (* 2 i))) (iv-bin ">=" param (iv-num (if (= i 0) 1 -256))))
                      (iv-same (at bounds (+ 2 (* 2 i))) (iv-bin "<=" param (iv-num (if (= i 0) 9 256)))))
          error-text) 0))
    (progn0)))

; END INTERVAL PASS

; Keep the driver boundary small so its actual request bodies can be
; checked under explicit success-path domains independently of CLI errors.
(defun publish ((code str) (src str) (dest str)) unit
  (if (and (not (= dest "")) (not (= src dest)) (not (= code "")))
    (native-build code src dest)
    (error "invalid output or output would overwrite source")))
(defun run-code ((code str) (offset i64)) unit
  (native-run code offset))
(defun write-code ((code str)) unit (print code))
(defun load-source ((path str)) str (read-file path))
; BEGIN REPL
; Serialize reader trees for the next submission and for independent validation.
(defun repl-escape ((s str)) str
  (let ((parts (node "")))
    (fold (i 0 (bytes s)) (n 0)
      (let ((b (byte-at s i)))
        (put parts (cond ((= b 10) "\\n") ((= b 13) "\\r") ((= b 9) "\\t")
                         ((= b 34) "\\\"") ((= b 92) "\\\\")
                         (else (slice s i (+ i 1))))) 0))
    (join parts "")))
(defun repl-text ((x node)) str
  (cond ((group? x) (cat3 "(" (repl-source x) ")"))
        ((= (tag x) "\"") (cat3 "\"" (repl-escape (get x 0)) "\""))
        (else (tag x))))
(defun repl-source ((forms node)) str
  (let ((pieces (node "")))
    (each forms (lambda ((x node)) unit (put pieces (repl-text x))))
    (join pieces " ")))
(defun repl-definition? ((x node)) bool
  (or (= (head x) "defun") (= (head x) "defmacro") (= (head x) "defthm")))
(defun repl-flag ((x node) (key str)) str
  (if (fold (i 4 (size x)) (yes false) (or yes (= (head (at x i)) key))) "true" "false"))
(defun describe-one ((x node) (line-no str) (json bool)) unit
  (let ((sig (iv-text (fold (i 0 4) (s (node "(")) (add s (at x i))))))
    (if json
      (print (cat4 (cat3 "{\"signature\":\"" sig "\",\"line\":") line-no
        (cat4 ",\"requires\":" (repl-flag x "requires") ",\"ensures\":" (repl-flag x "ensures"))
        (cat3 ",\"decreases\":" (repl-flag x "decreases") "}")))
      (print sig))))

; Type variables are shared nodes. Linking a variable constrains every use,
; including the result of a recursive call. Concrete types use the compiler's
; existing type trees. Number unresolved variables locally for :describe.
(defun ri-resolve ((t node)) node
  (if (and (= (tag t) "?") (> (size t) 0)) (ri-resolve (at t 0)) t))
(defun ri-unify ((a node) (b node)) unit
  (let ((x (ri-resolve a)) (y (ri-resolve b)))
    (cond ((same-node? x y) (progn0))
          ((= (tag x) "?") (push! x y))
          ((= (tag y) "?") (push! y x))
          (else (require (iv-same x y)
                  (cat4 "E_TYPE: expected " (iv-text x) ", got " (iv-text y)))))))
(defun ri-display ((t node) (names node)) node
  (let ((x (ri-resolve t)))
    (if (/= (tag x) "?") x
      (let ((id (fold (i 0 (size names)) (n 0) (if (same-node? x (at names i)) (+ i 1) n))))
        (when (= id 0) (push! names x))
        (node (cat "?" (decimal (if (= id 0) (size names) id))))))))
(defun ri-params ((ps node) (env node)) node
  (require (group? ps) "E_SYNTAX: expected parameters")
  (let ((types (node "(")) (seen (node "")))
    (each ps (lambda ((p node)) unit
      (let* ((name (if (group? p) (get p 0) (tag p))) (t (if (group? p) (at p 1) (node "?"))))
        (name-ok name)
        (when (group? p) (arity p 1) (check-type t))
        (require (not (found (lookup seen name))) "E_SYNTAX: duplicate parameter")
        (put seen name) (push! types t) (push! env (one name t)))))
    types))
(defun ri-apply ((sig node) (args node)) node
  (let ((ps (at sig 1)))
    (require (= (size ps) (size args)) "E_ARITY: wrong arity")
    (fold (i 0 (size ps)) (n 0) (ri-unify (at ps i) (at args i)) 0)
    (at sig 2)))
(defun ri-ground ((sig node)) bool
  (fold (i 0 (size (at sig 1))) (ok (/= (tag (ri-resolve (at sig 2))) "?"))
    (and ok (/= (tag (ri-resolve (at (at sig 1) i))) "?"))))
(defun ri-body ((ctx node) (env node) (x node) (start i64)) node
  (fold (i start (size x)) (t (node "unit"))
    (ri-at ctx env x i)))
(defun ri-function-body ((ctx node) (env node) (x node) (start i64) (ret node)) unit
  (let ((p (node (decimal start))))
    (while (and (< (pos p) (size x)) (clause? (head (at x (pos p)))))
      (let* ((cl (at x (pos p))) (op (head cl)) (scope (copy env)))
        (arity cl 1)
        (when (= op "ensures") (push! scope (one "result" ret)))
        (ri-unify (node (cond ((= op "decreases") "i64") ((= op "emits") "str") (else "bool")))
                  (ri-at ctx scope cl 1))
        (move p (+ (pos p) 1))))
    (require (< (pos p) (size x)) "E_SYNTAX: missing body")
    (ri-unify ret (ri-body ctx env x (pos p)))))
; ctx holds a compiler module, completed instances, and the active functions.
; An instance stores the rewritten form and its signature. A generic call
; receives a fresh instance so its arguments are evaluated exactly once.
(defun ri-instance ((ctx node) (name str) (args node) (root bool)) node
  (let* ((m (at ctx 0)) (defs (at m 1)) (done (at ctx 1)) (active (at ctx 2))
         (edge (lookup active name)) (old (if (found edge) (at edge 0) (missing))) (base (lookup done name)))
    (if (or (found old) (and (found base) (or root (ri-ground (at base 1)))))
      (let ((inst (if (found old) old base)))
        (unless root (ri-apply (at inst 1) args)) inst)
      (let* ((d (at (lookup defs name) 0)) (x (at (read-all (repl-text d)) 0))
             (env (node "")) (types (ri-params (at x 2) env))
             (explicit (and (> (size x) 4) (or (scalar? (get x 3)) (= (head (at x 3)) "fn"))))
             (ret (if explicit (at x 3) (node "?"))) (sig (add (two "(" (node "fn") types) ret))
             (label (node name)) (start (if explicit 4 3)))
        (unless root
          (ri-apply sig args)
          (while (or (found (lookup defs (tag label))) (found (lookup (at m 4) (tag label))))
            (move done (+ 1 (pos done)))
            (set-tag! label (cat3 name "-repl-" (tag done)))))
        (when explicit (check-type ret))
        (set-at! x 1 label)
        (let ((inst (add (two (tag label) x sig) (node (decimal start)))))
          (set-at! ctx 2 (add (copy active) (one name inst)))
          (ri-function-body ctx env x start ret)
          (set-at! ctx 2 active)
          (push! done inst) inst)))))
(defun ri-call ((ctx node) (env node) (x node)) node
  (let* ((op (head x)) (m (at ctx 0)) (prim (lookup (at m 0) op))
         (args (fold (i 1 (size x)) (ts (node "")) (add ts (ri-at ctx env x i)))))
    (cond
      ((found (lookup (at m 1) op))
       (let ((inst (ri-instance ctx op args false)))
         (set-at! x 0 (node (tag inst))) (at (at inst 1) 2)))
      ((= op "funcall")
       (let ((sig (ri-resolve (at args 0))))
         (require (= (head sig) "fn") "E_TYPE: funcall needs a known closure type")
         (ri-apply sig (fold (i 1 (size args)) (a (node "")) (add a (at args i))))))
      ((or (= op "=") (= op "/="))
       (arity x 2) (ri-unify (at args 0) (at args 1)) (node "bool"))
      ((= op "print") (arity x 1) (node "unit"))
      ((or (= op "+") (= op "*") (= op "list") (and (= op "-") (= (size args) 1))
           (= op "and") (= op "or") (= op "implies") (= op "invariant") (= op "decreases") (= op "requires"))
       (let ((t (node (if (or (= op "+") (= op "-") (= op "*") (= op "list") (= op "decreases")) "i64" "bool"))))
         (each args (lambda ((a node)) unit (ri-unify t a))) (if (= op "list") (node "list") t)))
      ((found prim) (ri-apply (at prim 1) args))
      (else (fail (cat "E_NAME: unknown function " op))))))
; Store the expansion in the caller so specialized generic names reach
; code generation. Give generated bindings a prefix absent from the input.
(defun ri-expanded ((x node) (prefix str)) node
  (cond ((group? x)
         (fold (i 0 (size x)) (out (node "(")) (add out (ri-expanded (at x i) prefix))))
        ((begins (tag x) "@") (node (cat prefix (slice (tag x) 1 (bytes (tag x))))))
        (else x)))
(defun ri-at ((ctx node) (env node) (parent node) (index i64)) node
  (let* ((x (at parent index)) (m (at ctx 0)) (macro (lookup (at m 4) (head x))))
    (if (found macro)
      (progn (set-at! parent index (ri-expanded (expand-form m x macro) (get ctx 3)))
             (ri-at ctx env parent index))
      (ri-expr ctx env x))))
(defun ri-expr ((ctx node) (env node) (x node)) node
  (move ctx (+ 1 (pos ctx)))
  (require (< (pos ctx) 100000) "E_LIMIT: inference budget exceeded")
  (let* ((op (head x)) (s (tag x)))
    (cond
      ((= s "\"") (node "str"))
      ((or (= s "true") (= s "false")) (node "bool"))
      ((integer? s) (node "i64"))
      ((or (= s "nil") (= op "quote") (and (group? x) (= (size x) 0))) (node "list"))
      ((not (group? x))
       (let ((b (lookup env s))) (require (found b) (cat "E_NAME: unbound variable " s)) (at b 0)))
      ((= op "progn") (ri-body ctx env x 1))
      ((= op "if")
       (arity x 3) (ri-unify (node "bool") (ri-at ctx env x 1))
       (let ((yes (ri-at ctx env x 2))) (ri-unify yes (ri-at ctx env x 3)) yes))
      ((= op "cond")
       (let ((t (node "?")))
         (fold (i 1 (size x)) (n 0)
           (let ((cl (at x i)))
             (unless (= (head cl) "else") (ri-unify (node "bool") (ri-at ctx env cl 0)))
             (ri-unify t (ri-body ctx env cl 1)) 0))
         t))
      ((or (= op "when") (= op "unless") (= op "while"))
       (ri-unify (node "bool") (ri-at ctx env x 1))
       (ri-body ctx env x 2) (node "unit"))
      ((or (= op "let") (= op "let*"))
       (let ((inner (copy env)))
         (each (at x 1) (lambda ((p node)) unit
           (push! inner (one (get p 0) (ri-at ctx (if (= op "let") env inner) p 1)))))
         (ri-body ctx inner x 2)))
      ((= op "fold")
       (let* ((r (at x 1)) (a (at x 2)) (inner (copy env)) (t (ri-at ctx env a 1)))
         (ri-unify (node "i64") (ri-at ctx env r 1))
         (ri-unify (node "i64") (ri-at ctx env r 2))
         (push! inner (one (get r 0) (node "i64"))) (push! inner (one (get a 0) t))
         (ri-unify t (ri-body ctx inner x 3)) t))
      ((= op "lambda")
       (let* ((inner (copy env)) (sig (signature (at x 1) (at x 2))))
         (ri-params (at x 1) inner)
         (ri-function-body ctx inner x 3 (at x 2)) sig))
      ((= op "function")
       (let ((sig (at (ri-instance ctx (get x 1) (node "") true) 1)))
         (require (ri-ground sig) "E_TYPE: add types before using a generic function as a closure")
         (add (two "(" (node "fn")
           (fold (i 0 (size (at sig 1))) (ps (node "(")) (add ps (ri-resolve (at (at sig 1) i)))))
           (ri-resolve (at sig 2)))))
      (else (ri-call ctx env x)))))
(defun ri-annotate ((inst node)) node
  (let* ((x (at inst 0)) (sig (at inst 1)) (names (node "")) (ps (node "("))
         (out (add (two "(" (node "defun") (at x 1)) ps)))
    (fold (i 0 (size (at x 2))) (n 0)
      (let ((p (at (at x 2) i)))
        (push! ps (two "(" (if (group? p) (at p 0) p) (ri-display (at (at sig 1) i) names))) 0))
    (push! out (ri-display (at sig 2) names))
    (fold (i (pos (at inst 2)) (size x)) (d out) (add d (at x i)))))
(defun repl-prepare ((forms node) (action str) (json bool)) node
  (let* ((defs (node "")) (m (add (add (two "" (library) defs) (node "")) (node "")))
         (ctx (add (two "0" m (node "0")) (node ""))) (rest (node "")) (typed (node "")))
    (push! m (node "0"))
    (let ((prefix (node "repl-local-")) (source (repl-source forms)))
      (while (repl-contains source (tag prefix)) (set-tag! prefix (cat (tag prefix) "x")))
      (push! ctx prefix))
    (each forms (lambda ((x node)) unit
      (cond ((= (head x) "defmacro") (declare-macro m x) (push! typed x))
            ((= (head x) "defun") (available m (get x 1)) (push! defs (one (get x 1) x)))
            (else (push! rest x)))))
    (each defs (lambda ((d node)) unit
      (let ((inst (ri-instance ctx (tag d) (node "") true)))
        (when (= action "describe") (describe-one (ri-annotate inst) "1" json)))))
    (fold (i 0 (size rest)) (n 0)
      (let ((x (at rest i)) (env (node "")))
        (if (= (head x) "defthm")
          (progn (ri-params (at x 2) env) (ri-body ctx env x 3))
          (ri-at ctx env rest i)) 0))
    (each (at ctx 1) (lambda ((inst node)) unit
      (if (ri-ground (at inst 1)) (push! typed (ri-annotate inst))
        (require (and (/= action "verify")
                      (fold (i 0 (size (at (at inst 1) 1))) (var false)
                        (or var (= (tag (ri-resolve (at (at (at inst 1) 1) i))) "?"))))
                 (cat "E_TYPE: explicit types required for " (tag inst))))))
    (each rest (lambda ((x node)) unit (push! typed x))) typed))

; A worker owns the reader, type checker and temporary program for one input.
; Its first line is the candidate definition set. Commit only on exit status 0.
(defun repl-worker ((action str) (json bool)) unit
  (diagnostic-at "<repl>" 1 json)
  (let* ((input (read-file "-")) (sep (scan input 0 true))
         (previous (read-all (slice input 0 sep))) (fresh (read-all (slice input sep (bytes input))))
         (names (node "")) (defs (node "")) (forms (node "")) (options (compiler-options json)))
    (each fresh (lambda ((x node)) unit
      (when (repl-definition? x)
        (require (not (found (lookup names (get x 1)))) "E_SYNTAX: duplicate definition")
        (put names (get x 1)))))
    (each previous (lambda ((x node)) unit
      (unless (found (lookup names (get x 1))) (push! forms x))))
    (each fresh (lambda ((x node)) unit (push! forms x)))
    (each forms (lambda ((x node)) unit (when (repl-definition? x) (push! defs x))))
    (print (repl-source defs))
    (let* ((prepared (repl-prepare forms action json)) (src (repl-source prepared)))
      (unless (= action "describe")
        (when (native-arm64?) (set-tag! (at options 6) "arm64"))
        (let ((code (compile-file src prepared (if (= action "verify") "verify" "emit-eval") options)))
          (cond ((= action "verify") (compiler-summary options false true))
                ((> (pos (at options 4)) 0) (run-code code (argc)))
                (else (progn0))))))))
(defun repl-submit ((state node) (line str) (json bool)) unit
  (let* ((action (cond ((= line ":verify") "verify") ((= line ":describe") "describe") (else "eval")))
         (cmd (two "" (node "--repl-input") (node action)))
         (input (cat3 (tag state) "\n" (if (= action "eval") line ""))))
    (when json (put cmd "--json"))
    (let* ((reply (run-process cmd input)) (out (get reply 0)) (sep (scan out 0 true)))
      (when (< sep (bytes out)) (write (slice out (+ sep 1) (bytes out))))
      (console "stderr" (get reply 1))
      (when (= (tag reply) "0") (set-tag! state (slice out 0 sep))))))

; Lexical scan shared by multiline input and completion. Track the current
; token's byte offset, ignoring parentheses in comments and quoted strings.
(defun repl-scan ((s str)) node
  (let ((p (node "0")) (depth (node "0")) (start (node "0")) (mode (node "")))
    (while (< (pos p) (bytes s))
      (let* ((i (pos p)) (b (byte-at s i)))
        (move p (+ i 1))
        (cond
          ((= (tag mode) "comment") (when (= b 10) (set-tag! mode "") (move start (pos p))))
          ((= (tag mode) "string")
           (when (= b 92) (move p (+ i 2)))
           (when (= b 34) (set-tag! mode "") (move start (pos p))))
          ((= b 59) (set-tag! mode "comment"))
          ((= b 34) (set-tag! mode "string"))
          ((delimiter b)
           (when (= b 40) (move depth (+ 1 (pos depth))))
           (when (= b 41) (move depth (- (pos depth) 1)))
           (move start (pos p)))
          (else (progn0)))))
    (two (tag start) depth mode)))
(defun repl-more? ((s str)) bool
  (let ((info (repl-scan s))) (or (> (pos (at info 0)) 0) (= (get info 1) "string"))))
(defun repl-trim ((s str)) str
  (let ((a (node "0")) (b (node (decimal (bytes s)))))
    (while (and (< (pos a) (pos b)) (<= (byte-at s (pos a)) 32)) (move a (+ (pos a) 1)))
    (while (and (< (pos a) (pos b)) (<= (byte-at s (- (pos b) 1)) 32)) (move b (- (pos b) 1)))
    (slice s (pos a) (pos b))))
(defun repl-commands () str ":quit :verify :describe :reset :help")
(defun repl-complete ((s str) (defs str)) node
  (let* ((info (repl-scan s)) (a (pos info)) (prefix (lower (slice s a (bytes s))))
         (matches (node (tag info))) (words (read-all
          "defkernel defmacro defthm defun if let let* cond when unless progn fold while lambda function funcall list
           implies and or requires ensures decreases invariant print quote nil true false else result bool str unit i64")))
    (when (= (get info 1) "")
      (unless (begins prefix ":")
        (progn
          (each (library) (lambda ((x node)) unit (put words (tag x))))
          (each (read-all defs) (lambda ((x node)) unit (put words (get x 1))))))
      (each (if (and (begins prefix ":") (= (repl-trim (slice s 0 a)) ""))
                (read-all (repl-commands)) words)
        (lambda ((w node)) unit (when (begins (tag w) prefix) (push! matches w)))))
    matches))
(defun repl-decode ((line str)) str
  (let ((parts (node "")) (i (node "0")))
    (while (< (pos i) (bytes line))
      (let* ((a (pos i)) (b (peek line (+ a 1))))
        (if (and (= (byte-at line a) 92) (or (= b 110) (= b 114) (= b 116) (= b 92) (= b 34)))
          (progn (put parts (unescape b)) (move i (+ a 2)))
          (progn (put parts (slice line a (+ a 1))) (move i (+ a 1))))))
    (join parts "")))
(defun repl-history ((s str)) node
  (let ((history (node "")))
    (each (split-lines (cat s "\n")) (lambda ((x node)) unit
      (unless (or (= (tag x) "") (= (tag x) "#V2")) (put history (repl-decode (tag x))))))
    history))
(defun repl-save ((history node)) str
  (let ((from (- (size history) 1000)) (lines (node "")))
    (put lines "#V2")
    (fold (i (if (> from 0) from 0) (size history)) (n 0)
      (put lines (repl-escape (get history i))) 0)
    (cat (join lines "\n") "\n")))
(defun repl-remember ((history node) (s str)) unit
  (unless (or (= (repl-trim s) "") (= (repl-trim s) ":quit") (= (peek s 0) 32)
              (and (> (size history) 0) (= (get history (- (size history) 1)) s)))
    (put history s)))
(defun repl-contains ((s str) (part str)) bool
  (fold (i 0 (+ 1 (- (bytes s) (bytes part)))) (ok false)
    (or ok (= (slice s i (+ i (bytes part))) part))))
; Redraw a multiline entry from the first line rather than echoing old
; lines again on every key. The terminal tracks UTF-8 display widths.
(defun repl-redraw ((s str) (cursor i64) (rows node)) unit
  (let* ((esc (console "escape" "")) (prefix (slice s 0 cursor))
         (lines (fold (i 0 (bytes prefix)) (n 0) (if (= (byte-at prefix i) 10) (+ n 1) n))))
    (when (> (pos rows) 0) (write (cat4 esc "[" (tag rows) "A")))
    (write (cat4 "\r" esc "[Jlispect> " s))
    (when (< cursor (bytes s))
      (let ((after (fold (i cursor (bytes s)) (n 0) (if (= (byte-at s i) 10) (+ n 1) n))))
        (when (> (+ lines after) 0) (write (cat4 esc "[" (decimal (+ lines after)) "A")))
        (write (cat "\rlispect> " prefix))))
    (move rows lines)))
(defun repl-prev ((s str) (i i64)) i64
  (if (and (> i 1) (= (logand (byte-at s (- i 1)) 192) 128)) (repl-prev s (- i 1)) (- i 1)))
(defun repl-next ((s str) (i i64)) i64
  (if (= (logand (peek s (+ i 1)) 192) 128) (repl-next s (+ i 1)) (+ i 1)))
(defun repl-key () str (console "key" ""))
(defun repl-edit ((history node) (defs str) (done node)) str
  (let* ((rows (node "0")) (buf (node "")) (cursor (node "0"))
         (index (node (decimal (size history)))) (draft (node "")) (search (node ""))
         (accepted (node "")) (tab (node "")))
    (while (not (found accepted))
      (let* ((s (tag buf)) (i (pos cursor)) (left (slice s 0 i)) (right (slice s i (bytes s))))
        (repl-redraw s i rows)
        (let* ((key (repl-key)) (b (peek key 0)))
          (unless (= b 9) (set-tag! tab ""))
          (unless (= b 18) (set-tag! search ""))
          (cond
            ((or (< b 0) (and (= b 4) (= s ""))) (set-tag! done "yes") (set-tag! accepted "yes"))
            ((= b 3) (set-tag! buf "") (set-tag! accepted "yes"))
            ((or (= b 10) (= b 13))
             (if (repl-more? s) (progn (set-tag! buf (cat s "\n")) (move cursor (+ (bytes s) 1)))
               (set-tag! accepted "yes")))
            ((= b 1) (move cursor 0))
            ((= b 5) (move cursor (bytes s)))
            ((and (= b 4) (< i (bytes s))) (set-tag! buf (cat left (slice s (repl-next s i) (bytes s)))))
            ((and (or (= b 127) (= b 8)) (> i 0))
             (move cursor (repl-prev s i)) (set-tag! buf (cat (slice s 0 (pos cursor)) right)))
            ((= b 9)
             (let ((matches (repl-complete left defs)))
               (cond ((= (size matches) 1)
                      (let ((new (cat (slice left 0 (pos matches)) (get matches 0))))
                        (set-tag! buf (cat new right)) (move cursor (bytes new))))
                     ((found tab) (print (cat "\n" (join matches "  "))) (move rows 0))
                     (else (set-tag! tab "yes")))))
            ((= b 18)
             (unless (found search) (set-tag! search (cat "?" s)))
             (let* ((q (slice (tag search) 1 (bytes (tag search))))
                    (j (fold (k 0 (pos index)) (best -1) (if (repl-contains (get history k) q) k best))))
               (when (>= j 0) (move index j) (set-tag! buf (get history j)) (move cursor (bytes (tag buf))))))
            ((= b 27)
             (when (= (repl-key) "[")
               (let ((arrow (repl-key)))
                 (cond ((and (= arrow "D") (> i 0)) (move cursor (repl-prev s i)))
                       ((and (= arrow "C") (< i (bytes s))) (move cursor (repl-next s i)))
                       ((or (= arrow "A") (= arrow "B"))
                        (when (= (pos index) (size history)) (set-tag! draft s))
                        (let ((j (+ (pos index) (if (= arrow "A") -1 1))))
                          (when (and (>= j 0) (<= j (size history)))
                            (move index j)
                            (set-tag! buf (if (= j (size history)) (tag draft) (get history j)))
                            (move cursor (bytes (tag buf))))))
                       (else (progn0))))))
            ((>= b 32) (set-tag! buf (cat3 left key right)) (move cursor (+ i 1)))
            (else (progn0))))))
    (repl-redraw (tag buf) (bytes (tag buf)) rows)
    (print "") (repl-remember history (tag buf)) (tag buf)))
(defun repl-pipe ((done node)) str
  (let ((buf (node "")) (more (node "yes")))
    (while (found more)
      (let ((s (console "line" "")))
        (if (= s "")
          (progn (require (= (tag buf) "") "E_INCOMPLETE: incomplete input")
                 (set-tag! done "yes") (set-tag! more ""))
          (progn (set-tag! buf (cat (tag buf) s))
                 (unless (repl-more? (tag buf)) (set-tag! more ""))))))
    (tag buf)))
(defun repl ((json bool)) unit
  (let* ((tty (= (console "tty" "") "yes")) (state (node "")) (done (node ""))
         (history (if tty (repl-history (console "load-history" "")) (node ""))))
    (when tty (print "Lispect 0.9.0   :help for commands"))
    (while (not (found done))
      (let* ((s (if tty (repl-edit history (tag state) done) (repl-pipe done))) (cmd (repl-trim s)))
        (cond ((= cmd ":quit") (set-tag! done "yes"))
              ((= cmd ":reset") (set-tag! state ""))
              ((= cmd ":help") (print (repl-commands))
               (print "Up/Down: history   Ctrl-R: search   Tab: complete   Ctrl-C: cancel"))
              ((/= cmd "") (repl-submit state cmd json))
              (else (progn0)))))
    (when tty (console "save-history" (repl-save history)) (progn0))))
; END REPL

(defun compiler-options ((json bool)) node
  (let ((opts (two "0" (node "1") (node "no"))))
    (put opts "0") (put opts "0") (put opts "0")
    (put opts (if json "json" "plain")) (put opts "auto") opts))
(defun compiler-summary ((opts node) (kernel-mode bool) (proofs bool)) unit
  (if (= (get opts 5) "json")
    (print (cat4 (cat3 (if kernel-mode "{\"ok\":true,\"kernels\":1,\"backend\":\"metal\",\"functions\":"
                  "{\"ok\":true,\"functions\":") (get opts 2) ",\"theorems\":")
                (get opts 3) (cat3 ",\"expressions\":" (get opts 4) ",\"obligations\":")
                (cat (if proofs (tag opts) "null") "}")))
    (print (if proofs (cat3 "verified " (tag opts) " obligations") "typechecked"))))
(defun compiler-read ((src str) (opts node) (describe bool)) node
  (let ((lines (at opts 5)) (json (= (get opts 5) "json")))
    (if (not (or json describe)) (read-all src)
      (let* ((forms (node "(")) (p (node "0")) (line-no (node "1")) (previous (node "0")))
        (when (begins src "#!") (move p (scan src 0 true)))
        (while (< (skip src (pos p)) (bytes src))
          (let ((i (skip src (pos p))))
            (move line-no (fold (j (pos previous) i) (n (pos line-no)) (if (= (byte-at src j) 10) (+ n 1) n)))
            (move previous i)
            (diagnostic-at "" (pos line-no) json)
            (let ((x (read-one src p 0)))
              (push! lines (one (tag line-no) x)) (push! forms x))))
        forms))))
(defun compiler-asm ((code str)) unit
  (let ((cmd (node "clang")))
    (put cmd "-x") (put cmd "c") (put cmd "-std=c11") (put cmd "-O3")
    (put cmd "-march=native") (put cmd "-S") (put cmd "-I")
    (put cmd (console "runtime" "")) (put cmd "-") (put cmd "-o") (put cmd "-")
    (let ((reply (run-process cmd code)))
      (console "stderr" (get reply 1))
      (require (= (tag reply) "0") "E_BUILD: assembly generation failed")
      (write (get reply 0)))))
(defun compiler-command? ((op str)) bool
  (or (= op "check") (= op "describe") (= op "eval") (= op "verify") (= op "build")
      (= op "run") (= op "asm") (= op "emit-c") (= op "emit-eval") (= op "emit-metal")
      (= op "emit-metal-host") (= op "optimize") (= op "emit-proof") (= op "emit-kernel")))
(defun command ((offset i64)) unit
  (let* ((implicit (not (compiler-command? (arg offset)))) (jobs (node ""))
         (op (if implicit "run" (arg offset)))
         (index (node (decimal (if implicit offset (+ offset 1)))))
         (path (node "")) (out (node ""))
         (shared (node "")) (batch (node "")) (arm (node "")) (reference (node "")) (portable (node ""))
         (opts (compiler-options (= offset 1))))
    (require (or implicit (> (argc) (+ offset 1))) "E_USAGE: expected command and input")
    (while (and (< (pos index) (argc)) (not (and (= op "run") (found path))))
      (let* ((flag (arg (pos index))))
        (move index (+ (pos index) 1))
        (cond ((= flag "--json") (set-tag! (at opts 5) "json"))
              ((= flag "--no-interval") (set-tag! (at opts 6) "off"))
              ((= flag "--c") (set-tag! portable "yes"))
              ((= flag "--arm64-reference") (set-tag! reference "yes") (set-tag! arm "yes"))
              ((= flag "--arm64") (set-tag! arm "yes"))
              ((= flag "--shared")
               (require (and (or (= op "build") (= op "emit-c")) (not (found shared))) "unexpected --shared")
               (set-tag! shared "yes"))
              ((= flag "--batch")
               (require (and (not (found batch)) (< (pos index) (argc))) "expected batch layout")
               (set-tag! batch (arg (pos index))) (move index (+ (pos index) 1))
               (require (found batch) "empty batch layout"))
              ((= flag "--verified") (set-tag! (at opts 1) "yes"))
              ((= flag "--jobs")
               (require (and (not (found jobs)) (or (= op "build") (= op "run") (= op "asm") (= op "emit-c")))
                        "E_USAGE: unexpected --jobs")
               (set-tag! jobs "yes")
               (let* ((n (arg-int (pos index))))
                 (require (and (>= n 1) (<= n 64)) "jobs must be between 1 and 64")
                 (move (at opts 0) n) (move index (+ (pos index) 1))))
              ((and (= flag "-o") (= op "build") (not (found out)))
               (set-tag! out (arg (pos index))) (move index (+ (pos index) 1)))
              ((and (not (= op "eval")) (begins flag "-") (/= flag "-")) (error "E_USAGE: unknown option"))
              ((not (found path)) (set-tag! path flag))
              (else (error "unexpected argument")))))
    (require (found path) "missing file")
    (when (found portable)
      (require (and (not (found arm)) (or (= op "build") (= op "run"))) "unexpected --c"))
    (when (and (native-arm64?) (not (found portable)) (not (found shared)) (not (found arm))
               (or (= op "build") (= op "run") (= op "eval")) (= (get opts 0) "1") (= (get opts 6) "auto"))
      (set-tag! arm "default"))
    (when (found arm)
      (require (and (or (= op "build") (= op "run") (= op "eval")) (not (found shared)) (= (get opts 0) "1"))
               "ARM64 requires a sequential executable build or run")
      (set-tag! (at opts 6) "arm64"))
    (require (or (found shared) (not (found batch))) "--batch requires --shared")
    (if (found shared)
      (progn (put (at opts 0) (tag batch)) (set-tag! (at opts 6) "off")
             (set-tag! (at opts 1) "yes")) (progn0))
    (diagnostic-at (if (= op "eval") "<eval>" (tag path)) 0 (= (get opts 5) "json"))
    (let* ((eval-mode (= op "eval"))
           (src (if eval-mode (tag path) (load-source (tag path))))
           (packed (and (found arm) (not (found reference)) (= op "build")
                        (found out) (/= (tag path) (tag out)) (= (get opts 1) "no")
                        (native-assemble src (tag path) (tag out) (builtins) (function pack-body)))))
      (unless packed
        (let* ((forms (compiler-read src opts (= op "describe")))
           (kernel-mode (and (> (size forms) 0) (= (head (at forms 0)) "defkernel")))
           (code (if kernel-mode
                   (progn (require (not (or (= (tag arm) "yes") (found shared))) "cannot export a Metal kernel") (gpu-compile forms op opts))
                   (if (found arm) (compile-file src forms (if eval-mode "emit-eval" op) opts)
                     (iv-dispatch src forms (cond (eval-mode "emit-eval") ((= op "describe") "check") ((= op "asm") "emit-c") (else op)) opts)))))
      (cond ((or (= op "check") (= op "verify")) (compiler-summary opts kernel-mode (= op "verify")))
            ((= op "describe")
             (fold (i 0 (size forms)) (n 0)
               (when (= (head (at forms i)) "defun")
                 (describe-one (at forms i) (get (at opts 5) i) (= (get opts 5) "json"))) 0)
             (progn0))
            ((= op "asm") (compiler-asm code))
            ((or (= op "optimize") (= op "emit-kernel") (= op "emit-proof") (= op "emit-c") (= op "emit-eval") (= op "emit-metal") (= op "emit-metal-host")) (write-code code))
            ((= op "build") (require (found out) "expected -o EXE")
             (publish code (tag path) (tag out)))
            ((or (= op "run") eval-mode) (run-code code (pos index)))
            (else (error "unknown compiler command"))))))))
(defun main () unit
  (let ((json (and (> (argc) 0) (= (arg 0) "--json"))))
    (diagnostic-at "<command>" 0 json)
  (cond ((or (= (argc) 0) (and json (= (argc) 1)) (= (arg (if json 1 0)) "repl"))
         (require (<= (argc) (if json 2 1)) "E_USAGE: repl takes no arguments")
         (repl json))
        ((= (arg 0) "--repl-input") (repl-worker (arg 1) (= (argc) 3)))
        ((or (= (arg 0) "--help") (= (arg 0) "-h") (= (arg 0) "help"))
         (print "lispect repl  |  lispect [--json] describe FILE  |  lispect asm FILE")
         (print "lispect check|verify|emit-metal|emit-metal-host|emit-c|build|run [--verified] [--jobs N] FILE [-o OUT]")
         (print "lispect build|run --arm64 FILE [-o EXE]  |  native Apple silicon")
         (print "lispect build|run --arm64-reference|--c FILE  |  force reference or C backend")
         (print "lispect build --shared [--batch LAYOUT] FILE -o LIB")
         (print "lispect optimize|emit-kernel|emit-proof FILE  |  --no-interval disables CPU specialization")
         (print "lispect eval FORMS  |  lispect --json verify FILE"))
        ((or (= (arg 0) "--version") (= (arg 0) "-V")) (print "lispect 0.9.0"))
        (else (command (if json 1 0))))))
(main)
