; Number constants use exact mantissas. Long and short select the
; double and single binary formats available to this image.
(defun cn-constant ((s node) (key str) (value node)) unit
  (ci-intern (ci-package s "cl") key) (ci-global s key value) (progn0))
; SBCL src/code/float.lisp, finite FLOAT parameters. Construct each
; format once. SHORT/LONG name the corresponding SINGLE/DOUBLE values.
(defun cn-floats ((s node) (dbl bool)) unit
  (let* ((kind (if dbl "double" "single")) (p (cn-format-digits kind))
         (bias (cn-bias kind)) (max-exp (* 2 (+ bias 1))) (mask (- (shl 1 (- p 1)) 1))
         (tiny (cn-from-bits kind 0 0 1)) (neg-tiny (cn-from-bits kind 1 0 1))
         (normal (cn-from-bits kind 0 1 0)) (neg-normal (cn-from-bits kind 1 1 0))
         (maxval (cn-from-bits kind 0 max-exp mask)) (neg (cn-from-bits kind 1 max-exp mask))
         (eps (cn-from-bits kind 0 (- bias (- p 1)) 1))
         (neg-eps (cn-from-bits kind 0 (- bias p) 1)))
    (each (read-all (if dbl "double-float long-float" "single-float short-float"))
      (lambda ((name node)) unit
        (cn-constant s (cat "least-positive-" (tag name)) tiny)
        (cn-constant s (cat "least-negative-" (tag name)) neg-tiny)
        (cn-constant s (cat "least-positive-normalized-" (tag name)) normal)
        (cn-constant s (cat "least-negative-normalized-" (tag name)) neg-normal)
        (cn-constant s (cat "most-positive-" (tag name)) maxval)
        (cn-constant s (cat "most-negative-" (tag name)) neg)
        (cn-constant s (cat (tag name) "-epsilon") eps)
        (cn-constant s (cat (tag name) "-negative-epsilon") neg-eps)))))
(defun cn-init ((s node)) unit
  (cn-floats s true) (cn-floats s false) (cn-install-floats s) (cn-install-modes s)
  (cn-constant s "pi" (cn-pi-value))
  (let ((names (read-all (sp-boole-names))))
    (fold (i 0 (size names)) (n 0) (cn-constant s (get names i) (iv-num i)) 0) (progn0)))
; src/code/numbers.lisp BOOLE dispatches using the selector values from
; early-constants.lisp. All binary cases share the signed limb operations.
(defun cn-boole ((s node) (args node)) node
  (let ((op (ci-arg args 0)) (x (ci-arg args 1)) (y (ci-arg args 2)))
    (cond ((/= (size args) 3) (ci-bad s "boole"))
          ((or (not (integer? (tag op))) (< (pos op) 0) (> (pos op) 15))
           (ci-exit s "error" (node "type-error")
                    (add (add (two "condition" (node "type-error") (node "boole selector")) op)
                         (dl-pair (ci-cl-symbol s "integer") (ci-two (iv-num 0) (iv-num 15))))))
          ((= (pos op) 0) (iv-num 0)) ((= (pos op) 1) (iv-num -1))
          ((= (pos op) 2) x) ((= (pos op) 3) y)
          ((= (pos op) 4) (dl-neg (sp-inc-int x)))
          ((= (pos op) 5) (dl-neg (sp-inc-int y)))
          (else
           (let ((key (get (read-all (sp-boole-names)) (pos op))))
             (sp-op2 (cat "log" (slice key 6 (bytes key))) x y))))))
