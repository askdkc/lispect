; Invariant checking for a loop-carried scalar. Only lower a transition
; when one trip maps the entire inferred interval back into itself.
(defun ui-bits ((op str) (x node) (y node)) node
  (let ((k (dt-lo y)) (a (at x 0)) (b (at y 0)))
    (cond ((= op "ash")
           (if (and (sr-constant y) (>= k -62) (<= k 0))
             (dt-int (iv-bin "shr" a (iv-num (- k))) 0 (shr (dt-hi x) (- k))) (missing)))
          ((< k 0) (missing))
          ((= op "logand") (if (sr-constant x) (dt-int (iv-bin op b a) 0 (dt-hi x))
             (dt-int (iv-bin op a b) 0 (dt-hi y))))
          (else
            (let ((hi (fold (j 0 6) (mask (dt-max (dt-hi x) (dt-hi y)))
                        (logior mask (shr mask (shl 1 j))))))
              (dt-int (iv-bin op a b) 0 hi))))))
(defun ui-start ((f node)) i64
  (arm-imm f 3 0)
  (arm-word f (s64-alu "subs" true 31 1 3))
  (let ((skip (arm-pc f))) (arm-word f 0) skip))
(defun ui-end ((f node) (skip i64)) unit
  (arm-add f 3 3 1)
  (arm-word f (s64-alu "subs" true 31 3 1))
  (arm-word f (s64-branch 1409286155 (arm-pc f) (+ skip 1) true))
  (arm-patch f skip (s64-branch 1409286144 skip (arm-pc f) true)))
; Keep the old state live until the last instruction. Address state
; and induction operands in place instead of copying through scratch.
; The interval checker has already proved both integer operations.
; MADD is exact here. Never combine floating-point operations.
(defun ui-madd? ((x node)) bool
  (and (iv-arity x "+" 2) (iv-arity (at x 1) "*" 2)))
(defun ui-madd ((f node) (x node) (dest i64) (r i64)) bool
  (if (> r 12) false
    (let* ((mul (at x 1)) (a (ui-operand f (at mul 1) r))
           (b (ui-operand f (at mul 2) (+ r 1))) (c (ui-operand f (at x 2) (+ r 2))))
      (if (and (>= a 0) (>= b 0) (>= c 0))
        (progn (arm-word f (s64-madd false true dest a b c)) true) false))))
(defun ui-operand ((f node) (x node) (r i64)) i64
  (cond ((= (tag x) "state") 2) ((= (tag x) "index") 3)
        ((= (tag x) "bound") 1)
        ; ASR immediate is the SBFM alias with imms=63.
        ((and (iv-arity x "shr" 2) (= (get x 1) "index") (integer? (get x 2))
              (>= (pos (at x 2)) 0) (< (pos (at x 2)) 64))
         (arm-word f (+ 2470509568 (shl (pos (at x 2)) 16) (shl 3 5) r)) r)
        ((ui-madd? x) (if (ui-madd f x r r) r -1))
        ((ur-register-tree f x r) r)
        (else -1)))
; Combine the boolean projection and addition into CSINC. Avoid
; executing either arm speculatively for a general IF.
(defun ui-count? ((x node)) bool
  (and (iv-arity x "+" 2) (= (get x 1) "state")
       (let ((delta (at x 2)))
         (and (iv-arity delta "if" 3) (iv-arity (at delta 1) "<" 2)
              (= (get delta 2) "1") (= (get delta 3) "0")))))
(defun ui-count ((f node) (test node)) bool
  (let ((a (ui-operand f (at test 1) 4)) (b (ui-operand f (at test 2) 5)))
    (if (and (>= a 0) (>= b 0))
      (progn (arm-word f (s64-alu "subs" true 31 a b))
             (arm-word f (+ (fu64-csel 2 2 2 10) 1024)) true)
      false)))
; x17 and x16 can retain the scaled reciprocal and divisor while
; evaluating a numerator that needs neither a nested reciprocal nor LET.
(defun ui-hoist-rem ((f node) (x node)) bool
  (if (and (iv-arity x "fast-rem" 2)
           (not (dt-uses (at x 1) "fast-rem")) (not (dt-uses (at x 1) "let")))
    (let ((d (pos (at x 2))))
      (arm-imm f 17 (* 2 (+ 1 (/ 9223372036854775807 d))))
      (arm-imm f 16 d) true)
    false))
