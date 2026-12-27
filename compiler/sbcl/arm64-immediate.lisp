; SBCL 2.6.11 src/compiler/arm64/insts.lisp. Derived from CMUCL,
; Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Logical immediates are rotations of a nonempty run of ones repeated
; at a power-of-two period. Keep the mask in a native 64-bit word.
(defun s64-add-immediate? ((v i64)) bool
  (and (>= v 0) (or (< v 4096) (and (< v 16777216) (= (logand v 4095) 0)))))
(defun s64-ones? ((v i64)) bool
  (let ((ones (logior v (- v 1))))
    (and (/= v 0) (= (logand ones (+ ones 1)) 0))))
(defun s64-pattern-size ((v i64) (width i64)) i64
  (let* ((half (/ width 2)) (mask (- (shl 1 half) 1)))
    (if (and (> half 1) (= (logand v mask) (logand (shr v half) mask)))
      (s64-pattern-size v half) width)))
(defun s64-population ((v i64)) i64
  (if (= v 0) 0 (+ 1 (s64-population (logand v (- v 1))))))
; Pack N:immr:imms into 13 bits. -1 represents SBCL's three NILs.
(defun s64-logical-code ((value i64) (width i64)) i64
  (let* ((mask (sb_lane_mask width)) (v (logand value mask)))
    (if (or (= v 0) (= v mask)) -1
      (let* ((size (s64-pattern-size v width)) (part (logand v (sb_lane_mask size)))
             (inverse (logxor (sb_lane_mask size) part))
             (r (cond ((s64-ones? part) (rem (- size (cn-trailing-zeros part)) size))
                      ((s64-ones? inverse) (- size (cn-word-length inverse)))
                      (else -1))))
        (if (< r 0) -1
          (let ((n (if (= size 64) 4096 0))
                (s (logior (- (s64-population part) 1) (logand 63 (- (* size 2))))))
            (logior n (logior (shl r 6) s))))))))
(defun s64-valid-logical? ((code i64)) bool
  (let* ((s (logand code 63)) (bits (if (>= code 4096) 6 (- (cn-word-length (logxor 63 s)) 1))))
    (and (>= code 0) (< code 8192) (> bits 0)
         (let ((mask (- (shl 1 bits) 1))) (/= (logand s mask) mask)))))
(defun s64-decode-logical ((code i64)) i64
  (let* ((s (logand code 63)) (r (logand (shr code 6) 63))
         (length0 (if (= (logand code 4096) 0) (- (cn-word-length (logxor s 63)) 1) 6)))
    (require (> length0 0) "invalid ARM64 logical period")
    (let* ((width (shl 1 length0)) (levels (- width 1)) (rotate (logand r levels))
           (ones (+ 1 (logand s levels))) (bits (sb_lane_mask ones)))
      (require (< ones width) "all-ones ARM64 logical field")
      (let ((pattern (if (= rotate 0) bits
                       (logand (sb_lane_mask width) (logior (shr bits rotate) (shl bits (- width rotate)))))))
        (sb_lane_repeat width pattern)))))
(defun s64-logical-imm ((width i64) (opc i64) (rd i64) (rn i64) (code i64)) i64
  (require (and (or (= width 64) (= width 32)) (>= code 0) (< code (if (= width 64) 8192 4096))
                (>= opc 0) (< opc 4) (>= rd 0) (< rd 32) (>= rn 0) (< rn 32))
           "invalid ARM64 logical immediate")
  (let ((base (+ (if (= width 64) 2147483648 0) (shl opc 29) (shl 36 23))))
    (+ base (shl code 10) (shl rn 5) rd)))
(defun s64-move-mask ((rd i64) (v i64)) i64
  (if (or (= rd 31) (= (logand v 65535) v)) -1
    (let ((code (s64-logical-code v 64)))
      (if (< code 0) -1 (s64-logical-imm 64 1 rd 31 code)))))