; ln(x) = exponent * ln(2) + 2 atanh((mantissa-1)/(mantissa+1)).
; Accumulate scaled integer terms after reducing the argument to [1, 2].
(defun cn-series ((x node) (scale node)) node
  (let* ((u (dl-num x)) (v (dl-den x)) (a (dl-sub u v)) (b (dl-add u v))
         (factor (at (dl-divmod (dl-mul scale (dl-mul a a)) (dl-mul b b)) 0))
         (term (dl-box (at (dl-divmod (dl-mul scale a) b) 0))) (total (dl-box (iv-num 0))) (k (iv-num 1)))
    (while (and (/= (get term 0) "0") (< (pos k) 100))
      (dl-store total (dl-add (at total 0) (at (dl-divmod (at term 0) k) 0)))
      (dl-store term (at (dl-divmod (dl-mul (at term 0) factor) scale) 0)) (move k (+ 2 (pos k))))
    (dl-mul (at total 0) (iv-num 2))))
(defun cn-ln ((x node) (scale node) (ln2 node)) node
  (let* ((v (dl-exact x)) (e (dl-log-floor v 2)) (mant (dl-scale v 2 (- e))))
    (dl-add (dl-mul (iv-num e) ln2) (cn-series mant scale))))
(defun cn-log-value ((s node) (x node)) node
  (if (cn-has-special x) (cn-special-log s x) (cn-log s x (ci-nil))))
(defun cn-log-base ((s node) (x node) (y node)) node
  (cond ((not (or (cn-has-special x) (cn-has-special y))) (cn-log s x y))
        ((ci-null y) (cn-special-log s x))
        ((not (and (dl-numeric? x) (dl-numeric? y))) (ci-type-error s "log"))
        ((cn-number-equal y (iv-num 0)) (one (dl-promote (dl-realpart x) (dl-realpart y)) (iv-num 0)))
        (else (cn-op s (cn-log-value s x) (cn-log-value s y) "/"))))
(defun cn-log ((s node) (x node) (y node)) node
  (cond ((or (not (dl-numeric? x)) (and (not (ci-null y)) (not (dl-numeric? y))))
         (ci-wrong s "log" (if (dl-numeric? x) y x) "number"))
        ((and (not (ci-null y)) (cn-number-equal y (iv-num 0)))
         (one (dl-promote (dl-realpart x) (dl-realpart y)) (iv-num 0)))
        ((cn-number-equal x (iv-num 0)) (ci-division-error s "log" x (iv-num 0)))
        ((and (not (ci-null y))
              (or (not (dl-real? x)) (not (dl-real? y))
                  (cn-sign-bit-set x) (cn-sign-bit-set y) (cn-number-equal y (iv-num 1))))
         (cn-op s (cn-log-value s x) (cn-log-value s y) "/"))
        ((= (tag x) "complex")
         (ce-call s (missing) (ci-intern (ci-package s "lispect-xc-print") "complex-log") (one "args" x)))
        ((cn-sign-bit-set x)
         (dl-complex (cn-log-value s (cn-abs-real x)) (cn-fit s (ci-var s "pi") (dl-promote x x))))
        ((and (ci-null y) (dl-float? x))
         (ce-call s (missing) (ci-intern (ci-package s "lispect-xc-print")
                                         (if (= (tag x) "double") "%log" "%logf")) (one "args" x)))
        (else (cn-positive-log s x y))))
(defun cn-positive-log ((s node) (x node) (y node)) node
  (if (and (dl-real? x) (> (dl-qcmp x (iv-num 0)) 0)
           (or (ci-null y) (and (dl-real? y) (> (dl-qcmp y (iv-num 0)) 0) (/= (dl-qcmp y (iv-num 1)) 0))))
    (let* ((scale (dl-pow 10 22)) (ln2 (cn-series (iv-num 2) scale))
           (divisor (if (ci-null y) scale (cn-ln y scale ln2))))
      (if (= (tag divisor) "0") (ci-unsupported s "log precision")
        (dl-to-float (dl-ratio (cn-ln x scale ln2) divisor) (dl-promote x y))))
    (ci-unsupported s "log domain")))
