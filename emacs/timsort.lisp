; Stable natural-run sort for Emacs 31. Sort original indices so that a
; nonlocal exit from a comparison cannot strand elements in merge storage.
; A sort-state is local to one invocation, including nested Lisp calls.
; Slots 0..1 are search bounds, 2..4 merge cursors/streak, 5 run length,
; 6 stack depth, 7 input position, 8 cycle cursor and 9 gallop threshold.
; Slots 16..207 hold 64 triples (base, length, power).

(defun lp_ts_resolve ((s sort-state) (fn item)) item
  (if (= (ts_symbol fn) 0) fn
    (let* ((target (ts_indirect fn)))
      (if (or (= target 0) (= (ts_head target) (ts_autoload s))) fn target))))

(defun lp_ts_less ((s sort-state) (a i64) (b i64)) i64
  (let* ((x (ts_key s a)) (y (ts_key s b)) (fn (ts_pred s)))
    (if (= fn 0) (ts_value_lt x y) (ts_call2 fn x y))))

; A backward merge reverses both the traversal and the order predicate.
(defun lp_ts_before ((s sort-state) (a i64) (b i64) (step i64)) i64
  (if (> step 0) (lp_ts_less s a b) (lp_ts_less s b a)))

(defun lp_ts_index ((s sort-state) (temp i64) (index i64)) i64
  (if (= temp 0) (ts_at s index) (ts_temp s index)))

; Find a prefix ending before pivot (upper=0) or including ties (upper=1).
; Probe exponentially from the current end, then bisect the remaining gap.
(defun lp_ts_bound ((s sort-state) (temp i64) (base i64) (len i64)
                    (step i64) (pivot i64) (upper i64)) i64
  (ts_set s 0 0)
  (ts_set s 1 len)
  (while (< (ts_cell s 0) (ts_cell s 1))
    (let* ((lo (ts_cell s 0)) (hi (ts_cell s 1))
           (probe (if (and (= hi len) (< (* 2 lo) hi)) (* 2 lo) (+ lo (shr (- hi lo) 1))))
           (v (lp_ts_index s temp (+ base (* probe step))))
           (take (if (= upper 0) (lp_ts_before s v pivot step)
                   (if (= (lp_ts_before s pivot v step) 0) 1 0))))
      (if (= take 0) (ts_set s 1 probe) (ts_set s 0 (+ probe 1)))))
  (ts_cell s 0))

; Strict decreasing runs may be reversed without inverting equal keys.
(defun lp_ts_run ((s sort-state) (base i64) (remaining i64)) i64
  (if (= remaining 1) 1
    (let* ((desc (lp_ts_less s (ts_at s (+ base 1)) (ts_at s base))))
      (ts_set s 5 2)
      (while (and (< (ts_cell s 5) remaining)
                  (= (lp_ts_less s (ts_at s (+ base (ts_cell s 5)))
                                   (ts_at s (- (+ base (ts_cell s 5)) 1))) desc))
        (ts_set s 5 (+ 1 (ts_cell s 5))))
      (let* ((n (ts_cell s 5)))
        (when (/= desc 0) (ts_reverse s base n))
        n))))

(defun lp_ts_extend ((s sort-state) (base i64) (run i64) (n i64)) i64
  (fold (i run n) (unused 0)
    (let* ((pivot (ts_at s (+ base i))) (p (lp_ts_bound s 0 base i 1 pivot 1)))
      (when (< p i)
        (ts_shift s (+ (+ base p) 1) (+ base p) (- i p))
        (ts_put s (+ base p) pivot))
      0)))

; Copy the smaller run to scratch. Logical position zero is the first
; item to output, at either the low or the high end of the merged range.
(defun lp_ts_merge_dir ((s sort-state) (a i64) (na i64) (b i64) (nb i64) (step i64)) i64
  (let* ((first (if (> step 0) a (+ a (- na 1))))
         (second (if (> step 0) b (+ b (- nb 1))))
         (tmp (if (> step 0) 0 (- na 1))))
    (ts_save s a na)
    (ts_set s 2 0)
    (ts_set s 3 0)
    (ts_set s 4 0)
    (while (and (< (ts_cell s 2) na) (< (ts_cell s 3) nb))
      (let* ((i (ts_cell s 2)) (j (ts_cell s 3)) (wins (ts_cell s 4))
             (x (+ tmp (* i step))) (y (+ second (* j step)))
             (out (+ first (* (+ i j) step)))
             (u (ts_temp s x)) (v (ts_at s y))
             (fromb (lp_ts_before s v u step))
             (streak (if (= fromb 0) (if (> wins 0) (+ wins 1) 1)
                       (if (< wins 0) (- wins 1) -1)))
             (limit (ts_cell s 9))
             (fast (or (>= streak limit) (<= streak (- 0 limit))))
             (extra (if fast
                      (if (= fromb 0)
                        (lp_ts_bound s 1 (+ x step) (- (- na i) 1) step v 1)
                        (lp_ts_bound s 0 (+ y step) (- (- nb j) 1) step u 0))
                      0))
             (count (+ 1 extra)) (offset (if (> step 0) 0 extra)))
        (when fast
          (ts_set s 9 (if (< extra 7) (+ limit 1) (if (> limit 1) (- limit 1) 1))))
        (ts_set s 4 (if fast 0 streak))
        (if (= fromb 0)
          (progn
            (if fast (ts_restore s (- out offset) (- x offset) count) (ts_put s out u))
            (ts_set s 2 (+ i count)))
          (progn
            (if fast (ts_shift s (- out offset) (- y offset) count) (ts_put s out v))
            (ts_set s 3 (+ j count))))))
    (let* ((i (ts_cell s 2)) (left (- na i)))
      (when (> left 0)
        (let* ((out (+ first (* (+ i nb) step))))
          (ts_restore s (if (> step 0) out (- (+ out 1) left))
                      (if (> step 0) i 0) left))))
    0))

