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
  (unless (and (sb_managed o) (sb_vectorp o)
               (or (sb_lane_tag (sb_kind o)) (= (sb_kind o) vm:simple-bit-vector-widetag)))
    (die (addr "expected packed CL vector")))
  ; Bit bashers address complete 64-bit words, unlike element accessors.
  (let* ((p (sb_base o)) (kind (sb_tag p)) (n (sb_payload_length p))
         (count (if (= kind vm:simple-bit-vector-widetag) (sb_words n 1) (sb_lane_count kind n))))
    (when (or (< i 0) (>= i count))
      (die (addr "CL packed vector index out of range")))
    (+ (+ p 16) (* 8 (sb_lane_index (sb_lane_width kind) i)))))
(defun p_sb_lane_get ((d i64) (vec i64) (idx i64)) i64
  (let* ((o (obj vec)) (i (ld idx)) (slot (sb_lane_address o i)))
    (number_out d (sb_lane_extract (ld slot) (sb_lane_width (sb_kind o)) i))))
(defun p_sb_lane_set ((d i64) (vec i64) (idx i64) (v i64)) i64
  (let* ((o (obj vec)) (i (ld idx)) (slot (sb_lane_address o i)))
    (st slot (sb_lane_insert (ld slot) (sb_lane_width (sb_kind o)) i (ld v)))
    (number_out d 0)))

; SBCL src/code/stream.lisp READ-VECTOR/FAST and BUFFER-OUTPUT.
; The vector is unboxed. The stream buffer contains rooted Lispect
; descriptors, so a byte transfer cannot be a raw memcpy between them.
(defun sb_copy_octets ((buf i64) (ptr i64) (at0 i64) (n i64) (table i64)) i64
  (let* ((o (obj buf)) (initial (field o 32)))
    (fold (i initial at0) (unused 0)
      (append_value o (child table 0)) 0)
    (fold (i 0 n) (unused 0)
      (let* ((v (child table (ld8 (+ ptr i)))) (index (+ at0 i)))
        (if (< index initial)
          (progn (sb_host_barrier o v) (transfer (child buf index) v))
          (append_value o v)) 0))))
(defun sb_read_octets ((buf i64) (ptr i64) (at0 i64) (n i64)) bool
  (fold (i 0 n) (valid true)
    (if (and valid (parse_int (text (label_at buf (+ at0 i))))
             (>= (global 136) 0) (< (global 136) 256))
      (progn (st8 (+ ptr i) (global 136)) true) false)))
(defun p_sb_octets ((d i64) (vec i64) (buf i64) (table i64) (start i64)
                    (count i64) (cursor i64) (input i64)) i64
  (let* ((o (obj vec)) (i (ld start)) (n (ld count)) (at0 (ld cursor)))
    (unless (and (sb_managed o) (sb_vectorp o) (= (sb_kind o) 157)
                 (not (sb_managed (obj buf))) (not (sb_managed (obj table)))
                 (= (field (obj table) 32) 256) (>= i 0) (> n 0)
                 (<= i (- (sb_payload_length (sb_base o)) n)) (>= at0 0)
                 (<= at0 (- 384307168202282321 n)))
      (die (addr "invalid CL octet transfer")))
    (let* ((ptr (+ (+ (sb_base o) 16) i)))
      (if (= (ld input) 0)
        (progn (sb_copy_octets buf ptr at0 n table) (boolean_out d true))
        (boolean_out d (and (<= at0 (- (field (obj buf) 32) n))
                            (sb_read_octets buf ptr at0 n)))))))
