; Specialize closed calls from their actual argument ranges. A value holds
; its typed AST, inclusive integer bounds and (for lists) maximum length.
; Missing means that the original dynamic translation must be retained.
(defun dt-int ((code node) (lo i64) (hi i64)) node
  (add (two "i64" code (iv-num lo)) (iv-num hi)))
(defun dt-constant ((n i64)) node (dt-int (iv-num n) n n))
(defun dt-lo ((v node)) i64 (pos (at v 1)))
(defun dt-hi ((v node)) i64 (pos (at v 2)))
(defun dt-length ((v node)) i64 (pos (at v 3)))
(defun dt-list ((code node) (elem node) (n i64)) node
  (add (add (two "list" code (at elem 1)) (at elem 2)) (iv-num n)))
(defun dt-code ((v node) (code node)) node
  ; A producer is local to its binding. Never transfer it across a call.
  (if (= (tag v) "list") (dt-list code v (dt-length v))
    (let ((out (copy v))) (set-at! out 0 code) out)))
(defun dt-var ((env node) (name str)) node
  (let ((b (lookup env name))) (if (found b) (at b 0) (missing))))
(defun dt-both-int ((a node) (b node)) bool (and (= (tag a) "i64") (= (tag b) "i64")))
(defun dt-min ((a i64) (b i64)) i64 (if (< a b) a b))
(defun dt-max ((a i64) (b i64)) i64 (if (> a b) a b))
(defun dt-merge ((a node) (b node) (code node)) node
  (cond ((dt-both-int a b) (dt-int code (dt-min (dt-lo a) (dt-lo b)) (dt-max (dt-hi a) (dt-hi b))))
        ((and (= (tag a) "bool") (= (tag b) "bool")) (one "bool" code))
        (else (missing))))
; Check each endpoint before using wrapped machine arithmetic as a bound.
; In particular min-i64 / -1 wraps, so test that product separately.
(defun dt-add-ok ((a i64) (b i64)) bool
  (or (/= (< a 0) (< b 0)) (= (< a 0) (< (+ a b) 0))))
(defun dt-sub-ok ((a i64) (b i64)) bool
  (or (= (< a 0) (< b 0)) (= (< a 0) (< (- a b) 0))))
(defun dt-mul-ok ((a i64) (b i64)) bool
  (or (= a 0) (and (not (and (= a -1) (= b -9223372036854775808))) (= (/ (* a b) a) b))))
(defun dt-arith ((op str) (a node) (b node)) node
  (if (not (dt-both-int a b)) (missing)
    (let ((l (dt-lo a)) (h (dt-hi a)) (u (dt-lo b)) (v (dt-hi b))
          (code (iv-bin op (at a 0) (at b 0))))
      (cond ((= op "+") (if (and (dt-add-ok l u) (dt-add-ok h v))
                          (dt-int code (+ l u) (+ h v)) (missing)))
            ((= op "-") (if (and (dt-sub-ok l v) (dt-sub-ok h u))
                          (dt-int code (- l v) (- h u)) (missing)))
            ((and (= op "*") (dt-mul-ok l u) (dt-mul-ok l v) (dt-mul-ok h u) (dt-mul-ok h v))
             (dt-int code (dt-min (dt-min (* l u) (* l v)) (dt-min (* h u) (* h v)))
                          (dt-max (dt-max (* l u) (* l v)) (dt-max (* h u) (* h v)))))
            (else (missing))))))
(defun dt-cons ((a node) (b node)) node
  (if (and (= (tag a) "i64") (= (tag b) "list") (< (dt-length b) 9223372036854775807))
    (dt-list (iv-bin "cons" (at a 0) (at b 0))
      (if (= (dt-length b) 0) a (dt-int (missing) (dt-min (dt-lo a) (dt-lo b)) (dt-max (dt-hi a) (dt-hi b))))
      (+ 1 (dt-length b))) (missing)))
