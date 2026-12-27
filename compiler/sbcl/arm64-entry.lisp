; SBCL 2.6.11 src/compiler/arm64/{insts,call}.lisp and codegen.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Finalize SIMPLE-FUN headers only after branch and alignment relaxation.
(defun ae-header ((s node) (seg node) (boxed-bytes node)) node
  (let ((note (tn-record "sb-assem::back-patch" 4)))
    (set-at! note 3 (iv-num 8))
    (set-at! note 4 (one "arm64-fun-header" boxed-bytes))
    (sg-reserve s seg note)))
(defun ae-patch ((s node) (seg node) (fn node) (position node)) unit
  (let ((bytes0 (+ (pos position) (pos (at fn 0)))))
    (if (/= (logand bytes0 15) 0)
      (progn (ci-error s "error" "misaligned SIMPLE-FUN header") (progn0))
      (progn (as-bytes s seg 8 (logior 65 (shl bytes0 5)) false) (progn0)))))
(defun ae-save-lr () i64 (+ 4177526784 (shl 1 10) (shl 29 5) 30))
(defun ae-setup-sp ((words i64)) i64
  (let ((n (* words 8)))
    (cond ((or (< words 2) (>= words 2097152)) -1)
          ((< n 4096) (+ 2432696320 (shl n 10) (shl 29 5) 27))
          ((= (logand n 4095) 0) (+ 2432696320 4194304 (shl (shr n 12) 10) (shl 29 5) 27))
          (else -1))))
(defun ae-elsewhere? ((position i64) (kind str) (elsewhere i64)) bool
  (if (ci-has " single-value-return unknown-return known-return " kind)
    (< elsewhere position) (<= elsewhere position)))
