; Numeric data vectors use SBCL's two-word header and contain no pointers.
; Only checked word accesses cross the image boundary, never raw addresses.
(defun p_sb_packed ((d i64) (tagarg i64) (lengtharg i64) (lo i64) (hi i64)) i64
  (let* ((kind (ld tagarg)) (n (ld lengtharg)))
    (unless (sb_lane_tag kind) (die (addr "invalid CL numeric vector widetag")))
    (let* ((bytes (sb_payload_bytes kind n)) (p (sb_allocate bytes)))
      (sys_memset p 0 bytes)
      (st p kind) (st (+ p 8) (shl n 1))
      (when (or (/= (ld lo) 0) (/= (ld hi) 0))
        (let* ((pattern (sb_lane_repeat (sb_lane_width kind) (ld lo))))
          (fold (j 0 (sb_lane_words kind n)) (k 0)
            (st (+ (+ p 16) (* j 8)) (sb_lane_fill_word kind n j pattern (ld hi))) 0)))
      (ref_out d (+ p vm:other-pointer-lowtag)))))
(defun sb_lane_address ((o i64) (i i64)) i64
  (unless (and (sb_managed o) (sb_vectorp o) (sb_lane_tag (sb_kind o)))
    (die (addr "expected CL numeric vector")))
  (let* ((p (sb_base o)) (kind (sb_tag p)))
    (when (or (< i 0) (>= i (sb_lane_count kind (sb_payload_length p))))
      (die (addr "CL numeric vector index out of range")))
    (+ (+ p 16) (* 8 (sb_lane_index (sb_lane_width kind) i)))))
(defun p_sb_lane_get ((d i64) (vec i64) (idx i64)) i64
  (let* ((o (obj vec)) (i (ld idx)) (slot (sb_lane_address o i)))
    (number_out d (sb_lane_extract (ld slot) (sb_lane_width (sb_kind o)) i))))
(defun p_sb_lane_set ((d i64) (vec i64) (idx i64) (v i64)) i64
  (let* ((o (obj vec)) (i (ld idx)) (slot (sb_lane_address o i)))
    (st slot (sb_lane_insert (ld slot) (sb_lane_width (sb_kind o)) i (ld v)))
    (number_out d 0)))
