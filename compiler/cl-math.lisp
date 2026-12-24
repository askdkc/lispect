; Number constants use exact mantissas. Long and short select the
; double and single binary formats available to this image.
(defun cn-constant ((s node) (key str) (value node)) unit
  (ci-intern (ci-package s "cl") key) (ci-global s key value) (progn0))
(defun cn-floats ((s node) (dbl bool)) unit
  (let* ((kind (if dbl "double" "single")) (p (if dbl 53 24)) (high (if dbl 1024 128))
         (maxval (dl-mul (dl-sub (dl-pow 2 p) (iv-num 1)) (dl-pow 2 (- high p))))
         (neg (dl-neg maxval)) (eps (dl-ratio (dl-add (dl-pow 2 (- p 1)) (iv-num 1)) (dl-pow 2 (- (* 2 p) 1)))))
    (each (read-all (if dbl "double-float long-float" "single-float short-float"))
      (lambda ((name node)) unit
        (cn-constant s (cat "most-positive-" (tag name)) (one kind maxval))
        (cn-constant s (cat "most-negative-" (tag name)) (one kind neg))
        (cn-constant s (cat (tag name) "-epsilon") (one kind eps))
        (cn-constant s (cat (tag name) "-negative-epsilon") (one kind (dl-scale eps 2 -1)))))))
