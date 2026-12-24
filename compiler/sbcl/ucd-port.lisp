; Explicit source port of the pinned SBCL UCD macro. This only replaces
; the byte-normalization DO and SPLIT-STRING with the Lispect implementations
; of those loops; all other SBCL forms remain verbatim.
(defun up-find ((src str) (needle str) (start i64)) i64
  (let ((cursor (node (decimal start))) (end (- (bytes src) (bytes needle))))
    (while (and (<= (integer (tag cursor)) end)
                (/= (slice src (integer (tag cursor)) (+ (integer (tag cursor)) (bytes needle))) needle))
      (set-tag! cursor (decimal (+ 1 (integer (tag cursor))))))
    (if (<= (integer (tag cursor)) end) (integer (tag cursor)) -1)))
(defun up-verify ((path str)) unit
  (let ((cmd (node "/usr/bin/shasum")))
    (push! cmd (node "-a")) (push! cmd (node "256")) (push! cmd (node path))
    (let ((reply (run-process cmd "")))
      (assert (= (tag reply) "0"))
      (assert (= (slice (tag (at reply 0)) 0 64)
                 "b26b9a3dacb9be7051d5015b991369e5b0925f4431bc3a882e69f0f2185aa5a7")))))
(defun up-port-normalize ((src str)) str
  (let* ((first "(do ((inbyte (read-byte ,in nil nil) (read-byte ,in nil nil))\n                (eszet")
         (last "(t (write-byte inbyte ,out))))")
         (start (up-find src first 0)) (stop (up-find src last start)))
    (assert (and (>= start 0) (> stop start) (= (up-find src first (+ start 1)) -1)))
    (cat (slice src 0 start)
         (cat "(lispect:ucd-normalize-stream ,in ,out ,eszets ,registereds ,copyrights ,ldquos ,rdquos)"
              (slice src (+ stop (bytes last)) (bytes src))))))
(defun up-port-split ((src str)) str
  (let* ((first "(defun split-string (line character)")
         (last "(defun parse-codepoints")
         (start (up-find src first 0)) (stop (up-find src last start)))
    (assert (and (>= start 0) (> stop start) (= (up-find src first (+ start 1)) -1)))
    (cat (slice src 0 start)
         (cat "(defun split-string (line character) (lispect:ucd-split-string line character))

"
              (slice src stop (bytes src))))))
(defun up-port-pages ((src str)) str
  (let* ((first "(defun output-ucd-data ()") (last "(defun output-decomposition-data ()")
         (start (up-find src first 0)) (stop (up-find src last start)))
    (assert (and (>= start 0) (> stop start) (= (up-find src first (+ start 1)) -1)))
    (cat (slice src 0 start)
         (cat "(defun output-ucd-data ()\n  (with-output-dat-file (high-pages \"ucdhigh\")\n    (with-output-dat-file (low-pages \"ucdlow\")\n      (let ((count (lispect:ucd-output-pages #x10FFFF *ucd-entries* high-pages low-pages)))\n        (when *load-print* (print count))))))\n\n"
              (slice src stop (bytes src))))))
(defun up-port ((src str)) str (up-port-pages (up-port-split (up-port-normalize src))))
(assert (= (argc) 1))
(up-verify (arg 0))
(write (up-port (read-file (arg 0))))
