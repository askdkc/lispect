; Join the already verified Lispect results with the SBCL RT summary.
; Input order must be the identical C-locale test inventory in both TSVs.
(defun rows ((name str)) node
  (let ((s (read-file name)) (out (node "")))
    (fold (i 0 (+ 1 (bytes s))) (start 0)
      (if (or (= i (bytes s)) (= (byte-at s i) 10))
        (progn (when (> i start) (push! out (node (slice s start i)))) (+ i 1))
        start)) out))
(defun field-index ((s str) (byte i64)) i64
  (fold (i 0 (bytes s)) (idx (bytes s)) (if (and (= idx (bytes s)) (= (byte-at s i) byte)) i idx)))
(defun starts-with ((s str) (prefix str)) bool
  (and (>= (bytes s) (bytes prefix)) (= prefix (slice s 0 (bytes prefix)))))
(defun matches ((names node) (name str)) bool
  (fold (i 0 (size names)) (yes false) (or yes (= name (tag (at names i))))))
(defun collect-failures ((log node) (n i64)) node
  (let ((state (node "unstarted")) (failed (node "")) (summary (node ""))
        (start (cat "Doing " (cat (decimal n) (cat " pending tests of " (cat (decimal n) " tests total."))))))
    (fold (i 0 (size log)) (k 0)
      (let ((line (tag (at log i))))
        (cond ((= line start) (set-tag! state "running"))
              ((= line "Failures: ")
               (assert (= (tag state) "running"))
               (set-tag! summary (tag (at log (- i 1)))) (set-tag! state "failures"))
              ((and (= (tag state) "failures") (starts-with line "Unexpected failures:"))
               (set-tag! state "complete"))
              ((= (tag state) "failures")
               (assert (starts-with line "  "))
               (let ((test (slice line 2 (bytes line))))
                 (assert (not (matches failed test))) (push! failed (node test))))
              (else (assert true))) 0))
    (assert (= (tag state) "complete"))
    (let ((num (decimal (size failed))))
      (assert (= (tag summary)
        (cat num (cat " failures with " (cat num (cat " unexpected failures and 0 unexpected successes out of "
          (cat (decimal n) " tests.")))))))) failed))
(defun join-report () unit
  (let* ((previous (rows (arg 0))) (current (rows (arg 1)))
         (failed (collect-failures (rows (arg 2)) (- (size current) 3))) (out (node "")))
    (assert (= (size previous) (size current)))
    (let ((count
            (fold (i 1 (size previous)) (n 0)
              (let* ((a (tag (at previous i))) (b (tag (at current i)))
                     (t1 (field-index a 9)) (t2 (field-index b 9)) (name (slice a 0 t1))
                     (now (slice b (+ t2 1) (bytes b))) (bad (matches failed name)))
                (assert (= name (slice b 0 t2)))
                (push! out (node (cat a (cat "\t" (cat now (cat "\t"
                  (cond ((= now "REMOVED") "REMOVED") (bad "FAIL") (else "PASS"))))))))
                (+ n (if bad 1 0))))))
      (assert (= count (size failed))))
    (print "test\tprevious\tlispect-cl\tsbcl")
    (print (join out "\n"))))
(join-report)