(defun lp_ts_merge ((s sort-state) (base i64) (na i64) (nb i64)) i64
  (let* ((mid (+ base na))
         (skip (lp_ts_bound s 0 base na 1 (ts_at s mid) 1))
         (left (- na skip)))
    (when (> left 0)
      (let* ((suffix (lp_ts_bound s 0 (- (+ mid nb) 1) nb -1 (ts_at s (- mid 1)) 1))
             (right (- nb suffix)))
        (when (> right 0)
          (if (<= left right)
            (lp_ts_merge_dir s (+ base skip) left mid right 1)
            (lp_ts_merge_dir s mid right (+ base skip) left -1)))))
    0))

(defun lp_ts_slot ((i i64)) i64 (+ 16 (* 3 i)))

(defun lp_ts_collapse ((s sort-state) (i i64)) i64
  (let* ((p (lp_ts_slot i)) (base (ts_cell s p))
         (na (ts_cell s (+ p 1))) (nb (ts_cell s (+ p 4)))
         (depth (ts_cell s 6)))
    (lp_ts_merge s base na nb)
    (ts_set s (+ p 1) (+ na nb))
    (when (= (+ i 3) depth)
      (ts_set s (+ p 3) (ts_cell s (+ p 6)))
      (ts_set s (+ p 4) (ts_cell s (+ p 7))))
    (ts_set s 6 (- depth 1))))

(defun lp_ts_push ((s sort-state) (base i64) (n i64)) i64
  (let* ((depth (ts_cell s 6)))
    (when (> depth 0)
      (let* ((top (lp_ts_slot (- depth 1)))
             (power (ts_power (ts_cell s top) (ts_cell s (+ top 1)) n (ts_size s))))
        (while (and (> (ts_cell s 6) 1)
                    (> (ts_cell s (+ 2 (lp_ts_slot (- (ts_cell s 6) 2)))) power))
          (lp_ts_collapse s (- (ts_cell s 6) 2)))
        (ts_set s (+ 2 (lp_ts_slot (- (ts_cell s 6) 1))) power)))
    (let* ((p (lp_ts_slot (ts_cell s 6))))
      (ts_set s p base)
      (ts_set s (+ p 1) n)
      (ts_set s 6 (+ 1 (ts_cell s 6))))))

(defun lp_ts_runs ((s sort-state) (n i64)) i64
  (let* ((minimum (ts_minrun n)))
    (ts_set s 6 0)
    (ts_set s 7 0)
    (ts_set s 9 7)
    (while (< (ts_cell s 7) n)
      (let* ((base (ts_cell s 7)) (remaining (- n base))
             (run (lp_ts_run s base remaining))
             (force (if (< remaining minimum) remaining minimum))
             (len (if (< run force) force run)))
        (when (< run len) (lp_ts_extend s base run len))
        (lp_ts_push s base len)
        (ts_set s 7 (+ base len))))
    (while (> (ts_cell s 6) 1)
      (let* ((i (- (ts_cell s 6) 2)) (p (lp_ts_slot i)))
        (lp_ts_collapse s (if (and (> i 0) (< (ts_cell s (- p 2)) (ts_cell s (+ p 4))))
                            (- i 1) i))))
    0))

; Apply each permutation cycle once. No callbacks or allocations occur here.
(defun lp_ts_commit ((s sort-state) (n i64)) i64
  (fold (i 0 n) (unused 0)
    (when (/= (ts_at s i) i)
      (let* ((saved (ts_item s i)))
        (ts_set s 8 i)
        (while (/= (ts_at s (ts_cell s 8)) i)
          (let* ((dst (ts_cell s 8)) (src (ts_at s dst)))
            (ts_store s dst (ts_item s src))
            (ts_put s dst dst)
            (ts_set s 8 src)))
        (ts_store s (ts_cell s 8) saved)
        (ts_put s (ts_cell s 8) (ts_cell s 8))))
    0))