(defun dt-primitive ((op str) (args node)) node
  (let ((n (size args)) (a (if (> (size args) 0) (at args 0) (missing)))
        (b (if (> (size args) 1) (at args 1) (missing))))
    (cond
      ((and (iv-math? op) (>= n 2))
       (fold (i 1 n) (v a) (dt-arith op v (at args i))))
      ((and (= n 1) (= op "-")) (dt-arith "-" (dt-constant 0) a))
      ((and (= n 1) (or (= op "1+") (= op "1-")))
       (dt-arith (if (= op "1+") "+" "-") a (dt-constant 1)))
      ((and (= n 2) (or (iv-compare? op) (= op "=") (= op "/=")) (dt-both-int a b))
       (one "bool" (iv-bin op (at a 0) (at b 0))))
      ((and (= n 1) (= op "zerop") (= (tag a) "i64"))
       (one "bool" (iv-bin "=" (at a 0) (iv-num 0))))
      ((and (= n 1) (= op "not") (= (tag a) "bool")) (one "bool" (iv-binding "not" (at a 0))))
      ((and (= n 2) (= op "cons")) (dt-cons a b))
      ((= op "list")
       (fold (i 0 n) (v (dt-list (node "nil") (dt-constant 0) 0))
         (dt-cons (at args (- (- n 1) i)) v)))
      ((and (= n 1) (= op "length") (= (tag a) "list"))
       (dt-int (iv-binding "length" (at a 0)) 0 (dt-length a)))
      (else (missing)))))

; State: fresh name counter, definitions, generated functions, active
; calls, dialect, work budget and a cache keyed by abstract arguments.
(defun dt-context ((defs node) (generated node) (lang str)) node
  (let ((c (two "0" defs generated)))
    (push! c (node "")) (put c lang) (put c "20000") (push! c (node "")) c))
(defun dt-id ((c node)) node
  (move c (+ 1 (pos c))) (node (cat "local-" (tag c))))
(defun dt-uses ((x node) (op str)) bool
  (and (group? x) (or (= (head x) op)
    (fold (i 0 (size x)) (yes false) (or yes (dt-uses (at x i) op))))))
(defun dt-def ((name node) (params node) (v node)) node
  (add (add (add (two "(" (node "defun") name) params) (node (tag v))) (at v 0)))
(defun dt-call-code ((name node) (args node)) node
  (fold (i 0 (size args)) (call (one "(" name)) (add call (at (at args i) 0))))
; For a guarded descending recursion, prove a result interval for each
; prefix [0,k]. Back edges must land in a previously established prefix.
; Emit one recursive function with its original guard, never an unrolled tree.
(defun dt-cutoff ((test node) (param str)) i64
  (cond ((and (iv-arity test "zerop" 1) (= (get test 1) param)) 1)
        ((and (= (size test) 3) (group? test) (= (get test 1) param) (integer? (get test 2)))
         (let ((k (integer (get test 2))))
           (cond ((= (head test) "<") k) ((= (head test) "<=") (+ k 1))
                 ((and (= (head test) "=") (= k 0)) 1) (else 0))))
        (else 0)))
(defun dt-recursive ((c node) (env node) (edge node) (body node) (param str)) node
  (let* ((argval (dt-var env param)) (table (at edge 1))
         (cut (if (iv-arity body "if" 3) (dt-cutoff (at body 1) param) 0)))
    (if (or (/= (tag argval) "i64") (< (dt-lo argval) 0) (> (dt-hi argval) 128)
            (<= cut 0) (> cut 128) (found (lookup (at c 0) (head (at body 1))))) (missing)
      (let* ((id (at argval 0)) (test (dt-infer c env (at body 1)))
             (base-env (add (copy env) (one param (dt-int id 0 (- cut 1)))))
             (base (dt-infer c base-env (at body 2))))
        (cond ((or (/= (tag base) "i64") (/= (tag test) "bool")) (missing))
              ((< (dt-hi argval) cut) base)
              (else
            (fold (i 0 cut) (n 0) (push! table (share base)) 0)
            (fold (k cut (+ (dt-hi argval) 1)) (v (share base))
              (if (not (found v)) (missing)
                (let* ((inner (add (copy env) (one param (dt-int id cut k))))
                       (step (dt-infer c inner (at body 3))))
                  (if (/= (tag step) "i64") (missing)
                    (let ((next (dt-merge base step (iv-if (at test 0) (at base 0) (at step 0)))))
                      (push! table (share next)) next)))))))))))