(defun cn-float-query ((s node) (op str) (args node)) node
  (let ((x (ci-arg args 0)))
    (cond ((not (sp-arity s args op (if (= op "scale-float") 2 1)
                          (if (or (= op "float-sign") (= op "scale-float")) 2 1))) (ci-nil))
          ((and (cn-special? x) (ci-has " rationalize decode-float integer-decode-float " op))
           (cn-invalid s op))
          ((= op "rationalize")
           (cond ((dl-rational? x) x) ((dl-float? x) (cn-rationalize-float s x))
                 (else (ci-wrong s op x "real"))))
          ((not (dl-float? x)) (ci-wrong s op x "float"))
          ((= op "float-sign")
           (let ((y (if (= (size args) 1) (one (tag x) (iv-num 1)) (at args 1))))
             (cond ((not (dl-float? y)) (ci-wrong s op y "float"))
                   ((cn-signaling? y) (cn-invalid s op))
                   (else (cn-float-sign x y)))))
          ((= op "scale-float")
           (let ((n (at args 1)))
             (if (dl-number? n) (cn-scale-float s x n) (ci-wrong s op n "integer"))))
          ((= op "float-radix") (iv-num 2))
          ((= op "integer-decode-float") (cn-decompose x true))
          ((= op "decode-float") (cn-decode x))
          ((= op "float-digits") (iv-num (cn-float-digits x)))
          (else (iv-num (cn-float-precision x))))))
(defun cn-character-designator ((s node) (x node)) node
  (cond ((= (tag x) "char") x)
        ((dl-kind x "symbolp")
         (let ((name (if (= (tag x) "sym") (sb-symbol-name-raw x) (dl-text (cs-spelling x)))))
           (if (= (pos (dl-length name)) 1) (cf-string-index s name (iv-num 0))
               (ci-wrong s "character designator" x "character"))))
        ((cf-type s x (node "string"))
         (let ((seq (cf-sequence s x)))
           (if (= (size seq) 1) (at seq 0) (ci-wrong s "character designator" x "character"))))
        (else (ci-wrong s "character designator" x "character"))))
(defun cn-character ((s node) (op str) (x node)) node
  (cond ((= op "name-char") (ca-char-scalar s (iv-num (cs-code s (get (sp-text s x) 0)))))
        ((/= (tag x) "char") (ci-type-error s op))
        ((= op "char-name")
         (let ((code (pos (dl-char-code x))) (names (at s 26)))
           (if (and (>= code 0) (< code (size names)) (found (at names code))) (dl-text (get names code))
             (dl-text (cat "U" (ct-base-digits (iv-num code) 16 false "" 1))))))
        (else (one "char" (node (if (= op "char-downcase") (lower (get x 0)) (dialect-upper (get x 0))))))))
; Newton descent from a decimal power strictly above the integer root.
; Stop at the first nondecreasing update, preserving the floor invariant.
(defun cn-isqrt-step ((n node) (trial node)) node
  (at (dl-divmod (dl-add trial (at (dl-divmod n trial) 0)) (iv-num 2)) 0))
(defun cn-isqrt-floor ((s node) (n node)) node
  (if (<= (dl-cmp n (iv-num 1)) 0) n
    (let* ((guess (dl-box (dl-pow 10 (/ (+ (bytes (tag n)) 1) 2))))
           (next (dl-box (cn-isqrt-step n (dl-load guess)))))
      (while (and (< (dl-cmp (dl-load next) (dl-load guess)) 0) (ci-budget s))
        (dl-store guess (dl-load next))
        (dl-store next (cn-isqrt-step n (dl-load guess))))
      (if (ci-ok s) (dl-load guess) (ci-nil)))))
(defun cn-isqrt ((s node) (n node)) node
  (if (and (dl-number? n) (not (dl-neg? (tag n))))
    (cn-isqrt-floor s n)
    (ci-exit s "error" (node "type-error")
      (add (add (two "condition" (node "type-error") (node "isqrt")) n)
           (dl-pair (ci-intern (ci-package s "cl") "integer")
                    (ci-two (iv-num 0) (ci-intern (ci-package s "cl") "*")))))))