(defun cn-init ((s node)) unit
  (cn-floats s true) (cn-floats s false)
  (let ((names (read-all "boole-clr boole-and boole-andc2 boole-1 boole-andc1 boole-2 boole-xor boole-ior
                         boole-nor boole-eqv boole-c2 boole-orc2 boole-c1 boole-orc1 boole-nand boole-set")))
    (fold (i 0 16) (n 0) (cn-constant s (get names i) (iv-num i)) 0) (progn0)))
(defun cn-bits ((s node) (op str) (args node)) node
  (let* ((boole (= op "boole")) (a (ci-arg args (if boole 1 0))) (b (ci-arg args (if boole 2 1))))
    (cond
      ((not (fold (i 0 (size args)) (ok true) (and ok (integer? (get args i))))) (ci-unsupported s "wide logical operation"))
      ((= op "lognot") (if (= (size args) 1) (iv-num (logxor -1 (pos a))) (ci-bad s op)))
      ((or (= op "logand") (= op "logior") (= op "logxor") (= op "logeqv"))
       (iv-num (fold (i 0 (size args)) (acc (if (or (= op "logand") (= op "logeqv")) -1 0))
         (let ((v (pos (at args i))))
           (cond ((= op "logand") (logand acc v)) ((= op "logior") (logior acc v))
                 ((= op "logxor") (logxor acc v)) (else (logxor -1 (logxor acc v))))))))
      ((/= (size args) (if boole 3 2)) (ci-bad s op))
      (else
        (let* ((k (if boole (pos (at args 0)) (pos (ci-var s (cat "boole-" (slice op 3 (bytes op)))))))
               (x (pos a)) (y (pos b)))
          (if (or (< k 0) (> k 15)) (ci-type-error s op)
            (iv-num (fold (i 0 4) (v 0)
              (if (= (logand (shl 1 i) k) 0) v
                (logior v (logand (if (< i 2) x (logxor x -1))
                                  (if (= (rem i 2) 0) y (logxor y -1)))))))))))))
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
(defun cn-number ((s node) (op str) (x node) (y node)) node
  (cond ((= op "log")
         (if (and (dl-real? x) (> (dl-qcmp x (iv-num 0)) 0)
                  (or (ci-null y) (and (dl-real? y) (> (dl-qcmp y (iv-num 0)) 0) (/= (dl-qcmp y (iv-num 1)) 0))))
           (let* ((scale (dl-pow 10 22)) (ln2 (cn-series (iv-num 2) scale))
                  (divisor (if (ci-null y) scale (cn-ln y scale ln2))))
             (if (= (tag divisor) "0") (ci-unsupported s "log precision")
               (dl-to-float (dl-ratio (cn-ln x scale ln2) divisor) (dl-promote x y))))
           (ci-unsupported s "log domain")))
        ((not (dl-float? x)) (ci-type-error s op))
        ((= op "float-radix") (iv-num 2))
        (else
          (let* ((v (dl-exact x)) (a (dl-abs-exact v)) (sign (iv-num (if (dl-neg? (tag (dl-num v))) -1 1)))
                 (e (if (= (tag a) "0") 0 (- (dl-log-floor a 2) (if (= (tag x) "double") 52 23)))))
            (add (two "values" (dl-scale a 2 (- e)) (iv-num e)) sign)))))
(defun cn-subst ((s node) (x node) (y node) (tree node) (level i64)) node
  (cond ((ci-eql tree y) x) ((not (ci-pair tree)) tree)
        ((or (> level 180) (not (ci-budget s))) (ci-unsupported s "subst depth"))
        (else (dl-pair (cn-subst s x y (ci-car tree) (+ level 1)) (cn-subst s x y (ci-cdr tree) (+ level 1))))))
(defun cn-character ((s node) (op str) (x node)) node
  (cond ((= op "name-char") (ca-char s (iv-num (cs-code s (ci-name x)))))
        ((/= (tag x) "char") (ci-type-error s op))
        ((= op "char-name")
         (let ((code (pos (dl-char-code x))) (names (at s 26)))
           (if (and (>= code 0) (< code (size names)) (found (at names code))) (dl-text (get names code)) (ci-nil))))
        (else (one "char" (node (if (= op "char-downcase") (lower (get x 0)) (dialect-upper (get x 0))))))))
(defun cn-minus-zero ((x node)) bool
  (and (dl-float? x) (> (size x) 1) (= (get x 1) "negative-zero")))
; Float nodes are immutable. Cache their exact decomposition once.
; SBCL src/code/float.lisp FLOAT-SIGN: transfer the sign bit including
; negative zero, retaining the magnitude and float contagion of operand 2.
(defun cn-float-sign ((s node) (args node)) node
  (let* ((n (size args)) (x (ci-arg args 0))
         (y (if (= n 1) (one (tag x) (iv-num 1)) (ci-arg args 1))))
    (cond ((or (< n 1) (> n 2)) (ci-bad s "float-sign"))
          ((or (not (dl-float? x)) (not (dl-float? y))) (ci-type-error s "float-sign"))
          (else (let* ((negative (or (cn-minus-zero x) (dl-neg? (tag (dl-num x)))))
                       (kind (dl-promote x y)) (mag (dl-abs-exact y)))
                  (if (and negative (= (tag mag) "0"))
                    (two kind (iv-num 0) (node "negative-zero"))
                    (dl-to-float (if negative (dl-exact-op (iv-num -1) mag "*") mag) kind)))))))
(defun cn-decode ((s node) (x node)) node
  (if (not (dl-float? x)) (ci-type-error s "decode-float")
    (let ((i (if (cn-minus-zero x) 2 1)))
      (when (= (size x) i) (push! x (cn-decompose s x))) (at x i))))
(defun cn-decompose ((s node) (x node)) node
  (if (not (dl-float? x)) (ci-type-error s "decode-float")
    (let* ((a (dl-abs-exact (dl-exact x))) (e (if (= (tag a) "0") 0 (+ 1 (dl-log-floor a 2)))))
      (add (two "values" (one (tag x) (dl-scale a 2 (- e))) (iv-num e))
           (one (tag x) (iv-num (if (or (cn-minus-zero x) (dl-neg? (tag (dl-num x)))) -1 1)))))))
(defun cn-large ((x node)) bool
  (and (dl-float? x) (> (bytes (tag (dl-num x))) (if (= (tag x) "double") 300 34))))
(defun cn-show ((x node)) str
  (if (= (tag x) "complex")
    (cat4 "#C(" (cn-show (at x 0)) " " (cat (cn-show (at x 1)) ")"))
    (cond ((cn-minus-zero x) (if (= (tag x) "double") "-0.0d0" "-0.0"))
          ((cn-large x) (cat (tag (dl-num x)) (if (= (tag x) "double") ".0d0" ".0")))
          (else (dl-show x true true)))))
(defun cn-fit ((s node) (v node) (kind str)) node
  (cond ((= (tag v) kind) v)
        ((and (dl-number? v) (<= (bytes (tag v)) (if (= kind "double") 15 7))) (one kind v))
        ((and (= kind "double") (= (tag v) "single")) (one kind (at v 0)))
        (else (let ((maxval (ci-var s (if (= kind "double") "most-positive-double-float" "most-positive-single-float"))))
          ; Round-to-nearest overflows at max + half an ulp. An exact
          ; value only slightly above max still rounds to max.
          (let ((magnitude (dl-abs-exact (dl-exact v))))
            (if (and (> (dl-qcmp magnitude maxval) 0)
                     (>= (dl-qcmp magnitude (dl-add (dl-num maxval)
                          (dl-pow 2 (if (= kind "double") 970 103)))) 0))
              (ci-error s "floating-point-overflow" "outside float range")
              (dl-to-float v kind)))))))
(defun cn-op ((s node) (x node) (y node) (op str)) node
  (cond ((not (ci-ok s)) (ci-nil))
        ((and (dl-real? x) (dl-real? y) (or (dl-float? x) (dl-float? y)))
         (let* ((kind (dl-promote x y)) (a (cn-fit s x kind)) (b (cn-fit s y kind)))
           (cond ((not (ci-ok s)) (ci-nil))
                 ((and (= op "/") (= (tag (dl-exact b)) "0")) (ci-error s "division-by-zero" op))
                 (else (cn-fit s (dl-exact-op (dl-exact a) (dl-exact b) op) kind)))))
        ((or (cn-large (dl-realpart x)) (cn-large (dl-imagpart x))
             (cn-large (dl-realpart y)) (cn-large (dl-imagpart y))) (ci-unsupported s "complex range"))
        (else (dl-qmath x y op))))
(defun cn-math ((s node) (op str) (args node)) node
  (let ((n (size args)))
    (cond ((and (= n 2) (dl-number? (at args 0)) (dl-number? (at args 1))
                (or (= op "+") (= op "-") (= op "*") (= op "/"))) (dl-exact-op (at args 0) (at args 1) op))
          ((< n 2)
           (if (and (= n 1) (= op "/")) (cn-op s (iv-num 1) (at args 0) op) (dl-math op args)))
          ((or (= op "gcd") (= op "lcm")) (dl-math op args))
          (else (fold (i 1 n) (acc (at args 0)) (cn-op s acc (at args i) op))))))
