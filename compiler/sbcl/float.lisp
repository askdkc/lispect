; SBCL 2.6.11 src/code/{float,float-from-bits,target-float}.lisp, deb779f4.
; Derived from CMUCL, Carnegie Mellon University, public domain.
; See COPYING and CREDITS. Lispect stores finite IEEE values as exact
; dyadics with a separate sign marker for negative zero.
(defun cn-minus-zero ((x node)) bool
  (and (dl-float? x) (> (size x) 1) (= (get x 1) "negative-zero")))
(defun cn-sign-bit-set ((x node)) bool
  (if (cn-special? x) (= (get (at x 0) 0) "1")
    (or (cn-minus-zero x) (dl-neg? (tag (dl-num x))))))
(defun cn-sign-bit ((x node)) i64 (if (cn-sign-bit-set x) 1 0))
(defun cn-signed-magnitude ((root node) (negative bool)) node
  (cond ((not negative) root)
        ((cn-special? root) (cn-special-cast root (tag root) true))
        ((= (tag (dl-num root)) "0")
         (let ((z (one (tag root) (iv-num 0)))) (put z "negative-zero") z))
        (else (one (tag root) (dl-exact-op (iv-num 0) (dl-exact root) "-")))))
; FLOAT-SIGN multiplies a unit of the first format by ABS of the second.
(defun cn-float-sign ((x node) (y node)) node
  (let ((kind (dl-promote x y)))
    (if (cn-special? y) (cn-special-cast y kind (and (cn-infinite? y) (cn-sign-bit-set x)))
      (cn-signed-magnitude (one kind (dl-abs-exact (dl-exact y))) (cn-sign-bit-set x)))))
; FLOAT uses OTHER's format when supplied. Without OTHER a rational
; becomes a single float, and a float retains its own format.
(defun cn-float-format ((x node) (other node)) str
  (cond ((dl-float? other) (tag other)) ((dl-float? x) (tag x)) (else "single")))
(defun cn-round-float ((s node) (x node) (kind str)) node
  (cond ((= (tag (dl-exact x)) "0")
         (cn-signed-magnitude (one kind (iv-num 0)) (cn-minus-zero x)))
        ((= (tag x) "ratio") (cn-ratio-float s x kind))
        (else (cn-round-real s (dl-exact x) kind "float"))))
; src/compiler/generic/parms.lisp uses the DECODE-FLOAT bias.
(defun cn-bias ((kind str)) i64 (if (= kind "double") 1022 126))
(defun cn-format-digits ((kind str)) i64 (if (= kind "double") 53 24))
(defun cn-float-digits ((x node)) i64 (cn-format-digits (tag x)))
(defun cn-subnormal-exponent ((kind str)) i64 (- 1 (+ (cn-bias kind) (cn-format-digits kind))))
; SINGLE-FROM-BITS and the 64-bit DOUBLE-FROM-BITS path. DPB truncates
; the supplied significand to the stored field before restoring the
; hidden bit. An all-ones exponent retains the sign and the entire payload.
(defun cn-from-bits ((kind str) (sign i64) (exp i64) (sig i64)) node
  (let* ((hidden (shl 1 (- (cn-format-digits kind) 1)))
         (frac (logand sig (- hidden 1)))
         (m (if (= exp 0) frac (logior hidden frac)))
         (e (+ (cn-subnormal-exponent kind) (dt-max 0 (- exp 1)))))
    (cond ((= exp (cn-special-exp kind)) (cn-special kind sign frac))
          ((or (< exp 0) (> exp (cn-special-exp kind)))
           (error "invalid IEEE exponent") (node "nil"))
          (else (cn-signed-magnitude (one kind (cn-dyadic m e)) (= sign 1))))))
; SBCL float-inf-or-nan-test. The exponent is implicit in this tag.
; Keeping the original fraction avoids quieting a signalling NaN on load.
(defun cn-valid-fields? ((kind str) (sign node) (exp node) (sig node)) bool
  (and (or (= (tag sign) "0") (= (tag sign) "1"))
       (integer? (tag exp)) (>= (pos exp) 0) (<= (pos exp) (cn-special-exp kind))
       (cn-significand-type? sig kind)))