; Round sqrt of an exact nonnegative rational directly to its target
; binary precision. Compare the squared midpoint, avoiding double rounding.
(defun cn-sqrt-shift ((positive node) (kind str)) i64
  (let* ((e (dl-log-floor positive 2))
         (root-e (/ (if (< e 0) (- e 1) e) 2))
         (floor-e (if (= kind "double") -1022 -126))
         (fraction-bits (if (= kind "double") 52 23)))
    (- (if (< root-e floor-e) floor-e root-e) fraction-bits)))
(defun cn-sqrt-round ((s node) (positive node) (kind str)) node
  (if (= (tag positive) "0") (one kind (iv-num 0))
    (let* ((shift (cn-sqrt-shift positive kind))
           (scaled (dl-scale positive 2 (- 0 (* 2 shift))))
           (root (cn-isqrt-floor s (at (dl-divmod (dl-num scaled) (dl-den scaled)) 0))))
      (if (not (ci-ok s)) (ci-nil)
        (let* ((midpoint (dl-add (dl-add root root) (iv-num 1)))
               (cmp (dl-qcmp (dl-exact-op scaled (iv-num 4) "*") (dl-mul midpoint midpoint)))
               (rounded (if (or (> cmp 0) (and (= cmp 0) (= (rem (dl-digit (tag root) 0) 2) 1)))
                            (dl-add root (iv-num 1)) root)))
          (cn-fit s (dl-scale rounded 2 shift) kind))))))
 ; ABS in src/code/irrat.lisp uses HYPOT for floating components. Form
; the squared magnitude exactly so intermediate products cannot overflow.
; Pinned SBCL src/code/numbers.lisp SIGNUM preserves numeric zero,
; returns a unit of the input real format, or divides a complex by ABS.
(defun cn-signum ((s node) (x node)) node
  (cond ((not (dl-numeric? x)) (ci-wrong s "signum" x "number"))
        ((cn-number-equal x (iv-num 0)) x)
        ((= (tag x) "complex") (cn-op s x (cn-complex-abs s x) "/"))
        ((cn-nan? x) (cn-invalid s "signum"))
        ((dl-float? x) (cn-fit s (iv-num (if (cn-sign-bit-set x) -1 1)) (tag x)))
        (else (iv-num (if (< (dl-qcmp x (iv-num 0)) 0) -1 1)))))
(defun cn-complex-abs ((s node) (z node)) node
  (let ((a (at z 0)) (b (at z 1)))
    (cond ((or (cn-signaling? a) (cn-signaling? b)) (cn-invalid s "abs"))
          ((or (cn-infinite? a) (cn-infinite? b)) (cn-infinity (tag a) false))
          ((cn-nan? a) a) ((cn-nan? b) b)
          (else
           (let ((x (dl-exact a)) (y (dl-exact b)))
             (cn-sqrt-round s (dl-exact-op (dl-exact-op x x "*") (dl-exact-op y y "*") "+")
                            (dl-promote a b)))))))
(defun cn-sqrt-real ((s node) (x node)) node
  (let* ((kind (if (dl-float? x) (tag x) "single"))
         (v (dl-exact x)))
    (cond ((and (dl-float? x) (= (tag v) "0")) x)
          ((dl-neg? (tag (dl-num v)))
           (let ((r (cn-sqrt-round s (dl-abs-exact v) kind)))
             (if (ci-ok s) (two "complex" (one kind (iv-num 0)) r) (ci-nil))))
          (else (cn-sqrt-round s v kind)))))
; Compare a proposed nonnegative component with
; sqrt((sqrt(radius-squared) + signed-real)/2), using exact rational math.
(defun cn-root-component-cmp ((candidate node) (signed-real node) (radius-squared node)) i64
  (let ((u (dl-exact-op (dl-exact-op (dl-exact-op candidate candidate "*") (iv-num 2) "*") signed-real "-")))
    (if (dl-neg? (tag (dl-num u))) -1
      (dl-qcmp (dl-exact-op u u "*") radius-squared))))
