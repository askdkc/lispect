; Numeric lowering for the direct ARM64 backend. Run only after the normal
; emitter has typechecked the complete step. Its original loop handles the
; tail and remains the fallback for unsupported operations or register pressure.
; An IR value holds payload, dependencies (index=1, carry=2, row=4), register,
; last consumer, operands and an intern number. Share only total expressions.
(defun ao-deps ((v node)) i64 (pos (at v 1)))
(defun ao-reg ((v node)) i64 (pos (at v 2)))
(defun ao-args ((v node)) node (at v 4))
(defun ao-arg ((v node) (i i64)) node (at (ao-args v) i))
(defun ao-value ((c node) (op str) (s str) (args node)) node
  (let* ((table (at c 0)) (key (cat4 op ":" s (fold (i 0 (size args)) (k "")
                        (cat3 k ":" (get (at args i) 5)))))
         (old (lookup table key)))
    (if (found old) (at old 0)
      (let* ((dep (fold (i 0 (size args)) (d (if (= op "index") 1 (if (= op "carry") 2 (if (= op "row") 4 0))))
                    (logior d (ao-deps (at args i)))))
             (v (two op (node s) (iv-num dep))))
        (put v "-1") (put v "-1") (push! v args) (put v (decimal (size table)))
        (push! table (one key v)) v))))
(defun ao-const ((c node) (n i64)) node (ao-value c "imm" (decimal n) (node "")))
(defun ao-is ((v node) (n i64)) bool (and (= (tag v) "imm") (= (get v 0) (decimal n))))
(defun ao-stop ((c node)) node (move c 0) (ao-const c 0))
(defun ao-bin ((c node) (op str) (l node) (r node)) node
  (cond ((and (= (tag l) "imm") (= (tag r) "imm") (/= (ao-op op) 0)
              (not (or (= op "shl") (= op "shr"))))
         (let ((a (integer (get l 0))) (b (integer (get r 0))))
           (ao-const c (cond ((= op "+") (+ a b)) ((= op "-") (- a b)) ((= op "*") (* a b))
                             ((or (= op "and") (= op "logand")) (logand a b))
                             ((or (= op "or") (= op "logior")) (logior a b))
                             (else (logxor a b))))))
        ((and (or (= op "+") (= op "logior") (= op "logxor")) (ao-is l 0)) r)
        ((and (or (= op "+") (= op "-") (= op "logior") (= op "logxor")) (ao-is r 0)) l)
        ((and (or (= op "*") (= op "and")) (ao-is l 1)) r)
        ((and (or (= op "*") (= op "and")) (ao-is r 1)) l)
        ((= op "<") (ao-bin c ">" r l))
        ((= op "<=") (ao-bin c ">=" r l))
        (else (ao-value c op "" (two "" l r)))))
(defun ao-select ((c node) (test node) (yes node) (no node)) node
  (cond ((ao-is test 1) yes) ((ao-is test 0) no) ((same-node? yes no) yes)
        ((and (or (= (tag test) ">") (= (tag test) ">="))
              (same-node? yes (ao-arg test 0)) (same-node? no (ao-arg test 1)))
         (ao-bin c "max" yes no))
        ((and (or (= (tag test) ">") (= (tag test) ">="))
              (same-node? no (ao-arg test 0)) (same-node? yes (ao-arg test 1)))
         (ao-bin c "min" yes no))
        (else (ao-value c "if" "" (add (two "" test yes) no)))))
; Recognize the total Euclidean recurrence by its entire typed body. Every
; nonzero divisor strictly reduces the remainder magnitude. No calls, guards
; or effects can be discarded by this pattern.
(defun ao-euclid? ((d node)) bool
  (and (= (size d) 5) (= (get d 3) "i64") (= (size (at d 2)) 2)
    (let* ((ps (at d 2)) (a (head (at ps 0))) (b (head (at ps 1))) (body (at d 4)))
      (and (= (get (at ps 0) 1) "i64") (= (get (at ps 1) 1) "i64")
           (iv-arity body "if" 3) (iv-arity (at body 1) "=" 2)
           (= (get (at body 1) 1) b) (= (get (at body 1) 2) "0") (= (get body 2) a)
           (iv-arity (at body 3) (get d 1) 2) (= (get (at body 3) 1) b)
           (let ((r (at (at body 3) 2)))
             (and (iv-arity r "rem" 2) (= (get r 1) a) (= (get r 2) b)))))))
; Actuals are evaluated in the caller's environment, exactly once. The
; callee sees only its formals. No guards, effects, partial operations or
; recursively expanding calls may survive speculation.
(defun ao-inline ((c node) (env node) (x node) (depth i64)) node
  (let* ((b (named-lookup (at (at (at c 1) 0) 7) (head x))))
    (if (or (>= depth 5) (/= (size b) 3)) (ao-stop c)
      (let* ((d (at b 2)) (ps (at d 2)) (bindings (node "")))
        (if (and (= (get c 2) "scalar") (= (size x) 3) (ao-euclid? d))
          (ao-bin c "euclid" (ao-expr c env (at x 1) depth) (ao-expr c env (at x 2) depth))
        (if (or (/= (size d) 5) (not (stack-leaf? d 0)) (/= (size x) (+ (size ps) 1)))
          (ao-stop c)
          (progn
            (fold (i 0 (size ps)) (k 0)
              (push! bindings (one (head (at ps i)) (ao-expr c env (at x (+ i 1)) depth))) 0)
            (ao-expr c bindings (at d 4) (+ depth 1)))))))))
(defun ao-expr ((c node) (env node) (x node) (depth i64)) node
  (let ((op (head x)) (s (tag x)))
    (when (> (pos c) 0) (move c (- (pos c) 1)))
    (cond ((= (pos c) 0) (ao-stop c))
          ((and (group? x) (found (lookup (at (at (at c 1) 0) 4) op))) (ao-stop c))
          ((integer? s) (ao-const c (integer s)))
          ((= s "true") (ao-const c 1))
          ((= s "false") (ao-const c 0))
          ((not (group? x))
           (let ((b (lookup env s))) (if (and (found b) (found (at b 0))) (at b 0) (ao-stop c))))
          ((and (or (= op "let") (= op "let*")) (= (size x) 3))
           (let ((local (copy env)) (pairs (at x 1)))
             (each pairs (lambda ((p node)) unit
               (push! local (one (head p)
                 (cond ((and (> (size c) 3) (same-node? x (at c 3)) (= (head p) "x"))
                        (ao-value c "index" "" (node "")))
                       ((and (> (size c) 3) (same-node? x (at c 3)) (= (head p) "y"))
                        (ao-value c "row" "" (node "")))
                       (else (ao-expr c (if (= op "let*") local env) (at p 1) depth)))))))
             (ao-expr c local (at x 2) depth)))
          ((= op "if")
           (ao-select c (ao-expr c env (at x 1) depth) (ao-expr c env (at x 2) depth)
                        (ao-expr c env (at x 3) depth)))
          ((or (= op "+") (= op "*") (= op "and") (= op "or"))
           (fold (i 1 (size x)) (a (ao-const c (if (or (= op "+") (= op "or")) 0 1)))
             (ao-bin c op a (ao-expr c env (at x i) depth))))
          ((and (= op "-") (= (size x) 2)) (ao-bin c "-" (ao-const c 0) (ao-expr c env (at x 1) depth)))
          ((or (= op "not") (and (= op "root20") (= (get c 2) "interval")))
           (ao-value c op "" (one "" (ao-expr c env (at x 1) depth))))
          ; A literal nonzero divisor is safe even in a speculative branch.
          ((and (= (get c 2) "scalar") (iv-arity x "rem" 2)
                (integer? (get x 2)) (/= (integer (get x 2)) 0))
           (ao-bin c "rem" (ao-expr c env (at x 1) depth) (ao-const c (integer (get x 2)))))
          ((and (scalar-op? op) (= (size x) 3))
           (ao-bin c op (ao-expr c env (at x 1) depth) (ao-expr c env (at x 2) depth)))
          (else (ao-inline c env x depth)))))