(defun ui-store-state ((f node) (x node) (hoisted bool)) bool
  (cond ((ui-count? x) (ui-count f (at (at x 2) 1)))
        ((ui-madd? x) (ui-madd f x 2 4))
        ((and (= (size x) 3) (ci-has " + - * logand logior logxor " (head x)))
         (let ((a (ui-operand f (at x 1) 4)) (b (ui-operand f (at x 2) 5)))
           (if (and (>= a 0) (>= b 0))
             (progn (arm-word f (s64-alu (head x) true 2 a b)) true) false)))
        ((iv-arity x "fast-rem" 2)
         (let ((a (ui-operand f (at x 1) 4)))
           (and (>= a 0)
                (if hoisted
                  (progn (arm-word f (s64-reg3 2613083136 15 a 17))
                         (arm-word f (s64-madd true true 2 15 16 a)) true)
                  (ui-rem-to f 2 a (pos (at x 2)))))))
        ((ur-register-tree f x 4) (arm-add f 2 4 0) true)
        (else false)))
(defun ui-transition ((s node) (deps node) (seed i64) (term node) (limit i64)) node
  (let* ((d (up-product-period term)) (offset (if (> d 0) (up-product-offset term) -1)))
    (if (and (>= d 3) (<= d 1000000) (>= offset 0) (<= offset 1000000)
             (>= seed 0) (<= seed 1000000))
      (ur-link s deps limit (up-product-words seed offset d))
      (ui-basic-loop s deps seed term limit))))
(defun ui-basic-loop ((s node) (deps node) (seed i64) (term node) (limit i64)) node
  (let ((f (ur-leaf-start)))
    (arm-imm f 2 seed)
    (up-shortcut f term)
    (let ((hoist (ui-hoist-rem f term)))
      (if (prefix-run f term hoist)
        (ur-link s deps limit (ur-leaf-end f))
        (missing)))))
(defun ui-context ((s node)) node
  (add (add (two "iteration" (missing) (missing)) (dt-context (node "") (node "") "common-lisp")) (at (at s 29) 0)))
(defun ui-next ((s node) (names node) (deps node) (acc node) (step node)) node
  (let ((op (ci-key (ci-car step))))
    (cond ((and (= op "setq") (= (pe-length step 3) 3) (ci-eql (ci-first step 1) acc))
           (ur-parse s names deps (ci-first step 2) 0))
          ((and (= op "when") (= (pe-length step 3) 3))
           (let* ((inc (ci-first step 2)) (test (ur-parse s names deps (ci-first step 1) 0)))
             (if (and (found test) (= (ci-key (ci-car inc)) "incf") (= (pe-length inc 2) 2)
                      (ci-eql (ci-first inc 1) acc))
               (progn (put deps "when") (put deps "incf") (put deps "+")
                 (iv-bin "+" (dt-var names (ci-key acc)) (iv-if test (iv-num 1) (iv-num 0))))
               (missing))))
          (else (missing)))))
(defun ui-infer ((s node) (deps node) (env node) (id str) (seed i64) (expr node)) node
  (let* ((ctx (ui-context s)) (state (dt-int (node "state") 0 seed))
         (scope (add (copy env) (one id state)))
         (step (sr-value ctx scope expr)))
    (if (and (sr-int step) (>= (dt-lo step) 0))
      (let* ((hi (dt-max seed (dt-hi step)))
             (next (sr-value ctx (add (copy env) (one id (dt-int (node "state") 0 hi))) expr)))
        (cond ((and (sr-int next) (>= (dt-lo next) 0) (<= (dt-hi next) hi)
                    (<= hi 4611686018427387903))
               (prefix-plan s (ui-bounded s deps seed (at next 0) ctx env expr) seed (at next 0) hi))
              ((and (iv-arity expr "+" 2) (= (get expr 1) id)
                    (= (sr-occurrences (at expr 2) id) 0))
               (let ((delta (sr-value ctx env (at expr 2))))
                 (if (and (sr-int delta) (>= (dt-lo delta) 0)
                          (<= (dt-hi delta) (/ (- 4611686018427387903 seed) 1000000)))
                   (up-add s deps seed (at delta 0)) (missing))))
              (else (missing))))
      (missing))))
