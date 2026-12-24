; Verify the inventory independently of pass/fail. The two LOAD tests
; are removed explicitly by upstream doit.lsp, after init.lsp returns.
; Usage: lispect run bench/compat/check-image.lisp registered.txt full.out [--details]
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
; RT uses ~S for the summary, whereas the inventory uses ~A. Match
; the exact escaped spelling of a symbol, including any literal bars
; and backslashes. Never fold case or discard punctuation in a name.
(defun rt-spelling? ((printed str) (name str)) bool
  (or (= printed name)
      (and (>= (bytes printed) 2) (= (byte-at printed 0) 124)
           (let ((body (fold (i 0 (bytes name)) (s "|")
                        (let ((b (byte-at name i)))
                          (cat (if (or (= b 124) (= b 92)) (cat s "\\") s)
                               (slice name i (+ i 1)))))))
             (= printed (cat body "|"))))))
; Classify only the first value printed by RT, without changing status.
; A caught condition can itself be an expected or unexpected Lisp value.
(defun rt-diagnostic ((line str)) str
  (cond ((field line "          #<unsupported evaluation step limit>") "step-limit")
        ((field line "          #<")
         (let* ((n (bytes line))
                (end (fold (i 12 n) (stop n)
                       (if (and (= stop n) (or (= (byte-at line i) 32) (= (byte-at line i) 62))) i stop))))
           (if (and (> end 12) (< end 58)) (slice line 12 end) "other")))
        (else "other")))
(defun verify-image () unit
  (let* ((table (fold (i 0 32768) (xs (node "")) (push! xs (node "")) xs))
         (entries (node "")) (summary (node "")) (footer (node ""))
         (details (and (> (argc) 2) (= (arg 2) "--details"))) (seen (node ""))
         (last-line (node "")) (report (node "")) (printed (node "")) (cursor (node "0")))
    (lines (arg 0) (lambda ((name str)) unit
      (let* ((bucket (lookup-result table name)) (entry (node name)))
        (unless (= (tag bucket) "") (error (cat "duplicate registered test " name)))
        (when (or (= name "LOAD-PATHNAME.1") (= name "LOAD-TRUENAME.1"))
          (push! entry (node "REMOVED")))
        (push! entries entry) (push! bucket entry))))
    (lines (arg 1) (lambda ((line str)) unit
      (when (and details (= (tag footer) ""))
        (cond
          ((and (field line "Test ") (> (bytes line) 12)
                (= (slice line (- (bytes line) 7) (bytes line)) " failed"))
           (push! seen (node (slice line 5 (- (bytes line) 7)))))
          ((and (> (size seen) 0) (or (= (tag last-line) "Actual value:") (= (tag last-line) "Actual values:")))
           (let ((entry (at seen (- (size seen) 1))))
             (when (= (size entry) 0) (push! entry (node (rt-diagnostic line))))))
          (else (assert true))))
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
               (unless (and (< i (size printed)) (rt-spelling? (tag (at printed i)) name))
                 (error (cat "RT failure list mismatch at " name)))
               (when details
                 ; RT uppercases its diagnostic headings. The ordered
                 ; summary above still enforces exact case and quoting.
                 (unless (and (< i (size seen))
                              (= (lower (tag (at seen i))) (lower (tag (at printed i)))))
                   (error (cat "RT individual failure mismatch at " name))))
               (set-tag! cursor (decimal (+ 1 i)))))
           (let ((status (node (slice line 0 4))))
             (when (and details (field line "FAIL "))
               (let ((item (at seen (- (integer (tag cursor)) 1))))
                 (push! status (if (= (size item) 1) (at item 0) (node "other")))))
             (push! entry status))))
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
    (when (and details (/= (size seen) (size printed))) (error "RT individual count mismatch"))
    (print (if details "test\tstatus\tfirst-value" "test\tstatus"))
    (each entries (lambda ((entry node)) unit
      (let* ((status (at entry 0)) (row (cat (tag entry) (cat "\t" (tag status)))))
        (print (if details (cat row (cat "\t" (if (= (size status) 0) "-" (tag (at status 0))))) row)))))))
(verify-image)