(defun cn-root-component-exp ((s node) (a node) (radius-squared node) (initial i64)) i64
  (let ((e (node (decimal initial))))
    (while (and (ci-budget s) (> (cn-root-component-cmp (dl-scale (iv-num 1) 2 (pos e)) a radius-squared) 0))
      (move e (- (pos e) 1)))
    (while (and (ci-budget s) (<= (cn-root-component-cmp (dl-scale (iv-num 1) 2 (+ (pos e) 1)) a radius-squared) 0))
      (move e (+ (pos e) 1)))
    (pos e)))
(defun cn-root-component-mantissa ((s node) (a node) (radius-squared node) (precision i64)) node
  (let ((lo (iv-num 0)) (hi (iv-num (fold (i 0 precision) (n 1) (* n 2)))))
    (while (and (ci-budget s) (> (- (pos hi) (pos lo)) 1))
      (let ((mid (/ (+ (pos lo) (pos hi)) 2)))
        (if (<= (cn-root-component-cmp (iv-num mid) a radius-squared) 0)
          (move lo mid) (move hi mid))))
    (let ((cmp (cn-root-component-cmp (dl-ratio (iv-num (+ (* 2 (pos lo)) 1)) (iv-num 2)) a radius-squared)))
      (if (or (< cmp 0) (and (= cmp 0) (= (rem (pos lo) 2) 1))) (iv-num (+ (pos lo) 1)) (iv-num (pos lo))))))
(defun cn-root-component ((s node) (a node) (radius-squared node) (initial i64) (kind str)) node
  (let* ((e (cn-root-component-exp s a radius-squared initial))
         (floor-e (if (= kind "double") -1022 -126))
         (precision (if (= kind "double") 53 24))
         (shift (- (if (< e floor-e) floor-e e) (- precision 1)))
         (mantissa (cn-root-component-mantissa s (dl-scale a 2 (- 0 (* 2 shift)))
                         (dl-scale radius-squared 2 (- 0 (* 4 shift))) precision)))
    (if (ci-ok s) (cn-fit s (dl-scale mantissa 2 shift) kind) (ci-nil))))
(defun cn-sqrt-complex ((s node) (x node)) node
  (let* ((re (at x 0)) (im (at x 1)) (kind (dl-promote re im))
         (a (dl-exact re)) (b (dl-exact im))
         (negative (cn-sign-bit-set im)))
    (if (= (tag b) "0")
      (let* ((r (cn-sqrt-round s (dl-abs-exact a) kind))
             (real (if (dl-neg? (tag (dl-num a))) (one kind (iv-num 0)) r))
             (imag (if (dl-neg? (tag (dl-num a))) r (one kind (iv-num 0)))))
        (if (ci-ok s) (two "complex" real (cn-signed-magnitude imag negative)) (ci-nil)))
      (let* ((aa (dl-abs-exact a)) (bb (dl-abs-exact b))
             (maxabs (if (> (dl-qcmp aa bb) 0) aa bb))
             (e (dl-log-floor maxabs 2))
             (large-e (/ (if (< e 0) (- e 1) e) 2))
             (small-e (- (- (dl-log-floor bb 2) large-e) 1))
             (radius-squared (dl-exact-op (dl-exact-op a a "*") (dl-exact-op b b "*") "+"))
             (left (cn-root-component s a radius-squared (if (dl-neg? (tag (dl-num a))) small-e large-e) kind))
             (right (cn-root-component s (dl-exact-op (iv-num 0) a "-") radius-squared
                       (if (dl-neg? (tag (dl-num a))) large-e small-e) kind)))
        (if (ci-ok s) (two "complex" left (cn-signed-magnitude right negative)) (ci-nil))))))
(defun cn-sqrt ((s node) (x node)) node
  (cond ((cn-special? x) (cn-special-sqrt s x))
        ((cn-has-special x) (cn-complex-special-sqrt s x))
        ((dl-real? x) (cn-sqrt-real s x))
        ((= (tag x) "complex") (cn-sqrt-complex s x))
        (else (ci-wrong s "sqrt" x "number"))))