(defun ui-loop ((s node) (param node) (body node)) node
  (let* ((loop-form (ci-first body 2)) (spec (ci-first loop-form 1)) (acc (ci-first spec 2))
         (names (node "")) (deps (read-all "dotimes")) (ctx (ui-context s)))
    (if (and (= (pe-length body 3) 3) (= (ci-key (ci-car body)) "let")
             (= (pe-length loop-form 3) 3) (= (ci-key (ci-car loop-form)) "dotimes")
             (= (pe-length spec 3) 3) (ci-eql (ci-first spec 1) param)
             (found (ur-variable s names param)))
      (let* ((locals (ur-bindings s names deps (ci-first body 1) false))
             (id (dt-var names (ci-key acc))) (idx (ur-variable s names (ci-car spec)))
             (base (one "" (one "v0" (dt-int (node "bound") 0 1000000))))
             (env (add (copy base) (one (tag idx) (dt-int (node "index") 0 999999))))
             (seed (dl-box (missing))) (ok (node "ok")))
        (each locals (lambda ((pair node)) unit
          (let ((v (sr-value ctx base (at pair 1))))
            (cond ((= (head pair) (tag id)) (dl-store seed v) (progn0))
                  ((or (sr-int v) (= (tag v) "literal")) (push! env (one (head pair) v)))
                  (else (set-tag! ok ""))))))
        (if (and (found ok) (found idx) (sr-constant (dl-load seed)) (>= (dt-lo (dl-load seed)) 0))
          (let ((step (ui-next s names deps acc (ci-first loop-form 2))))
            (if (found step) (ui-infer s deps env (tag id) (dt-lo (dl-load seed)) step) (missing)))
          (missing)))
      (missing))))

; For x*d < 2^63, rounding 2^63/d upward changes x/d by less
; than 1/d. The high half of x*(2*ceil(2^63/d)) is the quotient.
(defun ui-remainder ((ctx node) (x node) (y node)) node
  (let* ((d (dt-lo y)) (mask (- d 1)) (a (at x 0)) (b (at y 0))
         (q (/ 9223372036854775807 d)))
    (dt-int (cond ((/= (tag ctx) "iteration") (iv-bin "rem" a b))
                  ((= (logand d mask) 0) (iv-bin "logand" a (iv-num mask)))
                  ((<= (dt-hi x) q) (iv-bin "fast-rem" a b))
                  (else (iv-bin "rem" a b))) 0 mask)))
(defun ui-rem-to ((f node) (dest i64) (r i64) (d i64)) bool
  (arm-imm f 15 (* 2 (+ 1 (/ 9223372036854775807 d))))
  (arm-word f (s64-reg3 2613083136 15 r 15))
  (arm-imm f 16 d)
  (arm-word f (s64-madd true true dest 15 16 r))
  true)

; Eliminate duplicated pure recursive subexpressions. Require both
; children to call the identical function on the same predecessor.
(defun ui-child? ((form node) (name node) (param node)) bool
  (let ((arg (ci-first form 1)))
    (and (= (pe-length form 2) 2) (ci-eql (ci-car form) name)
         (= (pe-length arg 2) 2) (= (ci-key (ci-car arg)) "1-") (ci-eql (ci-first arg 1) param))))
(defun ui-duplicate ((s node) (name node) (param node) (body node)) node
  (let ((test (ci-first body 1)) (base (ci-first body 2)) (rhs (ci-first body 3)))
    (if (and (= (tag name) "sym") (not (ci-keyword? name)) (= (pe-length body 4) 4)
             (= (pe-length test 2) 2) (= (ci-key (ci-car test)) "zerop")
             (ci-eql (ci-first test 1) param) (found (ur-variable s (node "") param))
             (sx-fixnum? base) (>= (pos base) 0) (< (pos base) 4294967296)
             (= (pe-length rhs 3) 3) (= (ci-key (ci-car rhs)) "+")
             (ui-child? (ci-first rhs 1) name param) (ui-child? (ci-first rhs 2) name param))
      (let* ((deps (read-all "+ zerop 1-"))
             (plan (ur-native s deps 30 (repl-text (iv-bin "shl" base (node "bound"))))))
        (set-tag! deps "1")
        (if (found plan) (add plan name) plan))
      (missing))))