; Topological order with loop invariants first. A value needed by the
; loop on every trip must stay resident even after its last textual use.
(defun ao-visit ((v node) (fixed node) (loop node)) unit
  (when (= (get v 3) "-1")
    (move (at v 3) 0)
    (each (ao-args v) (lambda ((a node)) unit (ao-visit a fixed loop)))
    (push! (if (= (ao-deps v) 0) fixed loop) v)))
(defun ao-allocate ((v node) (pool node) (i i64)) bool
  (let ((slot (fold (j 0 (size pool)) (k -1)
                (if (and (< k 0) (< (pos (at pool j)) i)) j k))))
    (if (< slot 0) false
      (progn (move (at v 2) (+ 4 slot)) (set-at! pool slot (at v 3)) true))))
(defun ao-schedule-pass ((root node) (vector bool) (hoist bool)) node
  (let* ((fixed (node "")) (loop (node "")) (pool (node "")))
    (ao-visit root (if hoist fixed loop) loop)
    (let* ((n (size fixed)) (seq (copy fixed)) (count (+ n (size loop))))
      (each loop (lambda ((v node)) unit (when (= (ao-deps v) 4) (push! seq v))))
      (each loop (lambda ((v node)) unit (unless (= (ao-deps v) 4) (push! seq v))))
      (fold (i 0 count) (k 0)
        (each (ao-args (at seq i)) (lambda ((a node)) unit
          (move (at a 3) (if (or (and hoist (>= i n) (= (ao-deps a) 0))
                               (and (= (ao-deps a) 4) (/= (ao-deps (at seq i)) 4))) count i)))) 0)
      (move (at root 3) count)
      ; The generic slot loader reserves x12 to materialize large offsets.
      (fold (i 4 (if vector 27 16)) (k 0)
        (put pool (if (and (not vector) (= i 12)) (decimal count) "-1")) 0)
      (if (fold (i 0 count) (ok true)
            (let ((v (at seq i)))
              (cond ((= (tag v) "index") (move (at v 2) (if vector 28 0)) ok)
                    ((= (tag v) "row") (move (at v 2) 31) ok)
                    ((= (tag v) "carry") (move (at v 2) 2) ok)
                    (else (and ok (ao-allocate v pool i))))))
        (progn (move seq n) seq) (missing)))))
; A large set of invariant constants can exhaust the scalar register pool.
; Retry in dependency order, materializing values inside the loop. The
; scalar path has no row dependencies and needs no extra spills.
(defun ao-reset-schedule ((v node)) unit
  (when (/= (get v 3) "-1")
    (move (at v 3) -1) (move (at v 2) -1)
    (each (ao-args v) (lambda ((x node)) unit (ao-reset-schedule x)))))
(defun ao-schedule ((root node) (vector bool)) node
  (let ((scheduled (ao-schedule-pass root vector true)))
    (if (or vector (found scheduled)) scheduled
      (progn (ao-reset-schedule root) (ao-schedule-pass root false false)))))
(defun ao-rr ((f node) (base i64) (d i64) (a i64) (b i64)) unit
  (arm-word f (+ base d (shl a 5) (shl b 16))))
(defun ao-jump ((f node) (pc i64) (target i64) (op i64)) unit
  (let ((word (+ op (shl (logand (- target pc) 524287) 5))))
    (if (= pc (arm-pc f)) (arm-word f word) (arm-patch f pc word))))
(defun ao-op ((op str)) i64
  (cond ((= op "+") 2332033024) ((= op "-") 3405774848) ((= op "*") 2600500224)
        ((or (= op "logand") (= op "and")) 2315255808)
        ((or (= op "logior") (= op "or")) 2852126720)
        ((= op "logxor") 3388997632) ((= op "shl") 2596282368) ((= op "shr") 2596284416)
        (else 0)))
; Prefer MOVN when the upper halfwords are all ones. For a
; zero-extended negative i32, the W form clears the upper 32 bits.
(defun ao-literal ((o node) (reg i64) (n i64)) unit
  (cond
    ((and (< n 0) (>= n -65536))
     (arm-word o (+ 2457862144 (shl (- -1 n) 5) reg)))
    ((and (>= n 4294901760) (<= n 4294967295))
     (arm-word o (+ 310378496 (shl (- 4294967295 n) 5) reg)))
    ((and (>= n 0) (< n 65536)) (arm-imm o reg n))
    (else
     ; Select the cheaper default halfword, then patch only the
     ; remaining exceptions. MOVZ/MOVN may start at any halfword.
     (let* ((cost (fold (i 0 4) (k 0)
                    (let ((v (logand (shr n (* i 16)) 65535)))
                      (+ k (cond ((= v 65535) 1) ((= v 0) -1) (else 0))))))
            (default (if (> cost 0) 65535 0)) (started (node "")))
       (fold (i 0 4) (k 0)
         (let ((v (logand (shr n (* i 16)) 65535)))
           (unless (= v default)
             (let ((first (not (found started))))
               (arm-word o (+ (cond ((not first) 4068474880) ((> cost 0) 2457862144) (else 3531603968))
                              (shl i 21) (shl (if first (logxor v default) v) 5) reg))
               (set-tag! started "yes")))) 0)
       (require (found started) "ARM64: missing constant seed")))))
