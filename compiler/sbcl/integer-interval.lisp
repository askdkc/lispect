; SBCL 2.6.11 src/compiler/srctran.lisp. Integer branch of the interval operations.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Endpoints are inclusive. NIL is an unbounded end, MISSING an unknown type.
(defun ix-range ((lo node) (hi node)) node (two "interval" lo hi))
(defun ix-byte ((n node) (signed bool)) node
  (cond ((and (not signed) (or (ci-null n) (= (ci-key n) "*"))) (ix-range (iv-num 0) (ci-nil)))
        ((and signed (or (ci-null n) (= (ci-key n) "*"))) (ix-range (ci-nil) (ci-nil)))
        ((and (dl-number? n) (> (dl-cmp n (iv-num 0)) 0) (<= (dl-cmp n (iv-num 128)) 0))
         (let ((end (dl-pow 2 (if signed (- (pos n) 1) (pos n)))))
           (ix-range (if signed (dl-neg end) (iv-num 0)) (dl-sub end (iv-num 1)))))
        (else (missing))))
(defun ix-integer ((ty node)) node
  (let* ((name (ci-key (sd-first ty))) (arg (ci-first ty 1)))
    (cond ((= name "integer")
           (ix-range (sa-inclusive-bound arg true) (sa-inclusive-bound (ci-first ty 2) false)))
          ((= name "fixnum") (ix-range (node "-4611686018427387904") (node "4611686018427387903")))
          ((= name "bit") (ix-range (iv-num 0) (iv-num 1)))
          ((and (= name "mod") (dl-number? arg) (> (dl-cmp arg (iv-num 0)) 0))
           (ix-range (iv-num 0) (dl-sub arg (iv-num 1))))
          ((and (= name "eql") (dl-number? arg)) (ix-range arg arg))
          ((ci-has " signed-byte unsigned-byte " name) (ix-byte arg (= name "signed-byte")))
          (else (missing)))))
(defun ix-neg-bound ((x node)) node (if (ci-null x) x (dl-neg x)))
(defun ix-neg ((x node)) node (ix-range (ix-neg-bound (at x 1)) (ix-neg-bound (at x 0))))
(defun ix-sum ((a node) (b node)) node
  (if (or (ci-null a) (ci-null b)) (ci-nil) (dl-add a b)))
(defun ix-add ((x node) (y node)) node
  (ix-range (ix-sum (at x 0) (at y 0)) (ix-sum (at x 1) (at y 1))))
(defun ix-sub ((x node) (y node)) node (ix-add x (ix-neg y)))
(defun ix-sign ((x node)) i64
  (cond ((and (dl-number? (at x 0)) (>= (dl-cmp (at x 0) (iv-num 0)) 0)) 1)
        ((and (dl-number? (at x 1)) (<= (dl-cmp (at x 1) (iv-num 0)) 0)) -1)
        (else 0)))
(defun ix-extreme ((a node) (b node) (lower bool)) node
  (cond ((or (ci-null a) (ci-null b)) (ci-nil))
        (lower (dl-min a b)) (else (dl-max a b))))
(defun ix-merge ((x node) (y node)) node
  (ix-range (ix-extreme (at x 0) (at y 0) true) (ix-extreme (at x 1) (at y 1) false)))
(defun ix-product ((a node) (b node)) node
  (cond ((or (= (tag a) "0") (= (tag b) "0")) (iv-num 0))
        ((or (ci-null a) (ci-null b)) (ci-nil))
        (else (dl-mul a b))))
(defun ix-mul ((x node) (y node)) node
  (let ((a (ix-sign x)) (b (ix-sign y)))
    (cond ((= a 0) (ix-merge (ix-mul (ix-range (at x 0) (iv-num 0)) y)
                             (ix-mul (ix-range (iv-num 0) (at x 1)) y)))
          ((= b 0) (ix-mul y x))
          ((< a 0) (ix-neg (ix-mul (ix-neg x) y)))
          ((< b 0) (ix-neg (ix-mul x (ix-neg y))))
          (else (ix-range (ix-product (at x 0) (at y 0)) (ix-product (at x 1) (at y 1)))))))
