; SHA-pinned UCD source adaptation: normalize, split, misc, ranges, flood,
; canonical decomposition, age fixup and packed pages. Other forms verbatim.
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
(defun up-port-filter-ascii ((src str)) str
  (let* ((first "(do ((inbyte (read-byte ,in nil nil) (read-byte ,in nil nil)))")
         (last "(t (write-byte inbyte ,out))))")
         (start (up-find src first 0)) (stop (up-find src last start)))
    (assert (and (>= start 0) (> stop start) (= (up-find src first (+ start 1)) -1)))
    (cat (slice src 0 start)
         (cat "(lispect:ucd-filter-ascii-stream ,in ,out)"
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
(defun up-port-misc ((src str)) str
  (let* ((first "(defun hash-misc (gc-index") (last "(defun ordered-ranges-member")
         (start (up-find src first 0)) (stop (up-find src last start)))
    (assert (and (>= start 0) (> stop start) (= (up-find src first (+ start 1)) -1)))
    (cat (slice src 0 start)
         (cat "(defun hash-misc (gc-index bidi-index ccc digit decomposition-info flags script line-break age) (lispect:ucd-hash-misc *misc-hash* *misc-table* gc-index bidi-index ccc digit decomposition-info flags script line-break age))\n\n"
              (slice src stop (bytes src))))))
(defun up-port-ranges ((src str)) str
  (let* ((first "(defun ordered-ranges-member") (last "(defun unallocated-bidi-class")
         (start (up-find src first 0)) (stop (up-find src last start)))
    (assert (and (>= start 0) (> stop start) (= (up-find src first (+ start 1)) -1)))
    (cat (slice src 0 start) (cat "(defun ordered-ranges-member (item vector) (lispect:ucd-range-member item vector))\n\n" (slice src stop (bytes src))))))
(defun up-port-flood ((src str)) str
  (let* ((first "(defun complete-misc-table") (last "(defun expand-decomposition")
         (start (up-find src first 0)) (stop (up-find src last start)))
    (assert (and (>= start 0) (> stop start) (= (up-find src first (+ start 1)) -1)))
    (cat (slice src 0 start) (cat "(defun complete-misc-table () (lispect:ucd-fill-unallocated #x10FFFF *ucd-entries* *misc-hash* *misc-table* (gethash \"Cn\" *general-categories*) *east-asian-width-table* *line-break-class-table* *age-table* *bidi-classes* #'make-ucd))\n\n" (slice src stop (bytes src))))))
(defun up-port-decompositions ((src str)) str
  (let* ((first "(defun fixup-decompositions") (last "(defun fixup-compositions")
         (start (up-find src first 0)) (stop (up-find src last start)))
    (assert (and (>= start 0) (> stop start) (= (up-find src first (+ start 1)) -1)))
    (cat (slice src 0 start) (cat "(defun fixup-decompositions () (lispect:ucd-fixup-decompositions *ucd-entries* *misc-hash* *misc-table* *decompositions*))\n\n" (slice src stop (bytes src))))))
(defun up-port-ages ((src str)) str
  (let* ((first "(defun fixup-ages") (last "(defun slurp-ucd ()")
         (start (up-find src first 0)) (stop (up-find src last start)))
    (assert (and (>= start 0) (> stop start) (= (up-find src first (+ start 1)) -1)))
    (cat (slice src 0 start) (cat "(defun fixup-ages () (lispect:ucd-fixup-ages *ucd-entries* *misc-hash* *misc-table* *age-table*))\n\n" (slice src stop (bytes src))))))
(defun up-port-property ((src str)) str
  (let* ((first "(defun parse-property (stream &optional name)") (last "(defun slurp-proplist ()")
         (start (up-find src first 0)) (stop (up-find src last start)))
    (assert (and (>= start 0) (> stop start) (= (up-find src first (+ start 1)) -1)))
    (cat (slice src 0 start)
         (cat "(defun parse-property (stream &optional name) (let ((result (lispect:ucd-property-values stream))) (when name (push name **proplist-properties**) (push result **proplist-properties**))))\n\n"
              (slice src stop (bytes src))))))
(defun up-port-pages ((src str)) str
  (let* ((first "(defun output-ucd-data ()") (last "(defun output-decomposition-data ()")
         (start (up-find src first 0)) (stop (up-find src last start)))
    (assert (and (>= start 0) (> stop start) (= (up-find src first (+ start 1)) -1)))
    (cat (slice src 0 start)
         (cat "(defun output-ucd-data ()\n  (with-output-dat-file (high-pages \"ucdhigh\")\n    (with-output-dat-file (low-pages \"ucdlow\")\n      (let ((count (lispect:ucd-output-pages #x10FFFF *ucd-entries* high-pages low-pages)))\n        (when *load-print* (print count))))))\n\n"
              (slice src stop (bytes src))))))
(defun up-port ((src str)) str (up-port-property (up-port-pages (up-port-ages (up-port-decompositions (up-port-flood (up-port-ranges (up-port-misc (up-port-split (up-port-filter-ascii (up-port-normalize src)))))))))))
(assert (= (argc) 1))
(up-verify (arg 0))
(write (up-port (read-file (arg 0))))