(defun dt-specialize ((c node) (fn node) (args node)) node
  (let* ((d (at fn 2)) (ps (at d 2)) (start (if (and (> (size d) 4) (= (get d 3) "\"")) 4 3))
         (env (node "")) (params (node "(")) (active (at c 2))
         (id (node (cat4 "typed-" (tag (dt-id c)) "-" (get fn 0))))
         (edge (two (tag fn) id (node ""))))
    (fold (i 0 (size ps)) (n 0)
      (let ((p (dt-id c)) (a (at args i)))
        (push! env (one (get ps i) (dt-code a p)))
        (push! params (two "(" p (node (tag a)))) 0))
    (set-at! c 2 (add (copy active) edge))
    (let* ((body (at d start))
           (v (if (and (= (size ps) 1) (= (size d) (+ start 1)) (dt-uses body (tag fn)))
                (dt-recursive c env edge body (get ps 0))
                (dt-seq c env d start false))))
      (set-at! c 2 active)
      (if (not (found v)) (missing)
        (progn (push! (at c 1) (dt-def id params v))
               (dt-code v (dt-call-code id args)))))))
(defun dt-instance ((c node) (fn node) (args node)) node
  (let* ((key (fold (i 0 (size args)) (s (tag fn))
                (let ((a (at args i)))
                  (fold (j 1 (size a)) (k (cat3 s ":" (tag a))) (cat3 k ":" (get a j))))))
         (cache (at c 5)) (entry (lookup cache key)))
    (if (found entry)
      (let ((v (at entry 0))) (dt-code v (dt-call-code (at (at v 0) 0) args)))
      (let ((v (dt-specialize c fn args)))
        (when (found v) (push! cache (one key v))) v))))
(defun dt-invoke ((c node) (op str) (args node)) node
  (let* ((fn (lookup (at c 0) op)) (stack (at c 2)) (edge (lookup stack op)))
    (cond ((not (found fn)) (dt-primitive op args))
          ((> (size fn) 3) (missing))
          ((/= (pos (at fn 1)) (size args)) (missing))
          ((found edge)
           (if (and (same-node? edge (at stack (- (size stack) 1))) (= (size args) 1)
                    (= (get args 0) "i64") (>= (dt-lo (at args 0)) 0)
                    (< (dt-hi (at args 0)) (size (at edge 1))))
             (dt-code (at (at edge 1) (dt-hi (at args 0))) (dt-call-code (at edge 0) args))
             (missing)))
          ((>= (size stack) 16) (missing))
          (else (dt-instance c fn args)))))

; Summarize every prefix of a reduction, including zero iterations.
(defun dt-reduce-range ((op str) (seed node) (delta node) (count i64)) node
  (cond
    ((and (= op "cons") (= (tag seed) "list") (= (tag delta) "i64")
          (dt-add-ok (dt-length seed) count))
     (let ((v (dt-cons delta seed)))
       (if (found v) (dt-list (missing) v (+ (dt-length seed) count)) (missing))))
    ((and (or (= op "+") (= op "-")) (dt-both-int seed delta))
     (dt-arith op seed (dt-arith "*" (dt-int (missing) 0 count) delta)))
    (else (missing))))
; Normalize a single accumulator assignment. Hiding the old binding while
; inferring the delta rejects dependencies other than the explicit carry.
(defun dt-update ((c node) (step node)) node
  (let ((op (head step)))
    (cond
      ((iv-arity step "setq" 2)
       (let ((name (get step 1)) (rhs (at step 2)))
         (if (or (not (group? rhs)) (/= (size rhs) 3) (found (lookup (at c 0) (head rhs)))) (missing)
           (cond ((and (or (= (head rhs) "+") (= (head rhs) "-")) (= (get rhs 1) name))
                  (two name (at rhs 0) (at rhs 2)))
                 ((and (or (= (head rhs) "+") (= (head rhs) "cons")) (= (get rhs 2) name))
                  (two name (at rhs 0) (at rhs 1)))
                 (else (missing))))))
      ((and (= (get c 3) "common-lisp") (or (= op "incf") (= op "decf"))
            (or (= (size step) 2) (= (size step) 3)))
       (two (get step 1) (node (if (= op "incf") "+" "-")) (if (= (size step) 2) (iv-num 1) (at step 2))))
      (else (missing)))))
