; Replace only the registration of the pinned upstream list reader.
; READ-POTENTIAL-REAL-NUMBER and all other cold reader macros remain intact.
(defun cold-find ((src str) (needle str) (start i64)) i64
  (let ((p (node (decimal start))) (end (- (bytes src) (bytes needle))))
    (while (and (<= (integer (tag p)) end)
                (/= (slice src (integer (tag p)) (+ (integer (tag p)) (bytes needle))) needle))
      (set-tag! p (decimal (+ 1 (integer (tag p))))))
    (if (<= (integer (tag p)) end) (integer (tag p)) -1)))
(defun cold-verify ((path str)) unit
  (let ((cmd (node "/usr/bin/shasum")))
    (push! cmd (node "-a")) (push! cmd (node "256")) (push! cmd (node path))
    (let ((reply (run-process cmd "")))
      (assert (= (tag reply) "0"))
      (assert (= (slice (tag (at reply 0)) 0 64)
                 "f5c05c271f88410df17f8cc8b8e82986bae194bc21558123da00a617fcbc0575")))))
(defun cold-port ((src str)) str
  (let* ((old "(set-macro-character #\\( #'read-list nil *xc-readtable*)")
         (new "(set-macro-character #\\( #'lispect:xc-read-list nil *xc-readtable*)")
         (start (cold-find src old 0)))
    (assert (and (>= start 0) (= (cold-find src old (+ start 1)) -1)))
    (cat (slice src 0 start) (cat new (slice src (+ start (bytes old)) (bytes src))))))
(assert (= (argc) 1))
(cold-verify (arg 0))
(write (cold-port (read-file (arg 0))))
