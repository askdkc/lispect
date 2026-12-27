; SBCL 2.6.11 src/code/float-trap.lisp and src/compiler/arm64/parms.lisp.
; CMUCL public domain. See COPYING and CREDITS. Per-image FPSR/FPCR
; fields keep CL changes isolated from the Lispect compiler and host.
(defun cn-trap-bit ((key str)) i64
  (cond ((= key "invalid") 1) ((= key "divide-by-zero") 2) ((= key "overflow") 4)
        ((= key "underflow") 8) ((= key "inexact") 16) (else 0)))
; By default a nonzero mathematical power rounded entirely to zero
; signals a range error. Explicit trap settings override this policy.
; Keep the policy bit outside the ARM64 exception and rounding fields.
(defun cn-power-range-bit () i64 (shl 1 16))
(defun cn-default-modes () i64 (logior (cn-power-range-bit) (shl 7 8)))
(defun cn-power-underflow ((s node) (op str) (rounded node)) node
  (if (or (cn-note-exception s 8) (/= 0 (logand (cn-modes s) (cn-power-range-bit))))
    (ci-error s "floating-point-underflow" op) rounded))
(defun cn-modes ((s node)) i64 (pos (at s 46)))
(defun cn-set-modes ((s node) (modes i64)) unit (move (at s 46) modes))
; ARM64 FPCR RMode occupies 23:22, FZ is bit 24.
(defun cn-rounding-code ((key str)) i64
  (cond ((= key "nearest") 0) ((= key "positive-infinity") 1)
        ((= key "negative-infinity") 2) ((= key "zero") 3) (else -1)))
(defun cn-rounding-mode ((s node)) i64 (logand (shr (cn-modes s) 22) 3))
(defun cn-rounding-name ((s node)) str
  (let ((mode (cn-rounding-mode s)))
    (cond ((= mode 0) "nearest") ((= mode 1) "positive-infinity")
          ((= mode 2) "negative-infinity") (else "zero"))))
(defun cn-fast-mode ((s node)) bool (/= (logand (cn-modes s) 16777216) 0))
(defun cn-pack-modes ((traps i64) (flags i64) (mode i64) (fast bool)) i64
  (logior (logior (shl (logand traps 255) 8) (logand flags 255))
          (logior (shl mode 22) (if fast 16777216 0))))
(defun cn-outward? ((mode i64) (negative bool)) bool
  (= mode (if negative 2 1)))
(defun cn-note-inexact ((s node) (tiny bool) (op str)) unit
  (cond ((and tiny (cn-note-exception s 8)) (ci-error s "floating-point-underflow" op) (progn0))
        ((cn-note-exception s 16) (ci-error s "floating-point-inexact" op) (progn0))
        (else (progn0))))
(defun cn-fp-input ((s node) (x node)) node
  (if (and (cn-fast-mode s) (cn-denormalized? x))
    (progn (cn-note-exception s 128) (cn-signed-magnitude (one (tag x) (iv-num 0)) (cn-sign-bit-set x)))
    x))
(defun cn-trap-field ((mask i64)) i64
  (logior (logior mask (shl mask 8)) (if (= (logand mask 8) 0) 0 (cn-power-range-bit))))
(defun cn-mask-modes ((modes i64) (mask i64)) i64
  (logand modes (logxor -1 (cn-trap-field mask))))
(defun cn-restore-modes ((orig i64) (active i64) (mask i64)) i64
  (logior (logand orig (cn-trap-field mask)) (cn-mask-modes active mask)))
(defun cn-note-exception ((s node) (bit i64)) bool
  (let ((modes (cn-modes s)))
    (cn-set-modes s (logior modes bit))
    (/= (logand modes (shl bit 8)) 0)))
(defun cn-default-nan ((kind str)) node (cn-special kind 0 (cn-quiet-bit kind)))
(defun cn-arithmetic-invalid ((s node) (op str) (kind str)) node
  (if (cn-note-exception s 1) (cn-invalid s op) (cn-default-nan kind)))
(defun cn-quiet-nan ((s node) (x node) (op str)) node
  (if (cn-note-exception s 1) (cn-invalid s op)
    (cn-special (tag x) (if (cn-sign-bit-set x) 1 0) (logior (cn-payload x) (cn-quiet-bit (tag x))))))
(defun cn-float-overflow ((s node) (kind str) (negative bool) (op str)) node
  (if (cn-note-exception s 4) (ci-error s "floating-point-overflow" op)
    (let ((mode (cn-rounding-mode s)))
      (cn-note-inexact s false op)
      (cond ((not (ci-ok s)) (ci-nil))
            ((or (= mode 0) (cn-outward? mode negative)) (cn-infinity kind negative))
            (else (cn-from-bits kind (if negative 1 0) (- (cn-special-exp kind) 1) -1))))))
(defun cn-float-zero-divisor ((s node) (x node) (y node)) node
  (cond ((= (get x 0) "0") (cn-arithmetic-invalid s "/" (tag x)))
        ((cn-note-exception s 2) (ci-division-error s "/" x y))
        (else (cn-infinity (tag x) (/= (cn-sign-bit-set x) (cn-sign-bit-set y))))))