(defun dt-combine ((op str) (acc node) (value node)) node
  (if (= op "cons") (iv-bin op value acc) (iv-bin op acc value)))
(defun dt-counted ((c node) (env node) (spec node) (update node) (seed node)) node
  (let ((limit (dt-infer c env (at spec 1))) (idx (dt-id c)) (acc (dt-id c)) (op (get update 0)))
    (if (/= (tag limit) "i64") (missing)
      (let* ((n (dt-max 0 (dt-hi limit))) (inner (copy env))
             (item (dt-int idx 0 (dt-max 0 (- n 1)))))
        (push! inner (one (tag update) (missing)))
        (push! inner (one (head spec) item))
        (let* ((delta (dt-infer c inner (at update 1)))
               (v (dt-reduce-range op seed delta n)))
          (if (not (found v)) (missing)
            (let* ((range (add (two "(" idx (iv-num 0)) (at limit 0)))
                   (code (add (iv-bin "fold" range (two "(" acc (at seed 0)))
                              (dt-combine op acc (at delta 0))))
                   (out (dt-code v code)))
              (when (and (= op "cons") (= (dt-length seed) 0))
                (push! out (two "producer" range (at delta 0))))
              out)))))))
; Fuse a pure unary map into the consumer without reordering elements.
; Only the item is in scope in the generated helper. Free variables or
; effects in the callback make this plan ineligible.
(defun dt-map-item ((c node) (f node) (item node)) node
  (let* ((ref (or (iv-arity f "function" 1) (iv-arity f "quote" 1))) (fn (if ref (at f 1) f)))
    (cond ((and ref (not (group? fn))) (dt-invoke c (tag fn) (one "" item)))
          ((and (iv-arity fn "lambda" 2) (group? (at fn 1)) (= (size (at fn 1)) 1))
           (dt-infer c (one "" (one (get (at fn 1) 0) item)) (at fn 2)))
          (else (missing)))))
(defun dt-each ((c node) (env node) (spec node) (update node) (seed node)) node
  (let* ((src (at spec 1)) (map (iv-arity src "mapcar" 2))
         (xs (dt-infer c env (if map (at src 2) src))) (op (get update 0)))
    (if (or (/= (tag xs) "list") (/= (tag seed) "i64")) (missing)
      (let* ((fn (dt-id c)) (rest (dt-id c)) (acc (dt-id c))
             (stream (= (size xs) 5))
             (head-val (dt-int (if stream rest (iv-binding "car" rest)) (dt-lo xs) (dt-hi xs)))
             (item (if map (dt-map-item c (at src 1) head-val) head-val))
             (delta (dt-infer c (one "" (one (head spec) item)) (at update 1)))
             (v (dt-reduce-range op seed delta (dt-length xs))))
        (cond
          ((or (not (found item)) (not (found v))) (missing))
          ; Prepending reverses traversal. For a pure addition/subtraction
          ; reduction the result is order independent, and dt-reduce-range
          ; has checked every prefix in either order. Evaluate each producer
          ; element once and skip allocating the temporary list.
          (stream
           (let* ((producer (at xs 4))
                  (binding (one "(" (two "(" rest (at producer 1))))
                  (step (iv-bin "let" binding (dt-combine op acc (at delta 0)))))
             (dt-code v (add (iv-bin "fold" (at producer 0) (two "(" acc (at seed 0))) step))))
          (else
          (let* ((params (two "(" (two "(" rest (node "list")) (two "(" acc (node "i64"))))
                 (step (iv-bin (tag fn) (iv-binding "cdr" rest) (dt-combine op acc (at delta 0))))
                 (body (iv-if (iv-binding "endp" rest) acc step)))
            (push! (at c 1) (dt-def fn params (dt-code v body)))
            (dt-code v (iv-bin (tag fn) (at xs 0) (at seed 0))))))))))
