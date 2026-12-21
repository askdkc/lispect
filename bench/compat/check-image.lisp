; Verify the inventory independently of pass/fail. The two LOAD tests
; are removed explicitly by upstream doit.lsp, after init.lsp returns.
; Usage: lispect run bench/compat/check-image.lisp registered.txt full.out
(defun each ((xs node) (visit (fn (node) unit))) unit
  (fold (i 0 (size xs)) (n 0) (funcall visit (at xs i)) 0) (assert true))
(defun field ((line str) (prefix str)) bool
  (and (>= (bytes line) (bytes prefix)) (= (slice line 0 (bytes prefix)) prefix)))
(defun lookup-result ((table node) (name str)) node
  (let* ((idx (fold (i 0 (bytes name)) (h 0) (logand (+ (* 33 h) (byte-at name i)) 32767)))
         (bucket (at table idx)))
    (fold (i 0 (size bucket)) (v bucket)
      (if (= (tag (at bucket i)) name) (at bucket i) v))))
(defun lines ((path str) (fn (fn (str) unit))) unit
  (let ((s (read-file path)))
    (fold (i 0 (bytes s)) (start 0)
      (if (= (byte-at s i) 10)
        (progn (when (< start i) (funcall fn (slice s start i))) (+ i 1))
        (progn (when (= (+ 1 i) (bytes s)) (funcall fn (slice s start (+ i 1)))) start)))
    (assert true)))
(defun verify-image () unit
  (let* ((table (fold (i 0 32768) (xs (node "")) (push! xs (node "")) xs))
         (entries (node "")) (summary (node "")) (footer (node ""))
         (last-line (node "")) (report (node "")) (printed (node "")) (cursor (node "0")))
    (lines (arg 0) (lambda ((name str)) unit
      (let* ((bucket (lookup-result table name)) (entry (node name)))
        (unless (= (tag bucket) "") (error (cat "duplicate registered test " name)))
        (when (or (= name "LOAD-PATHNAME.1") (= name "LOAD-TRUENAME.1"))
          (push! entry (node "REMOVED")))
        (push! entries entry) (push! bucket entry))))
    (lines (arg 1) (lambda ((line str)) unit
      (cond
        ((field line "Doing ") (set-tag! summary line))
        ((or (= line "Failures: ") (= line "No failures"))
         (set-tag! report (tag last-line)) (set-tag! footer "failures"))
        ((or (field line "Unexpected failures:") (= line "No unexpected failures"))
         (set-tag! footer "unexpected"))
        ((= (tag footer) "failures")
         (unless (field line "  ") (error "malformed RT failure list"))
         (push! printed (node (slice line 2 (bytes line)))))
        ((field line "No unexpected successes") (set-tag! footer "done"))
        ((and (= (tag footer) "done") (or (field line "PASS ") (field line "FAIL ")))
         (let* ((name (slice line 5 (bytes line))) (entry (lookup-result table name)))
           (unless (= (tag entry) name) (error (cat "unknown test " name)))
           (unless (= (size entry) 0) (error (cat "duplicate result " name)))
           ; RT also prints a failure list before returning. Verify the
           ; order and names against the separately read *failed-tests*.
           (when (field line "FAIL ")
             (let ((i (integer (tag cursor))))
               (unless (and (< i (size printed)) (= (tag (at printed i)) name))
                 (error (cat "RT failure list mismatch at " name)))
               (set-tag! cursor (decimal (+ 1 i)))))
           (push! entry (node (slice line 0 4)))))
        (else (assert true)))
      (set-tag! last-line line)))
    (let* ((n (- (size entries) 2)) (count (decimal n))
           (expected (cat "Doing " (cat count (cat " pending tests of " (cat count " tests total."))))))
      (unless (= (tag summary) expected) (error (cat "unexpected RT count " (tag summary))))
      (let* ((failed (decimal (size printed))) (plural (if (= (size printed) 1) "" "s"))
             (suffix (cat " and 0 unexpected successes out of " (cat count " tests.")))
             (detail (cat (cat failed (cat " failure" plural))
                      (cat " with " (cat failed (cat " unexpected failure" (cat plural suffix)))))))
        (unless (= (tag report) detail) (error (cat "inconsistent RT failure count " (tag report))))))
    (unless (= (integer (tag cursor)) (size printed)) (error "truncated RT failure list"))
    (each entries (lambda ((entry node)) unit
      (unless (= (size entry) 1) (error (cat "missing result " (tag entry))))))
    (print "test\tstatus")
    (each entries (lambda ((entry node)) unit
      (print (cat (tag entry) (cat "\t" (tag (at entry 0)))))))))
(verify-image)