; Ordinary Lispect expressions and imported SSA share scalar selection.
; Reject shadowed operators, borrowed views, calls and all effects. Keep
; normal typed lowering for diagnostics, ownership and the reference IR.
(defun ao-pure-tree ((f node) (x node) (depth i64)) bool
  (if (group? x)
    (let ((op (head x)) (m (at f 0)))
      (and (< depth 16) (= (size x) 3) (not (found (lookup (at m 4) op)))
           (or (= op "+") (= op "*")
               (and (or (= op "-") (= op "logand") (= op "logior") (= op "logxor"))
                    (= (size (named-lookup (at m 7) op)) 2)))
           (ao-pure-tree f (at x 1) (+ depth 1)) (ao-pure-tree f (at x 2) (+ depth 1))))
    (or (integer? (tag x))
        (let ((b (lookup (scope f) (tag x))))
          (and (= (size b) 1) (= (get (at b 0) 0) "i64"))))))
(defun ao-native-tree ((c node) (f node) (x node)) node
  (cond ((group? x) (ao-bin c (head x) (ao-native-tree c f (at x 1)) (ao-native-tree c f (at x 2))))
        ((integer? (tag x)) (ao-const c (integer (tag x))))
        (else (ao-value c "slot" (get (lookup (scope f) (tag x)) 0) (node "")))))
(defun ao-checked-expression ((f node) (x node) (tail node)) node
  (let* ((code (at f 3)) (fixups (size (at f 4))) (plain (node "ao:checking")))
    (set-at! f 3 (share plain))
    (let* ((dst (expr-standard f x tail))
           (root (ao-selected (ao-native-tree (one "0" (node "")) f x) 64))
           (seq (ao-schedule root false)))
      (require (and (= (get dst 0) "i64") (= (size (at f 4)) fixups)) "ARM64: impure numeric expression")
      (set-at! f 3 (share code))
      (if (found seq)
        (progn (each seq (lambda ((v node)) unit (ao-scalar f v)))
               (arm-mem f false (ao-reg root) (tag dst)))
        (each plain (lambda ((word node)) unit (push! code word))))
      dst)))
; Scalar selection runs after the affine and vector decisions. Rebuild
; the DAG before allocation so a fused operand stays live until MADD.
(defun ao-selected ((root node) (bits i64)) node
  (let ((c (one "0" (node ""))) (mapped (node "")))
    (ao-select-tree c mapped root bits)))
; Logical-immediate helpers must live in the optimizer itself, since the
; standalone compiler does not load the typed emacs backend.
(defun ao-mask-width ((n i64)) i64
  (if (= n 64) -1 (- (shl 1 n) 1)))
(defun ao-mask-run ((mask i64) (start i64) (length i64)) i64
  (cond
    ((= mask 0) (if (or (= length 0) (= length 64)) -1
                  (+ (shl (logand (- 0 start) 63) 16) (shl (- length 1) 10))))
    ((= (logand mask 1) 1) (ao-mask-run (shr mask 1) start (+ length 1)))
    ((= length 0) (ao-mask-run (shr mask 1) (+ start 1) 0))
    (else -1)))
; A contiguous, non-full logical mask can be encoded without materializing a register.
(defun ao-select-mask ((c node) (op str) (a node) (b node) (bits i64)) node
  (if (and (= (tag a) "imm") (/= (tag b) "imm")) (ao-select-mask c op b a bits)
    (if (and (= (tag b) "imm")
             (let ((n (integer (get b 0)))) (and (> n 0) (= (logand n (ao-mask-width bits)) n) (not (= n (ao-mask-width bits))))))
      (let ((encoded (ao-mask-run (integer (get b 0)) 0 0)))
        (if (>= encoded 0)
          (ao-value c (cond ((= op "logand") "mask-and") ((= op "logior") "mask-or") (else "mask-xor"))
                    (decimal (if (= bits 32) (logand encoded 2097151) encoded)) (one "" a))
          (ao-value c op "" (two "" a b))))
      (ao-value c op "" (two "" a b)))))
(defun ao-select-tree ((c node) (mapped node) (v node) (bits i64)) node
  (let* ((key (get v 5)) (hit (lookup mapped key)) (op (tag v)))
    (if (found hit) (at hit 0)
      (let* ((args (fold (i 0 (size (ao-args v))) (a (node ""))
                     (add a (ao-select-tree c mapped (ao-arg v i) bits))))
             (out (if (and (= (size args) 2) (or (= op "+") (= op "-") (= op "*")))
                    (ao-select-arith c op (at args 0) (at args 1) bits)
                    (if (and (= (size args) 2) (or (= op "logand") (= op "logior") (= op "logxor")))
                      (ao-select-mask c op (at args 0) (at args 1) bits)
                      (ao-value c op (get v 0) args)))))
        (push! mapped (one key out)) out))))
; n=2^k+1: modular multiply equals one shifted ADD at the same width.
(defun ao-scale-plus-shift ((n i64) (bits i64)) i64
  (if (and (> n 2) (= (logand (- n 1) (- n 2)) 0))
    (fold (i 1 bits) (found-shift -1) (if (= (shl 1 i) (- n 1)) i found-shift))
    -1))
(defun ao-select-arith ((c node) (op str) (a node) (b node) (bits i64)) node
  (cond
    ((and (= op "+") (= (tag a) "*"))
     (ao-value c "madd" "" (add (copy (ao-args a)) b)))
    ((and (or (= op "+") (= op "-")) (= (tag b) "*"))
     (ao-value c (if (= op "+") "madd" "msub") "" (add (copy (ao-args b)) a)))
    ((and (/= op "-") (= (tag a) "imm") (/= (tag b) "imm"))
     (ao-select-arith c op b a bits))
    ((and (/= op "*") (= (tag b) "imm")
          (> (integer (get b 0)) -4096) (< (integer (get b 0)) 4096))
     (let ((n (integer (get b 0))))
       (ao-value c "delta" (decimal (if (= op "+") n (- 0 n))) (one "" a))))
    ((and (= op "*") (= (tag b) "imm")
          (let ((n (integer (get b 0)))) (and (> n 1) (= (logand n (- n 1)) 0))))
     (let ((shift (fold (i 1 bits) (k 0) (if (= (shl 1 i) (integer (get b 0))) i k))))
       (if (> shift 0) (ao-value c "scale" (decimal shift) (one "" a))
         (ao-value c op "" (two "" a b)))))
    ((and (= op "*") (= (tag b) "imm")
          (>= (ao-scale-plus-shift (integer (get b 0)) bits) 1))
     (ao-value c "scale-plus" (decimal (ao-scale-plus-shift (integer (get b 0)) bits)) (one "" a)))
    (else (ao-value c op "" (two "" a b)))))