(defun dt-loop ((c node) (env node) (x node) (update node)) node
  (let* ((spec (at x 1)) (seed (dt-var env (tag update))))
    (cond ((or (not (found seed)) (= (head spec) (tag update))) (missing))
          ((= (head x) "dotimes") (dt-counted c env spec update seed))
          (else (dt-each c env spec update seed)))))
(defun dt-locals ((c node) (env node) (x node) (discard bool)) node
  (let* ((inner (copy env)) (pairs (at x 1)) (bindings (node "("))
         (ok (fold (i 0 (size pairs)) (valid true)
           (let* ((p (at pairs i)) (name (if (group? p) (head p) (tag p)))
                  (rhs (if (= (size p) 2) (at p 1) (node "nil")))
                  (v (dt-infer c (if (= (head x) "let") env inner) rhs)) (id (dt-id c)))
             (when (found v)
               (push! inner (one name (dt-code v id)))
               (push! bindings (two "(" id (at v 0))))
             (and valid (found v))))))
    (if (not ok) (missing)
      (let ((v (dt-seq c inner x 2 discard)))
        (if (not (found v)) (missing)
          (dt-code v (iv-bin (head x) bindings (at v 0))))))))
(defun dt-infer ((c node) (env node) (x node)) node
  (let ((op (head x)) (s (tag x)) (budget (at c 4)))
    (move budget (- (pos budget) 1))
    (cond
      ((< (pos budget) 0) (missing))
      ((and (dialect-digits? s) (integer? s)) (dt-constant (integer s)))
      ((or (= s "nil") (and (group? x) (= (size x) 0))) (dt-list (node "nil") (dt-constant 0) 0))
      ((= s "t") (one "bool" (node "true")))
      ((not (group? x)) (dt-var env s))
      ((or (= op "let") (= op "let*")) (dt-locals c env x false))
      ((iv-arity x "if" 3)
       (let ((test (dt-infer c env (at x 1))) (a (dt-infer c env (at x 2))) (b (dt-infer c env (at x 3))))
         (if (and (= (tag test) "bool") (found a) (found b))
           (dt-merge a b (iv-if (at test 0) (at a 0) (at b 0))) (missing))))
      ((and (iv-arity x "quote" 1) (group? (at x 1)))
       (let ((items (at x 1)))
         (fold (i 0 (size items)) (v (dt-list (node "nil") (dt-constant 0) 0))
           (let ((a (get items (- (- (size items) 1) i))))
             (if (integer? a) (dt-cons (dt-constant (integer a)) v) (missing))))))
      ((or (iv-math? op) (iv-compare? op) (= op "=") (= op "/=") (= op "zerop")
           (= op "1+") (= op "1-") (= op "not") (= op "cons") (= op "list")
           (= op "length") (found (lookup (at c 0) op)))
        (let* ((args (node ""))
               (ok (fold (i 1 (size x)) (valid true)
                     (and valid (let ((v (dt-infer c env (at x i)))) (push! args (share v)) (found v))))))
          (if ok (dt-invoke c op args) (missing))))
      (else (missing)))))
; Statements with observable effects are allowed only in discarded-value
; positions. In a value context print/princ must return their argument.
(defun dt-output ((c node) (env node) (x node)) node
  (let ((cl (= (get c 3) "common-lisp")) (op (head x)))
    (if (= op "terpri") (one "unit" (iv-binding "write" (one "\"" (node "\n"))))
      (let ((v (dt-infer c env (at x 1))))
        (if (not (or (= (tag v) "i64") (= (tag v) "bool"))) (missing)
          (let* ((s (if (= (tag v) "i64") (iv-binding "decimal" (at v 0))
                      (iv-if (at v 0) (one "\"" (node (if cl "T" "t"))) (one "\"" (node (if cl "NIL" "nil"))))))
                 (out (iv-binding "write" s)))
            (one "unit" (if (/= op "print") out
              (add (iv-bin "progn" (iv-binding "write" (one "\"" (node "\n"))) out)
                   (iv-binding "write" (one "\"" (node (if cl " " "\n")))))))))))))
