; SBCL 2.6.11 src/code/irrat.lisp. CMUCL public domain.
; See COPYING and CREDITS. Special-value paths use the dyadic image ABI.
(defun cn-pi-value () node
  (one "double" (dl-ratio (node "884279719003555") (node "281474976710656"))))
; CSSQS yields infinite rho when either component is infinite.
; COMPLEX-SQRT preserves the sign of the imaginary component.
(defun cn-complex-special-sqrt ((s node) (z node)) node
  (let* ((x (at z 0)) (y (at z 1)) (kind (tag x)) (negative (cn-sign-bit-set y))
         (inf (cn-infinity kind false)) (zero (one kind (iv-num 0))))
    (cond ((or (cn-nan? x) (cn-signaling? y)) (cn-invalid s "sqrt"))
          ((cn-infinite? y) (two "complex" inf y))
          ((not (cn-infinite? x)) (cn-invalid s "sqrt"))
          ((cn-sign-bit-set x)
           (two "complex" (if (cn-nan? y) (cn-special-cast y kind false) zero) (cn-infinity kind negative)))
          (else (two "complex" inf (if (cn-nan? y) y (cn-signed-magnitude zero negative)))))))
; COMPLEX-LOG uses ATAN(y,x). The angle at an infinite argument is an
; exact multiple of pi/4 before the final format rounding.
(defun cn-angle-quarters ((x node) (y node)) i64
  (cond ((not (cn-infinite? y)) (if (cn-sign-bit-set x) 4 0))
        ((not (cn-infinite? x)) 2)
        ((cn-sign-bit-set x) 3) (else 1)))
(defun cn-angle ((kind str) (quarters i64) (negative bool)) node
  (let ((v (dl-exact-op (dl-exact (cn-pi-value)) (dl-ratio (iv-num quarters) (iv-num 4)) "*")))
    (cn-signed-magnitude (dl-to-float v kind) negative)))
(defun cn-special-log ((s node) (v node)) node
  (if (= (tag v) "complex")
    (let ((x (at v 0)) (y (at v 1)))
      (if (or (cn-nan? x) (cn-nan? y)) (cn-invalid s "log")
        (two "complex" (cn-infinity (tag x) false)
             (cn-angle (tag x) (cn-angle-quarters x y) (cn-sign-bit-set y)))))
    (cond ((cn-nan? v) (cn-propagate s v "log"))
          ((cn-sign-bit-set v)
           (two "complex" (cn-infinity (tag v) false) (cn-angle (tag v) 4 false)))
          (else v))))
; EXPT's integer power path and REAL-EXPT's %POW dispatch. Negative
; infinity raised to an odd integer preserves its sign, also at -0.
(defun cn-odd-exponent ((v node)) bool
  (let ((p (dl-exact v))) (and (dl-number? p) (= (rem (dl-digit (tag p) 0) 2) 1))))
(defun cn-power-limit ((kind str) (infinite bool) (negative bool)) node
  (if infinite (cn-infinity kind negative)
    (cn-signed-magnitude (one kind (iv-num 0)) negative)))
(defun cn-infinite-power ((base node) (power node) (kind str)) node
  (let ((cmp (dl-qcmp (dl-abs-exact (dl-exact base)) (iv-num 1))))
    (if (= cmp 0) (one kind (iv-num 1))
      (cn-power-limit kind (/= (> cmp 0) (cn-sign-bit-set power)) false))))
(defun cn-special-expt ((s node) (x node) (y node)) node
  (let ((kind (dl-promote x y)))
    (cond ((and (cn-nan? x) (not (dl-number? y))) (cn-invalid s "expt"))
          ((and (not (cn-special? y)) (= (tag (dl-exact y)) "0")) (one kind (iv-num 1)))
          ((cn-nan? x) (cn-propagate s x "expt"))
          ((cn-signaling? y) (cn-invalid s "expt"))
          ((cn-nan? y)
           (let ((nan (cn-convert-special s y kind)))
             (cond ((cn-infinite? x) nan)
                   ((= (dl-qcmp x (iv-num 1)) 0) (one kind (iv-num 1)))
                   ((cn-sign-bit-set x) (two "complex" nan nan))
                   (else nan))))
          ((cn-infinite? x)
           (cn-power-limit kind (not (cn-sign-bit-set y))
             (and (cn-sign-bit-set x) (not (cn-special? y)) (cn-odd-exponent y))))
          (else (cn-infinite-power x y kind)))))

; SBCL src/code/irrat.lisp EXPT, REAL-EXPT and COMPLEX-EXPT.
; The negative-real branch uses the principal argument pi.
(defun cn-general-expt ((s node) (x node) (y node)) node
  (if (cn-number-equal y (iv-num 0))
    (cn-op s (iv-num 1) (cn-op s x y "*") "+")
    (let* ((logx (ce-call s (missing) (ci-cl-symbol s "log") (one "args" x)))
           (product (cn-op s y (dl-primary logx) "*")))
      (ce-call s (missing) (ci-cl-symbol s "exp") (one "args" product)))))
(defun cn-real-expt ((s node) (x node) (y node)) node
  (let* ((kind (dl-promote x y)) (base (cn-fit s x "double")) (power (cn-fit s y "double"))
         (complex (and (cn-sign-bit-set base) (not (dl-number? (dl-exact power)))))
         (pkg (ci-package s "lispect-xc-print"))
         (magnitude (ce-call s (missing) (ci-intern pkg "%pow")
                      (two "args" (if complex (cn-abs-real base) base) power))))
    (cond ((not (ci-ok s)) (ci-nil))
          (complex
            (let* ((angle (cn-op s power (ci-var s "pi") "*"))
                   (cosine (ce-call s (missing) (ci-intern pkg "%cos") (one "args" angle)))
                   (sine (ce-call s (missing) (ci-intern pkg "%sin") (one "args" angle))))
              (dl-complex (cn-fit s (cn-op s magnitude cosine "*") kind)
                          (cn-fit s (cn-op s magnitude sine "*") kind))))
          (else (cn-fit s magnitude kind)))))