(defun lp_ts_general ((s sort-state) (reverse i64)) i64
  (let* ((n (ts_size s)) (key (ts_keyfn s)))
    (let* ((fn (if (= key 0) key (lp_ts_resolve s key))))
      (fold (i 0 n) (unused 0)
        (let* ((j (if (= reverse 0) i (- (- n 1) i))))
          (ts_put s i j)
          (when (/= fn 0) (ts_set_key s j (ts_call1 fn (ts_item s j))))
          0)))
    (lp_ts_runs s n)
    (when (/= reverse 0) (ts_reverse s 0 n))
    (lp_ts_commit s n)))

; No callbacks can occur on the immediate integer path.
; Equal fixnums are identical. Check every element before the first write.
; 0: scan position, 1/2: low/high, 3/4: monotonicity, 5: previous.
(defun lp_ts_scan ((s sort-state) (n i64)) i64
  (ts_set s 0 0)
  (ts_set s 3 1)
  (ts_set s 4 1)
  (while (and (< (ts_cell s 0) n) (/= (ts_is_int (ts_item s (ts_cell s 0))) 0))
    (let* ((i (ts_cell s 0)) (v (ts_int (ts_item s i))))
      (if (= i 0)
        (progn (ts_set s 1 v) (ts_set s 2 v) 0)
        (progn
          (when (< v (ts_cell s 1)) (ts_set s 1 v))
          (when (> v (ts_cell s 2)) (ts_set s 2 v))
          (when (< v (ts_cell s 5)) (ts_set s 3 0))
          (when (> v (ts_cell s 5)) (ts_set s 4 0)) 0))
      (ts_set s 5 v)
      (ts_set s 0 (+ i 1))))
  (ts_cell s 0))

; Stable seven-bit passes alternate between the input and the order buffer.
; Subtracting the minimum fits in 62 bits for any pair of Emacs fixnums.
(defun lp_ts_number ((s sort-state) (side i64) (i i64)) i64
  (if (= side 0) (ts_int (ts_item s i)) (ts_at s i)))

(defun lp_ts_pass ((s sort-state) (n i64) (lo i64) (shift i64) (side i64)) i64
  (fold (i 16 144) (unused 0) (ts_set s i 0))
  (fold (i 0 n) (unused 0)
    (let* ((v (lp_ts_number s side i)) (bin (+ 16 (ts_digit (- v lo) shift))))
      (ts_set s bin (+ 1 (ts_cell s bin)))))
  (fold (i 16 144) (start 0)
    (let* ((count (ts_cell s i))) (ts_set s i start) (+ start count)))
  (fold (i 0 n) (unused 0)
    (let* ((v (lp_ts_number s side i)) (bin (+ 16 (ts_digit (- v lo) shift)))
           (pos (ts_cell s bin)))
      (if (= side 0) (ts_put s pos v) (ts_store s pos (ts_fix v)))
      (ts_set s bin (+ 1 pos)))))

(defun lp_ts_numbers ((s sort-state) (n i64) (reverse i64)) i64
  (let* ((lo (ts_cell s 1)) (width (- (ts_cell s 2) lo)))
    (if (or (/= (ts_cell s 3) 0) (/= (ts_cell s 4) 0))
      (when (= (ts_cell s 3) reverse) (ts_flip s n))
      (progn
        (ts_set s 6 width)
        (ts_set s 7 0)
        (ts_set s 8 0)
        (while (> (ts_cell s 6) 0)
          (lp_ts_pass s n lo (ts_cell s 7) (ts_cell s 8))
          (ts_set s 6 (shr (ts_cell s 6) 7))
          (ts_set s 7 (+ 7 (ts_cell s 7)))
          (ts_set s 8 (- 1 (ts_cell s 8))))
        (when (= (ts_cell s 8) 1)
          (fold (i 0 n) (unused 0) (ts_store s i (ts_fix (ts_at s i)))))
        (when (/= reverse 0) (ts_flip s n))))
    0))

(defun lp_ts_main ((s sort-state) (reverse i64)) i64
  (let* ((n (ts_size s)) (pred (ts_pred s))
         (fn (if (= pred 0) pred (lp_ts_resolve s pred)))
         (order (if (= fn 0) 1 (ts_numeric_order fn))))
    (ts_set_pred s fn)
    (if (and (>= n 256) (/= order 0) (= (ts_keyfn s) 0))
      (let* ((direction (if (< order 0) (- 1 reverse) reverse))
             (dense (ts_dense s n direction)))
        (if (= dense 1) 0
          (if (and (= dense 0) (= (lp_ts_scan s n) n))
            (lp_ts_numbers s n direction)
            (lp_ts_general s reverse))))
      (lp_ts_general s reverse))))