(defun cn-large ((x node)) bool
  (and (dl-float? x) (> (bytes (tag (dl-num x))) (if (= (tag x) "double") 300 34))))
(defun cn-show ((x node)) str
  (if (= (tag x) "complex")
    (cat4 "#C(" (cn-show (at x 0)) " " (cat (cn-show (at x 1)) ")"))
    (cond ((cn-special? x) (cn-special-show x))
          ((cn-minus-zero x) (if (= (tag x) "double") "-0.0d0" "-0.0"))
          ((cn-large x) (cat (tag (dl-num x)) (if (= (tag x) "double") ".0d0" ".0")))
          (else (dl-show x true true)))))
(defun cn-fit ((s node) (v node) (kind str)) node
  (cond ((= (tag v) kind) v)
        ((cn-special? v) (cn-convert-special s v kind))
        ((and (dl-number? v) (<= (bytes (tag v)) (if (= kind "double") 15 7))) (one kind v))
        ((and (dl-number? v) (not (sx-fixnum? v))) (cn-bignum-float s v kind))
        ((cn-minus-zero v) (cn-signed-magnitude (one kind (iv-num 0)) true))
        ((and (= kind "double") (= (tag v) "single")) (one kind (at v 0)))
        (else (cn-round-float s v kind))))
(defun cn-complex ((s node) (x node) (y node)) node
  (if (or (cn-special? x) (cn-special? y))
    (let* ((kind (dl-promote x y)) (a (cn-fit s x kind)) (b (cn-fit s y kind)))
      (if (ci-ok s) (dl-complex a b) (ci-nil)))
    (dl-complex x y)))
(defun cn-op ((s node) (x node) (y node) (op str)) node
  (cond ((not (ci-ok s)) (ci-nil))
        ((and (dl-real? x) (dl-real? y) (or (dl-float? x) (dl-float? y)))
         (let* ((kind (dl-promote x y)) (a0 (cn-fit s x kind)) (b0 (cn-fit s y kind))
                (a (if (ci-ok s) (cn-fp-input s a0) a0))
                (b (if (ci-ok s) (cn-fp-input s b0) b0)))
           (cond ((not (ci-ok s)) (ci-nil))
                 ((or (cn-special? a) (cn-special? b)) (cn-special-op s a b op))
                 ((and (= op "/") (= (tag (dl-exact b)) "0")) (cn-float-zero-divisor s a b))
                 (else (cn-finite-op s a b op)))))
        ((or (= (tag x) "complex") (= (tag y) "complex")) (cn-complex-op s x y op))
        ((and (= op "/") (= (tag y) "0")) (ci-division-error s op x y))
        (else (dl-qmath x y op))))
 ; EXPT with a bounded integral exponent retains the numeric contagion
; of its arguments. Compute exact rational power, then round to float.
 ; Integral complex powers use exact rational components and exponentiation
; by squaring before rounding to the selected floating component type.
(defun cn-complex-power ((base node) (power i64)) node
  (let ((n (node (decimal power))) (factor (dl-box base)) (accum (dl-box (iv-num 1))))
    (while (> (pos n) 0)
      (when (= (rem (pos n) 2) 1)
        (dl-store accum (dl-qmath (dl-load accum) (dl-load factor) "*")))
      (set-tag! n (decimal (/ (pos n) 2)))
      (when (> (pos n) 0)
        (dl-store factor (dl-qmath (dl-load factor) (dl-load factor) "*"))))
    (dl-load accum)))
(defun cn-complex-integral-expt ((s node) (x node) (y node)) node
  (let* ((power (integer (tag (dl-exact y))))
         (a (dl-realpart x)) (b (dl-imagpart x))
         (floating (or (dl-float? a) (dl-float? y)))
         (kind (dl-promote a y))
         (base (dl-complex (dl-exact a) (dl-exact b))))
    (if (and (< power 0) (dl-number-equal base (iv-num 0)))
      (ci-division-error s "expt" x y)
      (let* ((positive (cn-complex-power base (if (< power 0) (- 0 power) power)))
             (value (if (< power 0) (dl-qmath (iv-num 1) positive "/") positive)))
        (if floating
          (let* ((real (cn-fit s (dl-realpart value) kind))
                 (imag (if (ci-ok s) (cn-fit s (dl-imagpart value) kind) (ci-nil))))
            (if (ci-ok s) (dl-complex real imag) (ci-nil)))
          value)))))