(defun ix-abs ((x node)) node
  (let ((sign (ix-sign x)))
    (cond ((> sign 0) x) ((< sign 0) (ix-neg x))
          (else (ix-range (iv-num 0) (ix-extreme (ix-neg-bound (at x 0)) (at x 1) false))))))
(defun ix-square ((x node)) node (let ((a (ix-abs x))) (ix-mul a a)))
(defun ix-shift-limit ((n node) (shift node) (outer bool)) node
  (cond ((or (ci-null n) (= (tag n) "0")) n)
        ((and (not (ci-null shift))
              (> (dl-cmp shift (node "-4611686018427387904")) 0)
              (<= (dl-cmp shift (node "4611686018427387903")) 0)
              (or (not outer) (<= (pos shift) 4096)))
         (bn-shift n (dt-min (pos shift) 4096)))
        (outer (ci-nil))
        (else (iv-num (if (dl-neg? (tag n)) -1 0)))))
(defun ix-ash ((x node) (y node)) node
  (let ((lo (at x 0)) (hi (at x 1)) (a (at y 0)) (b (at y 1)))
    (ix-range (if (dl-neg? (tag lo)) (ix-shift-limit lo b true) (ix-shift-limit lo a false))
              (if (dl-neg? (tag hi)) (ix-shift-limit hi a false) (ix-shift-limit hi b true)))))
(defun ix-binary ((op str) (x node) (y node) (same bool)) node
  (cond ((or (not (found x)) (not (found y))) (missing))
        ((= op "+") (ix-add x (if same x y)))
        ((= op "-") (if same (ix-range (iv-num 0) (iv-num 0)) (ix-sub x y)))
        ((= op "*") (if same (ix-square x) (ix-mul x y)))
        ((= op "ash") (ix-ash x y))
        ((ci-has (bx-ops) op) (bx-derive op x y same))
        (else (missing))))
(defun ix-spec ((s node) (x node)) node
  (let ((star (ci-cl-symbol s "*")))
    (dl-pair (ci-cl-symbol s "integer")
             (ci-two (if (ci-null (at x 0)) star (at x 0))
                     (if (ci-null (at x 1)) star (at x 1))))))
(defun ix-lvar ((s node) (v node)) node
  (let ((literal (ir-ref-value (at v 3))))
    (if (and (found literal) (dl-number? literal)) (ix-range literal literal)
      (ix-integer (lt-type s v)))))
(defun ix-unary ((op str) (x node)) node
  (cond ((not (found x)) (missing))
        ((= op "lognot") (bx-complement x))
        ((= op "abs") (ix-abs x))
        ((ci-has " - sb-kernel::%negate " op) (ix-neg x))
        (else (missing))))
(defun ix-known-bounds ((s node) (op str) (args node)) node
  (let ((a (ci-car args)) (b (ci-first args 1)))
    (cond ((not (ir-lvar? a)) (missing))
          ((ci-null (ci-cdr args)) (ix-unary op (ix-lvar s a)))
          ((and (ir-lvar? b) (ci-null (ci-cdr (ci-cdr args))))
           (let ((same (ir-same-ref? (at (ir-principal s a) 3) (at (ir-principal s b) 3))))
             (ix-binary op (ix-lvar s a) (ix-lvar s b) same)))
          (else (missing)))))
(defun ix-derive ((s node) (op str) (call node)) unit
  (when (or (ci-has " + - * ash lognot abs sb-kernel::%negate " op) (ci-has (bx-ops) op))
    (let ((bounds (ix-known-bounds s op (at call 10))))
      (when (and (ci-ok s) (found bounds)) (set-at! call 7 (ix-spec s bounds))))))