(defun ui-plan ((s node) (name node) (param node) (body node)) node
  (let ((op (ci-key (ci-car body))))
    (cond ((= op "if") (ui-duplicate s name param body))
          ((= op "let") (let ((p (ui-loop s param body))) (if (found p) p (ui-local s param body))))
          (else (missing)))))

(defun ui-form? ((x node) (op str) (arity i64)) bool
  (and (= (pe-length x (+ arity 1)) (+ arity 1)) (= (tag (ci-car x)) "sym")
       (= (ci-key (ci-car x)) op)))
(defun ui-single ((body node)) node
  (let ((bindings (ci-first body 1)))
    (if (and (= (ci-key (ci-car body)) "let") (= (pe-length bindings 1) 1)
             (= (pe-length (ci-car bindings) 2) 2))
      (ci-car bindings) (ci-nil))))
(defun ui-index ((s node) (names node) (param node) (loop-form node) (answer node)) node
  (let ((spec (ci-first loop-form 1)))
    (if (and (ui-form? loop-form "dotimes" 2) (ci-eql (ci-first spec 1) param)
             (= (pe-length spec 3) (if (ci-null answer) 2 3)) (ci-eql (ci-first spec 2) answer))
      (ur-variable s names (ci-car spec)) (missing))))
(defun ui-projection ((s node) (names node) (deps node) (id node) (expr node)) node
  (let ((parsed (ur-parse s names deps expr 0)))
    (if (and (found id) (found parsed))
      (sr-value (ui-context s) (one "" (one (tag id) (dt-int (node "index") 0 999999))) parsed)
      (missing))))
(defun ui-sum ((s node) (deps node) (seed node) (value node)) node
  (if (and (sx-fixnum? seed) (>= (pos seed) 0) (sr-int value) (>= (dt-lo value) 0)
           (<= (dt-hi value) (/ (- 4611686018427387903 (pos seed)) 1000000)))
    (up-add s deps (pos seed) (at value 0))
    (missing)))

; Inline a single-use lexical update. Bind the actual argument in the
; inferred environment, never by textual substitution into the lambda.
(defun ui-closure ((s node) (names node) (param node) (binding node) (inner node)) node
  (let* ((local (ui-single inner)) (fn (ci-first local 1)) (arg (ci-car (ci-first fn 1)))
         (step (ci-first fn 2)) (loop-form (ci-first inner 2)) (call (ci-first loop-form 2))
         (deps (read-all "dotimes incf + funcall lambda")) (acc (ci-car binding)))
    (if (and (ui-form? inner "let" 2) (ui-form? fn "lambda" 2) (= (pe-length (ci-first fn 1) 1) 1)
             (ui-form? step "incf" 2) (ci-eql (ci-first step 1) acc)
             (ui-form? call "funcall" 2) (ci-eql (ci-first call 1) (ci-car local))
             (found (ur-variable s names (ci-car local))))
      (let* ((captured (copy names)) (formal (ur-variable s captured arg))
             (idx (ui-index s names param loop-form acc))
             (v (ui-projection s names deps idx (ci-first call 2)))
             (expr (ur-parse s captured deps (ci-first step 2) 0)))
        (if (and (found formal) (sr-int v) (found expr))
          (ui-sum s deps (ci-first binding 1)
            (sr-value (ui-context s) (one "" (one (tag formal) v)) expr)) (missing)))
      (missing))))
; An EQL table filled once at each key [0,n) and folded over a
; permutation of those keys needs neither allocation nor probing.
(defun ui-permutation? ((key node) (idx node) (n node)) bool
  (or (ci-eql key idx)
      (and (ui-form? key "-" 3) (ci-eql (ci-first key 1) n)
           (ci-eql (ci-first key 2) idx) (= (tag (ci-first key 3)) "1"))
      (and (ui-form? key "-" 2) (ui-form? (ci-first key 1) "1-" 1)
           (ci-eql (ci-first (ci-first key 1) 1) n) (ci-eql (ci-first key 2) idx))))
