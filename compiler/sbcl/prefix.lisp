; Sum the results at consecutive stopping points of a pure recurrence.
; The transition must not depend on the final bound. Keep both the
; ordinary scalar entry and a second entry with packed inclusive bounds.
; The second entry executes through the first requested state, then
; accumulates each additional state in order. Nothing survives the call.
(defun prefix-attach ((s node) (plan node) (words str)) node
  (when (and (= (size plan) 4) (/= words ""))
    (let ((code (sb-link-raw words)))
      (when (= (tag code) "machine-code")
        (move (at s 44) (+ (pos (at s 44)) 1))
        (push! plan (two "prefix" code (node words))))))
  plan)
(defun prefix-ready? ((plan node)) bool
  (and (= (size plan) 5) (= (get plan 4) "prefix")))
(defun prefix-first ((f node)) unit
  (arm-word f 2657550374) ; FMOV d6,x1
  (arm-word f 3544218657)) ; UBFX x1,x1,#0,#32
(defun prefix-last ((f node)) unit
  ; The caller proves last > first. x3 still holds first.
  (arm-word f 2657484996) ; FMOV x4,d6
  (arm-word f 3546348673)) ; LSR x1,x4,#32
(defun prefix-back ((f node) (pc i64)) unit
  (arm-add f 3 3 1)
  (arm-word f (s64-alu "subs" true 31 3 1))
  (arm-word f (s64-branch 1409286155 (arm-pc f) pc true)))
(defun prefix-integer ((seed i64) (term node)) str
  (let ((f (ur-leaf-start)))
    (prefix-first f)
    (arm-imm f 2 seed)
    (let ((hoist (ui-hoist-rem f term)))
      (if (prefix-run f term hoist)
        (progn
          (prefix-last f)
          (arm-word f 2657550407) ; FMOV d7,x2
          (let ((pc (arm-pc f)))
            (if (ui-store-state f term hoist)
              (progn
                (arm-word f 2657485029) ; FMOV x5,d7
                (arm-word f (s64-alu "+" true 5 5 2))
                (arm-word f 2657550503) ; FMOV d7,x5
                (prefix-back f pc)
                (arm-word f 2657485026) ; FMOV x2,d7
                (ur-leaf-end f)) ""))) ""))))
(defun prefix-plan ((s node) (plan node) (seed i64) (term node) (hi i64)) node
  ; At most 10^6 nonnegative states. Avoid replacing an existing
  ; constant-time product or closed form by a scan.
  (if (and (found plan) (<= hi 4611686018427) (= (sr-occurrences term "bound") 0)
           (ci-has " fast-rem rem logxor logior logand " (head term))
           (= (up-product-period term) 0) (not (and (= (head term) "logand")
                                                    (ui-madd? (at term 1)))))
    (prefix-attach s plan (prefix-integer seed term)) plan))
(defun prefix-range ((mapper node) (packed i64) (limit i64)) i64
  (let* ((first (sb-run-i64-raw mapper packed))
         (last (sb-run-i64-raw mapper (logior packed (- limit 1))))
         (step (if (> last first) 1 -1)))
    (if (and (= last (+ first (* step (- limit 1))))
             (fold (i 1 (- limit 1)) (ok true)
               (and ok (= (+ first (* i step)) (sb-run-i64-raw mapper (logior packed i))))))
      (logior (shl (dt-max first last) 32) (dt-min first last)) -1)))

; Retain the unscaled binary64 state in d0. Each endpoint rounds
; the scaled product separately. FRINTZ avoids setting IXC merely
; because TRUNCATE discards a fraction. FPCR and FPSR are restored
; by the shared floating-point epilogue.
(defun prefix-truncate ((f node)) unit
  (arm-word f 509741060) ; FMUL d4,d0,d2
  (arm-word f 509984900) ; FRINTZ d4,d4
  (arm-word f 2658664580)) ; FCVTZS x4,d4
(defun prefix-double-tail ((f node) (offset i64)) unit
  (prefix-truncate f)
  (arm-add f 2 4 0)
  (prefix-last f)
  (let ((pc (arm-pc f)))
    (ui-double-step f offset)
    (prefix-truncate f)
    (arm-word f (s64-alu "+" true 2 2 4))
    (prefix-back f pc)))
(defun prefix-sum ((plan node) (range i64) (flags node)) i64
  (let ((raw (sb-run-i64-raw (at (at plan 4) 0) range)))
    (when (< raw 0) (set-tag! flags "inexact"))
    (logand raw 9223372036854775807)))

