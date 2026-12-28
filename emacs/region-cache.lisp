; Emacs src/region-cache.c. Buffer positions start at 1. Store sorted
; transitions between unknown and known. Even indices open intervals.
; The cache owns one growable boundary array. Its six words are the
; array pointer, byte capacity, length, previous Z, clean head and tail.

(defun lp_new_region_cache () owned
  (let* ((p (lp_xzalloc 48)))
    (with-borrow-mut (c p)
      (lp_mem_write c 48 24 1))
    (move! p)))

(defun lp_free_region_cache ((p (owned 48))) i64
  (with-borrow-mut (c p) (cache-release c))
  (lp_xfree (move! p)))

; Return the first index with a transition >= pos. Recursion is bounded
; by the number of bits in the array length.
(defun lp_cache_lower ((data (borrow cap)) (cap i64) (lo i64) (hi i64) (pos i64)) i64
  (if (>= lo hi) lo
    (let* ((mid (+ lo (shr (- hi lo) 1))))
      (if (< (lp_mem_read data cap (* mid 8)) pos)
        (lp_cache_lower data cap (+ mid 1) hi pos)
        (lp_cache_lower data cap lo mid pos)))))

(defun lp_cache_reserve ((c (borrow-mut 48)) (n i64)) i64
  (let* ((cap (lp_mem_read c 48 8)))
    (when (or (< n 0) (< cap 0) (> n (shr cap 3))) (sys_abort))
    (when (> (+ n 2) (shr cap 3))
      (let* ((next (if (= cap 0) 320 (* cap 2))))
        (when (<= next cap) (host_oom -1))
        (cache-grow c next)
        (lp_mem_write c 48 8 next)))
    (lp_mem_read c 48 8)))

; Shift the retained suffix in one overlapping copy. If the buffer grew
; or shrank, translate each surviving position by the change in length.
(defun lp_cache_shift ((data (borrow-mut cap)) (cap i64)
                       (src i64) (dst i64) (count i64) (delta i64)) i64
  (when (and (> count 0) (/= src dst))
    (let* ((len (* 8 count))
           (to (lp_mem_span data cap (* dst 8) len))
           (from (lp_mem_span data cap (* src 8) len)))
      (when (or (= to 0) (= from 0)) (sys_abort))
      (sys_memmove to from len)))
  (if (= delta 0) 0
    (fold (i dst (+ dst count)) (unused 0)
      (lp_mem_write data cap (* i 8) (+ (lp_mem_read data cap (* i 8)) delta)))))

; Replace [start,old_end) by a uniform range [start,new_end). Collapse
; adjacent equal runs. Deletions need at most one transition.
(defun lp_cache_splice ((c (borrow-mut 48)) (start i64) (old_end i64)
                        (new_end i64) (known i64)) i64
  (let* ((n (lp_mem_read c 48 16))
         (cap (lp_cache_reserve c n))
         (updated
           (let* ((data (cache-data c cap))
                  (a (lp_cache_lower data cap 0 n start))
                  (b (lp_cache_lower data cap a n (+ old_end 1)))
                  (empty (= start new_end))
                  (left (if empty (logand b 1) known))
                  (open (if (= (logand a 1) left) 0 1))
                  (close (if (or empty (= (logand b 1) known)) 0 1))
                  (dst (+ a (+ open close))))
             (lp_cache_shift data cap b dst (- n b) (- new_end old_end))
             (when (= open 1) (lp_mem_write data cap (* a 8) start))
             (when (= close 1) (lp_mem_write data cap (* (+ a open) 8) new_end))
             (+ dst (- n b)))))
    (lp_mem_write c 48 16 updated)))

(defun lp_cache_sync ((c (borrow-mut 48)) (z i64)) i64
  (let* ((old (lp_mem_read c 48 24))
         (start (+ 1 (lp_mem_read c 48 32)))
         (tail (lp_mem_read c 48 40)))
    (when (<= start (- old tail))
      (when (or (< start 1) (< tail 0) (> start (- z tail))) (sys_abort))
      (when (and (/= (lp_mem_read c 48 16) 0)
                 (or (/= old z) (/= start (- old tail))))
        (lp_cache_splice c start (- old tail) (- z tail) 0))
      (lp_mem_write c 48 24 z)
      (lp_mem_write c 48 32 (- z 1))
      (lp_mem_write c 48 40 (- z 1))))
  0)

(defun lp_invalidate_region_cache ((buf link) (c (borrow-mut 48)) (head0 i64) (tail i64)) i64
  (let* ((z (host_end buf)))
    (when (or (> (- (+ 1 (lp_mem_read c 48 32)) (- z tail)) 500)
              (> (- (+ 1 head0) (- z (lp_mem_read c 48 40))) 500))
      (lp_cache_sync c z))
    (when (< head0 (lp_mem_read c 48 32)) (lp_mem_write c 48 32 head0))
    (when (< tail (lp_mem_read c 48 40)) (lp_mem_write c 48 40 tail)))
  0)

(defun lp_know_region_cache ((buf link) (c (borrow-mut 48)) (start i64) (stop i64)) i64
  (let* ((z (host_end buf)))
    (lp_cache_sync c z)
    (when (and (>= start 1) (< start stop) (<= stop z))
      (lp_cache_splice c start stop stop 1)))
  0)

(defun lp_cache_answer ((out (borrow-mut 8)) (pos i64) (value0 i64)) i64
  (when (/= out 0) (lp_mem_write out 8 0 pos))
  value0)

(defun lp_cache_query ((buf link) (c (borrow-mut 48)) (pos i64)
                       (out (borrow-mut 8)) (back i64)) i64
  (let* ((z (host_end buf)) (edge (if (= back 1) 1 z)))
    (lp_cache_sync c z)
    (let* ((n (lp_mem_read c 48 16)) (cap (lp_mem_read c 48 8)))
      (if (or (= n 0) (if (= back 1) (<= pos 1) (>= pos z)))
        (lp_cache_answer out edge 0)
        (let* ((data (cache-data c cap))
               (i (lp_cache_lower data cap 0 n (if (= back 1) pos (+ pos 1))))
               (j (- i back))
               (boundary (if (or (< j 0) (>= j n)) edge (lp_mem_read data cap (* j 8)))))
          (lp_cache_answer out boundary (logand i 1)))))))

(defun lp_region_cache_forward ((buf link) (c (borrow-mut 48)) (pos i64) (out (borrow-mut 8))) i64
  (lp_cache_query buf c pos out 0))
(defun lp_region_cache_backward ((buf link) (c (borrow-mut 48)) (pos i64) (out (borrow-mut 8))) i64
  (lp_cache_query buf c pos out 1))