(defun ao-scalar ((f node) (v node)) unit (ao-scalar-width f v 64))
(defun ao-scalar-width ((f node) (v node) (bits i64)) unit
  ; x0..x2 retain index, bound and accumulator. x4..x15 hold IR values.
  (let* ((op (tag v)) (d (ao-reg v)) (args (ao-args v)))
    (cond ((= op "imm") (ao-literal f d (integer (get v 0))))
          ((or (= op "madd") (= op "msub"))
           (ao-rr f (+ (if (= bits 64) 2600468480 452984832)
                        (if (= op "msub") 32768 0) (shl (ao-reg (at args 2)) 10))
                  d (ao-reg (at args 0)) (ao-reg (at args 1))))
          ((= op "delta")
           (let ((n (integer (get v 0))))
             (arm-word f (+ (if (= bits 64) 2147483648 0)
                            (if (< n 0) 1358954496 285212672)
                            (shl (if (< n 0) (- 0 n) n) 10) (shl (ao-reg (at args 0)) 5) d))))
          ((= op "scale")
           (let ((n (integer (get v 0))))
             (arm-word f (+ (if (= bits 64) 3544186880 1392508928)
                            (shl (- bits n) 16) (shl (- (- bits n) 1) 10)
                            (shl (ao-reg (at args 0)) 5) d))))
          ((= op "scale-plus")
           (let ((k (integer (get v 0))) (r (ao-reg (at args 0))))
             (require (and (>= k 1) (< k bits)) "ARM64: invalid shifted add")
             (arm-word f (+ (if (= bits 64) 2332033024 184549376)
                            (shl r 16) (shl k 10) (shl r 5) d))))
          ((or (= op "mask-and") (= op "mask-or") (= op "mask-xor"))
           (arm-word f (+ (if (= bits 64) 2453667840 301989888)
                          (cond ((= op "mask-and") 0) ((= op "mask-or") 536870912) (else 1073741824))
                          (integer (get v 0)) (shl (ao-reg (at args 0)) 5) d)))
          ((= op "slot") (arm-mem f true d (get v 0)))
          ((or (= op "index") (= op "carry")) (progn0))
          ((= op "not") (ao-rr f 3527409664 d (ao-reg (at args 0)) 0))
          (else
            (let* ((a (ao-reg (at args 0))) (b (ao-reg (at args 1))) (ins (ao-op op)))
              (cond ((/= ins 0)
                     (require (or (= bits 64) (= bits 32)) "ARM64: unsupported arithmetic width")
                     (ao-rr f (if (= bits 32) (logand ins 2147483647) ins) d a b))
                    ((= op "rem")
                     (ao-rr f 2596277248 16 a b) ; sdiv x16, a, b
                     (ao-rr f (+ 2600501248 (shl a 10)) d 16 b)) ; msub d, x16, b, a
                    ((= op "euclid")
                     ; x16 and x17 are outside the scalar allocation pool.
                     (ao-rr f 2852126720 16 31 a)
                     (ao-rr f 2852126720 17 31 b)
                     (let ((start (arm-pc f)))
                       (arm-word f 3019899089) ; cbz x17, .+24
                       (ao-rr f 2596277248 d 16 17)
                       (ao-rr f (+ 2600501248 (shl 16 10)) d d 17)
                       (ao-rr f 2852126720 16 31 17)
                       (ao-rr f 2852126720 17 31 d)
                       (arm-back f start))
                     (ao-rr f 2852126720 d 31 16))
                    ((= op "if")
                     (ao-rr f 3942645791 0 a 31)
                     (ao-rr f 2592083968 d b (ao-reg (at args 2))))
                    (else
                     (ao-rr f 3942645791 0 a b)
                     (if (or (= op "min") (= op "max"))
                       (ao-rr f (+ 2592079872 (shl (if (= op "min") 11 12) 12)) d a b)
                       (let ((cc (cond ((= op "=") 1) ((= op "/=") 0) ((= op ">") 13) (else 11))))
                         (arm-word f (+ 2594113504 (shl cc 12) d)))))))))))

; The low 32 bits of +,-,* and bitwise operations commute with reduction
; modulo 2^32. Width 1 means just those bits are known, 2 means the full
; signed i64 result is in [0,2^32). Right shifts require the latter.
(defun ao-width ((v node)) i64
  (if (> (size v) 6) (pos (at v 6))
    (let* ((op (tag v)) (a (ao-args v))
           (width (cond
             ((= op "imm") (let ((n (integer (get v 0)))) (if (and (>= n 0) (<= n 4294967295)) 2 1)))
             ((or (= op "index") (= op "slot")) 1)
             ((/= (size a) 2) 0)
             (else (let ((l (ao-width (at a 0))) (r (ao-width (at a 1))))
               (cond ((or (= l 0) (= r 0)) 0)
                     ((= op "logand") (if (or (= l 2) (= r 2)) 2 1))
                     ((or (= op "logxor") (= op "logior")) (if (and (= l 2) (= r 2)) 2 1))
                     ((iv-math? op) 1)
                     ((and (= op "shr") (= l 2) (= (tag (at a 1)) "imm")
                           (> (pos (at (at a 1) 0)) 0) (< (pos (at (at a 1) 0)) 32)) 2)
                     (else 0)))))))
      (push! v (iv-num width)) width)))
(defun ao-vector-op ((s str)) i64
  (cond ((= s "+") 1319142400) ((= s "-") 1856013312) ((= s "*") 1319148544)
        ((or (= s "logand") (= s "and")) 1310727168)
        ((or (= s "logior") (= s "or")) 1319115776)
        ((= s "logxor") 1847598080) ((= s "shl") 1319126016)
        ((= s "max") 1319134208) ((= s "min") 1319136256)
        ((= s ">") 1319121920) ((= s ">=") 1319123968) ((= s "=") 1856015360)
        (else 0)))
(defun ao-vector ((f node) (v node) (interval bool)) unit
  ; Vector comparisons produce all-ones masks. The interval plan has
  ; already established that the signed 32-bit operations are exact.
  (let* ((op (tag v)) (d (ao-reg v)) (args (ao-args v))
         (a (if (> (size args) 0) (ao-reg (at args 0)) 0))
         (b (if (> (size args) 1) (ao-reg (at args 1)) 0)))
    (cond ((or (= op "index") (= op "row")) (progn0))
          ((= op "imm")
           (let ((n (integer (get v 0))))
             (if (= n 0) (arm-word f (+ 1325401088 d))
               (progn (arm-imm f 4 (logand n 4294967295)) (ao-rr f 1308888064 d 4 0)))))
          ((= op "slot") (arm-mem f true 4 (get v 0)) (ao-rr f 1308888064 d 4 0))
          ((= op "root20")
           ; The interval proof bounds the nonnegative radicand below 2^20.
           (ao-rr f 1310840832 d a 0) (ao-rr f 1856108544 d d 0) (ao-rr f 1319221248 d d 0))
          ((= op "if")
           (if (ao-is (at args 2) 0)
             (ao-rr f 1310727168 d a b)
             (progn (ao-rr f 1319115776 d a a) (ao-rr f 1851792384 d b (ao-reg (at args 2))))))
          ((= op "shr")
           (if interval
             (progn (ao-rr f 1856026624 d b 0) (ao-rr f 1319126016 d a d))
             (ao-rr f 1864369152 d a (- 32 (pos (at (at args 1) 0))))))
          ((= op "not") (ao-rr f 1847613440 d a 0))
          ((= op "/=") (ao-rr f 1856015360 d a b) (ao-rr f 1847613440 d d 0))
          (else (let ((ins (ao-vector-op op)))
                  (require (/= ins 0) (cat "unsupported NEON instruction " op))
                  (ao-rr f ins d a b))))))
