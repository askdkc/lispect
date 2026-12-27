; SBCL 2.6.11 src/compiler/arm64/{simd-pack,insts}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; IMM5 encodes the element size in its lowest set bit. The remaining
; high bits select the destination lane, or the source lane for UMOV.
(defun ne64-copy ((rd i64) (rn i64) (imm5 i64) (imm4 i64) (vector bool)) i64
  (+ 234882048 (shl 1 30) (if vector (shl 1 29) 0) (shl imm5 16) (shl imm4 11) (shl rn 5) rd))
(defun ne64-extract ((rd i64) (rn i64) (lane i64)) i64
  (ne64-copy rd rn (+ 8 (shl lane 4)) 7 false))
(defun ne64-insert ((rd i64) (rn i64) (lane i64)) i64
  (ne64-copy rd rn (+ 8 (shl lane 4)) 3 false))
(defun ne64-item ((rd i64) (rn i64) (lane i64) (double bool)) i64
  (let ((bytes0 (if double 8 4))) (ne64-copy rd rn bytes0 (* lane bytes0) true)))
(defun ne64-zip ((rd i64) (x i64) (y i64) (wide bool)) i64
  (+ 234883072 (if wide (shl 1 30) 0) (shl (if wide 3 2) 22) (shl y 16) (shl 3 12) (shl x 5) rd))
(defun ne64-move ((dst i64) (src i64)) node
  (if (= dst src) (node "words") (one "words" (iv-num (s64-reg3 1319115776 dst src src)))))
(defun ne64-imm ((rd i64) (value i64) (mode i64) (op i64)) node
  (one "words" (iv-num (+ 251659264 (shl 1 30) (shl op 29) (shl (shr value 5) 16)
                          (shl mode 12) (shl (logand value 31) 5) rd))))
(defun ne64-imm-byte ((v i64) (n i64)) i64
  (fold (i 0 n) (index -1)
    (if (and (< index 0) (= (logand v (logxor -1 (shl 255 (* i 8)))) 0)) i index)))
(defun ne64-bitmask ((v i64)) i64
  (fold (i 0 8) (mask 0)
    (let ((b (logand (shr v (* i 8)) 255)))
      (cond ((or (< mask 0) (and (/= b 0) (/= b 255))) -1)
            ((= b 0) mask) (else (logior mask (shl 1 i)))))))
(defun ne64-movi ((rd i64) (value i64)) node
  (let* ((dword (logand value 4294967295)) (word (logand value 65535)) (byte (logand value 255))
         (pair (= (logand (shr value 32) 4294967295) dword))
         (four (and pair (= (shr dword 16) word))) (eight (and four (= (shr word 8) byte)))
         (d (if pair (ne64-imm-byte dword 4) -1)) (w (if four (ne64-imm-byte word 2) -1)))
    (cond ((>= d 0) (ne64-imm rd (shr dword (* 8 d)) (* 2 d) 0))
          ((>= w 0) (ne64-imm rd (shr word (* 8 w)) (+ 8 (* 2 w)) 0))
          (eight (ne64-imm rd byte 14 0))
          (else
           (let ((bits (ne64-bitmask value)))
             (cond ((>= bits 0) (ne64-imm rd bits 14 1))
                   (four (add (mv-wide 9 word false) (iv-num (ne64-copy rd 9 2 1 false))))
                   ((and pair (< dword 65536))
                    (add (mv-wide 9 dword false) (iv-num (ne64-copy rd 9 4 1 false))))
                   ((and pair (>= (s64-logical-code dword 64) 0))
                    (two "words" (iv-num (s64-logical-imm 64 1 9 31 (s64-logical-code dword 64)))
                                 (iv-num (ne64-copy rd 9 4 1 false))))
                   (else (missing))))))))
(defun ne64-load-immediate ((rd i64) (lo i64) (hi i64)) node
  (let ((imm (if (= lo hi) (ne64-movi rd lo) (missing))))
    (if (found imm) imm
      (let ((words (mv-wide 9 lo false)))
        (push! words (iv-num (ne64-insert rd 9 0)))
        (unless (= lo hi) (av-append words (mv-wide 9 hi false)))
        (push! words (iv-num (ne64-insert rd 9 1))) words))))
(defun ne64-stack ((load bool) (rd i64) (base i64) (slot i64)) node
  (if (and (= (logand slot 1) 0) (< slot 8192))
    (one "words" (iv-num (+ (if load 1035993088 1031798784) (shl (shr slot 1) 10) (shl base 5) rd)))
    (add (mv-wide 9 (* slot 8) false) (iv-num (+ (if load 1021339648 1017145344) (shl 9 16) (shl base 5) rd)))))
(defun ne64-pack-single ((x i64) (y i64) (z i64) (w i64) (dst i64) (tmp i64)) node
  (add (two "words" (iv-num (ne64-zip tmp x y false)) (iv-num (ne64-zip dst z w false)))
       (iv-num (ne64-zip dst tmp dst true))))

(defun ne64-reg? ((v node)) bool
  (and (ci-has " int-neon-reg single-neon-reg double-neon-reg " (mv-sc v))
       (integer? (get v 17)) (s64-gpr? (pos (at v 17)))))
(defun ne64-home? ((v node)) bool
  (and (ci-has " int-neon-stack single-neon-stack double-neon-stack " (mv-sc v))
       (integer? (get v 17)) (>= (pos (at v 17)) 0) (< (pos (at v 17)) 2097152)))
(defun ne64-transfer ((s node) (x node) (y node)) node
  (cond ((and (ne64-reg? x) (ne64-reg? y)) (ne64-move (pos (at y 17)) (pos (at x 17))))
        ((and (ne64-reg? x) (ne64-home? y)) (ne64-stack false (pos (at x 17)) 24 (pos (at y 17))))
        ((and (ne64-home? x) (ne64-reg? y)) (ne64-stack true (pos (at y 17)) 24 (pos (at x 17))))
        ((and (ne64-reg? y) (mv-gpr? x) (= (mv-sc x) "descriptor-reg"))
         (one "words" (iv-num (+ 1019215872 (shl 1 12) (shl (pos (at x 17)) 5) (pos (at y 17))))))
        ((and (ne64-reg? y) (= (mv-sc x) "fp-immediate") (= (size (at x 5)) 9)
              (ne-valid? (at (at x 5) 8)))
         (let ((v (at (at x 5) 8)))
           (ne64-load-immediate (pos (at y 17)) (cn-low-word (at v 1)) (cn-low-word (at v 2)))))
        (else (ci-type-error s "NEON move operands"))))