(defun ui-table ((s node) (names node) (param node) (var node) (build node) (read node)) node
  (let* ((write (ci-first build 2)) (place (ci-first write 1)) (pair (ui-single read))
         (loop-form (ci-first read 2)) (step (ci-first loop-form 2)) (load (ci-first step 2))
         (deps (read-all "make-hash-table setf gethash dotimes incf + - 1-"))
         (scope (copy names)) (acc (ci-car pair)))
    (if (and (ui-form? write "setf" 2) (ui-form? place "gethash" 2)
             (ci-eql (ci-first place 1) (ci-car (ci-first build 1))) (ci-eql (ci-first place 2) var)
             (ui-form? read "let" 2) (found (ur-variable s scope acc))
             (found (ui-index s scope param loop-form acc)) (ui-form? step "incf" 2)
             (ci-eql (ci-first step 1) acc) (ui-form? load "gethash" 2) (ci-eql (ci-first load 2) var)
             (ui-permutation? (ci-first load 1) (ci-car (ci-first loop-form 1)) param))
      (let* ((id (ui-index s names param build (ci-nil)))
             (v (ui-projection s names deps id (ci-first write 2))))
        (ui-sum s deps (ci-first pair 1) v))
      (missing))))
(defun ui-function ((v node)) str
  (if (and (ui-form? v "function" 1) (= (tag (ci-first v 1)) "sym"))
    (ci-key (ci-first v 1)) ""))
; Fuse a private progression, parity filter and nonnegative addition.
(defun ui-filter ((s node) (names node) (param node) (var node) (build node) (read node)) node
  (let* ((push (ci-first build 2)) (seq (ci-first read 2)) (pred (ui-function (ci-first seq 1)))
         (op (ci-key (ci-car seq))) (deps (read-all "dotimes push cons reduce +")))
    (if (and (ui-form? push "push" 2) (ci-eql (ci-first push 2) var)
             (ui-form? read "reduce" 4) (= (ui-function (ci-first read 1)) "+")
             (= (ci-kw (ci-first read 3)) "initial-value")
             (ci-has " remove-if remove-if-not " op) (ui-form? seq op 2)
             (ci-has " oddp evenp " pred) (ci-eql (ci-first seq 2) var))
      (let* ((id (ui-index s names param build (ci-nil)))
             (v (ui-projection s names deps id (ci-first push 1))))
        (put deps pred) (put deps op)
        (if (and (sr-int v) (>= (dt-lo v) 0))
          (let* ((a (at v 0)) (low (iv-bin "logand" a (iv-num 1)))
                 (keep (if (= (= op "remove-if") (= pred "oddp")) (iv-bin "-" (iv-num 1) low) low)))
            (let ((seed (ci-first read 4)))
              (if (and (= (tag a) "index") (sx-fixnum? seed) (>= (pos seed) 0)
                       (<= (pos seed) 4611685018427387903))
                (up-parity s deps seed (= (= op "remove-if") (= pred "oddp")))
                (ui-sum s deps seed (dt-int (iv-bin "*" a keep) 0 (dt-hi v))))))
          (missing))) (missing))))
(defun ui-local ((s node) (param node) (body node)) node
  (let* ((binding (ui-single body)) (var (ci-car binding)) (init (ci-first binding 1))
         (build (ci-first body 2)) (read (ci-first body 3)) (names (node "")))
    (if (and (found (ur-variable s names param)) (found (ur-variable s names var)))
      (cond ((and (ui-form? body "let" 2) (= (tag init) "double")) (ui-double-plan s names param binding build))
            ((ui-form? body "let" 2) (ui-closure s names param binding build))
            ((not (ui-form? body "let" 3)) (missing))
            ((ui-form? init "make-array" 3) (ui-vector s names param binding build read))
            ((ui-form? init "make-hash-table" 0) (ui-table s names param var build read))
            ((ci-null init) (ui-filter s names param var build read))
            (else (missing))) (missing))))

