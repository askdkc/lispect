; SBCL 2.6.11 src/compiler/bitops-derive-type.lisp and srctran.lisp.
; Derived from CMUCL, Carnegie Mellon University, public domain.
; Without warranty. See COPYING and CREDITS.
(defun bx-len ((x node)) i64 (bn-length (sp-words x)))
(defun bx-width ((x node)) i64
  (if (or (ci-null (at x 0)) (ci-null (at x 1))) -1
    (dt-max (bx-len (at x 0)) (bx-len (at x 1)))))
(defun bx-positive? ((x node)) bool (and (dl-number? (at x 0)) (not (dl-neg? (get x 0)))))
(defun bx-negative? ((x node)) bool (dl-neg? (get x 1)))
(defun bx-not ((x node)) node (if (ci-null x) x (dl-neg (sp-inc-int x))))
(defun bx-complement ((x node)) node (ix-range (bx-not (at x 1)) (bx-not (at x 0))))
(defun bx-zeroes ((n i64)) node (bn-shift (iv-num -1) n))
(defun bx-ones ((n i64)) node (bx-not (bx-zeroes n)))
(defun bx-and ((a node) (b node)) node (sp-op2 "logand" a b))
(defun bx-or ((a node) (b node)) node (sp-op2 "logior" a b))
(defun bx-diff ((a node) (b node)) i64 (bx-len (sp-op2 "logxor" a b)))
(defun bx-common ((mask node) (a node) (c node)) node
  (let ((index (bx-len (bx-or mask (bx-or a c)))))
    (bx-and (bx-and a c) (bx-zeroes (- index 1)))))
(defun bx-and-max ((b node) (d node) (i i64) (j i64)) node
  (let ((ix (bx-len (bx-and (bx-ones i) (sp-op2 "logandc2" b d))))
        (iy (bx-len (bx-and (bx-ones j) (sp-op2 "logandc2" d b)))))
    (cond ((= ix iy) (bx-and b d))
          ((> ix iy) (bx-and (bx-or b (bx-ones (- ix 1))) d))
          (else (bx-and (bx-or d (bx-ones (- iy 1))) b)))))
(defun bx-and-unsigned ((x node) (y node)) node
  (let* ((a (at x 0)) (b (at x 1)) (c (at y 0)) (d (at y 1))
         (i (bx-diff a b)) (j (bx-diff c d)))
    (ix-range (bx-common (bx-zeroes (dt-max i j)) a c) (bx-and-max b d i j))))
(defun bx-or-min ((a node) (c node) (i i64) (j i64)) node
  (let ((ix (bx-len (bx-and (bx-ones i) (sp-op2 "logandc1" a c))))
        (iy (bx-len (bx-and (bx-ones j) (sp-op2 "logandc1" c a)))))
    (cond ((= ix iy) (bx-or a c))
          ((> ix iy) (bx-or (bx-and a (bx-zeroes (- ix 1))) c))
          (else (bx-or (bx-and c (bx-zeroes (- iy 1))) a)))))
(defun bx-natural-low ((x node)) node (if (bx-positive? x) (at x 0) (iv-num 0)))
(defun bx-or-unsigned ((x node) (y node)) node
  (let* ((a (bx-natural-low x)) (b (at x 1)) (c (bx-natural-low y)) (d (at y 1))
         (i (bx-diff a b)) (j (bx-diff c d))
         (index (bx-len (bx-and (bx-ones (dt-max i j)) (bx-and b d)))))
    (ix-range (bx-or-min a c i j) (bx-or (bx-or b d) (bx-ones (- index 1))))))
(defun bx-xor-unsigned ((x node) (y node)) node
  (let* ((a (at x 0)) (b (at x 1)) (c (at y 0)) (d (at y 1))
         (nb (bx-not b)) (nd (bx-not d))
         (mask (bx-zeroes (dt-max (bx-diff a b) (bx-diff c d)))))
    (ix-range (bx-or (bx-common mask a nd) (bx-common mask nb c))
              (bx-not (bx-or (bx-common mask a c) (bx-common mask nb nd))))))
(defun bx-natural ((len i64)) node (ix-range (iv-num 0) (if (< len 0) (ci-nil) (bx-ones len))))
(defun bx-truncate ((x node) (len i64)) node
  (ix-range (bn-ldb (sp-words (at x 0)) 0 len) (bn-ldb (sp-words (at x 1)) 0 len)))
