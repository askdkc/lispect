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
          ; iv-emit shares each clipped endpoint with its comparison.
          ; In the two-exclusion step visit each operand once, within
          ; the same 240-node limit. Never combine separate evaluations.
          ((and (> (size (at c 2)) 0) (iv-arity x "if" 3)
                (or (iv-arity (at x 1) "<" 2) (iv-arity (at x 1) ">" 2))
                (same-node? (at (at x 1) 1) (at x 2)) (same-node? (at (at x 1) 2) (at x 3)))
           (ao-bin c (if (= (head (at x 1)) "<") "min" "max")
                   (ao-expr c env (at x 2) depth) (ao-expr c env (at x 3) depth)))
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
      (progn (move (at v 2) (if (< slot 24) (+ 4 slot) (- slot 22)))
             (set-at! pool slot (at v 3)) true))))
(defun ao-schedule-pass ((root node) (vector bool) (hoist bool) (wide-rows bool)) node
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
      ; A checked row reduction has no vector carry operand. Its only
      ; reserved vectors are v0/v1 (restart/mask) and v28..v31 (x,
      ; stride, sum, y). Append v27,v2,v3 in that order after v4..v26.
      (when wide-rows
        (require (and vector hoist (= (logand (ao-deps root) 2) 0))
                 "E_TRANSLATION: invalid interval register set"))
      (fold (i 4 (if wide-rows 30 (if vector 27 16))) (k 0)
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
  (let ((scheduled (ao-schedule-pass root vector true false)))
    (if (or vector (found scheduled)) scheduled
      (progn (ao-reset-schedule root) (ao-schedule-pass root false false false)))))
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
    ((and (= (logand n 4294967295) (logand (shr n 32) 4294967295))
          (>= (ao-logical-lane n 64) 0))
     ; ORR Xd,XZR,#mask also covers alternating lanes such as 0x0101...
     (arm-word o (+ 2986345440 (ao-logical-lane n 64) reg)))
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
; The field N:immr:imms encodes a circular run of ones replicated
; across a W or X word. Find the smallest repeated power-of-two lane.
; A run wrapping across bit zero has a nonwrapping complement. Feed
; only nonnegative values into the right-shifting run counter.
(defun ao-logical-lane ((n i64) (width i64)) i64
  (let* ((half (/ width 2)) (low (logand n (ao-mask-width half))))
    (cond
      ((or (= n 0) (= n (ao-mask-width width))) -1)
      ((and (> half 1) (= low (logand (shr n half) (ao-mask-width half))))
       (ao-logical-lane low half))
      (else
        (let* ((run (if (< n 0) -1 (ao-mask-run n 0 0))) (inv (< run 0))
               (other (logxor n (ao-mask-width width)))
               (field (if inv (if (< other 0) -1 (ao-mask-run other 0 0)) run)))
          (if (< field 0) -1
            (let* ((length (+ 1 (logand 63 (shr field 10))))
                   (rotate (logand (- width 1) (- (shr field 16) (if inv length 0))))
                   (ones (if inv (- width length) length))
                   (size (if (= width 64) 4194304 (shl (- 64 (* 2 width)) 10))))
              (+ size (shl rotate 16) (shl (- ones 1) 10)))))))))
(defun ao-select-mask ((c node) (op str) (a node) (b node) (bits i64)) node
  (if (and (= (tag a) "imm") (/= (tag b) "imm")) (ao-select-mask c op b a bits)
    (let ((encoded (if (and (= (tag b) "imm") (or (= bits 32) (= bits 64)))
                     (ao-logical-lane (logand (integer (get b 0)) (ao-mask-width bits)) bits) -1)))
      (if (>= encoded 0)
        (ao-value c (cond ((= op "logand") "mask-and") ((= op "logior") "mask-or") (else "mask-xor"))
                  (decimal encoded) (one "" a))
        (ao-value c op "" (two "" a b))))))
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
           (arm-word f (+ (if (= bits 64) 2449473536 301989888)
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
; Bound the degree in the index, or return -1 for an unsupported step.
; Track degrees in the same registers as the scheduled values. The carry
; must enter exactly once, positively, and may never be multiplied.
(defun ao-step-degree ((v node) (degrees node)) i64
  (let ((op (tag v)))
    (cond ((or (= (ao-deps v) 0) (= op "carry")) 0)
          ((= op "index") 1)
          ((iv-math? op)
           (let* ((a (ao-arg v 0)) (b (ao-arg v 1))
                  (l (pos (at degrees (ao-reg a)))) (r (pos (at degrees (ao-reg b)))))
             (cond ((= op "*") (if (and (= (ao-deps v) 1) (<= (+ l r) 3)) (+ l r) -1))
                   ((and (/= (logand (ao-deps b) 2) 0)
                         (or (= op "-") (/= (logand (ao-deps a) 2) 0))) -1)
                   ((> l r) l) (else r))))
          (else -1))))
(defun ao-series-degree ((seq node) (root node)) i64
  (if (or (not (found seq)) (= (logand (ao-deps root) 2) 0)) -1
    (let* ((degrees (fold (i 0 16) (ds (node "")) (add ds (iv-num 0))))
           (degree (fold (i 0 (size seq)) (prev 0)
             (if (< prev 0) -1
               (let* ((v (at seq i)) (d (ao-step-degree v degrees)))
                 (move (at degrees (ao-reg v)) d) d)))))
      ; Repeated samples reserve x12, x16 and x17 after invariant loads.
      ; The register-pressure retry may have left invariants in the body.
      (if (and (> degree 1) (= (pos seq) 0)
               (fold (i 0 (size seq)) (has false) (or has (= (ao-deps (at seq i)) 0))))
        -1 degree))))

; Read-only aggregate projection shared by typed Lispect, the small SSA
; encoder and the Darwin object emitter. Keep live node identities within
; this invocation. No text offset, saved report or cached cost is authority.
(defun ag-rule ((degree i64)) str
  (cond ((< degree 0) "series") ((< degree 2) "series.affine")
        ((= degree 2) "series.quadratic") (else "series.cubic")))
(defun ag-active ((policy node)) bool
  (and (> (size policy) 3)
       (or (found policy) (> (size (at policy 0)) 0) (> (size (at policy 1)) 0))))
(defun ag-find ((policy node) (step node)) node
  (let ((records (at policy 3)))
    (fold (i 0 (size records)) (a (missing))
      (if (same-node? step (at (at records i) 0)) (at records i) a))))

; Check the schedule independently of the degree recognizer. A register
; must still hold the exact requested child at every consumption. Track
; the carry separately from the index degree, rejecting negative,
; multiplied and duplicate carries. All operations are wrapping i64.
(defun ag-degree ((seq node) (root node)) i64
  (let* ((env (fold (i 0 16) (slots (node "")) (add slots (missing))))
         (ok (fold (i 0 (size seq)) (valid true)
           (let* ((v (at seq i)) (args (ao-args v)) (op (tag v)) (rd (ao-reg v))
                  (inputs (and valid (>= rd 0) (< rd 16) (/= rd 12)
                    (fold (j 0 (size args)) (yes true)
                      (let* ((a (at args j)) (r (ao-reg a)))
                        (and yes (>= r 0) (< r 16) (found (at env r))
                             (same-node? a (at (at env r) 0)))))))
                  (binary (and inputs (= (size args) 2)))
                  (a (if binary (at env (ao-reg (at args 0))) (missing)))
                  (b (if binary (at env (ao-reg (at args 1))) (missing)))
                  (left (and binary (= (get a 1) "carry"))) (right (and binary (= (get b 1) "carry")))
                  (degree (cond
                    ((not inputs) -1)
                    ((= op "index") (if (and (= rd 0) (= (ao-deps v) 1)) 1 -1))
                    ((= op "carry") (if (and (= rd 2) (= (ao-deps v) 2)) 0 -1))
                    ((< rd 4) -1)
                    ((= (ao-deps v) 0)
                     (if (fold (j 0 (size args)) (fixed true)
                           (and fixed (= (ao-deps (at args j)) 0))) 0 -1))
                    ((or (not binary) (and left right)) -1)
                    ((= op "*") (if (or left right) -1 (+ (pos a) (pos b))))
                    ((or (= op "+") (and (= op "-") (not right)))
                     (if (> (pos a) (pos b)) (pos a) (pos b)))
                    (else -1))))
             (when inputs
               (set-at! env rd (two (decimal degree) v
                    (node (if (or left right (= op "carry")) "carry" "term")))))
             (and inputs (>= degree 0) (<= degree 3))))))
    (if (and ok (> (size seq) 0) (same-node? (at seq (- (size seq) 1)) root))
      (let ((entry (at env (ao-reg root))))
        (if (and (= (get entry 1) "carry")
                 (or (< (pos entry) 2) (> (pos seq) 0)
                     (fold (i 0 (size seq)) (dynamic true)
                       (and dynamic (/= (ao-deps (at seq i)) 0)))))
          (pos entry) -1))
      -1)))
; A checked specialization of the existing finite-difference reduction.
; T=C(n,2), C=C(n,3) and Q=T+2C. For n=6k+r, expand the two
; *quotients* independently. This proves the cancellation before
; multiplying, without dividing a wrapped product by six.
(defun ag-residue ((qs node) (r i64)) unit
  (let* ((defs (node "")) (rem3 (rem (/ (* r (- r 1)) 2) 3))
         (q3 (/ (* r (- r 1)) 6)))
    (put defs "(set-logic QF_NIA) (declare-const k Int)")
    (put defs (cat3 "(define-fun n () Int (+ (* 6 k) " (decimal r) "))"))
    (put defs (cat3 "(define-fun h () Int (+ (* 3 k) " (decimal (/ r 2)) "))"))
    (put defs (cat3 "(define-fun odd () Int " (if (= (rem r 2) 0) "(- n 1)" "n") ")"))
    (put defs "(define-fun t () Int (* h odd))")
    (put defs (cat4 "(define-fun third () Int (+ (* 6 k k) (* "
                    (if (= r 0) "(- 1)" (decimal (- (* 2 r) 1))) " k) " (cat (decimal q3) "))")))
    (put defs (cat3 "(define-fun rest () Int " (decimal rem3) ")"))
    (put defs (if (= rem3 0) "(define-fun c () Int (* third (- n 2)))"
                  (cat3 "(define-fun c () Int (* t (+ (* 2 k) " (decimal (/ (- r 2) 3)) ")))")))
    (iv-proof qs (cat "quadratic factors, n mod 6 = " (decimal r)) (join defs "\n")
      "(and (>= k 0) (<= 1 n) (<= n 2147483647))"
      "(and (= (* 2 t) (* n (- n 1))) (= t (+ (* third 3) rest))
            (<= 0 h) (< h 1073741824) (<= 0 odd) (<= odd 2147483647)
            (= (* 6 c) (* n (- n 1) (- n 2)))
            (= (* 6 (+ t (* 2 c))) (* n (- n 1) (- (* 2 n) 1))))")))
(defun ag-queries () str
  (let* ((qs (node ""))
         (ints "(set-logic QF_NIA)
           (declare-const a Int) (declare-const b Int) (declare-const c Int)
           (declare-const lo Int) (declare-const seed Int) (declare-const n Int)
           (define-fun p ((i Int)) Int (+ (* a i i) (* b i) c))
           (define-fun six ((x Int)) Int
             (+ (* 6 seed) (* 6 x (p lo)) (* 3 x (- x 1) (+ (* 2 a lo) b))
                (* a x (- x 1) (- (* 2 x) 1))))"))
    (iv-proof qs "quadratic initial carry" ints "true" "(= (six 0) (* 6 seed))")
    (iv-proof qs "quadratic one-step difference" ints "(>= n 0)"
              "(= (- (six (+ n 1)) (six n)) (* 6 (p (+ lo n))))")
    (fold (r 0 6) (k 0) (ag-residue qs r) 0)
    (iv-proof qs "signed endpoints and the unsigned width test"
      "(set-logic QF_BV)
       (declare-const lo (_ BitVec 64)) (declare-const hi (_ BitVec 64))
       (define-fun n () (_ BitVec 64) (bvsub hi lo))"
      "(bvslt lo hi)"
      "(and (= ((_ zero_extend 1) n) (bvsub ((_ sign_extend 1) hi) ((_ sign_extend 1) lo)))
            (bvugt n (_ bv0 64))
            (= (= (bvlshr n (_ bv31 64)) (_ bv0 64)) (bvule n (_ bv2147483647 64))))")
    (iv-proof qs "triangle multiplication before division by three"
      "(set-logic QF_NIA) (declare-const h Int) (declare-const odd Int)"
      "(and (<= 0 h) (< h 1073741824) (<= 0 odd) (<= odd 2147483647))"
      "(and (<= 0 (* h odd)) (< (* h odd) 2305843009213693952))")
    (iv-proof qs "wrapped samples equal the shifted quadratic sum, Q = T + 2C"
      "(set-logic QF_BV) (define-sort W () (_ BitVec 64))
       (declare-const a W) (declare-const b W) (declare-const c W)
       (declare-const lo W) (declare-const seed W) (declare-const n W)
       (declare-const t W) (declare-const choose3 W) (declare-const x W) (declare-const slope W)
       (define-fun two () W (_ bv2 64))
       (define-fun square ((x W)) W (bvadd (bvmul x x) c))
       (define-fun delta ((x W)) W (bvsub (square (bvadd x slope)) (square x)))
       (define-fun p ((i W)) W (bvadd (bvmul a i i) (bvmul b i) c))
       (define-fun p1 () W (p (bvadd lo (_ bv1 64))))
       (define-fun q () W (bvadd t (bvmul two choose3)))"
      "true"
      "(and (= (delta x) (bvadd (bvmul slope slope) (bvmul two slope x)))
            (= (bvsub (delta (bvadd x slope)) (delta x)) (bvmul two slope slope))
            (= (bvadd seed (bvmul n (p lo)) (bvmul t (bvsub p1 (p lo)))
                  (bvmul choose3 (bvadd (bvsub (p (bvadd lo two)) (bvmul two p1)) (p lo))))
          (bvadd seed (bvmul a (bvadd (bvmul n lo lo) (bvmul two lo t) q))
                      (bvmul b (bvadd (bvmul n lo) t)) (bvmul c n))))")
    (iv-proof qs "recover the divisible factor without a division instruction"
      "(set-logic QF_BV)
       (define-sort W () (_ BitVec 64))
       (declare-const q W) (declare-const z W)
       (define-fun triple ((p W)) W (bvmul p (_ bv3 64)))
       (define-fun third ((t W)) W (bvmul t #xaaaaaaaaaaaaaaab))"
      "(bvult q #x1000000000000000)"
      "(and (= (third (triple z)) z) (= (third (triple q)) q)
            (bvsge (third (triple q)) (_ bv0 64))
            (bvslt (third (bvadd (triple q) (_ bv1 64))) (_ bv0 64)))")
    (require (= (size qs) 12) "E_TRANSLATION: missing quadratic proof obligation")
    (cat (join qs "\n") "\n")))
(defun ag-prove ((policy node)) node
  (let ((state (at policy 4)))
    (when (= (tag state) "pending")
      (let* ((answers (probe-z3 (ag-queries))) (n (opt-passed answers 12))
             (expected (fold (k 0 12) (s "") (cat s "sat\nunsat\n"))))
        (set-tag! state (if (= answers expected) "proved" (iv-refusal answers n)))
        (push! state (iv-num n))))
    state))
(defun ag-bounded ((region node)) bool
  (and (= (size region) 12) (= (get region 11) "proved")
       (= (get (at region 11) 0) "12") (= (get region 3) "2")))
(defun ag-region ((policy node) (origin node) (seq node) (root node) (degree i64)) node
  (let* ((id (ag-rule degree)) (disabled (found (lookup (at policy 1) id)))
         (other (ag-degree seq root))
         (region (add (two id origin seq) root)))
    (push! region (iv-num degree)) (push! region (iv-num other))
    (put region (cond ((< degree 0) "unsupported") (disabled "disabled") (else "series")))
    (put region "i64-wrap") (put region "ascending") (put region "signed-half-open")
    (put region "1") (put region "pure-total")
    (when (and (= degree 2) (= other degree) (opt-enabled policy id))
      (push! region (ag-prove policy)))
    region))
(defun ag-valid? ((region node) (origin node) (seq node) (root node) (degree i64)) bool
  (and (or (= (size region) 11) (and (= (size region) 12) (= degree 2)))
       (same-node? origin (at region 0))
       (same-node? seq (at region 1)) (same-node? root (at region 2))
       (>= degree 0) (= degree (pos (at region 3))) (= degree (pos (at region 4)))
       (= (tag region) (ag-rule degree)) (= (get region 5) "series")
       (= (get region 6) "i64-wrap") (= (get region 7) "ascending")
       (= (get region 8) "signed-half-open") (= (get region 9) "1")
       (= (get region 10) "pure-total") (= degree (ag-degree seq root))))
(defun ag-check ((region node) (origin node) (seq node) (root node) (degree i64)) unit
  (require (ag-valid? region origin seq root degree)
           "E_TRANSLATION: aggregate permission does not match its source"))
(defun ag-report ((policy node) (id str) (path str) (region node)) unit
  (let* ((record (node "")) (status (get region 5)) (legacy (= status "series"))
         (proof (if (= (size region) 12) (at region 11) (missing)))
         (export (= (tag proof) "proof_requested"))
         (enabled (and legacy (or (not (found proof)) (ag-bounded region))))
         (hit (>= (pos (at region 3)) 0)) (same (= (get region 3) (get region 4))))
    (put record (cat3 "{\"rule\":" (va-quote (tag region)) ",\"rule_version\":1"))
    (put record (cat4 ",\"path\":" (va-quote path) ",\"region\":" (va-quote id)))
    (put record (cat4 ",\"matched\":" (va-bool hit) ",\"agreement\":" (va-bool same)))
    (put record (cat4 ",\"authorized\":" (va-bool enabled) ",\"emitted\":" (va-bool enabled)))
    (put record (cat4 ",\"decision\":" (va-quote (cond (export "export") (enabled "accepted") (else "fallback")))
                      ",\"reason\":" (va-quote (cond ((found proof) (tag proof)) (enabled "structural") (else status)))))
    (put record (cat ",\"selected\":" (va-quote (cond (export "proof") ((ag-bounded region) "bounded-series")
                                                       (legacy "series") (else "original")))))
    (put record ",\"executed\":\"unknown\",\"numerics\":\"bitexact\",\"arithmetic\":\"i64-wrap\"")
    (when hit
      (put record (cat ",\"degree\":" (get region 3)))
      (put record ",\"domain\":\"signed-half-open\",\"step\":1,\"order\":\"ascending\",\"effects\":\"pure-total\""))
    (when (found proof)
      (put record ",\"guard\":{\"width\":[1,2147483647]},\"fallback\":\"series\"")
      (put record (cat3 ",\"obligations\":{\"expected\":12,\"passed\":" (get proof 0) "}")))
    (put record (cat3 ",\"checks\":[{\"scope\":\"application\",\"method\":\"structural\",\"status\":"
                    (va-quote (if hit (if same "pass" "fail") "not_run")) "},"))
    (when (found proof)
      (put record (cat3 "{\"scope\":\"rule\",\"method\":\"smt\",\"status\":"
                        (va-quote (opt-status (tag proof))) "},")))
    (put record "{\"scope\":\"machine_code\",\"method\":\"tested\",\"status\":\"not_run\",\"reason\":\"compile_only\"}]}")
    (put (at policy 2) (join record ""))))

; For unsigned n, choose(n,2) = floor(n/2) * (n-1+(n&1)). Halve
; before multiplying to retain the high bit even when n reaches 2^64-1.
(defun ao-triangle-factors ((f node) (n i64) (half i64) (odd i64) (tmp i64)) unit
  (arm-word f (+ 3544316928 (shl n 5) half)) ; lsr #1
  (arm-word f (+ 2453667840 (shl n 5) tmp)) ; and #1
  (arm-word f (+ 3506439168 (shl n 5) odd)) ; sub #1
  (ao-rr f (ao-op "+") odd odd tmp))
; Dependent registers contain sums over the range. Lift an invariant to
; n copies only at additive edges. In a product it stays a scalar factor.
(defun ao-series-arg ((f node) (v node)) i64
  (if (= (ao-deps v) 0)
    (progn (ao-rr f (ao-op "*") 16 (ao-reg v) 3) 16)
    (ao-reg v)))
(defun ao-affine-series ((f node) (seq node) (root node)) unit
  (ao-triangle-factors f 3 4 6 5)
  (ao-rr f (ao-op "*") 0 0 3)
  (arm-word f 2600861824) ; madd x0,x4,x6,x0 = sum of indices
  (each seq (lambda ((v node)) unit
    (if (and (/= (ao-deps v) 0) (or (= (tag v) "+") (= (tag v) "-")))
      (ao-rr f (ao-op (tag v)) (ao-reg v)
             (ao-series-arg f (ao-arg v 0)) (ao-series-arg f (ao-arg v 1)))
      (ao-scalar f v))))
  (arm-add f 2 (ao-reg root) 0))
; Existing full-width C(n,3). x7 contains C(n,2) mod 2^64 and x8
; contains n-2 mod 2^64. The inverse in x9 is also used for C(n,4).
(defun ao-third ((f node)) unit
  (ao-literal f 9 -6148914691236517205)
  (ao-rr f (ao-op "*") 8 8 7)
  (ao-rr f (ao-op "*") 8 8 9))
(defun ao-exact-third ((f node)) unit
  ; After the signed nonempty check, n is the unsigned difference.
  ; For n <= INT32_MAX, T fits even before the exact division. Either
  ; T or n-2 is a multiple of three. n=1 selects T/3=0, so its other
  ; factor wrapping to UINT64_MAX is harmless. Keep x12,x16,x17 live.
  (arm-word f 3546283114) ; lsr x10,x3,#31
  (let ((wide (arm-hole f)))
    ; T=3q or 3q+1, q<2^60. The first product is q in the
    ; divisible case, otherwise q+0xaaaaaaaaaaaaaaab with bit 63
    ; set. Select the exact quotient of T or n-2 before multiplying.
    (arm-word f 2986472425) ; orr x9,xzr,#0xaaaaaaaaaaaaaaaa
    (arm-add f 9 9 1)
    (ao-rr f (ao-op "*") 10 7 9)
    (ao-rr f (ao-op "*") 14 8 9)
    (arm-word f 4043309407) ; cmp x10,#0
    (arm-word f 2592751850) ; csel x10,x7,x10,mi
    (arm-word f 2592621000) ; csel x8,x14,x8,mi
    (ao-rr f (ao-op "*") 8 10 8)
    (let ((done (arm-hole f)))
      (ao-jump f wide (arm-pc f) 3036676106) ; cbnz x10,wide
      (ao-third f)
      (arm-here f done))))
; Separate the invariant child of a commutative arithmetic edge.
(defun ao-varying ((v node) (op str)) node
  (if (and (= (tag v) op) (= (ao-deps v) 1))
    (cond ((= (ao-deps (ao-arg v 0)) 0) (two op (ao-arg v 1) (ao-arg v 0)))
          ((= (ao-deps (ao-arg v 1)) 0) (two op (ao-arg v 0) (ao-arg v 1)))
          (else (missing)))
    (missing)))
; For (a*i+b)^2+c form the first differences directly from x=a*lo+b.
; All invariant operands below feed a dynamic edge, hence stay pinned
; across the body. Never mutate a value or its assigned register.
(defun ao-square-form ((root node)) node
  (let* ((term (ao-sum root)) (plus (ao-varying term "+"))
         (mul (if (found plus) (at plus 0) term)))
    (if (and (= (tag mul) "*") (same-node? (ao-arg mul 0) (ao-arg mul 1)))
      (let* ((x (ao-arg mul 0)) (sum (ao-varying x "+"))
             (part (if (found sum) (at sum 0) x)) (times (ao-varying part "*")))
        (if (= (tag (if (found times) (at times 0) part)) "index")
          (add (two "square" times sum) plus) (missing)))
      (missing))))
(defun ao-square-samples ((f node) (shape node)) unit
  (let* ((mul (at shape 0)) (sum (at shape 1)) (plus (at shape 2))
         (a (if (found mul) (ao-reg (at mul 1)) 31))
         (b (if (found sum) (ao-reg (at sum 1)) 31))
         (c (if (found plus) (ao-reg (at plus 1)) 31)))
    (if (found mul)
      (ao-rr f (+ 2600468480 (shl b 10)) 16 0 a)
      (ao-rr f (ao-op "+") 16 0 b))
    (ao-rr f (+ 2600468480 (shl c 10)) 12 16 16)
    (if (found mul)
      (progn (ao-rr f (ao-op "*") 17 a a)
             (ao-rr f (ao-op "*") 16 16 a))
      (arm-imm f 17 1))
    (ao-rr f (+ (ao-op "+") 1024) 16 17 16) ; add x16,x17,x16,lsl #1
    (ao-rr f (ao-op "+") 17 17 17)))
; Evaluate step(seed,lo+j)-seed for j=0..degree. Only wrapping +,-,*
; depend on the index, so even samples beyond hi are total. Convert the
; samples in place to forward differences, highest register index first.
(defun ao-differences ((f node) (seq node) (root node) (degree i64)) unit
  (let ((samples (add (add (two "" (iv-num 12) (iv-num 16)) (iv-num 17)) (iv-num 0))))
    (fold (j 0 (+ degree 1)) (k 0)
      (when (> j 0) (arm-add f 0 0 1))
      (fold (i (pos seq) (size seq)) (z 0) (ao-scalar f (at seq i)) 0)
      (ao-rr f (ao-op "-") (pos (at samples j)) (ao-reg root) 2) 0)
    (fold (order 1 (+ degree 1)) (k 0)
      (fold (j order (+ degree 1)) (z 0)
        (let* ((i (- (+ degree order) j)) (dst (pos (at samples i))))
          (ao-rr f (ao-op "-") dst dst (pos (at samples (- i 1))))) 0) 0))
  (progn0))
(defun ao-polynomial ((f node) (seq node) (root node) (degree i64) (bounded bool)) unit
  (fold (i 0 (pos seq)) (k 0) (ao-scalar f (at seq i)) 0)
  (let ((shape (if bounded (ao-square-form root) (missing))))
    (if (found shape) (ao-square-samples f shape) (ao-differences f seq root degree)))
  ; x2 += sum choose(n,j+1) * delta^j p(lo). x3=n, x4=floor(n/2),
  ; x6=odd factor. Division by 3 is exact in the word ring via 3^-1.
  (ao-triangle-factors f 3 4 6 5)
  (ao-rr f (ao-op "*") 7 4 6) ; C(n,2)
  (arm-word f 3506440296) ; sub x8,x3,#2
  (if bounded (ao-exact-third f) (ao-third f))
  (ao-rr f 2600470528 2 12 3) ; madd x2,x12,x3,x2
  (ao-rr f 2600470528 2 16 7)
  (ao-rr f 2600470528 2 17 8)
  (when (= degree 3)
    ; Of four consecutive factors, two are even. Take the third
    ; factor of two from their halves, again before multiplication.
    (ao-triangle-factors f 4 5 7 8)
    (ao-rr f (ao-op "*") 5 5 7)
    (arm-word f 3506440391) ; sub x7,x6,#2
    (ao-rr f (ao-op "*") 7 7 6)
    (ao-rr f (ao-op "*") 5 5 7)
    (ao-rr f (ao-op "*") 5 5 9) ; C(n,4)
    (ao-rr f 2600470528 2 0 5)))
(defun ao-series ((f node) (seq node) (root node) (degree i64) (bounded bool)) unit
  (require (or (not bounded) (= degree 2)) "E_TRANSLATION: exact factors require a quadratic")
  (ao-rr f (ao-op "-") 3 1 0) ; unsigned n after signed nonempty guard
  (if (<= degree 1) (ao-affine-series f seq root) (ao-polynomial f seq root degree bounded))
  (unless bounded (arm-add f 0 1 0)))
(defun ao-enabled ((f node)) bool
  (and (arm? f) (> (size (at (at f 0) 6)) 2)))
; Scalar replacement for a fresh, bounded integer list. The list may
; only occur under a statically in-bounds car, length or endp projection.
; Each helper must expose a single pure result over one immutable list.
; No body with a contract, capture, effect, or indirect call is expanded.
(defun ao-list-primitive ((m node) (op str)) bool
  (let ((b (named-lookup (at m 7) op)))
    (and (= (size b) 2) (= (get b 0) (cat "p_" op)))))
(defun ao-list-helper ((m node) (x node) (tail bool)) node
  (let ((b (named-lookup (at m 7) (head x))))
    (if (and (= (size x) 2) (= (size b) 3))
      (let ((d (at b 2)))
        (if (and (= (size d) 5) (= (size (at d 2)) 1)
                 (= (get (at (at d 2) 0) 1) "list")
                 (if tail (= (get d 3) "list") (numeric-type? (get d 3))))
          d (missing)))
      (missing))))
; Track a returned tail as an extent in the original list. The work
; budget is shared across the call tree, including both arms of an if.
(defun ao-list-tail ((m node) (x node) (key str) (left i64) (budget node)) i64
  (cond ((and (= (size x) 0) (= (tag x) key)) left)
        ((and (> left 0) (iv-arity x "cdr" 1) (ao-list-primitive m "cdr"))
         (ao-list-tail m (at x 1) key (- left 1) budget))
        ((<= (pos budget) 0) -1)
        (else
          (let ((d (ao-list-helper m x true)))
            (if (not (found d)) -1
              (progn
                (move budget (- (pos budget) 1))
                (let ((n (ao-list-tail m (at x 1) key left budget)))
                  (if (< n 0) -1
                    (ao-list-tail m (at d 4) (head (at (at d 2) 0)) n budget)))))))))
(defun ao-project-list ((m node) (x node) (key str) (slots node) (budget node)) node
  (let ((op (head x)) (n (size slots)))
    (cond
      ((not (group? x)) (if (= (tag x) key) (missing) x))
      ((<= (pos budget) 0) (missing))
      ((and (= (size x) 2) (or (= op "car") (= op "length") (= op "endp"))
            (ao-list-primitive m op))
       (let ((left (ao-list-tail m (at x 1) key n budget)))
         (cond ((< left 0) (missing))
               ((= op "length") (iv-num left))
               ((= op "endp") (node (if (= left 0) "true" "false")))
               ((= left 0) (missing))
               (else (at (at slots (- n left)) 0)))))
      ((scalar-op? op)
       (let ((out (one "(" (node op))))
         (move budget (- (pos budget) 1))
         (if (fold (i 1 (size x)) (ok true)
               (and ok (let ((v (ao-project-list m (at x i) key slots budget)))
                         (and (found v) (progn (push! out v) true)))))
           out (missing))))
      (else
        (let ((d (ao-list-helper m x false)))
          (if (not (found d)) (missing)
            (progn
              (move budget (- (pos budget) 1))
              (let ((left (ao-list-tail m (at x 1) key n budget)))
                (if (< left 0) (missing)
                  (let ((suffix (fold (i (- n left) n) (s (node "(")) (add s (at slots i)))))
                    (ao-project-list m (at d 4) (head (at (at d 2) 0)) suffix budget)))))))))))
(defun ao-scalar-binding ((m node) (x node)) node
  (if (and (= (size x) 3) (or (= (head x) "let") (= (head x) "let*"))
           (group? (at x 1)) (= (size (at x 1)) 1)
           (let ((pair (at (at x 1) 0)))
             (and (group? pair) (= (size pair) 2) (symbol? (head pair))
                  (= (head (at pair 1)) "list") (> (size (at pair 1)) 1)
                  (<= (size (at pair 1)) 17))))
    (let* ((pair (at (at x 1) 0)) (values (at pair 1)) (slots (node "(")))
      ; Parallel let preserves the initializer scope of the original
      ; constructor. Unary + enforces the i64 requirement even for an
      ; unused element. Evaluate every initializer once, in source order.
      (if (fold (i 1 (size values)) (ok true)
            (let ((name (cat "@list-slot-" (decimal i))))
              (and ok (not (mentions? x name))
                   (progn (push! slots (two "(" (node name) (two "(" (node "+") (at values i)))) true))))
        (let ((out (ao-project-list m (at x 2) (head pair) slots (iv-num 128))))
          (if (found out) (add (two "(" (node "let") slots) out) x))
        x))
    x))
(defun ao-scalar-list ((m node) (x node)) node
  (if (and (= (size x) 2) (= (head (at x 1)) "list") (found (ao-list-helper m x false))
           (not (mentions? x "@list-input")))
    (let* ((name (node "@list-input"))
           (form (add (sx-let name (at x 1)) (sx-call (head x) name)))
           (out (ao-scalar-binding m form)))
      (if (same-node? form out) x out))
    (ao-scalar-binding m x)))
; The canonical witness and contracts have been validated on the source
; before this pass. Re-emit just the eligible numeric body into separate
; buffers. Only the compiled payload may change, never the source tree.
(defun ao-list-code ((m node) (d node) (reduced node)) unit
  (let* ((stage (copy m)) (arm (copy (at m 6))) (words (node ""))
         (name (get (named-lookup (at m 7) (get d 1)) 0))
         (target (lookup (at (at m 6) 1) name)))
    (set-at! stage 2 (node "")) (set-at! stage 3 (node ""))
    (set-at! arm 1 (share words)) (set-at! stage 6 arm)
    (when (arm-scalar-frame? (one "" stage) (at d 2) (at d 3) reduced 4 (node ""))
      (emit-function stage name (at d 2) (at d 3) reduced 4 (node ""))
      (require (and (= (size words) 1) (= (get words 0) name) (found target))
               "ARM64: invalid projected list body")
      (set-at! target 0 (at (at words 0) 0)))))
(defun ao-promote-lists ((m node) (forms node)) unit
  (when (and (= (size (at m 6)) 3) (= (size (at m 4)) 0))
    (each forms (lambda ((d node)) unit
      (when (and (= (head d) "defun") (= (size d) 5) (numeric-type? (get d 3)))
        (let* ((body (at d 4)) (loop (iv-arity body "fold" 3))
               (old (if loop (at body 3) (share body))) (new (ao-scalar-list m old)))
          (unless (same-node? old new)
            (let ((reduced (copy d)) (step (copy body)))
              (if loop (progn (set-at! step 3 new) (set-at! reduced 4 step))
                (set-at! reduced 4 new))
              (ao-list-code m d reduced)))))))))
(defun ao-sum ((v node)) node
  (if (/= (tag v) "+") (missing)
    (let ((a (ao-arg v 0)) (b (ao-arg v 1)))
      (cond ((and (= (tag a) "carry") (= (logand (ao-deps b) 2) 0)) b)
            ((and (= (tag b) "carry") (= (logand (ao-deps a) 2) 0)) a)
            (else (missing))))))
; Take the dependency closure without crossing the chosen table load.
; Structural equality alone cannot identify the authorized instruction.
(defun ao-axis-walk ((v node) (stop node) (seen node)) unit
  (when (and (/= (ao-deps v) 0) (not (found (lookup seen (get v 5)))))
    (push! seen (one (get v 5) v))
    (unless (same-node? v stop)
      (each (ao-args v) (lambda ((a node)) unit (ao-axis-walk a stop seen))))))
(defun ao-axis-member ((set node) (v node)) bool
  (let ((entry (lookup set (get v 5))))
    (and (found entry) (same-node? (at entry 0) v))))
(defun ao-axis-target ((seq node) (state node)) node
  (if (not (found state)) (missing)
    (let ((root (fold (i (pos seq) (size seq)) (choice (missing))
                  (let ((v (at seq i)))
                    (if (and (not (found choice)) (= (ao-deps v) 1) (= (tag v) "root20"))
                      v choice)))))
      (set-tag! state (if (found root) "cached" "no_x_root")) root)))
; x3 = side/4, nonzero. Reserve 512 i32 slots below the saved vectors
; only for this call. The interval proof bounds side and establishes
; totality, including in columns skipped by the original row mask.
; No calls, GC roots or changes to the allocated vector registers.
(defun ao-axis-fill ((f node) (seq node) (target node)) unit
  (let ((inputs (node "")))
    (ao-axis-walk target (missing) inputs)
    (arm-word f 3508536319) ; sub sp,sp,#2048
    (arm-word f 2432697319) ; mov x7,sp
    (let ((start (arm-pc f)) (computed (node "")))
      (fold (i (pos seq) (size seq)) (k 0)
        (let ((v (at seq i)))
          (when (ao-axis-member inputs v)
            (require (and (= (ao-deps v) 1)
                          (fold (j 0 (size (ao-args v))) (ok true)
                            (let ((a (ao-arg v j)))
                              (and ok (or (= (ao-deps a) 0) (ao-axis-member computed a))))))
                     "E_TRANSLATION: axis table depends on a non-column value")
            (ao-vector f v true)
            (push! computed (one (get v 5) v))) 0))
      (require (and (ao-axis-member computed target) (= (tag target) "root20"))
               "E_TRANSLATION: uninitialized axis table")
      (arm-word f (+ 1015088352 (ao-reg target))) ; str qTarget,[x7],#16
      (ao-rr f 1319142400 28 28 29)
      (arm-word f 4043310179)
      (ao-jump f (arm-pc f) start 1409286145))))

; A proved rank-three projection visits side^2 columns. Factor the grid
; into rows so y-only expressions (including squares) run once per row.
; For side=2 the checked scalar path handles the entire grid.
(defun ao-rows ((f node) (seq node) (root node) (bits str) (axis node)) unit
  (arm-mem f true 6 bits)
  (arm-imm f 5 1) (arm-word f 2596675749) ; x5 = 1 << bits
  (arm-word f 3544382627) ; x3 = side / 4
  (let* ((empty (arm-hole f)) (target (ao-axis-target seq axis)) (needed (node "")))
    (ao-vectors-begin f)
    (ao-rr f 1319115776 0 28 28) ; restart x from [0,1,2,3] on every row
    (arm-imm f 6 0)
    (fold (i 0 (pos seq)) (k 0) (ao-vector f (at seq i) true) 0)
    (when (found target)
      (ao-axis-walk root target needed)
      (ao-axis-fill f seq target))
    (let ((row (arm-pc f)))
      (arm-word f 3544382627)
      (when (found target) (arm-word f 2432697319)) ; first table element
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
            (when (and (/= (ao-deps v) 4) (or (not (found target)) (ao-axis-member needed v)))
              (if (same-node? v target)
                (arm-word f (+ 1035993312 (ao-reg v))) ; ldr qTarget,[x7]
                (ao-vector f v true))
              (when (same-node? v mask)
                (ao-rr f 1857071104 1 (ao-reg v) 0) ; umaxv s1,vMask.4s
                (ao-rr f 505806848 4 1 0) ; fmov w4,s1
                (move skip (arm-hole f)))) 0))
        (ao-rr f 1319142400 30 30 (ao-reg root))
        (when (>= (pos skip) 0) (ao-jump f (pos skip) (arm-pc f) 872415236))
        ; Advance even on a skipped vector. The final one-past pointer
        ; is never read. Restart from SP at the beginning of each row.
        (when (found target) (arm-word f 2432712935)) ; add x7,x7,#16
        (ao-rr f 1319142400 28 28 29)
        (arm-word f 4043310179)
        (ao-jump f (arm-pc f) start 1409286145))
      (arm-word f 2432697542) (arm-word f 3942973663)
      (ao-jump f (arm-pc f) row 1409286155))
    (when (found target) (arm-word f 2434794495)) ; add sp,sp,#2048
    (ao-vectors-end f true)
    (arm-add f 0 1 0)
    (ao-jump f empty (arm-pc f) 3019898883)))
(defun ao-prefix ((f node) (begin i64) (idx node) (hi node) (acc node)
                  (root node) (interval bool) (vector bool) (bits str) (step node)) unit
  (let* ((mode (at (at (at f 0) 6) 2))
         (wide (and (/= bits "") (> (size mode) 2) (= (get mode 2) "2")))
         (seq (if wide (ao-schedule-pass root true true true) (ao-schedule root vector))))
    ; The preheader changes only the two scalar slots. Branches within the
    ; old loop stay relative, but deferred BL/ADR fixup sites need rebasing.
    (when (found seq)
      (let* ((code (at f 3)) (prefix (node (tag code))))
        (fold (i 0 begin) (k 0) (push! prefix (at code i)) 0)
        (set-at! f 3 (share prefix))
        (arm-mem f true 0 (tag idx)) (arm-mem f true 1 (tag hi)) (arm-mem f true 2 (tag acc))
        (arm-word f 3942711327)
        (let* ((skip (arm-hole f)) (degree (if vector -1 (ao-series-degree seq root)))
               (policy (if (> (size mode) 4) (at mode 4) (missing)))
               (record (if (and (not vector) (ag-active policy))
                         (ag-region policy step seq root degree) (missing))))
          (when (found record) (push! (at policy 3) (share record)))
          (cond ((/= bits "") (ao-rows f seq root bits (if (> (size mode) 3) (at mode 3) (missing))))
                (vector (ao-vector-loop f seq root interval))
                ((and (>= degree 0) (or (not (found record)) (= (get record 5) "series")))
                 (when (found record) (ag-check record step seq root degree))
                 (ao-series f seq root degree (ag-bounded record)))
                (else
                 (let* ((selected (ao-selected root 64)) (plan (ao-schedule selected false)))
                   (if (found plan) (ao-scalar-loop f plan selected) (ao-scalar-loop f seq root)))))
          (unless (ag-bounded record) (arm-mem f false 0 (tag idx)))
          (arm-mem f false 2 (tag acc))
          (ao-jump f skip (arm-pc f) 1409286154)
          ; Both width branches consume all iterations. The induction
          ; variable cannot escape a checked scalar step. Empty ranges
          ; retain the already initialized carry and skip its store.
          (when (ag-bounded record)
            (arm-word f (+ 335544321 (- (size code) begin)))))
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
; Evaluate every initializer, even unused ones. A parallel let sees
; the outer bindings throughout. Only let* sees earlier bindings here.
(defun ao-byte-let ((c node) (x node)) node
  (let* ((pairs (at x 1)) (inner (copy c)) (serial (= (head x) "let*")))
    (set-at! inner 4 (copy (at c 4)))
    (if (fold (i 0 (size pairs)) (ok true)
          (let* ((pair (at pairs i)) (key (head pair)))
            (and ok (= (size pair) 2) (/= key (get c 0)) (/= key (get c 1)) (/= key (get c 2))
                 (let ((v (ao-byte-eval (if serial inner c) (at pair 1))))
                   (and (found v) (progn (push! (at inner 4) (one key v)) true))))))
      (ao-byte-eval inner (at x 2)) (missing))))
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
      ((and (or (= op "let") (= op "let*")) (= (size x) 3) (group? (at x 1)))
       (ao-byte-let c x))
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
                        ((= (get v 0) "copy") (push! rules (missing)) true)
                        ((<= (bytes (get (at v 0) 0)) 255)
                         (push! rules (one (decimal i) (at (at v 0) 0))) true)
                        (else false)))))))
      rules (missing))))

; Replay a successful proposal independently, using concrete integer
; operands and lexical environments. Keep the unknown prefix and the
; current input byte as distinct tokens, including byte zero. In this
; model an output is a prefix followed by zero or one immutable piece.
(defun bp-expect ((ok bool)) unit
  (require ok "E_TRANSLATION: byte substitution differs from the checked step"))
(defun bp-pair ((op str) (a node) (b node)) node
  (cond
    ((= op "cat")
     (cond ((and (= (tag a) "prefix") (= (size a) 0) (or (= (tag b) "\"") (= (tag b) "octet")))
            (one "prefix" b))
           ((and (= (tag a) "\"") (= (tag b) "\"") (<= (+ (bytes (get a 0)) (bytes (get b 0))) 255))
            (one "\"" (node (cat (get a 0) (get b 0)))))
           (else (fail "E_TRANSLATION: byte append changed the existing prefix"))))
    ((and (= op "+") (= (tag a) "index") (= (tag b) "1")) (node "next"))
    (else
      (bp-expect (and (integer? (tag a)) (integer? (tag b))))
      (let ((x (pos a)) (y (pos b)))
        (cond ((= op "+") (iv-num (+ x y))) ((= op "-") (iv-num (- x y)))
              ((= op "logand") (iv-num (logand x y))) ((= op "shr") (iv-num (shr x y)))
              (else
                (bp-expect (or (= op "=") (= op "/=") (iv-compare? op)))
                (let ((cmp (cond ((= op "=") (= y x)) ((= op "/=") (/= y x))
                                 ((= op ">") (< y x)) ((= op ">=") (<= y x))
                                 ((= op "<") (> y x)) (else (>= y x)))))
                  (iv-num (if cmp 1 0)))))))))
(defun bp-eval ((env node) (x node)) node
  (let ((op (head x)))
    (cond
      ((or (= (tag x) "\"") (integer? (tag x))) x)
      ((not (group? x))
       (let ((b (lookup env (tag x)))) (bp-expect (found b)) (at b 0)))
      ((or (= op "let") (= op "let*"))
       (let ((next (copy env)))
         (each (at x 1) (lambda ((p node)) unit
           (let ((v (bp-eval (if (= op "let") env next) (at p 1))))
             (push! next (one (head p) v)))))
         (bp-eval next (at x 2))))
      ((= op "if") (bp-eval env (at x (if (= (pos (bp-eval env (at x 1))) 1) 2 3))))
      ((= op "cond")
       (let ((p (iv-num 1)))
         (while (and (< (pos p) (size x))
                     (/= (head (at x (pos p))) "else")
                     (= (pos (bp-eval env (at (at x (pos p)) 0))) 0))
           (tick p))
         (bp-expect (and (< (pos p) (size x)) (= (size (at x (pos p))) 2)))
         (bp-eval env (at (at x (pos p)) 1))))
      ((or (= op "and") (= op "or"))
       (let* ((p (iv-num 1)) (goal (if (= op "or") 1 0)))
         (while (and (< (pos p) (size x)) (/= goal (pos (bp-eval env (at x (pos p)))))) (tick p))
         (iv-num (if (< (pos p) (size x)) goal (- 1 goal)))))
      ((= op "not") (iv-num (- 1 (pos (bp-eval env (at x 1))))))
      (else
        (bp-expect (>= (size x) 3))
        (let ((a (bp-eval env (at x 1))) (b (bp-eval env (at x 2))))
          (cond ((= op "byte-at")
                 (bp-expect (and (= (tag a) "input") (= (tag b) "index"))) (at a 0))
                ((= op "slice")
                 (let ((end (bp-eval env (at x 3))))
                   (if (= (tag a) "input")
                     (progn (bp-expect (and (= (tag b) "index") (= (tag end) "next"))) (node "octet"))
                     (progn
                       (bp-expect (and (= (tag a) "\"") (>= (pos b) 0) (<= (pos b) (pos end))
                                       (<= (pos end) (bytes (get a 0)))))
                       (one "\"" (node (slice (get a 0) (pos b) (pos end))))))))
                (else (bp-expect (= (size x) 3)) (bp-pair op a b))))))))
(defun bp-verify ((rules node) (x node) (src str) (idx str) (acc str)) unit
  (let* ((input (iv-num 0)) (env (add (two "" (one src (one "input" (share input)))
                                      (one idx (node "index"))) (one acc (node "prefix")))))
    (bp-expect (= (size rules) 256))
    (fold (i 0 256) (k 0)
      (move input i)
      (let ((value (bp-eval env x)) (rule (at rules i)))
        (bp-expect (or (not (found rule)) (= (tag rule) (decimal i))))
        (bp-expect (and (= (tag value) "prefix") (<= (size value) 1)))
        (bp-expect
          (cond ((= (size value) 0) (and (found rule) (= (get rule 0) "")))
                ((= (get value 0) "octet") (not (found rule)))
                (else (and (found rule) (= (get value 0) "\"")
                           (= (get rule 0) (get (at value 0) 0)) (<= (bytes (get rule 0)) 255))))) 0))
    (progn0)))

; Decode the actual words between the branch and the runtime service.
; Check offsets and bytes separately from the source-level evaluator.
(defun bp-decode ((code node) (skip i64) (rules node)) unit
  (let* ((base (+ skip 1)) (limit (* 4 (- (size code) base))) (off (iv-num 1024)))
    (bp-expect (and (= (get code (- skip 1)) "268435522")
                    (= (pos (at code skip)) (+ 335544320 (- (size code) skip)))
                    (>= limit 1024) (<= limit 66304)))
    (fold (i 0 256) (k 0)
      (let ((row (at rules i)) (word (pos (at code (+ base i)))))
        (if (not (found row)) (bp-expect (= word 0))
          (let* ((n (logand word 255)) (start (shr word 8)) (s (get row 0)))
            (bp-expect (and (= start (pos off)) (= n (bytes s)) (<= (+ start n) limit)))
            (fold (j 0 n) (ignored 0)
              (let* ((p (+ start j)) (w (pos (at code (+ base (shr p 2))))))
                (bp-expect (= (logand (shr w (* (logand p 3) 8)) 255) (byte-at s j))) 0))
            (move off (+ start n)))) 0))
    (bp-expect (< (- limit (pos off)) 4))))
(defun bp-report ((policy node) (id str) (path str) (row node)) unit
  (let* ((why (get row 1)) (ok (= why "checked")) (data (node "")))
    (put data "{\"rule\":\"bytes.table\",\"rule_version\":1")
    (put data (cat4 ",\"path\":" (va-quote path) ",\"region\":" (va-quote id)))
    (put data (cat4 ",\"decision\":" (va-quote (if ok "accepted" "fallback")) ",\"reason\":" (va-quote why)))
    (put data (cat4 ",\"matched\":" (va-bool ok) ",\"authorized\":" (va-bool ok)))
    (put data (cat4 ",\"emitted\":" (va-bool ok) ",\"selected\":" (va-quote (if ok "table" "original"))))
    (put data ",\"executed\":\"unknown\",\"numerics\":\"bitexact\",\"arithmetic\":\"unsigned-byte\"")
    (put data (if ok ",\"inputs_checked\":256,\"checks\":[{\"scope\":\"application\",\"method\":\"exhaustive\",\"status\":\"pass\"},{\"scope\":\"lowering\",\"method\":\"structural\",\"status\":\"pass\"}]}"
                     ",\"inputs_checked\":0,\"checks\":[]}"))
    (put (at policy 2) (join data ""))))
; Pass a read-only table in the code section. Entry zero means identity,
; otherwise the upper 24 bits are the byte offset and the low byte is
; the replacement length. The table and data occupy at most 66304 bytes.
(defun ao-byte-table ((f node) (rules node) (src node) (acc node)) unit
  (let ((data (node "")) (offset (node "1024")))
    (arm-addr f 0 (tag acc)) (arm-addr f 1 (tag src))
    (arm-word f 268435522) ; adr x2, .+8
    (let ((skip (arm-hole f)))
      (fold (j 0 256) (k 0)
        (let ((row (at rules j)))
          (if (found row)
            (let ((n (bytes (get row 0))))
              (arm-word f (+ (shl (pos offset) 8) n))
              (move offset (+ (pos offset) n)) (push! data (at row 0)))
            (arm-word f 0)) 0))
      (let ((s (join data "")))
        (fold (j 0 (/ (+ (bytes s) 3) 4)) (k 0)
          (arm-word f (fold (b 0 4) (w 0)
            (let ((v (peek s (+ (* j 4) b)))) (if (< v 0) w (+ w (shl v (* 8 b))))))) 0))
      (arm-here f skip)
      (bp-decode (at f 3) skip rules))
    (arm-service f (- (size (at (at (at f 0) 6) 0)) 1))))
(defun ao-byte-fold ((f node) (x node) (start i64) (i node) (hi node) (acc node)) unit
  (let ((range (at x 1)) (seed (at x 2)))
    (when (and (= (size x) (+ 1 start)) (= (size (at (at f 0) 4)) 0)
               (= (get range 1) "0") (iv-arity (at range 2) "bytes" 1)
               (= (get seed 1) "\"") (= (get (at seed 1) 0) ""))
      (let* ((src (get (at range 2) 1)) (binding (lookup (scope f) src)))
        (when (and (found binding) (= (get (at binding 0) 0) "str")
                   (/= src (head range)) (/= src (head seed)))
          (let* ((mode (at (at (at f 0) 6) 2)) (policy (if (> (size mode) 4) (at mode 4) (missing)))
                 (disabled (and (ag-active policy) (found (lookup (at policy 1) "bytes.table"))))
                 (rules (if disabled (missing) (ao-byte-rules (at x start) src (head range) (head seed)))))
            (when (found rules)
              (bp-verify rules (at x start) src (head range) (head seed))
              (ao-byte-table f rules (at binding 0) acc)
              (arm-copy f i hi))
            (when (found policy)
              (push! (at policy 3) (two "bytes.table" (at x start)
                   (node (cond (disabled "disabled") ((found rules) "checked") (else "unsupported"))))))))))))
(defun ao-fold ((f node) (step node) (idx node) (hi node) (acc node) (begin i64)) unit
  (let* ((mode (at (at (at f 0) 6) 2))
         (interval (and (> (size mode) 0) (same-node? step (at mode 0))))
         (c (add (two "240" (node "") f) (node (if interval "interval" "scalar"))))
         (rows (and interval (= (get mode 1) "3")))
         (env (node "")))
    (when rows (push! c (share step)))
    (when (and interval (> (size mode) 2) (= (get mode 2) "2")) (put (at c 2) "dual"))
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
          (ao-prefix f begin idx hi acc term interval true (if rows (get (lookup (scope f) "u0") 0) "") step)
          (unless interval (ao-prefix f begin idx hi acc v false false "" step)))))))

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
(defun ao-observed-options ((opts node) (policy node)) node
  (if (and (ag-active policy) (/= (get opts 6) "arm64"))
    (let* ((options (copy opts)) (mode (node (get opts 6))))
      ; No checked interval step exists here. Leave its token empty.
      (fold (i 0 4) (k 0) (push! mode (missing)) 0)
      (push! mode policy) (set-at! options 6 mode) options)
    opts))