(defun cn-special-exp ((kind str)) i64 (+ 3 (* 2 (cn-bias kind))))
(defun cn-special ((kind str) (sign i64) (frac i64)) node
  (one kind (two "ieee-special" (iv-num sign) (iv-num frac))))
(defun cn-special? ((x node)) bool
  (and (dl-float? x) (= (get x 0) "ieee-special")))
(defun cn-payload ((x node)) i64 (pos (at (at x 0) 1)))
(defun cn-infinite? ((x node)) bool (and (cn-special? x) (= (cn-payload x) 0)))
(defun cn-nan? ((x node)) bool (and (cn-special? x) (/= (cn-payload x) 0)))
(defun cn-quiet-bit ((kind str)) i64 (shl 1 (- (cn-format-digits kind) 2)))
; SBCL 2.6.11 FLOAT-TRAPPING-NAN-P also accepts infinities on ARM64.
; Invalid-operation traps require a nonzero fraction as well.
(defun cn-trapping? ((x node)) bool
  (and (cn-special? x) (= (logand (cn-payload x) (cn-quiet-bit (tag x))) 0)))
(defun cn-signaling? ((x node)) bool (and (cn-nan? x) (cn-trapping? x)))
(defun cn-denormalized? ((x node)) bool
  (and (not (cn-special? x)) (/= (get x 0) "0") (< (cn-float-precision x) (cn-float-digits x))))
; src/compiler/arm64/float.lisp MAKE-{SINGLE,DOUBLE}-FLOAT, %MAKE-DOUBLE-FLOAT
; and signed bit accessors. Use the same field positions in both directions.
(defun cn-join-words ((hi i64) (lo i64)) i64 (logior (shl hi 32) (logand lo 4294967295)))
(defun cn-high-word ((bits i64)) i64
  (let ((hi (logand (shr bits 32) 4294967295))) (if (< bits 0) (- hi 4294967296) hi)))
(defun cn-make-float ((kind str) (bits i64)) node
  (let* ((width (- (cn-format-digits kind) 1))
         (exp (logand (shr bits width) (cn-special-exp kind))))
    (cn-from-bits kind (if (< bits 0) 1 0) exp bits)))
(defun cn-make-double ((hi i64) (lo i64)) node
  (cn-make-float "double" (cn-join-words hi lo)))
(defun cn-float-fields ((x node)) i64
  (let* ((kind (tag x)) (width (- (cn-format-digits kind) 1)) (hidden (shl 1 width)))
    (if (cn-special? x)
      (logior (shl (cn-special-exp kind) width) (cn-payload x))
      (let* ((d (cn-decompose x true)) (m (pos (at d 0)))
             (exp (if (< m hidden) 0 (+ 1 (- (pos (at d 1)) (cn-subnormal-exponent kind))))))
        (logior (shl exp width) (logand m (- hidden 1)))))))
(defun cn-float-bits ((x node)) i64
  (let ((bits (cn-float-fields x)))
    (if (cn-sign-bit-set x)
      (if (= (tag x) "single") (- bits 2147483648) (logior bits (shl 1 63)))
      bits)))
; src/code/float.lisp SCALE-* returns x+x for exponent-all-ones.
; The default invalid-operation trap fires on a signaling NaN.
(defun cn-invalid ((s node) (op str)) node
  (ci-error s "floating-point-invalid-operation" op))
(defun cn-propagate ((s node) (x node) (op str)) node
  (if (cn-signaling? x) (cn-quiet-nan s x op) x))
(defun cn-special-cast ((x node) (kind str) (negative bool)) node
  (let* ((frac (cn-payload x)) (delta (- (cn-format-digits kind) (cn-float-digits x)))
         (aligned (if (< delta 0) (shr frac (- delta)) (shl frac delta))))
    (cn-special kind (if negative 1 0)
      (if (and (/= delta 0) (/= frac 0)) (logior aligned (cn-quiet-bit kind)) aligned))))
(defun cn-convert-special ((s node) (x node) (kind str)) node
  (cond ((= (tag x) kind) x)
        ((cn-signaling? x)
         (let ((quiet (cn-quiet-nan s x "float")))
           (if (ci-ok s) (cn-special-cast quiet kind (cn-sign-bit-set x)) (ci-nil))))
        (else (cn-special-cast x kind (cn-sign-bit-set x)))))
