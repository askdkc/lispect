; Read the two nine-trial passes of each executable. Require all
; workload identifiers and observable results to agree before reporting.
(defun lc-field ((s str) (i i64)) str
  (let ((a (node "0")) (k (node "0")))
    (while (and (< (pos a) (bytes s)) (< (pos k) i))
      (when (= (byte-at s (pos a)) 9) (move k (+ 1 (pos k))))
      (move a (+ 1 (pos a))))
    (let ((end (iv-num (pos a))))
      (while (and (< (pos end) (bytes s)) (/= (byte-at s (pos end)) 9)) (move end (+ 1 (pos end))))
      (slice s (pos a) (pos end)))))
(defun nanoseconds ((ms str)) i64
  (let ((dot (cc-find ms "." 0)))
    (+ (* (integer (slice ms 0 dot)) 1000000)
       (integer (slice (cat ms "000000") (+ dot 1) (+ dot 7))))))
(defun sorted-add ((vs node) (n i64)) unit
  (let ((p (iv-num (size vs))))
    (push! vs (iv-num n))
    (while (and (> (pos p) 0) (> (pos (at vs (- (pos p) 1))) n))
      (set-at! vs (pos p) (at vs (- (pos p) 1))) (move p (- (pos p) 1)))
    (set-at! vs (pos p) (iv-num n))))
(defun readings ((file str) (rows node)) unit
  (let ((s (read-file file)) (p (node "0")))
    (while (< (pos p) (bytes s))
      (let* ((end (scan s (pos p) true)) (line-text (slice s (pos p) end))
             (key (lc-field line-text 0)) (answer (lc-field line-text 2)))
        (cond ((= key "frame") (if (found rows) (require (= line-text (tag rows)) "frame mismatch") (set-tag! rows line-text)))
              ((= key "latency") (require (= answer "900") "event count"))
              (else
                (let* ((r (lookup rows key))
                       (data (if (found r) r (two key (node answer) (node "")))))
                  (unless (found r) (push! rows data))
                  (require (= answer (get data 0)) "inconsistent result")
                  (each (at (read-all (lc-field line-text 3)) 0)
                    (lambda ((v node)) unit (sorted-add (at data 1) (nanoseconds (tag v))))))))
        (move p (+ 1 end))))))
(defun summarize ((variant str)) node
  (let ((rows (node "")))
    (each (read-all "run1 run2 1.gui 2.gui") (lambda ((suffix node)) unit
      (readings (cat4 (arg 0) "/" variant (cat3 "." (tag suffix) ".tsv")) rows)))
    rows))
(defun median-ns ((row node)) i64
  (let ((v (at row 1)))
    (require (= (size v) 18) "expected 18 samples")
    (/ (+ (pos (at v 8)) (pos (at v 9))) 2)))
(let ((a (summarize "Standard")) (b (summarize "Lispect")))
  (require (= (size a) (size b)) "missing results")
  (require (and (found a) (= (tag a) (tag b))) "different frame geometry")
  (print "task\tstandard_ns\tlispect_ns\ttime_saved_per_mille")
  (each a (lambda ((r node)) unit
    (let* ((s (lookup b (tag r))) (u (median-ns r)) (v (median-ns s)))
      (require (= (get r 0) (get s 0)) (cat "different result: " (tag r)))
      (print (cat4 (tag r) "\t" (decimal u) (cat4 "\t" (decimal v) "\t" (decimal (/ (* 1000 (- u v)) u)))))))))