(defun bx-and-range ((x node) (y node)) node
  (let* ((a (at x 0)) (b (at x 1)) (c (at y 0)) (d (at y 1))
         (i (bx-width x)) (j (bx-width y)))
    (cond ((and (= (tag a) "-1") (= (tag b) "-1")) y)
          ((and (= (tag c) "-1") (= (tag d) "-1")) x)
          ((bx-positive? x)
           (cond ((bx-positive? y)
                  (cond ((< i 0) (bx-natural j)) ((< j 0) (bx-natural i))
                        (else (bx-and-unsigned x y))))
                 ((and (>= i 0) (>= j 0) (bx-negative? y))
                  (bx-and-unsigned x (bx-truncate y (dt-max i j))))
                 (else (ix-range (iv-num 0) b))))
          ((bx-positive? y) (bx-and-range y x))
          (else
           (ix-range (if (or (ci-null a) (ci-null c)) (ci-nil) (bx-zeroes (bx-len (dl-min a c))))
                     (if (or (ci-null b) (ci-null d)) (ci-nil) (dl-max (dl-max b d) (iv-num -1))))))))
(defun bx-or-adjust ((a node) (c node) (d node)) node
  (if (or (ci-null a) (not (dl-neg? (tag a))) (ci-null d)) a
    (let ((min0 (bx-zeroes (bx-len a))))
      (if (and (= (tag a) (tag min0)) (> (dl-cmp c a) 0) (< (dl-cmp d (bx-not min0)) 0))
        (if (= (tag c) (tag d)) (bx-or a c) (sp-inc-int a)) a))))
; The primitive selector consumes the hull of SBCL's two disjoint ranges.
(defun bx-or-range ((x node) (y node)) node
  (let* ((a (at x 0)) (b (at x 1)) (c (at y 0)) (d (at y 1))
         (i (bx-width x)) (j (bx-width y)))
    (cond ((and (bx-positive? x) (bx-positive? y))
           (if (or (< i 0) (< j 0)) (ix-range (dl-max a c) (ci-nil)) (bx-or-unsigned x y)))
          ((and (bx-negative? x) (bx-negative? y))
           (ix-range (if (or (< i 0) (< j 0)) (ci-nil) (bx-zeroes (dt-min i j))) (iv-num -1)))
          ((bx-negative? x) (ix-range a (iv-num -1)))
          ((bx-negative? y) (ix-range c (iv-num -1)))
          (else
           (ix-range (cond ((and (bx-positive? y) (/= (tag c) "0")) (bx-or-adjust a c d))
                           ((and (bx-positive? x) (/= (tag a) "0")) (bx-or-adjust c a b))
                           (else (ix-extreme a c true)))
                     (if (or (ci-null b) (ci-null d)) (ci-nil) (at (bx-or-unsigned x y) 1)))))))
(defun bx-xor-range ((x node) (y node)) node
  (let* ((i (bx-width x)) (j (bx-width y)) (len (if (or (< i 0) (< j 0)) -1 (dt-max i j))))
    (cond ((and (bx-positive? x) (bx-positive? y))
           (if (< len 0) (bx-natural len) (bx-xor-unsigned x y)))
          ((and (bx-negative? x) (bx-negative? y)) (bx-natural len))
          ((or (and (bx-positive? x) (bx-negative? y)) (and (bx-positive? y) (bx-negative? x)))
           (ix-range (if (< len 0) (ci-nil) (bx-zeroes len)) (iv-num -1)))
          ((< len 0) (ix-range (ci-nil) (ci-nil)))
          (else (ix-range (bx-zeroes len) (bx-ones len))))))
(defun bx-ops () str
  " logand logior logxor logeqv lognand lognor logandc1 logandc2 logorc1 logorc2 ")
(defun bx-derive ((op str) (x node) (y node) (same bool)) node
  (cond ((= op "logeqv") (bx-complement (bx-derive "logxor" x y same)))
        ((= op "lognand") (bx-complement (bx-derive "logand" x y same)))
        ((= op "lognor") (bx-complement (bx-derive "logior" x y same)))
        (same (cond ((ci-has " logand logior " op) x)
                    ((ci-has " logorc1 logorc2 " op) (ix-range (iv-num -1) (iv-num -1)))
                    (else (ix-range (iv-num 0) (iv-num 0)))))
        ((= op "logand") (bx-and-range x y))
        ((= op "logior") (bx-or-range x y))
        ((= op "logxor") (bx-xor-range x y))
        ((= op "logandc1") (bx-and-range (bx-complement x) y))
        ((= op "logandc2") (bx-and-range x (bx-complement y)))
        ((= op "logorc1") (bx-or-range (bx-complement x) y))
        ((= op "logorc2") (bx-or-range x (bx-complement y)))
        (else (missing))))