; Generate [lo,lo+1,lo+2,lo+3] in v28. v29 holds its stride, v30 the
; accumulator. Preserve the ABI's nonvolatile low halves of v8..v15.
(defun ao-vectors-begin ((f node)) unit
  (arm-word f 1841244136) (arm-word f 1841246186) (arm-word f 1841248236) (arm-word f 1841250286)
  (arm-imm f 4 4294967296) (ao-rr f 1309150208 28 4 0)
  (arm-imm f 4 12884901890) (ao-rr f 1310202880 28 4 0)
  (ao-rr f 1308888064 29 0 0) (ao-rr f 1319142400 28 28 29)
  (arm-word f (+ 1325401216 29)) (arm-word f (+ 1325401088 30)))
(defun ao-vectors-end ((f node) (interval bool)) unit
  (ao-rr f (if interval 1320269824 1592899584) 30 30 0)
  (ao-rr f (if interval 505806848 2657484800) 4 30 0)
  (ao-rr f 2332033024 2 2 4)
  (arm-word f 1824604142) (arm-word f 1824602092) (arm-word f 1824600042) (arm-word f 1824597992))
; If all dynamic values depend on the index through one affine chain,
; calculate its initial lanes and delta once. Multiplication and masking
; here are in Z/(2^32). Only skip a mask that preserves every low bit.
(defun ao-affine ((f node) (seq node) (begin i64)) i64
  (let ((cursor (iv-num begin)))
    (while (and (< (+ (pos cursor) 1) (size seq)) (>= (pos cursor) 0))
      (let* ((pc (pos cursor)) (prev (at seq pc)) (v (at seq (+ pc 1))) (op (tag v))
             (a (ao-arg v 0)) (b (ao-arg v 1)) (left (same-node? a prev))
             (k (if left b a)))
        (if (and (= (pos (at prev 3)) (+ pc 1)) (= (ao-deps k) 0)
                 (or (iv-math? op) (and (= op "logand") (ao-is k 4294967295))))
          (progn
            (when (= op "*") (ao-rr f 1319148544 29 29 (ao-reg k)))
            (when (and (= op "-") (not left)) (ao-rr f 1856026624 29 29 0))
            (move (at v 2) 28)
            (unless (= op "logand") (ao-vector f v false))
            (move cursor (+ pc 1)))
          (move cursor (- 0 (+ pc 1))))))
    (if (< (pos cursor) 0) (- -1 (pos cursor)) (pos cursor))))
; Four independent progression and reduction chains avoid serializing all
; additions behind one accumulator. v0..v3 are caller-saved. The original
; scalar loop sees the remaining 0..15 iterations and the reduced seed.
(defun ao-unrolled ((f node) (seq node) (root node)) unit
  (let* ((first (pos seq)) (varies (< first (size seq)))
         (pivot (if varies (ao-affine f seq first) (- first 1)))
         (lanes (read-all "28 30 31 27")))
    (fold (i 0 4) (k 0)
      (arm-word f (+ 1325401088 i))
      (when (> i 0) (ao-rr f 1319142400 (pos (at lanes i)) (pos (at lanes (- i 1))) 29)) 0)
    (ao-rr f 1319142400 29 29 29) (ao-rr f 1319142400 29 29 29)
    (let ((start (arm-pc f)))
      (fold (i 0 4) (k 0)
        (let ((lane (pos (at lanes i))))
          (when varies (move (at (at seq pivot) 2) lane))
          (fold (j (+ pivot 1) (size seq)) (unused 0) (ao-vector f (at seq j) false) 0)
          (ao-rr f 1856006144 i (ao-reg root) 0)
          (ao-rr f 1319142400 lane lane 29) 0))
      (arm-word f 4043310179)
      (ao-jump f (arm-pc f) start 1409286145))
    (ao-rr f 1323336704 0 0 1) (ao-rr f 1323336704 2 2 3)
    (ao-rr f 1323336704 30 0 2)))
(defun ao-vector-loop ((f node) (seq node) (root node) (interval bool)) unit
  ; x3 = unsigned distance after the signed empty-range check. Advance
  ; the scalar index by the vectorized prefix only, including on wrap.
  (arm-word f 3405774883)
  (arm-word f (if interval 3544382563 3544513635)) ; lsr by 2 or 4
  (let ((empty (arm-hole f)))
    (ao-vectors-begin f)
    (ao-rr f (+ 2332033024 (if interval 2048 4096)) 0 0 3)
    (fold (i 0 (pos seq)) (k 0) (ao-vector f (at seq i) interval) 0)
    (if interval
      (let ((start (arm-pc f)))
        (fold (i (pos seq) (size seq)) (k 0) (ao-vector f (at seq i) true) 0)
        (ao-rr f 1319142400 30 30 (ao-reg root))
        (ao-rr f 1319142400 28 28 29)
        (arm-word f 4043310179)
        (ao-jump f (arm-pc f) start 1409286145))
      (ao-unrolled f seq root))
    (ao-vectors-end f interval)
    (ao-jump f empty (arm-pc f) 3019898883)))
(defun ao-scalar-loop ((f node) (seq node) (root node)) unit
  (fold (i 0 (pos seq)) (k 0) (ao-scalar f (at seq i)) 0)
  (let ((start (arm-pc f)))
    (fold (i (pos seq) (size seq)) (k 0) (ao-scalar f (at seq i)) 0)
    (ao-rr f 2432696320 2 (ao-reg root) 0)
    (arm-word f 2432697344) (arm-word f 3942711327)
    (ao-jump f (arm-pc f) start 1409286155)))
; A series step must be carry + a*i + b in the ring of i64 residues.
; Check the scheduled DAG once. The carry must enter exactly once with
; positive sign. Only an invariant may scale an index-dependent value.
(defun ao-series? ((seq node) (root node)) bool
  (and (/= (logand (ao-deps root) 2) 0)
    (fold (i 0 (size seq)) (ok true)
      (let* ((v (at seq i)) (op (tag v)))
        (and ok
          (cond ((or (= (ao-deps v) 0) (= op "index") (= op "carry")) true)
                ((or (= op "+") (= op "-"))
                 (or (= (logand (ao-deps (ao-arg v 1)) 2) 0)
                     (and (= op "+") (= (logand (ao-deps (ao-arg v 0)) 2) 0))))
                ((= op "*")
                 (and (= (ao-deps v) 1)
                      (or (= (ao-deps (ao-arg v 0)) 0) (= (ao-deps (ao-arg v 1)) 0))))
                (else false)))))))
