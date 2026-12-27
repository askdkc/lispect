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
  (let* ((expected (join (fold (i 0 9) (s (node "")) (add s (node "sat\nunsat\n"))) "")))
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

