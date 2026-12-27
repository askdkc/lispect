; SBCL 2.6.11 src/compiler/arm64/{call,c-call,move,insts}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; On ARM64 the number stack uses SP. Extended-register ADD/SUB permits
; SP where the shifted-register encoding would instead select XZR.
(defun af-align ((bytes0 i64)) i64 (logand (+ bytes0 15) -16))
(defun af-adjust ((sub bool) (rd i64) (rn i64) (n i64)) node
  (let ((regs (+ (shl rn 5) rd)))
    (if (s64-add-immediate? n)
      (one "words" (iv-num (+ (if sub 3506438144 2432696320) regs
            (if (< n 4096) (shl n 10) (+ 4194304 (shl (shr n 12) 10))))))
      (add (mv-wide 9 n false)
           (iv-num (+ (if sub 3407896576 2334154752) (shl 9 16) regs))))))
(defun af-frame ((enter bool) (reg i64) (words i64)) node
  (let ((n (af-align (* words 8))))
    (if enter
      (add (af-adjust true reg 31 n) (iv-num (+ 2432696320 (shl reg 5) 31)))
      (af-adjust false 31 reg n))))
(defun af-space ((alloc bool) (reg i64) (amount i64)) node
  (if (= amount 0) (node "words")
    (let ((out (af-adjust alloc 31 31 (af-align amount))))
      (when alloc (push! out (iv-num (+ 2432696320 (shl 31 5) reg))))
      out)))
