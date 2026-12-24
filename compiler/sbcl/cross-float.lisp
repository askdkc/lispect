; SBCL 2.6.11 src/code/cross-float.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
; Keep rational operands exact until the target format is selected.
(defun xc-format ((args node) (force-float bool)) str
  (fold (i 0 (size args)) (kind (if force-float "single" "rational"))
    (let ((arg (get args i)))
      (cond ((or (= arg "double") (= kind "double")) "double")
            ((= arg "single") "single") (else kind)))))
(defun xc-coerce-real ((s node) (x node) (fmt str)) node
  (cond ((= fmt "integer") (if (dl-number? x) x (ci-type-error s "coerce")))
        ((or (= fmt "rational") (= fmt "real")) (if (dl-rational? x) x (ci-type-error s "coerce")))
        ((and (= fmt "float") (dl-float? x)) x)
        ((not (ci-has " float single-float short-float double-float long-float " fmt)) (ci-type-error s "coerce"))
        (else
         (let ((kind (if (or (= fmt "double-float") (= fmt "long-float")) "double" "single")))
           (cond ((= (tag x) kind) x)
                 ((cn-minus-zero x) (cn-from-bits kind 1 0 0))
                 ((cn-infinite? x) (cn-infinity kind (cn-sign-bit-set x)))
                 ((cn-nan? x) (cn-invalid s "rational"))
                 (else (xc-flonum-from-rational (dl-exact x) kind)))))))
(defun xc-signum ((x node)) node
  (if (= (get x 0) "0") x (one (tag x) (iv-num (if (cn-sign-bit-set x) -1 1)))))
(defun xc-numeric-compare ((a node) (b node)) node
  (if (or (cn-nan? a) (cn-nan? b)) (ci-nil)
    (let ((d (cn-order a b))) (iv-num (cond ((< d 0) -1) ((> d 0) 1) (else 0))))))
(defun xc-relation ((op str) (a node) (b node)) bool
  (let ((d (xc-numeric-compare a b)))
    (cond ((ci-null d) (= op "/=")) ((= op "=") (= (pos d) 0))
          ((= op "/=") (/= (pos d) 0)) ((= op "<") (< (pos d) 0))
          ((= op ">") (> (pos d) 0)) ((= op "<=") (<= (pos d) 0)) (else (>= (pos d) 0)))))
(defun xc-compare ((op str) (args node)) node
  (dl-bool (fold (i 1 (size args)) (ok true)
    (and ok (fold (j (if (= op "/=") 0 (- i 1)) i) (yes true)
              (and yes (xc-relation op (at args j) (at args i))))))))
(defun xc-extremum ((op str) (args node)) node
  (let ((test (if (= op "max") ">" "<")))
    (fold (i 1 (size args)) (best (at args 0))
      (if (xc-relation test (at args i) best) (at args i) best))))
(defun xc-zero? ((x node)) bool (= (tag (dl-exact x)) "0"))
(defun xc-zero ((kind str) (neg bool)) node (cn-from-bits kind (if neg 1 0) 0 0))
(defun xc-binary ((s node) (op str) (x node) (y node)) node
  (let ((kind (dl-promote x y)))
    (cond ((and (= op "/") (xc-zero? y))
           (if (and (dl-rational? x) (dl-rational? y)) (ci-error s "division-by-zero" op)
             (ci-error s "error" "cross division by zero")))
          ((and (dl-rational? x) (dl-rational? y)) (dl-exact-op x y op))
          ((and (= op "+") (cn-minus-zero x) (cn-minus-zero y)) (xc-zero kind true))
          ((and (= op "-") (cn-minus-zero x) (xc-zero? y) (not (cn-minus-zero y))) (xc-zero kind true))
          ((and (= op "*") (or (cn-infinite? x) (cn-infinite? y)))
           (if (or (xc-zero? x) (xc-zero? y)) (ci-error s "error" "infinity times zero")
             (cn-infinity kind (/= (cn-sign-bit-set x) (cn-sign-bit-set y)))))
          ((or (and (= op "*") (or (cn-minus-zero x) (cn-minus-zero y)))
               (and (= op "/") (or (xc-zero? x) (and (dl-float? x) (cn-infinite? y)))))
           (xc-zero kind (/= (cn-sign-bit-set x) (cn-sign-bit-set y))))
          ((or (cn-special? x) (cn-special? y)) (cn-invalid s "rational"))
          (else (xc-flonum-from-rational (dl-exact-op (dl-exact x) (dl-exact y) op) kind)))))
(defun xc-arithmetic ((s node) (op str) (args node)) node
  (let ((n (size args)))
    (cond ((= n 0) (iv-num (if (= op "+") 0 1)))
          ((and (= n 1) (= op "-")) (cn-negate (at args 0)))
          ((and (= n 1) (= op "/"))
           (let ((x (at args 0)))
             (if (and (dl-float? x) (xc-zero? x)) (cn-infinity (tag x) (cn-sign-bit-set x))
               (xc-binary s "/" (iv-num 1) x))))
          (else (fold (i 1 n) (a (at args 0))
                  (if (ci-ok s) (xc-binary s op a (at args i)) (ci-nil)))))))
(defun xc-quotient ((s node) (op str) (a node) (b node) (floating bool)) node
  (cond ((or (cn-special? a) (cn-special? b)) (cn-invalid s op))
        ((xc-zero? b) (ci-error s "division-by-zero" op))
        (else
         (let* ((kind (dl-promote a b)) (qr (dl-quotient (dl-exact a) (dl-exact b) op))
                (q (at qr 0)) (r (at qr 1)) (negative (/= (cn-sign-bit-set a) (cn-sign-bit-set b))))
           (two "values"
             (cond ((not floating) q) ((= (tag q) "0") (xc-zero kind negative))
                   (else (xc-flonum-from-rational q kind)))
             (cond ((and (dl-rational? a) (dl-rational? b)) r)
                   ((and (not floating) (cn-minus-zero a)) (xc-zero kind negative))
                   (else (xc-flonum-from-rational r kind))))))))

; %SQRT starts with the ratio of integer roots, then takes the seven
; exact Newton steps of the cross compiler before rounding once.
(defun xc-sqrt-rational ((s node) (v node)) node
  (let* ((num (cn-isqrt-floor s (dl-num v))) (den (cn-isqrt-floor s (dl-den v))))
    (if (not (ci-ok s)) (ci-nil)
      (fold (i 0 7) (current (dl-ratio num den))
        (dl-exact-op (dl-exact-op current (dl-exact-op v current "/") "+") (iv-num 2) "/")))))
(defun xc-sqrt ((s node) (x node)) node
  (cond ((cn-special? x) (cn-invalid s "rational"))
        ((= (tag x) "0") (xc-zero "single" false))
        ((xc-zero? x) x)
        ((cn-sign-bit-set x) (ci-type-error s "isqrt"))
        (else (let ((root (xc-sqrt-rational s (dl-exact x))))
                (if (ci-ok s) (xc-flonum-from-rational root (if (dl-float? x) (tag x) "single"))
                  (ci-nil))))))
