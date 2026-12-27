; SBCL 2.6.11 src/compiler/arm64/insts.lisp TBZ* and TBNZ*.
; Derived from CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun tb64-reserve ((s node) (seg node) (reg i64) (bit i64) (nz bool) (label node)) node
  (cond ((not (and (am-label? label) (>= reg 0) (< reg 32) (>= bit 0) (< bit 64)))
         (ci-bad s "invalid ARM64 test-bit branch"))
        (else
         (let* ((note (tn-record "sb-assem::chooser" 6))
                (fn (add (add (two "arm64-test-bit" label (iv-num reg)) (iv-num bit)) (iv-num (if nz 1 0)))))
           (set-at! label 4 (node "t"))
           (set-at! note 3 (iv-num 8)) (set-at! note 4 (iv-num 2))
           (set-at! note 5 fn) (set-at! note 6 fn)
           (sg-reserve s seg note)))))
(defun tb64-shrink ((s node) (seg node) (note node) (delta i64)) bool
  (let* ((fn (at note 5)) (target (at (at fn 0) 2)) (p (pos (at note 2))))
    (if (or (not (integer? (tag target)))
            (not (s64-fits-signed? (- (- (pos target) p) (if (> (pos target) p) delta 0)) 16))) false
      (let ((patch (tn-record "sb-assem::back-patch" 4)) (short (copy fn)))
        (set-tag! short "arm64-test-bit-short")
        (set-at! patch 3 (iv-num 4)) (set-at! patch 4 short)
        (sg-reserve s seg patch) true))))
(defun tb64-word ((reg i64) (bit i64) (nz i64) (d i64)) i64
  (+ 905969664 (shl (shr bit 5) 31) (shl nz 24) (shl (logand bit 31) 19) (shl (logand d 16383) 5) reg))
(defun tb64-patch ((s node) (seg node) (fn node) (p node)) unit
  (let ((target (at (at fn 0) 2)) (x (pos (at fn 1))) (bit (pos (at fn 2))) (nz (pos (at fn 3))))
    (if (or (not (integer? (tag target))) (/= (logand (logior (pos target) (pos p)) 3) 0))
      (progn (ci-error s "error" "undefined or unaligned ARM64 test-bit destination") (progn0))
      (let ((d (/ (- (pos target) (pos p)) 4)))
        (cond ((= (tag fn) "arm64-test-bit-short")
               (if (s64-fits-signed? d 14)
                 (as-bytes s seg 4 (tb64-word x bit nz d) false)
                 (ci-error s "error" "ARM64 TBZ displacement out of range")) (progn0))
              ((s64-fits-signed? (- d 1) 19)
               (as-bytes s seg 4 (s64-logical-imm 64 3 31 x (s64-logical-code (shl 1 bit) 64)) false)
               (as-bytes s seg 4 (s64-branch (+ 1409286144 nz) 1 d true) false) (progn0))
              (else (ci-error s "error" "ARM64 test-bit displacement out of range") (progn0)))))))