; Dependent registers contain sums over the range. Lift an invariant to
; n copies only at additive edges. In a product it stays a scalar factor.
(defun ao-series-arg ((f node) (v node)) i64
  (if (= (ao-deps v) 0)
    (progn (ao-rr f (ao-op "*") 16 (ao-reg v) 3) 16)
    (ao-reg v)))
(defun ao-series ((f node) (seq node) (root node)) unit
  ; The signed nonempty guard has already run. n=hi-lo is unsigned and
  ; can reach 2^64-1. Halve the even factor BEFORE multiplying, so the
  ; triangular number loses no high bit when the product wraps.
  (ao-rr f (ao-op "-") 3 1 0) ; n
  (arm-word f 3544317028) ; lsr x4,x3,#1
  (arm-word f 2453667941) ; and x5,x3,#1
  (arm-word f 3506439270) ; sub x6,x3,#1
  (ao-rr f (ao-op "+") 6 6 5)
  (ao-rr f (ao-op "*") 0 0 3)
  (arm-word f 2600861824) ; madd x0,x4,x6,x0 = sum of indices
  (each seq (lambda ((v node)) unit
    (if (and (/= (ao-deps v) 0) (or (= (tag v) "+") (= (tag v) "-")))
      (ao-rr f (ao-op (tag v)) (ao-reg v)
             (ao-series-arg f (ao-arg v 0)) (ao-series-arg f (ao-arg v 1)))
      (ao-scalar f v))))
  (arm-add f 2 (ao-reg root) 0)
  (arm-add f 0 1 0))
(defun ao-enabled ((f node)) bool
  (and (arm? f) (> (size (at (at f 0) 6)) 2)))
(defun ao-sum ((v node)) node
  (if (/= (tag v) "+") (missing)
    (let ((a (ao-arg v 0)) (b (ao-arg v 1)))
      (cond ((and (= (tag a) "carry") (= (logand (ao-deps b) 2) 0)) b)
            ((and (= (tag b) "carry") (= (logand (ao-deps a) 2) 0)) a)
            (else (missing))))))
; A proved rank-three projection visits side^2 columns. Factor the grid
; into rows so y-only expressions (including squares) run once per row.
; For side=2 the checked scalar path handles the entire grid.
(defun ao-rows ((f node) (seq node) (root node) (bits str)) unit
  (arm-mem f true 6 bits)
  (arm-imm f 5 1) (arm-word f 2596675749) ; x5 = 1 << bits
  (arm-word f 3544382627) ; x3 = side / 4
  (let ((empty (arm-hole f)))
    (ao-vectors-begin f)
    (ao-rr f 1319115776 0 28 28) ; restart x from [0,1,2,3] on every row
    (arm-imm f 6 0)
    (fold (i 0 (pos seq)) (k 0) (ao-vector f (at seq i) true) 0)
    (let ((row (arm-pc f)))
      (arm-word f 3544382627)
      (ao-rr f 1319115776 28 0 0)
      (ao-rr f 1308888064 31 6 0)
      (fold (i (pos seq) (size seq)) (k 0)
        (when (= (ao-deps (at seq i)) 4) (ao-vector f (at seq i) true)) 0)
      ; A whole vector may be outside the solid. Skip expensive roots
      ; only when all four conditions of the final zero-select are false.
      (let* ((start (arm-pc f)) (skip (node "-1"))
             (mask (if (and (= (tag root) "if") (ao-is (ao-arg root 2) 0))
                     (ao-arg root 0) (missing))))
        (fold (i (pos seq) (size seq)) (k 0)
          (let ((v (at seq i)))
            (when (/= (ao-deps v) 4)
              (ao-vector f v true)
              (when (same-node? v mask)
                (ao-rr f 1857071104 1 (ao-reg v) 0) ; umaxv s1,vMask.4s
                (ao-rr f 505806848 4 1 0) ; fmov w4,s1
                (move skip (arm-hole f)))) 0))
        (ao-rr f 1319142400 30 30 (ao-reg root))
        (when (>= (pos skip) 0) (ao-jump f (pos skip) (arm-pc f) 872415236))
        (ao-rr f 1319142400 28 28 29)
        (arm-word f 4043310179)
        (ao-jump f (arm-pc f) start 1409286145))
      (arm-word f 2432697542) (arm-word f 3942973663)
      (ao-jump f (arm-pc f) row 1409286155))
    (ao-vectors-end f true)
    (arm-add f 0 1 0)
    (ao-jump f empty (arm-pc f) 3019898883)))
(defun ao-prefix ((f node) (begin i64) (idx node) (hi node) (acc node)
                  (root node) (interval bool) (vector bool) (bits str)) unit
  (let ((seq (ao-schedule root vector)))
    ; The preheader changes only the two scalar slots. Branches within the
    ; old loop stay relative, but deferred BL/ADR fixup sites need rebasing.
    (when (found seq)
      (let* ((code (at f 3)) (prefix (node (tag code))))
        (fold (i 0 begin) (k 0) (push! prefix (at code i)) 0)
        (set-at! f 3 (share prefix))
        (arm-mem f true 0 (tag idx)) (arm-mem f true 1 (tag hi)) (arm-mem f true 2 (tag acc))
        (arm-word f 3942711327)
        (let ((skip (arm-hole f)))
          (cond ((/= bits "") (ao-rows f seq root bits))
                (vector (ao-vector-loop f seq root interval))
                ((ao-series? seq root) (ao-series f seq root))
                (else
                 (let* ((selected (ao-selected root 64)) (plan (ao-schedule selected false)))
                   (if (found plan) (ao-scalar-loop f plan selected) (ao-scalar-loop f seq root)))))
          (arm-mem f false 0 (tag idx)) (arm-mem f false 2 (tag acc))
          (ao-jump f skip (arm-pc f) 1409286154))
        (let ((delta (- (arm-pc f) begin)))
          (each (at f 4) (lambda ((fix node)) unit
            (when (>= (pos fix) begin) (move fix (+ delta (pos fix))))))
          (fold (i begin (size code)) (k 0) (push! prefix (at code i)) 0)
          (progn0))))))
; A complete byte traversal has only 256 possible inputs to a pure
; character-wise step. Specialize each of them before emitting anything.
; The abstract values "acc" and "copy" stand for the previous prefix
; and the current byte. Neither can be observed as an ordinary string.
; Context: source name, index name, accumulator name, byte, local bindings.
(defun ao-byte-test ((op str) (a i64) (b i64)) bool
  (cond ((= op "=") (= a b)) ((= op "/=") (/= a b))
        ((= op "<") (< a b)) ((= op "<=") (<= a b))
        ((= op ">") (> a b)) (else (>= a b))))