; Private fixed-length vectors of counters. The range proof covers
; every subscript and every increment. No calls or heap roots while SP
; points at the aligned scratch area. x4 = subscript, x5 = counter.
(defun ui-counters ((s node) (deps node) (count i64) (seed i64) (idx node) (op str)) node
  (let* ((f (ur-leaf-start)) (pairs (/ (+ count 1) 2)) (space (* 16 pairs)))
    (arm-word f (+ 3506439167 (shl space 10))) ; SUB SP,SP,#space
    (arm-imm f 2 seed)
    (up-counters f idx count pairs)
    (let ((skip (ui-start f)))
      (if (and (ur-safe-divisors? idx) (ur-register-tree f idx 4))
        (progn
          (arm-word f 4167334885) ; LDR X5,[SP,X4,LSL #3]
          (arm-add f 5 5 1)
          (arm-word f 4163140581) ; STR X5,[SP,X4,LSL #3]
          (ui-end f skip)
          (arm-word f 4181722085)
          (arm-add f 2 5 0)
          (fold (i 1 count) (v 0)
            (progn
              (arm-word f (+ 4181722085 (shl i 10)))
              (if (= op "+") (arm-word f (s64-alu "+" true 2 2 5))
                (progn (arm-word f (s64-alu "subs" true 31 2 5))
                       (arm-word f (fu64-csel 2 2 5 (if (= op "max") 10 13)))))
              0))
          (arm-add f 31 31 space)
          (ur-link s deps 1000000 (ur-leaf-end f)))
        (missing)))))
(defun ui-vector ((s node) (names node) (param node) (binding node) (build node) (read node)) node
  (let* ((init (ci-first binding 1)) (count (ci-first init 1)) (seed (ci-first init 3))
         (step (ci-first build 2)) (place (ci-first step 1)) (op (ui-function (ci-first read 1)))
         (deps (read-all "dotimes make-array aref incf + reduce")))
    (if (and (sx-fixnum? count) (> (pos count) 0) (<= (pos count) 64)
             (= (ci-kw (ci-first init 2)) "initial-element")
             (sx-fixnum? seed) (>= (pos seed) 0) (<= (pos seed) 4294967295)
             (ui-form? step "incf" 1) (ui-form? place "aref" 2)
             (ci-eql (ci-first place 1) (ci-car binding))
             (ui-form? read "reduce" 2) (ci-has " min max + " op)
             (ci-eql (ci-first read 2) (ci-car binding)))
      (let* ((id (ui-index s names param build (ci-nil)))
             (idx (ui-projection s names deps id (ci-first place 2))))
        (put deps op)
        (if (and (sr-int idx) (>= (dt-lo idx) 0) (< (dt-hi idx) (pos count)))
          (ui-counters s deps (pos count) (pos seed) (at idx 0) op) (missing)))
      (missing))))

; A positive, bounded binary64 reciprocal progression. The only possible
; IEEE exception is inexact. Accumulate strictly in source order and
; use the vacant sign bit to carry the sticky flag back to Lispect.
(defun ui-double-step ((f node) (offset i64)) unit
  (arm-add f 4 3 offset)
  (arm-word f 2657222787) ; SCVTF d3,x4
  (arm-word f 509810723) ; FDIV d3,d1,d3
  (arm-word f 509814784)) ; FADD d0,d0,d3
(defun ui-double-words ((seed i64) (num i64) (offset i64) (scale i64) (scan bool)) str
  (let ((f (ur-leaf-start)))
    (arm-word f 3577431049) ; MRS x9,FPCR
    (arm-word f 3577431082) ; MRS x10,FPSR
    (arm-word f 3575333919) ; MSR FPCR,xzr
    (arm-word f 3575333951) ; MSR FPSR,xzr
    (arm-imm f 5 seed) (arm-word f 2657550496) ; FMOV d0,x5
    (arm-imm f 5 num) (arm-word f 2657550497)
    (arm-imm f 5 scale) (arm-word f 2657550498)
    (when scan (prefix-first f))
    (let ((skip (ui-start f)))
      (ui-double-step f offset)
      (ui-end f skip))
    (if scan (prefix-double-tail f offset)
      (progn
        (arm-word f 509741056) ; FMUL d0,d0,d2
        (arm-word f 2657484802))) ; FMOV x2,d0
    (arm-word f 3577431077) ; MRS x5,FPSR
    (arm-word f 2852514882) ; ORR x2,x2,x5,LSL #59
    (arm-word f 3575333930) ; MSR FPSR,x10
    (arm-word f 3575333897) ; MSR FPCR,x9
    (ur-leaf-end f)))
(defun ui-positive-double? ((x node)) bool
  (and (= (tag x) "double") (not (cn-special? x)) (not (cn-sign-bit-set x))
       (let ((e (shr (cn-float-bits x) 52))) (and (>= e 1000) (<= e 1032)))))
(defun ui-offset ((divisor node) (idx node)) i64
  (cond ((and (ui-form? divisor "1+" 1) (ci-eql (ci-first divisor 1) idx)) 1)
        ((and (ui-form? divisor "+" 2) (ci-eql (ci-first divisor 1) idx)
              (sx-fixnum? (ci-first divisor 2))) (pos (ci-first divisor 2)))
        (else 0)))
(defun ui-double-plan ((s node) (names node) (param node) (binding node) (loop-form node)) node
  (let* ((spec (ci-first loop-form 1)) (ret (ci-first spec 2)) (product (ci-first ret 1))
         (scale (ci-first product 2)) (step (ci-first loop-form 2)) (term (ci-first step 2))
         (num (ci-first term 1)) (seed (ci-first binding 1)) (acc (ci-car binding))
         (offset (ui-offset (ci-first term 2) (ci-car spec))))
    (if (and (ui-form? ret "truncate" 1) (ui-form? product "*" 2)
             (ci-eql (ci-first product 1) acc) (sx-fixnum? scale) (> (pos scale) 0) (<= (pos scale) 1000000)
             (ui-form? step "incf" 2) (ci-eql (ci-first step 1) acc)
             (ui-form? term "/" 2) (ui-positive-double? num)
             (or (ui-positive-double? seed) (and (= (tag seed) "double") (not (cn-special? seed)) (= (cn-float-bits seed) 0)))
             (> offset 0) (<= offset 4095) (found (ui-index s names param loop-form ret)))
      (let ((deps (read-all "dotimes incf + 1+ / * truncate")))
        (set-tag! deps "double")
        (let* ((a (cn-float-bits seed)) (b (cn-float-bits num))
               (factor (cn-float-bits (one "double" scale)))
               (plan (ur-link s deps 1000000 (ui-double-words a b offset factor false))))
          (prefix-attach s plan (ui-double-words a b offset factor true))))
      (missing))))
(defun ui-double? ((plan node)) bool (= (get plan 2) "double"))
(defun ui-double-result ((s node) (bits i64)) node
  (when (< bits 0) (cn-note-inexact s false "+"))
  (let ((v (cn-make-float "double" (logand bits 9223372036854775807))))
    (cn-box-integer-result (cn-unary-integer s v "truncate" true))))

; A value consumed by + cannot expose TRUNCATE's remainder. Decode
; the positive finite primary directly. The plan bounds it below 2^51.
(defun ui-primary ((raw i64) (flags node)) i64
  (when (and (< raw 0) (not (found flags))) (set-tag! flags "inexact"))
  (let ((exp (- (logand (shr raw 52) 2047) 1023)))
    (if (< exp 0) 0
      (shr (logior (shl 1 52) (logand raw 4503599627370495)) (- 52 exp)))))

; Compose x -> a*x+b modulo 2^k by repeated squaring. The low k bits
; are invariant under reduction modulo 2^64 at intermediate steps.
; x1 = remaining repetitions, x2 = state, x3/x4 = current map.
(defun ui-power ((f node) (a i64) (b i64)) unit
  (arm-imm f 3 a) (arm-imm f 4 b) (arm-imm f 5 1)
  (let ((pc (arm-pc f)))
    (arm-word f (s64-alu "ands" true 31 1 5))
    (arm-word f (s64-madd false true 6 2 3 4))
    (arm-word f (fu64-csel 2 2 6 0))
    (arm-word f (s64-madd false true 4 4 3 4))
    (arm-word f (s64-alu "*" true 3 3 3))
    (arm-word f (s64-alu "lsr" true 1 1 5))
    (arm-word f (s64-alu "subs" true 31 1 31))
    (arm-word f (s64-branch 1409286145 (arm-pc f) pc true))))
; Split a finite periodic input into complete maps and an ordered
; prefix. x7 keeps the remainder across ui-power. The projection must
; be indexed solely by the induction variable modulo a positive period.
(defun ui-period ((ctx node) (env node) (expr node) (code node)) node
  (let* ((sum (if (ui-madd? (at expr 1)) (at expr 1) (at expr 2)))
         (v (if (ui-madd? sum) (sr-value ctx env (at sum 2)) (missing))))
    (if (and (sr-int v) (= (size v) 5) (= (repl-text (at v 0)) (repl-text code)))
      (let* ((idx (at v 3)) (table (at v 4))
             (n (if (and (= (size idx) 3) (= (get idx 1) "index") (integer? (get idx 2)))
                  (cond ((iv-arity idx "fast-rem" 2) (pos (at idx 2)))
                        ((and (iv-arity idx "logand" 2) (>= (pos (at idx 2)) 0)
                              (< (pos (at idx 2)) 64)
                              (= (logand (pos (at idx 2)) (+ 1 (pos (at idx 2)))) 0))
                         (+ 1 (pos (at idx 2))))
                        (else 0)) 0)))
        (if (and (> n 0) (<= n 64) (<= n (size table)))
          (fold (i 0 n) (items (node "cycle")) (add items (at table i)))
          (missing)))
      (missing))))
(defun ui-cycle ((f node) (mask i64) (a i64) (items node)) unit
  (let* ((n (size items)) (coefficient (logand a mask))
         (factor (fold (i 0 n) (m 1) (logand mask (* m coefficient))))
         (bias (fold (i 0 n) (b 0) (logand mask (+ (* b coefficient) (pos (at items i)))))))
    (arm-imm f 5 n)
    (arm-word f (s64-alu "udiv" true 6 1 5))
    (arm-word f (s64-madd true true 7 6 5 1))
    (arm-add f 1 6 0)
    (ui-power f factor bias)
    (arm-imm f 3 coefficient)
    (fold (i 0 (- n 1)) (v 0)
      (progn
        (arm-imm f 4 (pos (at items i)))
        (arm-word f (s64-alu "subs" true 7 7 5))
        (arm-word f (s64-madd false true 6 2 3 4))
        (arm-word f (fu64-csel 2 6 2 10)) 0))
    (progn0)))
(defun ui-affine ((s node) (deps node) (seed i64) (mask i64) (a i64) (items node)) node
  (let ((f (ur-leaf-start)))
    (arm-imm f 2 seed)
    (let ((skip (ui-start f)))
      (if (= (size items) 1) (ui-power f a (pos (at items 0))) (ui-cycle f mask a items))
      (arm-imm f 5 mask)
      (arm-word f (s64-alu "logand" true 2 2 5))
      ; The original seed need not fit the mask for zero trips.
      (arm-patch f skip (s64-branch 1409286144 skip (arm-pc f) true)))
    (ur-link s deps 1000000 (ur-leaf-end f))))
(defun ui-bounded ((s node) (deps node) (seed i64) (term node)
                   (ctx node) (env node) (expr node)) node
  (if (and (iv-arity term "logand" 2) (integer? (get term 2))
           (ui-madd? (at term 1)))
    (let* ((sum (at term 1)) (mul (at sum 1)) (mask (pos (at term 2)))
           (a (if (= (get mul 1) "state") (at mul 2) (at mul 1))) (b (at sum 2)))
      (if (and (>= mask 0) (<= mask 4611686018427387903) (= (logand mask (+ mask 1)) 0)
               (or (= (get mul 1) "state") (= (get mul 2) "state"))
               (integer? (tag a)))
        (let ((items (cond ((integer? (tag b)) (one "cycle" b))
                           ((and (<= mask 2147483647) (iv-arity expr "logand" 2)) (ui-period ctx env expr b))
                           (else (missing)))))
          (if (found items) (ui-affine s deps seed mask (pos a) items)
            (ui-transition s deps seed term 1000000)))
        (ui-transition s deps seed term 1000000)))
    (ui-transition s deps seed term 1000000)))