; src/code/print.lisp PRINT-OBJECT (FLOAT). Qualify the symbol since the
; image's default CL-USER package does not inherit SB-EXT.
(defun cn-special-show ((x node)) str
  (let ((fmt (if (= (tag x) "single") "SINGLE-FLOAT" "DOUBLE-FLOAT")))
    (if (cn-infinite? x)
      (cat "#.SB-EXT:" (cat fmt (if (cn-sign-bit-set x) "-NEGATIVE-INFINITY" "-POSITIVE-INFINITY")))
      (cat "#<" (cat fmt (if (cn-trapping? x) " trapping NaN>" " quiet NaN>"))))))
; The binary point of a subnormal stays fixed. Its significant bit count
; is INTEGER-LENGTH of the stored fraction, without an implicit leading 1.
(defun cn-float-precision ((x node)) i64
  (if (cn-special? x) (cn-float-digits x)
    (let ((v (dl-abs-exact (dl-exact x))))
      (if (= (tag v) "0") 0
        (dt-min (cn-float-digits x) (- (+ 1 (dl-log-floor v 2)) (cn-subnormal-exponent (tag x))))))))
; INTEGER-DECODE-{SINGLE,DOUBLE}-FLOAT expose the stored fraction,
; whereas DECODE-FLOAT normalizes even a subnormal to [1/2,1).
(defun cn-decode-exponent ((x node) (a node) (integral bool)) i64
  (if (= (tag a) "0") 0
    (let ((e (+ 1 (dl-log-floor a 2))))
      (if integral (dt-max (cn-subnormal-exponent (tag x)) (- e (cn-float-digits x))) e))))
(defun cn-decompose ((x node) (integral bool)) node
  (let* ((a (dl-abs-exact (dl-exact x))) (e (cn-decode-exponent x a integral))
         (m (dl-scale a 2 (- e))) (sign (iv-num (if (cn-sign-bit-set x) -1 1))))
    (if integral (add (two "values" m (iv-num e)) sign)
      (add (two "values" (one (tag x) m) (iv-num e)) (one (tag x) sign)))))
; Cache only DECODE-FLOAT. Slot 1 is reserved for the sign of -0.
(defun cn-decode ((x node)) node
  (let ((i (if (cn-minus-zero x) 2 1)))
    (when (= (size x) i) (push! x (cn-decompose x false))) (at x i)))

; SCALE-SINGLE-FLOAT and SCALE-DOUBLE-FLOAT
; Copyright (C) 1993 by Sun Microsystems, Inc. All rights reserved.
; Developed at SunPro, a Sun Microsystems, Inc. business.
; Permission to use, copy, modify, and distribute this
; software is freely granted, provided that this notice
; is preserved.
; Compare before narrowing an arbitrary CL integer to a machine exponent.
(defun cn-scale-exponent ((n node)) i64
  (cond ((> (dl-cmp n (iv-num 5000)) 0) 5001)
        ((< (dl-cmp n (iv-num -5000)) 0) -5001)
        (else (pos n))))
; Scaling is exact until bits fall off the low end of the significand.
; Bound a very small shift below half a unit to keep directed rounding
; and sticky flags while avoiding allocation proportional to the exponent.
(defun cn-scale-float ((s node) (x node) (n node)) node
  (cond ((cn-special? x) (cn-propagate s x "scale-float"))
        ((or (= (get x 0) "0") (= (tag n) "0")) x)
        (else
          (let* ((kind (tag x)) (negative (cn-sign-bit-set x))
                 (shift (cn-scale-exponent n)) (a (dl-abs-exact (dl-exact x)))
                 (e (+ (dl-log-floor a 2) shift)) (minimum (- (cn-bias kind))))
            (cond ((> e (+ 1 (cn-bias kind))) (cn-float-overflow s kind negative "scale-float"))
                  ((< e minimum)
                   (let ((k (dt-max shift (- (- (cn-subnormal-exponent kind) 2) (- e shift)))))
                     (cn-round-real s (dl-scale (dl-exact x) 2 k) kind "scale-float")))
                  (else (one kind (dl-scale (dl-exact x) 2 shift))))))))

