; SBCL 2.6.11 src/code/numbers.lisp, CMUCL public domain.
; See COPYING and CREDITS. Arithmetic on each real component goes
; through the same contagion, rounding and condition checks as real CL.
(defun cn-canonical-complex ((s node) (a node) (b node)) node
  (if (ci-ok s) (cn-complex s a b) (ci-nil)))
(defun cn-abs-real ((x node)) node
  (if (cn-special? x) (cn-special-cast x (tag x) false) (dl-abs-real x)))
(defun cn-negate ((x node)) node
  (cond ((cn-special? x) (cn-special-cast x (tag x) (not (cn-sign-bit-set x))))
        ((dl-float? x) (cn-signed-magnitude (dl-abs-real x) (not (cn-sign-bit-set x))))
        ((= (tag x) "complex") (two "complex" (cn-negate (at x 0)) (cn-negate (at x 1))))
        (else (dl-exact-op (iv-num 0) x "-"))))
(defun cn-complex-add ((s node) (x node) (y node) (op str)) node
  (let ((a (cn-op s (dl-realpart x) (dl-realpart y) op))
        (b (cond ((/= (tag y) "complex") (dl-imagpart x))
                 ((= (tag x) "complex") (cn-op s (at x 1) (at y 1) op))
                 ((= op "-") (cn-negate (at y 1))) (else (at y 1)))))
    (cn-canonical-complex s a b)))
(defun cn-complex-scalar ((s node) (z node) (r node) (op str)) node
  (cn-canonical-complex s (cn-op s (at z 0) r op) (cn-op s (at z 1) r op)))
(defun cn-complex-product ((s node) (x node) (y node)) node
  (cond ((/= (tag x) "complex") (cn-complex-scalar s y x "*"))
        ((/= (tag y) "complex") (cn-complex-scalar s x y "*"))
        (else
          (let ((a (at x 0)) (b (at x 1)) (c (at y 0)) (d (at y 1)))
            (cn-canonical-complex s
              (cn-op s (cn-op s a c "*") (cn-op s b d "*") "-")
              (cn-op s (cn-op s a d "*") (cn-op s b c "*") "+"))))))
; TWO-ARG-/ divides through by the larger denominator component.
; Squaring both components first can underflow or overflow unnecessarily.
(defun cn-divide-pair ((s node) (a node) (b node) (c node) (d node)) node
  (let* ((by-real (cn-real-test s ">" (cn-abs-real c) (cn-abs-real d)))
         (large (if by-real c d)) (small (if by-real d c))
         (r (cn-op s small large "/"))
         (dn (cn-op s large (cn-op s r small "*") "+"))
         (ar (cn-op s a r "*")) (br (cn-op s b r "*"))
         (re (if by-real (cn-op s a br "+") (cn-op s ar b "+")))
         (im (if by-real (cn-op s b ar "-") (cn-op s br a "-"))))
    (cn-canonical-complex s (cn-op s re dn "/") (cn-op s im dn "/"))))
(defun cn-complex-op ((s node) (x node) (y node) (op str)) node
  (cond ((or (= op "+") (= op "-")) (cn-complex-add s x y op))
        ((= op "*") (cn-complex-product s x y))
        ((/= (tag y) "complex") (cn-complex-scalar s x y "/"))
        (else (cn-divide-pair s (dl-realpart x) (dl-imagpart x) (at y 0) (at y 1)))))
; ARM64 sign of exact zero under round-to-nearest. Underflow of a
; nonzero exact result is handled separately by CN-ROUND-FLOAT.
(defun cn-zero-sign ((s node) (a node) (b node) (op str)) bool
  (let ((sa (cn-sign-bit-set a)) (sb (cn-sign-bit-set b)))
    (cond ((or (= op "*") (= op "/")) (/= sa sb))
          ((= sa (if (= op "-") (not sb) sb)) sa)
          (else (= (cn-rounding-mode s) 2)))))
(defun cn-finite-op ((s node) (a node) (b node) (op str)) node
  (let ((v (dl-exact-op (dl-exact a) (dl-exact b) op)))
    (if (= (tag v) "0")
      (cn-signed-magnitude (one (tag a) v) (cn-zero-sign s a b op))
      (cn-round-real s v (tag a) op))))
