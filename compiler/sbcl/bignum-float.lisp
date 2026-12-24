; SBCL 2.6.11 src/code/bignum.lisp, 64-bit BIGNUM-TO-{SINGLE,DOUBLE}-FLOAT
; and UNARY-TRUNCATE-*-TO-BIGNUM. CMUCL public domain, see COPYING and CREDITS.
; Lispect has decimal limbs. Dividing at the guard bit gives the high
; significand and the same lower-bits-zero test as the SBCL digit window.
(defun cn-round-window ((window i64) (sticky bool)) i64
  (let ((kept (shr window 1)))
    (if (and (/= (logand window 1) 0) (or sticky (/= (logand kept 1) 0)))
      (+ kept 1) kept)))
(defun cn-bignum-float ((s node) (x node) (kind str)) node
  (let* ((mag (node (dl-mag (tag x)))) (negative (dl-neg? (tag x)))
         (len (+ 1 (dl-log-floor mag 2))) (p (cn-format-digits kind))
         (cut (- (- len p) 1)) (limit (+ (cn-bias kind) 2)))
    (cond ((> len limit) (cn-float-overflow s kind negative "float"))
          ((< cut 0) (cn-round-real s x kind "float"))
          (else
           (let* ((digits (dl-divmod mag (dl-pow 2 cut)))
                  (rounded (cn-round-window (pos (at digits 0)) (/= (get digits 1) "0")))
                  (carry (= rounded (shl 1 p))) (n (if carry (+ len 1) len)))
             (if (> n limit) (cn-float-overflow s kind negative "float")
               (cn-from-bits kind (if negative 1 0) (+ (cn-bias kind) n)
                             (if carry (shr rounded 1) rounded))))))))
(defun cn-outside-fixnum ((x node)) bool
  (let ((kind (tag x)))
    (or (< (cn-order x (cn-fixnum-limit kind true)) 0)
        (> (cn-order x (cn-fixnum-limit kind false)) 0))))
(defun cn-truncate-bignum ((s node) (x node) (multiple bool)) node
  (if (cn-special? x) (cn-invalid s "truncate")
    (let* ((fields (cn-decompose x true)) (mag (at fields 0))
           (signed-bits (if (= (get fields 2) "-1") (dl-neg mag) mag))
           (n (dl-scale signed-bits 2 (pos (at fields 1)))))
      (if multiple (two "values" n (one (tag x) (iv-num 0))) n))))
(defun cn-truncate-bignum-div ((s node) (quot node) (x node) (y node)) node
  (if (cn-number-equal y (iv-num 0)) (ci-error s "division-by-zero" "truncate")
    (let ((n (cn-truncate-bignum s quot false)))
      (if (ci-ok s) (two "values" n (cn-op s x (cn-op s quot y "*") "-")) (ci-nil)))))