(defun ag-export ((src str) (forms node) (opts node) (policy node)) str
  (let ((options (copy opts)) (state (at policy 4)))
    (set-at! options 6 (node "arm64-opt"))
    (set-tag! state "proof_requested") (put state "0")
    (compile-file src forms "emit-proof" (ao-observed-options options policy))
    (let ((records (at policy 3)))
      (require (fold (i 0 (size records)) (yes false)
                 (or yes (= (tag (at records i)) "series.quadratic")))
               "E_UNSUPPORTED: no eligible quadratic series"))
    (iv-observe forms "emit-proof" opts policy (two "unsupported" (missing) (iv-num 0)) true)
    (ag-queries)))
(defun ao-original ((src str) (forms node) (op str) (opts node) (policy node)) str
  ; Defer the request until every source form has been checked. No match
  ; or an inconclusive solver leaves the original image byte-for-byte.
  (let ((state (at policy 4)) (requested (opt-enabled policy "series.quadratic")))
    (when requested (set-tag! state "collect"))
    (let* ((ordinary (compile-file src forms op (ao-observed-options opts policy)))
           (records (at policy 3)))
      (if (and requested (fold (i 0 (size records)) (hit false) (or hit (= (size (at records i)) 12))))
        (progn
          (set-tag! state "pending")
          (if (= (tag (ag-prove policy)) "proved")
            (progn
              (set-at! policy 3 (node ""))
              (compile-file src forms op (ao-observed-options opts policy)))
            ordinary))
        ordinary))))
(defun ao-compile ((src str) (forms node) (op str) (opts node) (policy node)) str
  (let* ((original (ao-original src forms op opts policy))
         (decision (iv-decision forms op opts policy true false false))
         (plan (at decision 0))
         (axis (if (and (opt-enabled policy "interval.axis-cache") (= (tag plan) "project")
                        (= (tag decision) "proved"))
                   (node (if (= (get plan 3) "3") "not_vectorized" "not_rank_three")) (missing)))
         (code (cond ((/= (tag decision) "proved") original)
                     ((= (tag plan) "windows") (win-lower forms op opts plan))
                     (else
                      (let* ((new (copy forms)) (d (iv-version plan)) (fast (at (at (at d 4) 2) 2))
                             (options (copy opts))
                             (mode (add (two "arm64-opt" (at fast 3) (at plan 3)) (iv-num (iv-holes plan)))))
                        (set-at! new 0 d)
                        (set-at! options 1 (node "no"))
                        (when (found axis) (push! mode (share axis)))
                        (set-at! options 6 mode)
                        (compile-file (repl-source new) new op options))))))
    (when (found axis) (push! decision axis))
    (iv-observe forms op opts policy decision false)
    code))
