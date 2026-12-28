; Only the allocator holds the metadata. Failed transitions return -1,
; which is outside the set of valid masks and must never be committed.
(defthm claim-then-drop ((m i64) (i i64))
  (let ((next (lp_claim m i)))
    (or (= next -1)
        (and (>= m 0) (< m 65536) (>= i 0) (< i 16)
             (> next 0) (< next 65536)
             (= (lp_claim next i) -1) (= (lp_drop next i) m)))))

(defthm drop-then-claim ((m i64) (i i64))
  (let ((next (lp_drop m i)))
    (or (= next -1)
        (and (>= m 0) (< m 65536) (>= i 0) (< i 16)
             (>= next 0) (< next 65536)
             (= (lp_drop next i) -1) (= (lp_claim next i) m)))))

(defthm unrelated-slot ((m i64) (i i64) (j i64))
  (requires (and (>= m 0) (< m 65536) (>= i 0) (< i 16)
                 (>= j 0) (< j 16) (/= i j)))
  (let ((a (lp_claim m i)) (b (lp_drop m i)) (bit (shl 1 j)))
    (and (/= (= a -1) (= b -1))
         (= (logand m bit) (logand (if (= a -1) b a) bit)))))

(defthm extent-contained ((start i64) (n i64) (cap i64))
  (implies (= (lp_extent start n cap) 1)
    (and (>= start 0) (>= n 0) (>= (+ start n) start) (<= (+ start n) cap))))

(defthm nonempty-storage ((n i64))
  (requires (>= n 0))
  (let ((bytes (lp_storage_bytes n)))
    (and (> bytes 0) (>= bytes n) (or (= n 0) (= n bytes)))))

(defthm mark-stack-array ((n i64))
  (let ((bytes (lp_array_bytes n 16)))
    (if (and (>= n 0) (<= n 576460752303423487))
        (and (>= bytes 0) (= bytes (* n 16)))
        (= bytes -1))))

; The direction selects exactly one complete, initialized bitmap word.
(defthm whole-cons-word ((i i64) (limit i64))
  (let ((step (lp_cons_step i limit)))
    (or (= step 0)
        (and (>= i 0) (< i limit)
             (or (and (= step 1) (= (logand i 63) 0)
                      (>= (+ i 63) i) (< (+ i 63) limit))
                 (and (= step -1) (= (logand i 63) 63) (>= (- i 63) 0)))))))

; Batch allocation stops before the next scalar rarely_quit call.
(defthm bounded-list-fill ((left i64) (used i64) (capacity i64))
  (let ((n (lp_list_batch left used capacity)))
    (or (= n 0)
        (and (> n 0) (<= n left) (<= n (logand left 65535))
             (>= used 0) (>= (+ used n) used) (<= (+ used n) capacity)))))

(defthm reject-overlap ((a i64) (b i64) (c i64) (d i64))
  (implies (and (< a d) (> b c)) (= (lp_region_side a b c d) 0)))

(defthm disjoint-regions ((a i64) (b i64) (c i64) (d i64))
  (requires (and (> a 0) (> b a) (> c 0) (> d c)))
  (and (= (= (lp_region_side a b c d) -1) (<= b c))
       (= (= (lp_region_side a b c d) 1) (>= a d))))

(defthm release-owner ((a i64) (b i64) (x i64) (y i64))
  (implies (= (lp_can_release a b x y) 1)
           (and (> a 0) (= a b) (= x y) (>= x 0) (< x 3))))

(defthm whole-root ((lo i64) (hi i64))
  (implies (= (lp_extent lo 8 hi) 1)
           (and (>= lo 0) (> (+ lo 8) lo) (<= (+ lo 8) hi))))

(defthm initialized-cell ((delta i64) (width i64) (slots i64) (used i64))
  (let ((idx (lp_cell_index delta width slots used)))
    (or (= idx -1)
        (and (>= delta 0) (> width 0) (>= idx 0) (< idx used) (<= used slots)))))

(defthm weak-access ((idx i64) (capacity i64) (probes i64))
  (implies (= (lp_weak_slot idx capacity probes) 1)
           (and (>= (* 2 idx) 0) (< (+ (* 2 idx) 1) (* 2 capacity))
                (>= (- probes 1) 0) (< (- probes 1) probes))))

(defthm checked-cursor ((off i64) (n i64) (cap i64))
  (let ((end (lp_block_end off n cap)))
    (or (= end -1)
        (and (>= off 0) (> end off) (<= end cap)
             (= (- end off) n) (= (logand end 7) 0)))))

(defthm bucket-limit ((bits i64) (width i64))
  (let ((bytes0 (lp_bucket_bytes bits width)))
    (or (= bytes0 -1)
        (and (> bytes0 0) (<= bytes0 17179869184)
             (>= bits 0) (<= bits 31)))))

(defthm exact-release ((addr i64) (base i64) (stop i64) (n i64) (budget i64))
  (implies (= (lp_storage_owner addr base stop n budget) 1)
           (and (= addr base) (> n 0) (= (+ addr n) stop)
                (>= (- budget n) 0) (< (- budget n) budget))))

(defthm native-borrow ((base i64) (cap i64) (off i64) (n i64))
  (let ((p (lp_mem_span base cap off n)))
    (or (= p 0)
        (and (> base 0) (>= cap 0) (>= off 0) (>= n 0)
             (= p (+ base off)) (>= p base) (>= (+ p n) p)
             (<= (+ p n) (+ base cap))))))

(defthm native-word ((base i64) (cap i64) (off i64))
  (let ((p (lp_mem_word base cap off)))
    (or (= p 0) (and (> p 0) (= (logand p 7) 0)
                     (>= p base) (> (+ p 8) p) (<= (+ p 8) (+ base cap))))))

(defthm native-request ((n i64))
  (if (< n 0) (= (lp_mem_size n) 0)
    (and (> (lp_mem_size n) 0) (= (lp_mem_size n) (lp_storage_bytes n)))))
