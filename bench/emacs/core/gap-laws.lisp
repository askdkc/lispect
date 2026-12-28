; Append these claims to the exact scalar definitions emitted by translate.
; Positions are one-based. The allocation model excludes the trailing sentinel.
(defthm gap-bounds ((a i64) (b i64) (end i64) (gap i64))
  (implies (= (lp_gap_valid a b end gap 2305843009213693950) 1)
  (and (>= gap 0) (>= end 1) (>= a 1) (>= b 1) (<= a end) (<= b end)
       (>= (+ (- end 1) gap) gap) (<= (+ (- end 1) gap) 2305843009213693950))))

(defthm gap-progress ((a i64) (b i64))
  (requires (and (> a 0) (> b 0) (/= a b)))
  (let ((n (lp_gap_chunk a b)))
    (and (> n 0) (<= n 32000)
         (if (< b a) (>= (- a n) b) (<= (+ a n) b)))))

; After alignment the step may be shorter, but never exceeds the distance.
(defthm left-range ((a i64) (b i64) (gap i64) (n i64))
  (requires (and (>= b 1) (> a b) (<= a 2305843009213693951)
                 (>= gap 0) (<= gap 2305843009213693950) (> n 0) (<= n (- a b))))
  (let ((src (lp_gap_source a b gap n)) (dst (lp_gap_dest a b gap n)))
    (and (>= src 0) (>= dst 0) (= (+ src n) (- a 1))
         (= (+ dst n) (+ (- a 1) gap)))))

(defthm right-range ((a i64) (b i64) (gap i64) (n i64))
  (requires (and (>= a 1) (> b a) (<= b 2305843009213693951)
                 (>= gap 0) (<= gap 2305843009213693950) (> n 0) (<= n 32000) (<= (+ a n) b)))
  (let ((src (lp_gap_source a b gap n)) (dst (lp_gap_dest a b gap n)))
    (and (>= src 0) (>= dst 0) (<= (+ dst n) (- b 1))
         (= (+ src n) (+ (+ dst n) gap)))))

(defthm gap-allocation ((end i64) (gap i64) (need i64))
  (let ((n (lp_gap_growth end gap need 2000 2305843009213693950)))
    (or (= n -1)
        (and (>= end 1) (>= gap 0) (>= need 0)
             (>= n need) (<= n (- (- 2305843009213693950 gap) (- end 1)))))))