; src/code/target-float.lisp RATIONALIZE
; Continued fraction convergents for the simplest rational in an open
; positive interval. Each iteration reduces the interval by its integer
; part and reciprocates it; convergents are kept as exact integers.
(defun cn-rational-convergent ((c node) (prev node) (prior node)) node
  (dl-add (dl-mul c prev) prior))
(defun cn-simplest-positive ((s node) (low node) (high node)) node
  (let ((a (dl-box low)) (b (dl-box high))
        (p0 (dl-box (iv-num 0))) (q0 (dl-box (iv-num 1)))
        (p1 (dl-box (iv-num 1))) (q1 (dl-box (iv-num 0)))
        (answer (dl-box (missing))))
    (while (and (ci-ok s) (not (found (dl-load answer))) (ci-budget s))
      (let ((c (at (dl-quotient (dl-load a) (iv-num 1) "ceiling") 0)))
        (if (< (dl-qcmp c (dl-load b)) 0)
          (dl-store answer (dl-ratio (cn-rational-convergent c (dl-load p1) (dl-load p0))
                                     (cn-rational-convergent c (dl-load q1) (dl-load q0))))
          (let* ((k (dl-sub c (iv-num 1)))
                 (new-a (dl-exact-op (iv-num 1) (dl-exact-op (dl-load b) k "-") "/"))
                 (new-b (dl-exact-op (iv-num 1) (dl-exact-op (dl-load a) k "-") "/"))
                 (p2 (cn-rational-convergent k (dl-load p1) (dl-load p0)))
                 (q2 (cn-rational-convergent k (dl-load q1) (dl-load q0))))
            (dl-store a new-a) (dl-store b new-b)
            (dl-store p0 (dl-load p1)) (dl-store q0 (dl-load q1))
            (dl-store p1 p2) (dl-store q1 q2)))))
    (if (ci-ok s) (dl-load answer) (ci-nil))))
; DECODE-FLOAT has already shifted the fraction of a subnormal. Scaling
; that result by the format width gives the normalized FRAC and EXPO
; in SBCL's continued fraction algorithm.
(defun cn-rationalize-float ((s node) (x node)) node
  (let* ((d (cn-decode x)) (digits (cn-float-digits x)) (expo (- (pos (at d 1)) digits)))
    (if (or (= (get x 0) "0") (>= expo 0)) (dl-exact x)
      (let* ((twice (dl-scale (dl-exact (at d 0)) 2 (+ 1 digits)))
             (den (dl-pow 2 (- 1 expo)))
             (a (dl-ratio (dl-sub twice (iv-num 1)) den))
             (b (dl-ratio (dl-add twice (iv-num 1)) den))
             (r (cn-simplest-positive s a b)))
        (if (and (ci-ok s) (cn-sign-bit-set x)) (dl-exact-op (iv-num 0) r "-") r)))))

; src/code/numbers.lisp BASIC-COMPARE and TWO-ARG-=. Preserve a
; rational operand for comparison even outside either IEEE range.
(defun cn-has-special ((x node)) bool
  (if (= (tag x) "complex") (or (cn-special? (at x 0)) (cn-special? (at x 1))) (cn-special? x)))
(defun cn-infinity-rank ((x node)) i64
  (if (cn-infinite? x) (if (cn-sign-bit-set x) -1 1) 0))
(defun cn-order ((x node) (y node)) i64
  (if (or (cn-special? x) (cn-special? y))
    (- (cn-infinity-rank x) (cn-infinity-rank y))
    (dl-qcmp x y)))
(defun cn-bound? ((v node) (bound node) (lower bool) (inclusive bool)) bool
  (and (not (cn-nan? v)) (not (cn-nan? bound))
       (let ((d (if lower (cn-order v bound) (cn-order bound v))))
         (if inclusive (>= d 0) (> d 0)))))
(defun cn-real-equal ((x node) (y node)) bool
  (and (not (cn-nan? x)) (not (cn-nan? y)) (= (cn-order x y) 0)))
