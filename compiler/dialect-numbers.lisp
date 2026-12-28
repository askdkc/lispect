; Finite binary floating values use a rounded dyadic fraction. Calculate
; with exact integers, then round to nearest, ties to even, at the selected
; precision. Neither input parsing nor evaluation needs a host Lisp.
(defun dl-float? ((x node)) bool (or (= (tag x) "single") (= (tag x) "double")))
(defun dl-real? ((x node)) bool (or (dl-rational? x) (dl-float? x)))
(defun dl-numeric? ((x node)) bool (or (dl-real? x) (= (tag x) "complex")))
(defun dl-exact ((x node)) node (if (dl-float? x) (at x 0) x))
(defun dl-pow ((base i64) (e i64)) node
  (if (and (= base 2) (>= e 0) (< e 63)) (node (decimal (shl 1 e)))
    (dl-expt (node (decimal base)) (node (decimal e)))))
(defun dl-scale ((v node) (radix i64) (e i64)) node
  (if (= e 0) v (dl-exact-op v (dl-pow radix (if (< e 0) (- e) e)) (if (< e 0) "/" "*"))))
 ; Compare n/d with radix^e by scaling just one integer. Correct
; the estimate with integer multiplication, avoiding ratio reduction
; and repeated division when the exponent is negative.
(defun dl-log-floor ((x node) (radix i64)) i64
  (let* ((n (dl-num x)) (d (dl-den x))
         (digits (- (bytes (tag n)) (bytes (tag d))))
         (estimate (if (= radix 10) digits (/ (* digits 3322) 1000)))
         (step (node (decimal radix))) (e (node (decimal estimate)))
         (left (dl-box (if (< estimate 0) (dl-mul n (dl-pow radix (- estimate))) n)))
         (right (dl-box (if (> estimate 0) (dl-mul d (dl-pow radix estimate)) d))))
    (if (< (dl-cmp (at left 0) (at right 0)) 0)
      (while (< (dl-cmp (at left 0) (at right 0)) 0)
        (dl-store left (dl-mul (at left 0) step))
        (set-tag! e (decimal (- (integer (tag e)) 1))))
      (progn
        (dl-store right (dl-mul (at right 0) step))
        (while (>= (dl-cmp (at left 0) (at right 0)) 0)
          (dl-store right (dl-mul (at right 0) step))
          (set-tag! e (decimal (+ (integer (tag e)) 1))))))
    (integer (tag e))))
(defun dl-nearest ((positive node)) node
  (let* ((d (dl-den positive)) (pair (dl-divmod (dl-num positive) d))
         (q (at pair 0)) (r (at pair 1)) (cmp (dl-cmp (dl-add r r) d)))
    (if (or (> cmp 0) (and (= cmp 0) (= (rem (dl-digit (tag q) 0) 2) 1))) (dl-add q (node "1")) q)))
(defun dl-to-float ((x node) (kind str)) node
  (unless (or (= kind "single") (= kind "double")) (error "expected float prototype"))
  (if (= (tag x) kind) x
    (let* ((v (dl-exact x)) (sign (dl-neg? (tag (dl-num v)))) (a (dl-abs-exact v))
           (double (= kind "double")) (p (if double 53 24)))
      (if (= (tag a) "0") (dl-append (node kind) a)
        (let* ((e (dl-log-floor a 2)) (floor-exp (if double -1022 -126))
               (shift (- (if (< e floor-exp) floor-exp e) (- p 1)))
               (rounded (dl-nearest (dl-scale a 2 (- shift)))))
          (when (or (> e (if double 1023 127))
                    (and (= e (if double 1023 127)) (>= (dl-cmp rounded (dl-pow 2 p)) 0)))
            (error "floating-point overflow"))
          (dl-append (node kind) (dl-scale (if sign (dl-neg rounded) rounded) 2 shift)))))))
(defun dl-decimal-float ((digits str) (exp i64) (kind str)) node
  (dl-to-float (dl-scale (node digits) 10 exp) kind))