(defun ao-byte-binary ((op str) (a node) (b node)) node
  (cond
    ((= op "cat")
     (cond ((and (= (tag a) "acc") (or (= (tag b) "copy") (= (tag b) "str")))
            (one "append" b))
           ((and (= (tag a) "str") (= (tag b) "str")
                 (<= (+ (bytes (get a 0)) (bytes (get b 0))) 255))
            (one "str" (node (cat (get a 0) (get b 0)))))
           (else (missing))))
    ((and (= (tag a) "int") (= (tag b) "int"))
     (let ((l (pos (at a 0))) (r (pos (at b 0))))
       (cond ((or (= op "=") (= op "/=") (iv-compare? op))
              (node (if (ao-byte-test op l r) "true" "false")))
             ((= op "+") (one "int" (iv-num (+ l r))))
             ((= op "-") (one "int" (iv-num (- l r))))
             ((= op "shr") (one "int" (iv-num (shr l r))))
             ((= op "logand") (one "int" (iv-num (logand l r))))
             (else (missing)))))
    (else (missing))))
(defun ao-byte-slice ((c node) (x node)) node
  (cond ((and (= (get x 1) (get c 0)) (= (get x 2) (get c 1))
              (iv-arity (at x 3) "+" 2) (= (get (at x 3) 1) (get c 1))
              (= (get (at x 3) 2) "1")) (node "copy"))
        (else
         (let ((s (ao-byte-eval c (at x 1))) (i (ao-byte-eval c (at x 2))) (j (ao-byte-eval c (at x 3))))
           (if (and (= (tag s) "str") (= (tag i) "int") (= (tag j) "int"))
             (let ((lo (pos (at i 0))) (hi (pos (at j 0))))
               (if (and (>= lo 0) (>= hi lo) (<= hi (bytes (get s 0))) (<= (- hi lo) 255))
                 (one "str" (node (slice (get s 0) lo hi))) (missing)))
             (missing))))))
(defun ao-byte-eval ((c node) (x node)) node
  (let ((op (head x)) (s (tag x)))
    (cond
      ((= s "\"") (one "str" (at x 0)))
      ((integer? s) (one "int" x))
      ((= s (get c 2)) (node "acc"))
      ((not (group? x))
       (let ((b (lookup (at c 4) s))) (if (found b) (at b 0) (missing))))
      ((and (iv-arity x "byte-at" 2) (= (get x 1) (get c 0)) (= (get x 2) (get c 1)))
       (one "int" (at c 3)))
      ((iv-arity x "slice" 3) (ao-byte-slice c x))
      ((and (or (= op "let") (= op "let*")) (= (size x) 3)
            (group? (at x 1)) (= (size (at x 1)) 1))
       (let* ((pair (at (at x 1) 0)) (key (head pair)))
         (if (and (= (size pair) 2) (/= key (get c 0)) (/= key (get c 1)) (/= key (get c 2)))
           (let ((v (ao-byte-eval c (at pair 1))) (inner (copy c)))
             (if (found v)
               (progn (set-at! inner 4 (add (copy (at c 4)) (one key v)))
                      (ao-byte-eval inner (at x 2)))
               (missing)))
           (missing))))
      ((iv-arity x "if" 3)
       (let ((test (tag (ao-byte-eval c (at x 1)))))
         (cond ((= test "true") (ao-byte-eval c (at x 2)))
               ((= test "false") (ao-byte-eval c (at x 3)))
               (else (missing)))))
      ((= op "cond")
       (let ((choice (node "pending")))
         (fold (i 1 (size x)) (k 0)
           (when (= (tag choice) "pending")
             (let ((row (at x i)))
               (if (/= (size row) 2) (set-tag! choice "invalid")
                 (let ((test (if (and (= i (- (size x) 1)) (= (head row) "else")) "true"
                               (tag (ao-byte-eval c (at row 0))))))
                   (cond ((= test "true") (push! choice (at row 1)) (set-tag! choice "chosen"))
                         ((/= test "false") (set-tag! choice "invalid"))
                         (else (progn0))))))) 0)
         (if (= (tag choice) "chosen") (ao-byte-eval c (at choice 0)) (missing))))
      ((or (= op "and") (= op "or"))
       (let ((continue (if (= op "and") "true" "false")))
         (fold (i 1 (size x)) (v (node continue))
           (if (= (tag v) continue) (ao-byte-eval c (at x i)) v))))
      ((iv-arity x "not" 1)
       (let ((test (tag (ao-byte-eval c (at x 1)))))
         (cond ((= test "true") (node "false")) ((= test "false") (node "true")) (else (missing)))))
      ((= (size x) 3) (ao-byte-binary op (ao-byte-eval c (at x 1)) (ao-byte-eval c (at x 2))))
      (else (missing)))))
(defun ao-byte-rules ((body node) (src str) (idx str) (acc str)) node
  (let ((rules (node "rules")) (c (two "" (node src) (node idx))))
    (put c acc) (put c "0") (push! c (node ""))
    (if (and (iv-fits body (node "512"))
          (fold (i 0 256) (ok true)
            (and ok
              (progn (move (at c 3) i)
                (let ((v (ao-byte-eval c body)))
                  (cond ((= (tag v) "acc") (push! rules (one (decimal i) (node ""))) true)
                        ((/= (tag v) "append") false)
                        ((= (get v 0) "copy") true)
                        ((<= (bytes (get (at v 0) 0)) 255)
                         (push! rules (one (decimal i) (at (at v 0) 0))) true)
                        (else false)))))))
      rules (missing))))
; Pass a read-only table in the code section. Entry zero means identity,
; otherwise the upper 24 bits are the byte offset and the low byte is
; the replacement length. The table and data occupy at most 66560 bytes.
(defun ao-byte-table ((f node) (rules node) (src node) (acc node)) unit
  (let ((data (node "")) (offset (node "1024")))
    (arm-addr f 0 (tag acc)) (arm-addr f 1 (tag src))
    (arm-word f 268435522) ; adr x2, .+8
    (let ((skip (arm-hole f)))
      (fold (j 0 256) (k 0)
        (let ((row (lookup rules (decimal j))))
          (if (found row)
            (let ((n (bytes (get row 0))))
              (arm-word f (+ (shl (pos offset) 8) n))
              (move offset (+ (pos offset) n)) (push! data (at row 0)))
            (arm-word f 0)) 0))
      (let ((s (join data "")))
        (fold (j 0 (/ (+ (bytes s) 3) 4)) (k 0)
          (arm-word f (fold (b 0 4) (w 0)
            (let ((v (peek s (+ (* j 4) b)))) (if (< v 0) w (+ w (shl v (* 8 b))))))) 0))
      (arm-here f skip))
    (arm-service f (- (size (at (at (at f 0) 6) 0)) 1))))