(defun dt-statement ((c node) (env node) (x node)) node
  (let ((op (head x)))
    (cond
      ((or (= op "let") (= op "let*")) (dt-locals c env x true))
      ((and (or (= op "princ") (= op "print") (= op "prin1") (= op "terpri"))
            (not (found (lookup (at c 0) op)))) (dt-output c env x))
      ((and (= op "dotimes") (= (size (at x 1)) 2))
       (let* ((spec (at x 1)) (bound (dt-infer c env (at spec 1))) (id (dt-id c)))
         (if (/= (tag bound) "i64") (missing)
           (let* ((item (dt-int id 0 (- (dt-max 1 (dt-hi bound)) 1)))
                  (inner (add (copy env) (one (head spec) item)))
                  (body (dt-seq c inner x 2 true)))
             (if (not (found body)) (missing)
               (one "unit" (add (add (iv-bin "fold" (add (two "(" id (iv-num 0)) (at bound 0))
                                             (two "(" (dt-id c) (iv-num 0))) (at body 0)) (iv-num 0))))))))
      (else (dt-infer c env x)))))
; Rebinding a carry as an immutable result is sound only if its mutation
; cannot be observed outside the sequence that owns the variable.
(defun dt-owned ((x node) (name str)) bool
  (let ((op (head x)))
    (and (or (= op "let") (= op "let*") (= op "defun"))
         (let ((ps (at x (if (= op "defun") 2 1))))
           (fold (i 0 (size ps)) (yes false)
             (let ((p (at ps i))) (or yes (= name (if (group? p) (head p) (tag p))))))))))
(defun dt-refs ((x node) (start i64) (name str)) i64
  (if (group? x)
    (fold (i start (size x)) (n 0) (if (> n 1) n (+ n (dt-refs (at x i) 0 name))))
    (if (= (tag x) name) 1 0)))
(defun dt-rebind ((c node) (env node) (x node) (start i64) (discard bool) (name str) (v node)) node
  (let* ((id (dt-id c)) (local (dt-code v id)) (inner (add (copy env) (one name local)))
         (single (and (= (tag v) "list") (= (size v) 5) (= (dt-refs x start name) 1))))
    (when single (push! local (at v 4)))
    (let ((rest (dt-seq c inner x start discard)))
      (cond ((not (found rest)) (missing))
            ((and single (= (dt-refs (at rest 0) 0 (tag id)) 0)) rest)
            (else (dt-code rest (iv-bin "let" (one "(" (two "(" id (at v 0))) (at rest 0))))))))
(defun dt-seq ((c node) (env node) (x node) (start i64) (discard bool)) node
  (if (or (>= start (size x)) (> (- (size x) start) 64)) (missing)
    (let* ((a (at x start)) (last (= (+ start 1) (size x)))
           (loop (and (= (size a) 3) (or (= (head a) "dotimes") (= (head a) "dolist"))))
           (update (if loop (dt-update c (at a 2)) (missing))))
      (cond
        ((and (found update) (dt-owned x (tag update))
              (or (= (size (at a 1)) 2) (= (get (at a 1) 2) (tag update))))
         (let ((v (dt-loop c env a update)))
           (cond ((not (found v)) (missing))
                 (last (if (or discard (= (size (at a 1)) 3)) v (missing)))
                 (else (dt-rebind c env x (+ start 1) discard (tag update) v)))))
        (last (if discard (dt-statement c env a) (dt-infer c env a)))
        (discard
          (let ((v (dt-statement c env a)) (rest (dt-seq c env x (+ start 1) true)))
            (if (and (found v) (found rest)) (dt-code rest (iv-bin "progn" (at v 0) (at rest 0))) (missing))))
        (else (missing))))))