(defun cn-number-equal ((x node) (y node)) bool
  (if (or (= (tag x) "complex") (= (tag y) "complex"))
    (and (cn-real-equal (dl-realpart x) (dl-realpart y))
         (cn-real-equal (dl-imagpart x) (dl-imagpart y)))
    (cn-real-equal x y)))
(defun cn-real-test ((s node) (op str) (x node) (y node)) bool
  (cond ((or (cn-nan? x) (cn-nan? y))
         (when (and (dl-float? x) (dl-float? y)
                    (or (/= op "=") (cn-signaling? x) (cn-signaling? y)))
           (when (cn-note-exception s 1) (cn-invalid s op) (progn0)))
         false)
        ((= op "=") (cn-number-equal x y))
        (else (let ((d (cn-order x y)))
          (cond ((= op "<") (< d 0)) ((= op "<=") (<= d 0))
                ((= op ">") (> d 0)) (else (>= d 0)))))))
(defun cn-compare-chain ((s node) (op str) (args node)) node
  (let ((ok (fold (i 1 (size args)) (pass true)
          (and pass (ci-ok s)
            (if (= op "/=")
              (fold (j 0 i) (distinct true)
                (and distinct (ci-ok s) (not (cn-real-test s "=" (at args j) (at args i)))))
              (cn-real-test s op (at args (- i 1)) (at args i)))))))
    (dl-bool (and (ci-ok s) ok))))
; MIN and MAX retain the first operand on ties, including signed zeros.
(defun cn-extremum ((s node) (op str) (args node)) node
  (let ((test (if (= op "min") "<" ">")))
    (fold (i 1 (size args)) (best (at args 0))
      (if (and (ci-ok s) (cn-real-test s test (at args i) best)) (at args i) best))))
; ARM64 FADD, FSUB, FMUL, FDIV paths in src/compiler/arm64/float.lisp.
; Inputs have already been converted to the same format. Reproduce the
; default invalid-operation trap through the CL condition transfer cell.
(defun cn-infinity ((kind str) (negative bool)) node
  (cn-special kind (if negative 1 0) 0))
(defun cn-special-add ((s node) (x node) (y node) (op str)) node
  (let ((left (cn-sign-bit-set x)) (right (/= (cn-sign-bit-set y) (= op "-"))))
    (cond ((and (cn-infinite? x) (cn-infinite? y) (/= left right)) (cn-arithmetic-invalid s op (tag x)))
          ((cn-infinite? x) x)
          (else (cn-infinity (tag y) right)))))
(defun cn-special-product ((s node) (x node) (y node) (op str)) node
  (let ((negative (/= (cn-sign-bit-set x) (cn-sign-bit-set y))))
    (cond ((= op "*")
           (if (or (= (get x 0) "0") (= (get y 0) "0")) (cn-arithmetic-invalid s op (tag x))
             (cn-infinity (tag x) negative)))
          ((and (cn-infinite? x) (cn-infinite? y)) (cn-arithmetic-invalid s op (tag x)))
          ((cn-infinite? x) (cn-infinity (tag x) negative))
          (else (cn-signed-magnitude (one (tag x) (iv-num 0)) negative)))))
(defun cn-special-op ((s node) (x node) (y node) (op str)) node
  (cond ((cn-signaling? x) (cn-quiet-nan s x op))
        ((cn-signaling? y) (cn-quiet-nan s y op))
        ((cn-nan? x) x) ((cn-nan? y) y)
        ((or (= op "+") (= op "-")) (cn-special-add s x y op))
        (else (cn-special-product s x y op))))
; src/code/irrat.lisp SQRT, real nonfinite branch. QUIET< leaves a
; quiet NaN to FSQRT and selects the imaginary axis for minus infinity.
(defun cn-special-sqrt ((s node) (x node)) node
  (if (and (cn-infinite? x) (cn-sign-bit-set x))
    (two "complex" (one (tag x) (iv-num 0)) (cn-infinity (tag x) false))
    (cn-propagate s x "sqrt")))

