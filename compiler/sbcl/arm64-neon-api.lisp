; SBCL src/compiler/arm64/simd-pack.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
(defun ne-install ((s node)) unit
  (pe-macros s "sb-vm" "simd-expand" "simd-pack-dispatch")
  (pe-functions s "sb-ext" "simd-value"
    "simd-pack-p simd-pack-element-type %make-simd-pack-ub64 %make-simd-pack-ub32 %make-simd-pack-single %make-simd-pack-double")
  (pe-functions s "sb-kernel" "simd-value" "%make-simd-pack %simd-pack-low %simd-pack-high %simd-pack-tag")
  (xm-private s "sb-vm" "simd-value"
    "%simd-pack-ref-8 %simd-pack-ref-16 %simd-pack-ref-32 %simd-pack-ref-64
     %simd-pack-signed-ref-8 %simd-pack-signed-ref-16 %simd-pack-signed-ref-32 %simd-pack-signed-ref-64
     %simd-pack-ref-single %simd-pack-ref-double %simd-pack-single-item %simd-pack-double-item")
  (each (s64-neon-vops) (lambda ((row node)) unit
    (when (ci-ok s) (is64-template s row "neon-generator")))))
(defun ne64-box ((s node) (dest node) (vop node) (name str) (regs node)) node
  (let* ((raw (= name "%make-simd-pack")) (rd (vg-reg s regs (if raw 3 1)))
         (tag0 (if raw (vg-reg s regs 0) (vg-reg s regs 2)))
         (id (if raw 0 (ne-id (slice name 15 (bytes name))))) (x (at vop 10))
         (sys (ao64-system? s (if (> (size x) 5) (at x 5) (ci-nil)))))
    (if (< id 0) (ci-type-error s "unknown SIMD element kind")
      (ao64-fixed s dest vop rd 4 101 15 (ci-nil) sys false
        (lambda () unit
          (unless raw (co64-words s dest (mv-wide tag0 (* id 2) false)))
          (ib-word s dest (co64-pair 30 tag0 9 0))
          (if raw
            (progn (ib-word s dest (co64-pair (vg-reg s regs 1) (vg-reg s regs 2) 9 2)) (progn0))
            (co64-words s dest (ne64-stack false (vg-reg s regs 0) 9 2))))))))
(defun ne64-registers ((s node) (op str) (regs node) (lane node)) node
  (let ((a (vg-reg s regs 0)) (b (vg-reg s regs 1)))
    (cond ((ci-has " %simd-pack-low %simd-pack-high " op)
           (one "words" (iv-num (ne64-extract b a (if (= op "%simd-pack-low") 0 1)))))
          ((= op "%make-simd-pack-ub64")
           (let ((d (vg-reg s regs 2)))
             (two "words" (iv-num (ne64-insert d a 0)) (iv-num (ne64-insert d b 1)))))
          ((= op "%make-simd-pack-double") (one "words" (iv-num (ne64-zip (vg-reg s regs 2) a b true))))
          ((= op "%make-simd-pack-single")
           (ne64-pack-single a b (vg-reg s regs 2) (vg-reg s regs 3) (vg-reg s regs 4) (vg-reg s regs 5)))
          ((ci-has " %simd-pack-single-item %simd-pack-double-item " op)
           (let ((double (= op "%simd-pack-double-item")))
             (if (bn-count? lane (if double 1 3)) (one "words" (iv-num (ne64-item b a (pos lane) double)))
               (ci-type-error s "SIMD lane index"))))
          ((= op "sap-ref-128")
           (one "words" (iv-num (+ 1021339648 (shl b 16) (shl a 5) (vg-reg s regs 2)))))
          ((= op "%set-sap-ref-128")
           (one "words" (iv-num (+ 1017145344 (shl (vg-reg s regs 2) 16) (shl b 5) a))))
          ((= op "move-to-neon") (one "words" (iv-num (+ 1019215872 (shl 1 12) (shl a 5) b))))
          ((= op "move-neon-arg")
           (let ((dst (at regs 2)))
             (if (ne64-reg? dst) (ne64-move (vg-reg s regs 2) a)
               (ne64-stack false a b (pos (at dst 17))))))
          ((ci-has " neon-move %simd-pack-int-to-double %simd-pack-int-to-single " op) (ne64-move b a))
          (else (ci-bad s op)))))
(defun ne64-generate ((s node) (op str) (vop node)) node
  (let ((regs (vg-registers s vop)) (dest (ci-var s "sb-assem::*current-destination*")))
    (if (or (= op "%make-simd-pack") (begins op "move-from-neon/"))
      (ne64-box s dest vop op regs)
      (let ((words (ne64-registers s op regs (ci-car (at vop 9)))))
        (when (ci-ok s) (co64-words s dest words))
        (node "values")))))

; LOAD-NEON-IMMEDIATE. Share non-repeating constants in ASMSTREAM's
; aligned pool. The raw register-only API can also materialize two words.
(defun ne64-literal ((s node) (dest node) (dst node) (value node)) node
  (let* ((lo (cn-low-word (at value 1))) (hi (cn-low-word (at value 2)))
         (reg (pos (at dst 17))) (imm (if (= lo hi) (ne64-movi reg lo) (missing))))
    (if (found imm) (progn (co64-words s dest imm) (node "values"))
      (let ((pair (il64-register s (ci-two (ci-keyword s "oword") (ne-bits value)))))
        (if (ci-ok s) (en-instruction s dest "load-neon-label" (two "args" (iv-num reg) (ci-cdr pair)))
          (ci-nil))))))
