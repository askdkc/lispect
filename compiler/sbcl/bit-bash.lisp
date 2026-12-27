; SBCL 2.6.11 src/code/bit-bash.lisp. Derived from CMUCL, Carnegie
; Mellon University, public domain. See COPYING and CREDITS.
; Little-endian ARM64. The checked lane service indexes complete words
; of simple bit vectors. START is inclusive, END is exclusive.
(defun bb-mask ((word i64) (start i64) (end i64)) i64
  (let ((base (* word 64)))
    (logand (logxor -1 (sb_lane_mask (dt-max 0 (- start base))))
            (sb_lane_mask (dt-min 64 (- end base))))))
(defun bb-select ((old i64) (new i64) (mask i64)) i64
  (logior (logand old (logxor mask -1)) (logand new mask)))
(defun bb-position ((bit i64) (v node) (back bool) (start i64) (end i64)) node
  (let* ((first (/ start 64)) (limit (/ (+ end 63) 64))
         (j (iv-num 0)) (answer (dl-box (ci-nil))) (invert (if (= bit 0) -1 0)))
    (while (and (< start end) (< (pos j) (- limit first)) (ci-null (at answer 0)))
      (let* ((i (if back (- (- limit 1) (pos j)) (+ first (pos j))))
             (w (logand (bb-mask i start end) (logxor invert (sb-lane-get-raw v i)))))
        (when (/= w 0)
          (let ((k (if back (if (< w 0) 63 (- (cn-word-length w) 1)) (cn-trailing-zeros w))))
            (dl-store answer (iv-num (+ (* 64 i) k)))))
        (move j (+ 1 (pos j)))))
    (at answer 0)))
(defun bb-fill ((v node) (start i64) (end i64) (bit i64)) node
  (when (< start end)
    (fold (i (/ start 64) (/ (+ end 63) 64)) (k 0)
      (let ((mask (bb-mask i start end)))
        (sb-lane-set-raw v i (bb-select (sb-lane-get-raw v i) (- bit) mask)) 0))
    (progn0))
  v)
; Load at most two source words. Never touch a following word for an
; exact boundary or a partial final word contained in the current one.
(defun bb-extract ((src node) (start i64) (n i64)) i64
  (let* ((index (/ start 64)) (offset (rem start 64))
         (lo (sb-lane-get-raw src index))
         (hi (if (> (+ n offset) 64) (sb-lane-get-raw src (+ index 1)) 0)))
    (logand (bn-two-words hi lo offset) (sb_lane_mask n))))
; UB1-BASH-COPY. Commit one destination word per iteration. Copy backward
; only when writing a later overlapping region of the same vector.
(defun bb-copy ((src node) (from i64) (dst node) (to i64) (n i64)) node
  (let* ((back (and (same-node? src dst) (> to from) (< to (+ from n))))
         (end (+ to n)) (first (/ to 64)) (limit (/ (+ end 63) 64)))
    (when (> n 0)
      (fold (step 0 (- limit first)) (k 0)
        (let* ((i (if back (- (- limit 1) step) (+ first step))) (base (* 64 i))
               (lo (dt-max to base)) (hi (dt-min end (+ base 64)))
               (value (bb-extract src (+ from (- lo to)) (- hi lo)))
               (mask (bb-mask i to end)))
          (sb-lane-set-raw dst i (bb-select (sb-lane-get-raw dst i) (shl value (- lo base)) mask)) 0))
      (progn0))
    dst))
; The simple vector case of src/code/array.lisp bit-array operators.
(defun bb-combine ((op str) (a node) (b node) (out node) (n i64)) node
  (let ((logic (cat "log" (slice op 4 (bytes op)))))
    (fold (i 0 (/ (+ n 63) 64)) (k 0)
      (let* ((x (sb-lane-get-raw a i)) (y (sb-lane-get-raw b i))
             (bits (if (= op "bit-not") (logxor x -1) (sp-combine-bits logic x y))))
        (sb-lane-set-raw out i (logand bits (bb-mask i 0 n))) 0))
    out))