; src/code/float.lisp SINGLE-FLOAT-RATIO and DOUBLE-FLOAT-RATIO.
; The pre-rounded quotient fits in p+3 bits, including guard bits.
(defun cn-integer-log2 ((x node)) i64
  (if (integer? (tag x)) (- (cn-word-length (pos x)) 1) (dl-log-floor x 2)))
(defun cn-ratio-shift ((kind str) (num node) (den node)) i64
  (let ((diff (- (cn-integer-log2 num) (cn-integer-log2 den))))
    (- (- (dt-max diff (- (cn-bias kind))) (cn-format-digits kind)) 2)))
(defun cn-shifted-quotient ((num node) (den node) (shift i64)) node
  ; Moving a positive shift to the denominator retains both discarded
  ; numerator bits and the remainder in a single sticky-bit test.
  (if (< shift 0) (dl-divmod (dl-scale num 2 (- shift)) den)
    (dl-divmod num (dl-scale den 2 shift))))
(defun cn-round-quotient ((q i64) (inexact bool) (extra i64)) i64
  (let* ((mask (shl 1 (- extra 1))) (low (logior q (if inexact 1 0)))
         (up (and (/= (logand low mask) 0) (/= (logand low (- (* 3 mask) 1)) 0))))
    (logand (if up (+ q mask) q) (- (* 2 mask)))))
(defun cn-round-directed ((q i64) (sticky bool) (extra i64) (mode i64) (negative bool)) i64
  (if (= mode 0) (cn-round-quotient q sticky extra)
    (let* ((unit-bit (shl 1 extra)) (down (logand q (- unit-bit))))
      (if (and (cn-outward? mode negative) (or sticky (/= q down))) (+ down unit-bit) down))))
(defun cn-round-real ((s node) (x node) (kind str) (op str)) node
  (let* ((num (node (dl-mag (tag (dl-num x))))) (den (dl-den x)) (negative (cn-sign-bit-set x))
         (shift (cn-ratio-shift kind num den)) (qr (cn-shifted-quotient num den shift))
         (q (at qr 0)) (bits (cn-word-length (pos q)))
         (min-exp (- 1 (cn-bias kind))) (tiny (< (+ shift bits) min-exp))
         (extra (- (dt-max bits (- min-exp shift)) (cn-format-digits kind)))
         (sticky (/= (get qr 1) "0"))
         (rounded (cn-round-directed (pos q) sticky extra (cn-rounding-mode s) negative))
         (top (+ (+ shift bits) (if (>= rounded (shl 1 bits)) 1 0))))
    (cond ((> top (+ 2 (cn-bias kind))) (cn-float-overflow s kind negative op))
          ((and tiny (cn-fast-mode s))
           (if (cn-note-exception s 8) (ci-error s "floating-point-underflow" op)
             (cn-signed-magnitude (one kind (iv-num 0)) negative)))
          (else
           (when (or sticky (/= rounded (pos q))) (cn-note-inexact s tiny op))
           (if (ci-ok s) (cn-signed-magnitude (one kind (cn-dyadic rounded shift)) negative)
             (ci-nil))))))
(defun cn-ratio-float ((s node) (x node) (kind str)) node
  (cn-round-real s x kind "float"))
; SB-KERNEL types from src/code/deftypes-for-target.lisp. EXPONENT
; includes the denormalized range. INT-EXPONENT subtracts p again.
(defun cn-exponent-type? ((v node) (kind str) (integral bool)) bool
  (let ((adjust (if integral (cn-format-digits kind) 0)))
    (and (integer? (tag v))
         (>= (pos v) (- (cn-subnormal-exponent kind) adjust))
         (<= (pos v) (- (+ 2 (cn-bias kind)) adjust)))))
(defun cn-significand-type? ((v node) (kind str)) bool
  (and (integer? (tag v)) (>= (pos v) 0) (< (pos v) (shl 1 (cn-format-digits kind)))))

; src/code/early-extensions.lisp COUNT-TRAILING-ZEROS and INTEGER-FLOAT-P.
; Accumulate the low ARM64 word of a CL integer modulo 2^64.
(defun cn-low-word ((integer-node node)) i64
  (let* ((digits (dl-mag (tag integer-node)))
         (word (fold (i 0 (bytes digits)) (v 0)
                 (+ (* v 10) (- (byte-at digits i) 48)))))
    (if (dl-neg? (tag integer-node)) (- word) word)))