(defun ao-byte-fold ((f node) (x node) (start i64) (i node) (hi node) (acc node)) unit
  (let ((range (at x 1)) (seed (at x 2)))
    (when (and (= (size x) (+ 1 start)) (= (size (at (at f 0) 4)) 0)
               (= (get range 1) "0") (iv-arity (at range 2) "bytes" 1)
               (= (get seed 1) "\"") (= (get (at seed 1) 0) ""))
      (let* ((src (get (at range 2) 1)) (binding (lookup (scope f) src)))
        (when (and (found binding) (= (get (at binding 0) 0) "str")
                   (/= src (head range)) (/= src (head seed)))
          (let ((rules (ao-byte-rules (at x start) src (head range) (head seed))))
            (when (found rules)
              (ao-byte-table f rules (at binding 0) acc)
              (arm-copy f i hi))))))))
(defun ao-fold ((f node) (step node) (idx node) (hi node) (acc node) (begin i64)) unit
  (let* ((mode (at (at (at f 0) 6) 2))
         (interval (and (> (size mode) 0) (same-node? step (at mode 0))))
         (c (add (two "240" (node "") f) (node (if interval "interval" "scalar"))))
         (rows (and interval (= (get mode 1) "3")))
         (env (node "")))
    (when rows (push! c (share step)))
    (each (scope f) (lambda ((b node)) unit
      (let ((v (at b 0)))
        (push! env (one (tag b)
          (cond ((same-node? v idx) (ao-value c "index" "" (node "")))
                ((same-node? v acc) (ao-value c "carry" "" (node "")))
                ((numeric-type? (get v 0)) (ao-value c "slot" (tag v) (node "")))
                (else (missing))))))))
    (let* ((v (ao-expr c env step 0)) (term (ao-sum v)))
      (when (and (> (pos c) 0) (found v))
        (if (and (found term) (or interval (and (/= (ao-deps term) 0) (= (ao-width term) 2))))
          (ao-prefix f begin idx hi acc term interval true (if rows (get (lookup (scope f) "u0") 0) ""))
          (unless interval (ao-prefix f begin idx hi acc v false false "")))))))

; A pure binary recurrence can return both consecutive terms from one
; descent. The second self call is then a register read. Preserve the
; original depth and root limits along the longest path (n-1).
(defun ao-previous ((call node) (name str) (argname str) (delta str)) bool
  (and (iv-arity call name 1) (iv-arity (at call 1) "-" 2)
       (= (get (at call 1) 1) argname) (= (get (at call 1) 2) delta)))
(defun ao-pair-code ((f node) (limit i64) (base str) (op str)) unit
  (let* ((list (at (at (at f 0) 6) 1)) (fn (at (at list (- (size list) 1)) 0))
         (code (node (tag (at f 3)))))
    (set-at! f 3 (share code)) (set-at! fn 0 code) (set-at! fn 1 (node ""))
    ; x19 = result address, x20 = service vector. Private helper returns
    ; f(n), f(n-1) in x0,x1. Only the public ABI writes a managed value.
    ; Save x19/x20 and the frame record. Load n from the first V slot.
    (arm-word f 2847888371) (arm-word f 2847898621) (arm-word f 2432697341)
    (arm-word f 2852127731) (arm-word f 2852324340) (arm-word f 4181721120)
    (let ((call (arm-hole f)))
      (arm-word f 2835381856) (arm-word f 4177529471)
      (arm-word f 2831252477) (arm-word f 2831242227) (arm-word f 3596551104)
      (arm-patch f call (+ 2483027968 (- (arm-pc f) call))))
    (let ((step (arm-pc f)))
      ; Save n in x21, reserve the original root frame in x22.
      (arm-word f 2847890421) (arm-word f 2847898621) (arm-word f 2432697341)
      (arm-word f 2852127733) (arm-imm f 0 (pos f))
      (arm-word f 4181721744) (arm-word f 3594453504) (arm-word f 2852127734)
      (arm-imm f 4 limit) (ao-rr f 3942645791 0 21 4)
      (let ((stop (arm-hole f)))
        (arm-word f 3506439840)
        (arm-word f (+ 2483027968 (logand (- step (arm-pc f)) 67108863)))
        (ao-rr f (ao-op op) 4 0 1)
        (arm-add f 1 0 0) (arm-add f 0 4 0)
        (let ((done (arm-hole f)))
          (ao-jump f stop (arm-pc f) 1409286155)
          (if (integer? base)
            (progn (arm-imm f 0 (integer base)) (arm-add f 1 0 0))
            (progn (arm-word f 2853503968) (arm-word f 3506439841)))
          (arm-here f done))))
    ; Save the pair across leave, then restore all callee-saved registers.
    (arm-word f 2847868896) (arm-word f 2853569504)
    (arm-word f 4181722768) (arm-word f 3594453504)
    (arm-word f 2831222752) (arm-word f 2831252477) (arm-word f 2831244277)
    (arm-word f 3596551104)))
(defun ao-recurrence ((f node) (d node)) unit
  (when (and (= (head d) "defun") (= (size d) 5) (= (size (at d 2)) 1)
             (= (get d 3) "i64") (iv-arity (at d 4) "if" 3))
    (let* ((name (get d 1)) (argname (head (at (at d 2) 0))) (x (at d 4))
           (test (at x 1)) (base (get x 2)) (rhs (at x 3)) (op (head rhs)))
      (when (and (iv-arity test "<" 2) (= (get test 1) argname)
                 (integer? (get test 2)) (> (integer (get test 2)) -9223372036854775807)
                 (or (= base argname) (integer? base)) (= (size rhs) 3)
                 (or (iv-math? op) (= op "logand") (= op "logior") (= op "logxor"))
                 (ao-previous (at rhs 1) name argname "1") (ao-previous (at rhs 2) name argname "2"))
        (ao-pair-code f (integer (get test 2)) base op)))))

; Check the entire original module, including contracts, before replacing
; its first definition. The rewritten function keeps the original fallback.
; Grant narrow arithmetic only to the exact step checked by iv-version.
(defun ao-compile ((src str) (forms node) (op str) (opts node)) str
  (let* ((original (compile-file src forms op opts))
         (plan (if (and (= (get opts 6) "arm64-opt") (/= op "emit-eval")
                        (> (size forms) 0) (<= (size forms) 2)
                        (or (= (size forms) 1) (not (repl-definition? (at forms 1)))))
                 (iv-candidate (one "(" (at forms 0)) false) (missing))))
    (if (and (found plan) (iv-authorized (iv-queries plan)))
      (let* ((new (copy forms)) (d (iv-version plan)) (fast (at (at (at d 4) 2) 2))
             (options (copy opts)))
        (set-at! new 0 d)
        (set-at! options 1 (node "no"))
        (set-at! options 6 (two "arm64-opt" (at fast 3) (at plan 3)))
        (compile-file (repl-source new) new op options))
      original)))