(defun cn-integral-expt ((s node) (x node) (y node)) node
  (let* ((power (dl-exact y)) (float-result (or (dl-float? x) (dl-float? y)))
         (kind (dl-promote x y)))
    (if (and (dl-neg? (tag power)) (dl-number-equal x (iv-num 0)))
      (ci-division-error s "expt" x y)
      (let ((v (dl-qpow (dl-exact x) power)))
        (if float-result
          (let ((rounded (cn-fit s v kind)))
            (when (and (ci-ok s) (= (tag (dl-exact rounded)) "0")
                       (cn-sign-bit-set x)
                       (/= (rem (pos power) 2) 0))
              (put rounded "negative-zero"))
            (if (and (ci-ok s) (/= (tag v) "0") (= (tag (dl-exact rounded)) "0"))
              (cn-power-underflow s "expt" rounded) rounded))
          v)))))
(defun cn-math ((s node) (op str) (args node)) node
  (let ((n (size args)))
    (cond ((and (= n 2) (dl-number? (at args 0)) (dl-number? (at args 1))
                (or (= op "+") (= op "-") (= op "*") (= op "/"))) (dl-exact-op (at args 0) (at args 1) op))
          ((or (= op "min") (= op "max")) (cn-extremum s op args))
          ((and (= n 1) (cn-special? (at args 0)))
           (let ((x (at args 0)))
             (cond ((= op "-") (cn-negate x))
                   ((= op "/") (cn-op s (iv-num 1) x op))
                   (else x))))
          ((< n 2)
           (if (and (= n 1) (= op "/")) (cn-op s (iv-num 1) (at args 0) op) (dl-math op args)))
          ((or (= op "gcd") (= op "lcm")) (dl-math op args))
          (else (fold (i 1 n) (acc (at args 0)) (cn-op s acc (at args i) op))))))


; Clone the mutable generator limbs, never the caller's state cells.
 ; The condition records the actual accepted type, not a broader REAL.
(defun cf-random-type-error ((s node) (op str) (v node)) node
  (let* ((cl (ci-package s "cl")) (or-type (ci-intern cl "or"))
         (expected (if (= op "make-random-state")
                     (dl-pair or-type (ci-two (ci-intern cl "random-state") (ci-intern cl "boolean")))
                     (dl-pair or-type (ci-two (ci-two (ci-intern cl "float") (ci-one (one "single" (iv-num 0))))
                                                    (ci-two (ci-intern cl "integer") (iv-num 1)))))))
    (ci-exit s "error" (node "type-error") (add (add (two "condition" (node "type-error") (node op)) v) expected))))
(defun cf-random ((s node) (op str) (args node) (x node) (y node)) node
  (let ((n (size args)) (current (ci-var s "*random-state*")))
    (cond
      ((= op "random-state-p") (if (= n 1) (dl-bool (mt-state? x)) (ci-bad s op)))
      ((or (= op "make-random-state") (= op "sb-ext::seed-random-state"))
       (if (> n 1) (ci-bad s op) (mt-make s x (= op "sb-ext::seed-random-state"))))
      ((or (< n 1) (> n 2)) (ci-bad s op))
      (else
       (let ((state (if (= n 1) current y)))
         (cond ((not (mt-ready? state)) (ci-wrong s op state "random-state"))
               ((cn-special? x) (cf-random-type-error s op x))
               ((not (and (or (dl-number? x) (dl-float? x)) (> (dl-qcmp x (iv-num 0)) 0))) (cf-random-type-error s op x))
               ((dl-number? x) (mt-integer state x))
               (else (mt-float s state x))))))))
