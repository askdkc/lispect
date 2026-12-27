; SBCL 2.6.11, src/compiler/{generic/vm-array,arm64/array}.lisp.
; CMUCL public domain. See compiler/sbcl/COPYING and CREDITS.
; ARM64 specialized vector tags are consecutive at stride 4. The five
; signed formats follow the ten unsigned formats and precede four floats.
; Shared by the heap primitives and the isolated word-level tests.
(defun sb_lane_mask ((n i64)) i64 (if (= n 64) -1 (- (shl 1 n) 1)))
(defun sb_lane_tag ((kind i64)) bool
  (and (>= kind 145) (<= kind 221) (= (logand kind 3) 1)))
(defun sb_lane_shift ((kind i64)) i64
  (cond ((= kind 145) 1) ((= kind 149) 2)
        ((or (= kind 153) (= kind 157) (= kind 189)) 3)
        ((or (= kind 161) (= kind 165) (= kind 193)) 4)
        ((or (= kind 169) (= kind 173) (= kind 197) (= kind 209)) 5)
        ((= kind 221) 7)
        (else 6)))
; DEF_SPECIALIZED_VECTOR in src/runtime/gc-common.c rounds the header
; plus data to a multiple of two words. A zero-length vector has a header.
(defun sb_lane_bytes ((kind i64) (n i64)) i64
  (let* ((words (sb_lane_words kind n)))
    (* 8 (logand (+ words 3) -2))))
; COMPLEX-DOUBLE has two 64-bit components, addressed separately.
(defun sb_lane_count ((kind i64) (n i64)) i64 (if (= kind 221) (* n 2) n))
(defun sb_lane_width ((kind i64)) i64
  (if (or (= kind 141) (= kind 221)) 64 (shl 1 (sb_lane_shift kind))))
(defun sb_lane_index ((width i64) (i i64)) i64 (shr (* width i) 6))
(defun sb_lane_offset ((width i64) (i i64)) i64 (logand (* width i) 63))
(defun sb_lane_extract ((word i64) (width i64) (i i64)) i64
  (if (= width 64) word
    (logand (shr word (sb_lane_offset width i)) (- (shl 1 width) 1))))
(defun sb_lane_insert ((word i64) (width i64) (i i64) (value i64)) i64
  (if (= width 64) value
    (let* ((offset (sb_lane_offset width i)) (mask (shl (- (shl 1 width) 1) offset)))
      (logior (logand word (logxor -1 mask)) (logand mask (shl value offset))))))

; Replicate a single element without interpreting any payload as a pointer.
(defun sb_lane_repeat ((width i64) (v i64)) i64
  (fold (i 0 (/ 64 width)) (w 0) (sb_lane_insert w width i v)))
(defun sb_lane_words ((kind i64) (n i64)) i64
  (shr (+ (shl n (sb_lane_shift kind)) 63) 6))
(defun sb_lane_fill_word ((kind i64) (n i64) (index i64) (pattern i64) (imag i64)) i64
  (let* ((tail (logand (shl n (sb_lane_shift kind)) 63)))
    (cond ((= kind 221) (if (= (logand index 1) 0) pattern imag))
          ((and (/= tail 0) (= (+ index 1) (sb_lane_words kind n)))
           (logand pattern (- (shl 1 tail) 1)))
          (else pattern))))