(defun dl-zeros ((n i64)) str (fold (i 0 n) (s "") (cat s "0")))
(defun dl-float-show ((v node) (cl bool)) str
  (let* ((value (dl-exact v)) (sign (dl-neg? (tag (dl-num value)))) (a (dl-abs-exact value))
         (suffix (if (and cl (= (tag v) "double")) "d0" "")))
    (if (= (tag a) "0") (cat "0.0" suffix)
      (let* ((e (dl-log-floor a 10)) (max-digits (if (= (tag v) "double") 17 9))
             (digits (node "")) (places (node "0")))
        (fold (i 0 max-digits) (k 0)
          (when (= (tag digits) "")
            (let* ((scale (- i e)) (mantissa (dl-nearest (dl-scale a 10 scale)))
                   (back (dl-scale mantissa 10 (- scale))))
              (when (or (= i (- max-digits 1)) (= (dl-qcmp a (dl-exact (dl-to-float back (tag v)))) 0))
                (set-tag! digits (tag mantissa)) (set-tag! places (decimal scale))))) 0)
        (let* ((s (tag digits)) (point (- (bytes s) (integer (tag places))))
               (printed (cond ((<= point 0) (cat "0." (cat (dl-zeros (- point)) s)))
                              ((>= point (bytes s)) (cat s (cat (dl-zeros (- point (bytes s))) ".0")))
                              (else (cat (slice s 0 point) (cat "." (slice s point (bytes s))))))))
          (cat (if sign "-" "") (cat printed suffix)))))))
(defun dl-promote ((a node) (b node)) str
  (if (or (= (tag a) "double") (= (tag b) "double")) "double" "single"))
(defun dl-realpart ((x node)) node (if (= (tag x) "complex") (at x 0) x))
(defun dl-imagpart ((x node)) node
  (cond ((= (tag x) "complex") (at x 1)) ((dl-float? x) (dl-to-float (node "0") (tag x))) (else (node "0"))))
(defun dl-complex ((a node) (b node)) node
  (unless (and (dl-real? a) (dl-real? b)) (error "expected real components"))
  (if (or (dl-float? a) (dl-float? b))
    (let ((kind (dl-promote a b)))
      (dl-append (dl-append (node "complex") (dl-to-float a kind)) (dl-to-float b kind)))
    (if (= (tag b) "0") a (dl-append (dl-append (node "complex") a) b))))
(defun dl-number-equal ((a node) (b node)) bool
  (and (= (dl-qcmp (dl-realpart a) (dl-realpart b)) 0)
       (= (dl-qcmp (dl-imagpart a) (dl-imagpart b)) 0)))
(defun dl-abs-real ((v node)) node
  (if (dl-float? v) (dl-to-float (dl-abs-exact (at v 0)) (tag v)) (dl-abs-exact v)))
(defun dl-qmath ((x node) (y node) (op str)) node
  (cond
    ((and (dl-number? x) (dl-number? y)) (dl-exact-op x y op))
    ((or (= (tag x) "complex") (= (tag y) "complex"))
     (let ((a (dl-realpart x)) (b (dl-imagpart x)) (c (dl-realpart y)) (d (dl-imagpart y)))
       (cond ((or (= op "+") (= op "-")) (dl-complex (dl-qmath a c op) (dl-qmath b d op)))
             ((= op "*") (dl-complex (dl-qmath (dl-qmath a c "*") (dl-qmath b d "*") "-")
                                     (dl-qmath (dl-qmath a d "*") (dl-qmath b c "*") "+")))
             ((= op "/")
              (let ((den (dl-qmath (dl-qmath c c "*") (dl-qmath d d "*") "+")))
                (dl-complex (dl-qmath (dl-qmath (dl-qmath a c "*") (dl-qmath b d "*") "+") den "/")
                            (dl-qmath (dl-qmath (dl-qmath b c "*") (dl-qmath a d "*") "-") den "/"))))
             (else (error "expected real number") (node "nil")))))
    ((or (dl-float? x) (dl-float? y))
     (let* ((kind (dl-promote x y)) (a (dl-exact (dl-to-float x kind))) (b (dl-exact (dl-to-float y kind))))
       (dl-to-float (dl-exact-op a b op) kind)))
    (else (dl-exact-op x y op))))
