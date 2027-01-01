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
                       (push! out (share v)) (and ok (found v))))))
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
                      (push! out (share v)) (and ok (found v))))))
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
                (rest (share (if left b a))) (c (iv-center (if left a b))))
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
; Count distinct centers only after grouping. The ordinary pass keeps
; its one-exclusion admission bound. A second group is experimental.
(defun iv-groups ((pred node) (maximum i64)) node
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
      (if (and valid (> (size groups) 0) (<= (size groups) 6) (<= holes maximum) (<= maximum 2))
          (two "project" groups guards) (missing)))))
(defun iv-class ((x node)) i64
  (cond ((and (= (head x) "*") (or (= (size x) 3) (= (size x) 4))
              (fold (i 1 (size x)) (ok true) (and ok (iv-side? (at x i)))))
         (- (size x) 1))
        ((not (and (iv-arity x "shl" 2) (= (get x 1) "1"))) 0)
        ((iv-scale (at x 2) 3) 3)
        ((iv-scale (at x 2) 2) 2)
        (else 0)))
(defun iv-match ((d node) (maximum i64)) node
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
              (let* ((pred (iv-coordinate (at test 1) dim)) (plan (iv-groups pred maximum)))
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
; Inclusive endpoints. Each clipped exclusion carries its own
; nonnegative-budget flag. Computing both arms is safe: centers are
; within 2^20, reaches <= 1023 and the column width <= 512. Before
; clipping, even hi-lo+1 fits in a signed word. After clipping each
; length <= 512 and their pairwise sum is at most 1024.
(defun iv-clip ((lo node) (hi node) (cut node)) node
  (add (two "cut" (iv-bin "max" lo (at cut 0)) (iv-bin "min" hi (at cut 1))) (at cut 2)))
(defun iv-cut-length ((cut node)) node
  (iv-if (at cut 2) (iv-length (at cut 0) (at cut 1)) (iv-num 0)))
(defun iv-removed ((lo node) (hi node) (holes node)) node
  (if (= (size holes) 0) (iv-num 0)
    (let* ((first (iv-clip lo hi (at holes 0))) (b (iv-cut-length first)))
      (if (= (size holes) 1) b
        (let* ((second (iv-clip lo hi (at holes 1))) (c (iv-cut-length second))
               (both (iv-both (at first 2) (at second 2)))
               (common (iv-clip (at first 0) (at first 1) (at holes 1)))
               (overlap (iv-if both (iv-length (at common 0) (at common 1)) (iv-num 0))))
          (require (= (size holes) 2) "E_TRANSLATION: unexpected exclusion count")
          (iv-minus (iv-plus b c) overlap))))))
(defun iv-core ((plan node) (end node)) node
  (let* ((groups (at plan 0))
         (bounds (add (two "" (iv-num 0) (iv-minus end (iv-num 1))) (node "enabled")))
         (holes (node "")))
    (fold (i 0 (size groups)) (n 0)
      (let* ((c (iv-key "center" i)) (r (iv-key "reach" i)) (t (iv-key "limit" i))
             (low (iv-minus c r)) (high (iv-plus c r)) (ok (iv-bin ">=" t (iv-num 0))))
        (if (= (get (at groups i) 0) "out")
          (push! holes (add (two "cut" low high) ok))
          (progn
            (set-at! bounds 0 (iv-bin "max" (at bounds 0) low))
            (set-at! bounds 1 (iv-bin "min" (at bounds 1) high))
            (set-at! bounds 2 (iv-both (at bounds 2) ok)))) 0))
    (let* ((lo (at bounds 0)) (hi (at bounds 1)) (full (iv-length lo hi))
           (removed (iv-removed lo hi holes)))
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
      ; Obligation nine proves the *unclamped* column is in [0,side].
      ; Expose that identity in the two-hole Metal expression so the
      ; independent bit-vector checker need not rediscover inclusion-
      ; exclusion through all the unrelated nonlinear definitions.
      (let ((output (cond ((not gpu) (iv-plus (node "total") answer))
                          ((= (iv-holes plan) 2) (iv-bin "max" (iv-num 0) (iv-bin "min" side answer)))
                          (else answer))))
        (iv-bin "let*" bs output)))))
(defun iv-minimum ((i i64)) i64 (if (= i 0) 1 -256))
(defun iv-maximum ((i i64)) i64 (if (= i 0) 9 256))
(defun iv-kernel ((plan node)) node
  (let* ((params (at (at plan 4) 2)) (ps (node "(")) (rank (pos (at plan 3)))
         (kernel (two "(" (node "defkernel") (node "projected"))))
    (fold (i 0 (size params)) (n 0)
      (push! ps (add (two "(" (node (iv-var i)) (node "i32")) (iv-num (iv-minimum i))))
      (push! (at ps i) (iv-num (iv-maximum i))) 0)
    (push! kernel (share ps))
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
(defun iv-candidate ((forms node) (export bool) (maximum i64)) node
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
        (iv-match d maximum) (missing)))
    (missing)))
(defun iv-queries ((plan node)) str (cat (join (iv-proofs plan) "\n") "\n"))

; Partial projection of a causal integer window. The source step is
; retained verbatim: the range proof need only establish that all the
; omitted iterations leave the carry alone. No call or load is moved.
(defun win-input ((env node) (v node)) bool
  (and (not (group? v)) (or (integer? (tag v)) (found (lookup env (tag v))))))
(defun win-total ((env node) (x node)) bool
  (let ((op (head x)))
    (if (not (group? x)) (or (win-input env x) (= (tag x) "true") (= (tag x) "false"))
      (and (or (iv-math? op) (iv-compare? op) (= op "=") (= op "/=")
               (= op "and") (= op "or") (= op "not") (= op "if")
               (= op "shl") (= op "shr") (= op "logand") (= op "logxor") (= op "logior"))
           (fold (i 1 (size x)) (ok true) (and ok (win-total env (at x i))))))))
(defun win-limit ((predicate node) (idx str)) node
  (cond ((and (iv-arity predicate "<=" 2) (= (get predicate 1) idx)) (at predicate 2))
        ((and (iv-arity predicate ">=" 2) (= (get predicate 2) idx)) (at predicate 1))
        (else (missing))))
(defun win-width ((predicate node) (idx str) (row node)) node
  (let* ((lt (iv-arity predicate "<" 2))
         (diff (if (= (size predicate) 3) (at predicate (if lt 1 2)) (missing))))
    (if (and (or lt (iv-arity predicate ">" 2)) (iv-arity diff "-" 2)
             (= (get diff 1) (tag row)) (= (get diff 2) idx))
      (at predicate (if lt 2 1)) (missing))))
(defun win-match ((env node) (x node)) node
  (let* ((range (at x 1)) (seed (at x 2)) (body (at x 3))
         (idx (head range)) (carry (head seed)) (yes (if (iv-arity body "if" 3) (at body 2) (missing)))
         (in (add (add (copy env) (node idx)) (node carry))))
    (if (and (iv-arity x "fold" 3) (= (get range 1) "0") (win-input env (at range 2))
             (win-input env (at seed 1)) (iv-arity body "if" 3) (= (get body 3) carry)
             (iv-arity yes "+" 2) (or (= (get yes 1) carry) (= (get yes 2) carry))
             (iv-fits body (node "512")) (win-total in body))
      (let ((terms (node "")) (pair (missing)))
        (iv-flatten (at body 1) "and" terms)
        (each terms (lambda ((test node)) unit
          (let ((row (win-limit test idx)))
            (when (and (not (found pair)) (win-input env row) (/= (tag row) idx) (/= (tag row) carry))
              (each terms (lambda ((other node)) unit
                (let ((w (win-width other idx row)))
                  (when (and (not (found pair)) (win-input env w) (/= (tag w) idx) (/= (tag w) carry))
                    (set-tag! pair "window")
                    (push! pair (share x)) (push! pair (share row)) (push! pair (share w))))))))))
        pair)
      (missing))))

; Walk only typed i64 functions and single-expression integer fold
; bodies. An outer fold introduces its own index and immutable current
; carry. Their names cannot stand for an inner induction variable.
(defun win-discover ((out node) (env node) (x node)) unit
  (when (iv-arity x "fold" 3)
    (let ((plan (win-match env x)))
      (if (found plan) (push! out plan)
        (when (and (win-input env (at (at x 2) 1)) (win-input env (at (at x 1) 1))
                   (win-input env (at (at x 1) 2)))
          (let ((inner (copy env)))
            (put inner (head (at x 1))) (put inner (head (at x 2)))
            (win-discover out inner (at x 3))))))))
(defun win-plans ((forms node)) node
  (let ((out (node "windows")))
    (each forms (lambda ((d node)) unit
      (when (and (iv-arity d "defun" 4) (= (get d 3) "i64"))
        (let* ((env (node "")) (ps (at d 2))
               (ints (fold (i 0 (size ps)) (ok true)
                       (put env (head (at ps i))) (and ok (= (get (at ps i) 1) "i64")))))
          (when ints (win-discover out env (at d 4)))))))
    (if (> (size out) 0) out (missing))))
(defun win-plan ((plans node) (x node)) node
  (fold (i 0 (size plans)) (found-plan (missing))
    (if (same-node? x (at (at plans i) 0)) (at plans i) found-plan)))

; Universal, shared by every checked occurrence in the module. Use an
; arbitrary residual Boolean, including the case of a reused document ID.
(defun win-queries () str
  (let* ((qs (node ""))
         (defs "(set-logic QF_BV)
(define-sort W () (_ BitVec 64))
(declare-const n W) (declare-const i W) (declare-const j W) (declare-const w W)
(declare-const residual Bool)
(define-fun zero () W (_ bv0 64))
(define-fun one () W (_ bv1 64))
(define-fun back () W (bvsub w one))
(define-fun lo () W (ite (bvslt i back) zero (bvsub i back)))
(define-fun hi () W (bvadd i one))
(define-fun inside () Bool (and (bvsle lo j) (bvslt j hi)))
(define-fun keep () Bool (and (bvsle j i) (bvslt (bvsub i j) w) residual))")
         (guard "(and (bvsge i zero) (bvslt i n) (bvsgt w zero))")
         (domain (cat3 "(and " guard " (bvsge j zero) (bvslt j n))")))
    (iv-proof qs "signed bounds and exact upper successor" defs guard
      "(and (bvsge lo zero) (bvsle lo i) (bvsgt hi i) (bvsle hi n)
            (= ((_ sign_extend 1) hi) (bvadd ((_ sign_extend 1) i) (_ bv1 65))))")
    (iv-proof qs "exact distance, width decrement and lower endpoint" defs domain
      "(and (= ((_ sign_extend 1) (bvsub i j)) (bvsub ((_ sign_extend 1) i) ((_ sign_extend 1) j)))
            (= ((_ sign_extend 1) back) (bvsub ((_ sign_extend 1) w) (_ bv1 65)))
            (= ((_ sign_extend 1) (bvsub i back)) (bvsub ((_ sign_extend 1) i) ((_ sign_extend 1) back))))")
    (iv-proof qs "every accepted source index lies in the window" defs domain "(=> keep inside)")
    (iv-proof qs "membership throughout the window keeps the residual" defs domain
      "(= keep (and inside residual))")
    (cat (join qs "\n") "\n")))

; Independent source-to-role check. Only descend through conjuncts.
; In particular a match inside an OR is not sufficient.
(defun win-conjunct ((test node) (a node) (b node)) bool
  (if (= (head test) "and")
    (fold (k 1 (size test)) (ok false) (or ok (win-conjunct (at test k) a b)))
    (or (iv-same test a) (iv-same test b))))
(defun win-validate ((plan node) (out node)) unit
  (let* ((x (at plan 0)) (row (at plan 1)) (w (at plan 2)) (r (at x 1)) (j (at r 0))
         (n (at r 2)) (a (at (at x 2) 0)) (step (at x 3)) (test (at step 1))
         (d (iv-bin "-" row j)) (zero (iv-num 0)) (one0 (iv-num 1))
         (back (iv-bin "-" w one0)) (guard (at out 1)) (fast (at out 2)) (range (at fast 1))
         (err "E_TRANSLATION: residual window changed"))
    (require (and (iv-arity x "fold" 3) (= (get r 1) "0") (iv-arity step "if" 3)
                  (= (get step 3) (tag a)) (/= (tag row) (tag a)) (/= (tag row) (tag j))
                  (/= (tag w) (tag a)) (/= (tag w) (tag j))
                  (win-conjunct test (iv-bin "<=" j row) (iv-bin ">=" row j))
                  (win-conjunct test (iv-bin "<" d w) (iv-bin ">" w d))) err)
    (require (and (iv-arity out "if" 3) (same-node? (at out 3) x)
                  (iv-arity guard "and" 3) (iv-same (at guard 1) (iv-bin ">=" row zero))
                  (iv-same (at guard 2) (iv-bin "<" row n)) (iv-same (at guard 3) (iv-bin ">" w zero))
                  (iv-arity fast "fold" 3) (= (size range) 3) (same-node? (at range 0) j)
                  (iv-same (at range 1) (iv-if (iv-bin "<" row back) zero (iv-bin "-" row back)))
                  (iv-same (at range 2) (iv-bin "+" row one0))
                  (same-node? (at fast 2) (at x 2)) (same-node? (at fast 3) step)) err)))
(defun win-version ((plan node)) node
  (let* ((x (at plan 0)) (i (at plan 1)) (w (at plan 2)) (r (at x 1))
         (guard (add (iv-both (iv-bin ">=" i (iv-num 0)) (iv-bin "<" i (at r 2)))
                     (iv-bin ">" w (iv-num 0))))
         (back (iv-minus w (iv-num 1)))
         (lo (iv-if (iv-bin "<" i back) (iv-num 0) (iv-bin "-" i back)))
         (narrow (add (two "(" (at r 0) lo) (iv-bin "+" i (iv-num 1))))
         (fast (copy x)))
    (set-at! fast 1 narrow)
    (let ((out (iv-if guard fast x))) (win-validate plan out) out)))
(defun win-replace ((plans node) (x node) (changed node)) node
  (let ((plan (win-plan plans x)))
    (cond ((found plan) (tick changed) (win-version plan))
          ((iv-arity x "fold" 3)
           (let ((out (copy x))) (set-at! out 3 (win-replace plans (at x 3) changed)) out))
          (else x))))
(defun win-lower ((forms node) (op str) (opts node) (plans node)) str
  (let ((out (copy forms)) (changed (iv-num 0)))
    (fold (i 0 (size forms)) (k 0)
      (let ((d (at forms i)))
        (when (iv-arity d "defun" 4)
          (let ((copy-d (copy d)))
            (set-at! copy-d 4 (win-replace plans (at d 4) changed))
            (set-at! out i copy-d))) 0))
    (require (= (pos changed) (size plans)) "E_TRANSLATION: window plan not tied to its source")
    (let* ((text (repl-source out)) (code (compile-file text out op (copy opts))))
      (if (= op "optimize") text code))))
; Per-request optimizer policy. The tag is a fresh report pathname.
; Never extend compiler-options: its eighth slot conveys authority to
; lower one particular checked loop to narrow arithmetic.
(defun opt-policy () node
  (add (add (add (two "" (node "") (node "")) (node "")) (node "")) (node "pending")))
(defun opt-series ((rule str)) bool
  (or (= rule "series.affine") (= rule "series.quadratic") (= rule "series.cubic")))
(defun opt-known ((rule str)) bool
  (or (= rule "interval.two-exclusions") (= rule "window.residual")
      (= rule "interval.axis-cache") (= rule "bytes.table") (opt-series rule)))
(defun opt-enabled ((policy node) (rule str)) bool
  (found (lookup (at policy 0) rule)))
(defun opt-select ((policy node) (flag str) (value str)) unit
  (let* ((i (if (= flag "--opt-in") 0 1)) (list0 (at policy i)))
    (require (not (found (lookup (at policy (- 1 i)) value))) "E_USAGE: conflicting rule selection")
    (unless (found (lookup list0 value)) (put list0 value))))
(defun opt-choice ((policy node) (flag str) (value str)) unit
  (require (and (/= value "") (not (begins value "-")) (not (repl-contains value "\n"))
                (not (repl-contains value "\r"))) "E_USAGE: invalid optimizer option value")
  (if (= flag "--opt-report")
    (progn (require (not (found policy)) "E_USAGE: duplicate --opt-report") (set-tag! policy value))
    (progn
      (require (opt-known value) (cat "E_USAGE: unknown optimization rule " value))
      (opt-select policy flag value))))
(defun opt-parent ((path str)) str
  (let* ((start (fold (i 0 (bytes path)) (n 0) (if (= (peek path i) 47) (+ i 1) n)))
         (parent (console "realpath" (if (= start 0) "." (slice path 0 start)))))
    (require (and (< start (bytes path)) (/= parent "") (= (console "file-kind" parent) "directory"))
             "E_USAGE: expected an existing output directory")
    (lower (cat3 parent "/" (slice path start (bytes path))))))
(defun opt-check ((policy node) (op str) (src str) (out str) (foreign bool) (mode str) (shared bool)) unit
  (when (or (found policy) (> (size (at policy 0)) 0) (> (size (at policy 1)) 0))
    (require (and (not foreign) (not (mlx-command?))
                  (or (= op "build") (= op "run") (= op "emit-c") (= op "optimize")
                      (= op "emit-proof") (= op "emit-kernel") (= op "emit-metal") (= op "emit-metal-host")))
             "E_USAGE: optimizer options require a Lispect compilation or export")
    (when (> (size (at policy 0)) 0)
      (require (and (not shared) (/= mode "arm64"))
               "E_USAGE: incompatible optimization mode")
      (each (at policy 0) (lambda ((rule node)) unit
        (if (or (opt-series (tag rule)) (= (tag rule) "bytes.table"))
          (require (or (= mode "arm64-opt") (= mode "arm64-no-interval")
                       (and (= op "emit-proof") (= (tag rule) "series.quadratic")))
                   "E_USAGE: series selection requires optimized ARM64")
          (require (and (/= mode "off") (/= mode "arm64-no-interval"))
                   "E_USAGE: interval optimization is disabled"))))
      (when (opt-enabled policy "interval.axis-cache")
        (require (= mode "arm64-opt") "E_USAGE: interval.axis-cache requires optimized ARM64"))
      (when (opt-enabled policy "window.residual")
        (require (not (or (= op "emit-kernel") (begins op "emit-metal")))
                 "E_USAGE: window.residual requires a CPU target")))
    (when (found policy)
      (let ((path (tag policy)))
        (require (and (<= (bytes path) 4095) (/= path src) (= (console "file-kind" path) ""))
                 "E_USAGE: --opt-report requires a new file, distinct from the source")
        (let ((dest (opt-parent path)))
          (require (or (/= op "build") (and (/= out "") (/= dest (opt-parent out))))
                   "E_USAGE: report and build destinations must differ"))))))
(defun opt-target ((op str) (opts node)) str
  (cond ((begins (get opts 6) "arm64") "lispect/arm64")
        ((or (= op "emit-metal") (= op "emit-metal-host") (= op "emit-kernel")) "lispect/metal")
        ((= op "emit-proof") "lispect/smt")
        ((= op "optimize") "lispect/source")
        (else "lispect/c")))
(defun opt-find-folds ((x node) (prefix str) (out node) (counter node)) unit
  (when (and (group? x) (/= (head x) "quote"))
    (when (and (= (head x) "fold") (>= (size x) 4))
      (push! out (one (cat3 prefix "/fold-" (tag counter)) x)) (tick counter))
    (each x (lambda ((term node)) unit (opt-find-folds term prefix out counter)))))
(defun opt-regions ((forms node)) node
  (let ((out (node "")) (index (iv-num 0)) (script (iv-num 0)))
    (each forms (lambda ((form node)) unit
      (if (= (head form) "defun")
        (progn
          (opt-find-folds (at form 4) (cat "function-" (tag index)) out (iv-num 0))
          (tick index))
        (opt-find-folds form "script" out script))))
    (when (= (size out) 0) (put out "module"))
    out))
(defun opt-write ((policy node)) unit
  (let ((rows (at policy 2)))
    (require (> (size rows) 0) "E_TRANSLATION: empty optimization report")
    (let ((json (cat3 "{\"schema\":1,\"regions\":[" (join rows ",") "]}\n")))
      (require (= (console "write-text-new" (cat3 (tag policy) "\n" json)) (decimal (bytes json)))
               "E_BUILD: cannot publish optimization report"))))

; Each successful pair establishes that the premises are satisfiable
; and the negated property is not. An exact byte comparison, including
; the last newline, is the only authorization. Prefix counts are for
; diagnostics and cannot grant permission.
(defun iv-authorized ((answers str)) bool
  (= answers (fold (i 0 9) (s "") (cat s "sat\nunsat\n"))))
(defun opt-passed ((answers str) (required i64)) i64
  (fold (i 0 required) (n 0)
    (if (and (= i n) (>= (bytes answers) (* 10 (+ 1 i)))
             (= (slice answers (* 10 i) (* 10 (+ 1 i))) "sat\nunsat\n")) (+ n 1) n)))
(defun iv-refusal ((answers str) (n i64)) str
  (let* ((offset (* n 10)) (rest (slice answers offset (bytes answers))))
    (cond ((begins rest "sat\nsat\n") "counterexample")
          ((begins rest "unsat\n") "inconsistent_premise")
          ((repl-contains rest "unknown") "solver_unknown")
          (else "invalid_solver_response"))))
(defun iv-holes ((plan node)) i64
  (if (/= (tag plan) "project") 0
    (fold (i 0 (size (at plan 0))) (n 0) (+ n (if (= (get (at (at plan 0) i) 0) "out") 1 0)))))
(defun iv-decision ((forms node) (op str) (opts node) (policy node) (arm bool) (strict bool) (export bool)) node
  (let* ((mode (get opts 6))
         (active (or strict (and (/= mode "off") (/= mode "arm64-no-interval") (/= mode "arm64")
                           (or (= op "build") (= op "run") (= op "emit-c")))))
         ; A report may identify a disabled form without authorizing
         ; it. The gate below precedes proof generation and lowering.
         (maximum (if (or (found policy) (opt-enabled policy "interval.two-exclusions")) 2 1))
         (project (cond ((not active) (missing))
                     ((not arm) (iv-candidate forms export maximum))
                     ((and (> (size forms) 0) (<= (size forms) 2)
                           (or (= (size forms) 1) (not (repl-definition? (at forms 1)))))
                      (iv-candidate (one "(" (at forms 0)) false maximum))
                     (else (missing))))
         (plan (if (and active (not export) (not (found project))
                        (or (found policy) (opt-enabled policy "window.residual")))
                    (win-plans forms) project))
         (window (= (tag plan) "windows"))
         (rule (if window "window.residual" "interval.two-exclusions"))
         (why (cond ((= mode "arm64") "reference") ((not active) "disabled")
                    ((not (found plan)) "unsupported")
                    ((and (or window (= (iv-holes plan) 2)) (not (opt-enabled policy rule)))
                     (if (found (lookup (at policy 1) rule)) "disabled" "opt_in_required"))
                    ((= op "emit-proof") "proof_requested") (else "check")))
         (queries (if (or (= why "check") (= why "proof_requested"))
                      (if window (win-queries) (iv-queries plan)) ""))
         (answers (if (= why "check") (probe-z3 queries) ""))
         (passed (opt-passed answers (if window 4 9)))
         (reason (if (/= why "check") why
                   (if (if window (= answers (fold (i 0 4) (s "") (cat s "sat\nunsat\n")))
                                  (iv-authorized answers))
                     "proved" (iv-refusal answers passed)))))
    (add (two reason plan (iv-num passed)) (node queries))))
(defun opt-status ((why str)) str
  (cond ((= why "proved") "pass")
        ((or (= why "counterexample") (= why "inconsistent_premise")) "fail")
        ((or (= why "solver_unknown") (= why "invalid_solver_response")) "unknown")
        (else "not_run")))
(defun opt-record ((policy node) (region str) (path str) (rule str) (why str)
                    (matched bool) (passed i64) (strict bool) (axis str)) unit
  (let* ((cached (= axis "cached")) (projected (= why "proved"))
         (ok (and projected (or (= axis "") cached)))
         (proof (= why "proof_requested")) (window (= rule "window.residual"))
         (status (opt-status why)) (decision (cond (ok "accepted") (proof "export")
                          (strict "rejected") (else "fallback")))
         (choice (cond (cached "axis-cache") (projected (if window "window" "interval"))
                       (proof "proof") (strict "none") (else "original")))
         (json (node "")))
    (put json (cat3 "{\"rule\":" (va-quote (if (= axis "") rule "interval.axis-cache")) ",\"rule_version\":1"))
    (when (/= axis "")
      (put json (cat ",\"base_rule\":" (va-quote rule)))
      (when cached (put json ",\"axis\":\"x\",\"table_bytes\":2048,\"minimum_side\":4")))
    (put json (cat4 ",\"path\":" (va-quote path) ",\"region\":" (va-quote region)))
    (put json (cat4 ",\"decision\":" (va-quote decision) ",\"reason\":"
                    (va-quote (if (or cached (= axis "")) why axis))))
    (put json (cat4 ",\"matched\":" (va-bool (and matched (or cached (= axis "")))) ",\"authorized\":" (va-bool ok)))
    (put json (cat4 ",\"emitted\":" (va-bool ok) ",\"selected\":" (va-quote choice)))
    (put json ",\"executed\":\"unknown\",\"numerics\":\"bitexact\",\"arithmetic\":\"i64-wrap\"")
    (when matched (put json ",\"domain\":\"signed-half-open\",\"step\":1,\"order\":\"ascending\""))
    (put json (if window ",\"guard\":{\"row\":\"0<=i<n\",\"width\":\"w>0\",\"residual\":\"original\"}"
                        ",\"guard\":{\"bits\":[1,9],\"parameters\":[-256,256]}"))
    (put json (cat4 ",\"obligations\":{\"expected\":" (if window "4" "9") ",\"passed\":" (cat (decimal passed) "}")))
    (put json (cat3 ",\"checks\":[{\"scope\":\"source_to_plan\",\"method\":\"structural\",\"status\":"
                    (va-quote (if matched "pass" "not_run")) "}"))
    (put json (cat3 ",{\"scope\":\"application\",\"method\":\"smt\",\"status\":" (va-quote status) "}"))
    (put json (cat3 ",{\"scope\":\"lowering\",\"method\":\"structural\",\"status\":"
                    (va-quote (if ok "pass" "not_run")) "}"))
    (put json ",{\"scope\":\"machine_code\",\"method\":\"tested\",\"status\":\"not_run\",\"reason\":\"compile_only\"}]")
    (put json (cat3 ",\"trusted\":[\"source-recognizer\",\"range-analysis\",\"z3\","
               (va-quote (cond ((= path "lispect/arm64") "arm64-emitter")
                               ((= path "lispect/metal") "metal-emitter")
                               (window "window-lowering") (else "interval-lowering"))) "]}"))
    (put (at policy 2) (join json ""))))
(defun iv-observe ((forms node) (op str) (opts node) (policy node) (decision node) (strict bool)) unit
  (when (found policy)
    (let* ((plan (at decision 0)) (path (opt-target op opts)) (window (= (tag plan) "windows"))
           (rule (cond ((or window (and (not (found plan)) (opt-enabled policy "window.residual")))
                        "window.residual")
                       ((or (= (iv-holes plan) 2)
                            (and (not (found plan)) (opt-enabled policy "interval.two-exclusions")))
                        "interval.two-exclusions")
                       (else "interval.projection"))))
      (each (opt-regions forms) (lambda ((region node)) unit
        (let* ((first (if window (found (win-plan plan (at region 0)))
                           (or (not (found plan)) (= (tag region) "function-0/fold-0"))))
               (series (if (and (not (and first (found plan))) (> (size region) 0))
                         (ag-find policy (at (at region 0) 3)) (missing))))
          (if (found series)
            (if (= (tag series) "bytes.table")
              (bp-report policy (tag region) path series)
              (ag-report policy (tag region) path series))
            (opt-record policy (tag region) path rule (if first (tag decision) "unsupported")
                        (and first (found plan)) (if first (pos (at decision 1)) 0) strict
                        (if (and first (> (size decision) 3)) (get decision 3) ""))))))
      (opt-write policy))))
(defun iv-dispatch ((src str) (forms node) (op str) (opts node) (policy node)) str
  (if (and (= op "emit-proof") (opt-enabled policy "series.quadratic"))
    (ag-export src forms opts policy)
    (iv-source src forms op opts policy)))
(defun iv-source ((src str) (forms node) (op str) (opts node) (policy node)) str
  (let* ((ordinary (compile-file src forms op opts))
         (export (or (= op "emit-metal") (= op "emit-metal-host") (= op "emit-kernel")))
         (strict (or export (= op "emit-proof") (= op "optimize")))
         (decision (iv-decision forms op opts policy false strict export)) (plan (at decision 0))
         (code (cond
           ((= (tag decision) "proof_requested") (get decision 2))
           ((/= (tag decision) "proved") ordinary)
           ((= (tag plan) "windows") (win-lower forms op opts plan))
           (export
            (let* ((kernel (iv-kernel plan)) (text (gpu-compile (one "(" kernel) op opts)))
              (if (= op "emit-kernel") (iv-text kernel) text)))
           (else
            (let* ((optimized (copy-env forms)))
              (set-at! optimized 0 (iv-version plan))
              (let* ((text (join-forms optimized)) (lower-opts (copy-env opts))
                     (cleared (set-at! lower-opts 1 (node "no")))
                     (version (at (at optimized 0) 4)) (fast-fold (at (at version 2) 2))
                     (authorized (push! lower-opts (at fast-fold 3)))
                     (text-code (compile-file text optimized op lower-opts)))
                (if (= op "optimize") text text-code)))))))
    (iv-observe forms op opts policy decision strict)
    (when (and strict (/= (tag decision) "proved") (/= (tag decision) "proof_requested"))
      (if (= (opt-status (tag decision)) "not_run")
        (error "E_UNSUPPORTED: no eligible pure interval reduction")
        (error "E_PROOF: interval rewrite not established")))
    code))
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
    (let* ((core (iv-core plan (node "side"))) (actual (iv-recover (at step 2) temps)))
      (if (and gpu (= (iv-holes plan) 2))
        (progn
          ; Recover and compare the operand before checking the
          ; independently justified identity at the Metal boundary.
          (require (and (iv-arity actual "max" 2) (= (get actual 1) "0")
                        (iv-arity (at actual 2) "min" 2) (= (get (at actual 2) 1) "side")) check)
          (require (iv-same (at (at actual 2) 2) core) check))
        (require (iv-same actual (if gpu core (iv-bin "+" (node "total") core))) check)))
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
    (require (and (iv-arity output "defun" 4) (= (get output 1) (get d 1))
                  (iv-same (at output 2) ps) (= (get output 3) "i64")
                  (iv-arity choice "if" 3) (iv-same (at d 4) (at choice 3))
                  (iv-arity bounds "and" (* 2 (size ps))) (iv-arity fast "let" 2)
                  (= (size params) (size ps)) (iv-arity loop "fold" 3)
                  (= (get r 0) "gid") (= (get r 1) "0") (= (iv-text (at loop 2)) "(total 0)"))
      error-text)
    (iv-check-grid plan (at r 2))
    (iv-checked-step plan (at loop 3) false)
    (fold (i 0 (size ps)) (n 0)
      (let ((param (at (at ps i) 0)))
        (require (and (iv-same (at params i) (iv-binding (iv-var i) param))
                      (iv-same (at bounds (+ 1 (* 2 i))) (iv-bin ">=" param (iv-num (if (= i 0) 1 -256))))
                      (iv-same (at bounds (+ 2 (* 2 i))) (iv-bin "<=" param (iv-num (if (= i 0) 9 256)))))
          error-text) 0))
    (progn0)))