; For nonnegative a and k, a*i + (i >> k) = floor(A*i/2^k)
; where A = a*2^k+1. XOR bit j is the parity of the sum of
; floor(A*i/2^(k+j)). Only the low bit of that sum is needed.
(defun prefix-slope ((term node)) i64
  (if (and (iv-arity term "logxor" 2) (= (get term 1) "state")
           (ui-madd? (at term 2)))
    (let* ((sum (at term 2)) (mul (at sum 1)) (shift (at sum 2))
           (a (if (= (get mul 1) "index") (at mul 2) (at mul 1))))
      (if (and (or (= (get mul 1) "index") (= (get mul 2) "index"))
               (integer? (tag a)) (>= (pos a) 0)
               (iv-arity shift "shr" 2) (= (get shift 1) "index") (integer? (get shift 2))
               (>= (pos (at shift 2)) 0) (<= (pos (at shift 2)) 29)
               (< (pos a) (shr 1073741824 (pos (at shift 2)))))
        (+ 1 (shl (pos a) (pos (at shift 2)))) 0))
    0))
; x6=n, x7=a, x8=m, x9=b, x10=parity. Reduce a and b modulo m.
; Quotients contribute q*n*(n-1)/2 and q*n respectively. For the
; first contribution bit 1 of n equals the parity of the triangle.
(defun prefix-quotient ((f node) (r i64) (weight i64)) unit
  (arm-word f (s64-alu "udiv" true 11 r 8))
  (arm-word f (s64-madd true true r 11 8 r))
  (arm-word f (s64-alu "logand" true 11 11 weight))
  (arm-word f (s64-alu "logxor" true 10 10 11)))
(defun prefix-floor-parity ((f node)) unit
  (arm-add f 6 1 0) (arm-add f 7 4 0) (arm-add f 8 3 0)
  (arm-imm f 9 0) (arm-imm f 10 0)
  (let ((loop-pc (arm-pc f)))
    (arm-word f (s64-alu "lsr" true 12 6 14))
    (prefix-quotient f 7 12)
    (prefix-quotient f 9 6)
    ; Count the remaining lattice points by columns. The next
    ; denominator is a mod m, strictly smaller, and zero ends the loop.
    (arm-word f (s64-madd false true 13 7 6 9))
    (arm-word f (s64-alu "subs" true 31 13 8))
    (let ((end (arm-pc f)))
      (arm-word f 0)
      (arm-word f (s64-alu "udiv" true 6 13 8))
      (arm-word f (s64-madd true true 9 6 8 13))
      (arm-add f 12 7 0) (arm-add f 7 8 0) (arm-add f 8 12 0)
      (arm-word f (s64-branch 335544320 (arm-pc f) loop-pc false))
      (arm-patch f end (s64-branch 1409286155 end (arm-pc f) true)))))
; A <= 2^30 and n <= 10^6. Each transpose preserves the upper
; bound on a*n+b, so no intermediate product reaches 2^51.
(defun prefix-xor-scan ((f node) (a i64) (shift i64)) unit
  (arm-imm f 3 (shl 1 shift)) (arm-imm f 4 a)
  (arm-imm f 5 1) (arm-imm f 14 1)
  (arm-word f (s64-alu "*" true 15 1 4))
  (let ((pc (arm-pc f)))
    (prefix-floor-parity f)
    (arm-word f (s64-alu "ands" true 31 10 14))
    (arm-word f (fu64-csel 11 31 5 0))
    (arm-word f (s64-alu "logxor" true 2 2 11))
    (arm-word f (s64-alu "+" true 3 3 3))
    (arm-word f (s64-alu "+" true 5 5 5))
    (arm-word f (s64-alu "subs" true 31 3 15))
    (arm-word f (s64-branch 1409286155 (arm-pc f) pc true)))
  (arm-add f 3 1 0))
(defun prefix-fast-path ((f node) (term node)) i64
  (let ((a (prefix-slope term)))
    (if (= a 0) -1
      (progn
        (arm-imm f 5 4096)
        (arm-word f (s64-alu "subs" true 31 1 5))
        (let ((small (arm-pc f)))
          (arm-word f 0)
          (prefix-xor-scan f a (pos (at (at (at term 2) 2) 2)))
          (let ((done (arm-pc f)))
            (arm-word f 0)
            (arm-patch f small (s64-branch 1409286155 small (arm-pc f) true))
            done))))))
(defun prefix-run ((f node) (term node) (hoist bool)) bool
  (let* ((done (prefix-fast-path f term)) (skip (ui-start f)))
    (if (and (ur-safe-divisors? term) (ui-store-state f term hoist))
      (progn
        (ui-end f skip)
        (when (>= done 0) (arm-patch f done (s64-branch 335544320 done (arm-pc f) false)))
        true)
      false)))