(defun cn-word-length ((positive i64)) i64
  (if (= positive 0) 0 (+ 1 (cn-word-length (shr positive 1)))))
(defun cn-trailing-zeros ((word i64)) i64
  (if (= word 0) 64 (cn-word-length (- (logand word (- word)) 1))))
(defun cn-integer-float ((s node) (x node)) node
  (cond ((not (dl-float? x)) (ci-nil))
        ((cn-special? x) (cn-invalid s "integer-decode-float"))
        (else (let* ((parts (cn-decompose x true)) (e (pos (at parts 1))))
                (dl-bool (or (> e 0) (<= (- e) (cn-trailing-zeros (pos (at parts 0))))))))))
; RATIONAL removes the shared power of two before constructing a ratio.
; The canonical rational is already cached in the image's float node.
(defun cn-dyadic ((mantissa i64) (exp i64)) node
  (cond ((= mantissa 0) (iv-num 0))
        ((>= exp 0) (dl-scale (iv-num mantissa) 2 exp))
        (else
         (let* ((cancel (dt-min (- exp) (cn-trailing-zeros mantissa)))
                (top (iv-num (shr mantissa cancel))) (power (- (- exp) cancel)))
           ; If a denominator remains the numerator is odd, so the
           ; dyadic fraction is already in canonical lowest terms.
           (if (= power 0) top (two "ratio" top (dl-pow 2 power)))))))
; QUIET< and QUIET= skip NaNs before comparing against rationals.
(defun cn-quiet-test ((s node) (lt bool) (x node) (y node)) node
  (cond ((or (cn-nan? x) (cn-nan? y))
         (when (and (dl-float? x) (dl-float? y) (or (cn-signaling? x) (cn-signaling? y))
                    (cn-note-exception s 1))
           (cn-invalid s (if lt "quiet<" "quiet=")) (progn0))
         (ci-nil))
        (else (dl-bool (if lt (< (cn-order x y) 0) (= (cn-order x y) 0))))))
; Limits in src/code/float.lisp for the 63-bit signed fixnum ABI.
(defun cn-fixnum-limit ((kind str) (negative bool)) node
  (let ((exponent (+ 63 (cn-bias kind))))
    (if negative (cn-from-bits kind 1 exponent 0)
      (cn-from-bits kind 0 (- exponent 1) (- (shl 1 (- (cn-format-digits kind) 1)) 1)))))
(defun cn-unary-integer ((s node) (x node) (op str) (multiple bool)) node
  (cond ((cn-special? x) (cn-invalid s op))
        ((and (dl-float? x) (cn-outside-fixnum x)) (cn-truncate-bignum s x multiple))
        (else (let ((packet (dl-quotient x (iv-num 1) op)))
                (if multiple packet (at packet 0))))))

; src/code/numbers.lisp ROUND-SINGLE and ROUND-DOUBLE. The ARM64
; FRINTN/M/P/Z operations round in the argument format and preserve -0.
(defun cn-frint ((s node) (x node) (mode str)) node
  (cond ((cn-special? x) (cn-propagate s x mode))
        ((dl-number? (dl-exact x)) x)
        (else
         (let ((n (at (dl-quotient (dl-exact x) (iv-num 1) mode) 0)))
           (if (= (tag n) "0")
             (cn-signed-magnitude (one (tag x) n) (cn-sign-bit-set x))
             (one (tag x) n))))))
; The quotient is rounded after floating division. The remainder comes
; from the original numerator and the rounded quotient times the divisor.
(defun cn-float-rounding ((s node) (x node) (y node) (mode str)) node
  (let* ((kind (dl-promote x y)) (a (cn-fit s x kind)) (unary (= (tag y) "1"))
         (b (cn-fit s y kind)) (v (if unary a (cn-op s a b "/"))))
    (if (not (ci-ok s)) (ci-nil)
      (let* ((q (cn-frint s v mode)) (product (if unary q (cn-op s q b "*")))
             (r (cn-op s a product "-")))
        (if (ci-ok s) (two "values" q r) (ci-nil))))))
