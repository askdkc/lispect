; FASL byte encoding adapted from SBCL 2.6.11
; src/code/debug-var-io.lisp, WRITE-VAR-INTEGER and READ-VAR-INTEGER.
; See compiler/sbcl/COPYING. These functions only implement the unsigned
; 32-bit operand codec; they do not implement SBCL's FASL object table.
(defun fp-varint-write ((value i64)) node
  (if (or (< value 0) (> value 4294967295)) (node "invalid-varint")
    (let ((out (node "octets")) (left (node (decimal value))))
      (while (> (pos left) 127)
        (push! out (node (decimal (+ 128 (rem (pos left) 128)))))
        (set-tag! left (decimal (/ (pos left) 128))))
      (push! out (node (decimal (pos left)))) out)))
(defun fp-varint-read ((source node) (start i64)) node
  (if (or (< start 0) (>= start (size source))) (node "truncated-varint")
    (let ((reply (node "truncated-varint")) (total (node "0"))
          (scale (node "1")) (offset (node (decimal start))))
      (while (and (= (tag reply) "truncated-varint")
                  (< (pos offset) (size source)) (< (- (pos offset) start) 5))
        (let* ((raw (at source (pos offset))) (n (if (integer? (tag raw)) (pos raw) -1))
               (last (= (- (pos offset) start) 4)))
          (cond ((or (< n 0) (> n 255) (and last (> n 15)))
                 (set-tag! reply "invalid-varint"))
                (else
                 (set-tag! total (decimal (+ (pos total) (* (rem n 128) (pos scale)))))
                 (set-tag! offset (decimal (+ 1 (pos offset))))
                 (if (< n 128)
                   (progn (set-tag! reply "varint") (push! reply total) (push! reply offset))
                   (set-tag! scale (decimal (* 128 (pos scale)))))))))
      reply)))

; SBCL src/compiler/dump.lisp DUMP-UNSIGNED-BYTE-32 writes the low
; octets first. Lispect's native ARM64 code section uses 32-bit words.
(defun fp-word-write ((value i64)) node
  (if (or (< value 0) (> value 4294967295)) (node "invalid-word")
    (let ((out (node "octets")))
      (fold (i 0 4) (left value)
        (push! out (node (decimal (rem left 256)))) (/ left 256)) out)))
(defun fp-word-read ((source node) (start i64)) node
  (if (or (< start 0) (> start (- (size source) 4))) (node "truncated-word")
    (let ((reply (node "word")) (total (node "0")))
      (fold (i 0 4) (scale 1)
        (let* ((raw (at source (+ start i))) (n (if (integer? (tag raw)) (pos raw) -1)))
          (if (or (< n 0) (> n 255)) (set-tag! reply "invalid-word")
            (set-tag! total (decimal (+ (pos total) (* scale n)))))
          (* scale 256)))
      (when (= (tag reply) "word") (push! reply total)) reply)))
(defun fp-entry-valid? ((word i64) (count i64)) bool
  (and (= (/ word 67108864) 5) (> (rem word 67108864) 0)
       (< (rem word 67108864) count)))
(defun fp-line-end ((text str) (start i64)) i64
  (let ((cursor (node (decimal start))))
    (while (and (< (pos cursor) (bytes text)) (/= (byte-at text (pos cursor)) 10))
      (set-tag! cursor (decimal (+ 1 (pos cursor)))))
    (pos cursor)))
(defun fp-machine-words ((text str)) node
  (let ((header "// lispect-arm64-v1\n") (out (node "words")))
    (if (or (< (bytes text) (bytes header)) (/= (slice text 0 (bytes header)) header))
      (set-tag! out "invalid-code")
      (let ((start (node (decimal (bytes header)))) (n (bytes text)))
        (while (and (= (tag out) "words") (< (pos start) n))
          (let* ((stop (fp-line-end text (pos start))) (part (slice text (pos start) stop))
                 (v (if (and (> (bytes part) 0) (<= (bytes part) 10) (integer? part)) (integer part) -1)))
            (if (or (< v 0) (> v 4294967295) (/= (decimal v) part) (>= (size out) 1048576))
              (set-tag! out "invalid-code")
              (progn (push! out (node part)) (set-tag! start (decimal (+ 1 stop)))))))))
    (when (and (= (tag out) "words")
               (or (< (size out) 2) (not (fp-entry-valid? (pos (at out 0)) (size out)))))
      (set-tag! out "invalid-code")) out))
(defun fp-machine-pack ((text str)) node
  (let ((words (fp-machine-words text)))
    (if (/= (tag words) "words") (node "invalid-code")
      (let ((out (fp-varint-write (size words))))
        (fold (i 0 (size words)) (dummy 0)
          (let ((word (fp-word-write (pos (at words i)))))
            (fold (j 0 4) (k 0) (push! out (at word j)) 0)) 0) out))))
(defun fp-machine-unpack ((source node)) node
  (let ((length-data (fp-varint-read source 0)))
    (if (/= (tag length-data) "varint") (node "invalid-code")
      (let ((count (pos (at length-data 0))) (start (pos (at length-data 1))) (text (node "code")))
        (if (or (< count 2) (> count 1048576) (/= (+ start (* count 4)) (size source)))
          (node "invalid-code")
          (progn
            (push! text (node "// lispect-arm64-v1"))
            (fold (i 0 count) (dummy 0)
              (let ((word (fp-word-read source (+ start (* 4 i)))))
                (if (or (/= (tag word) "word") (and (= i 0) (not (fp-entry-valid? (pos (at word 0)) count))))
                  (set-tag! text "invalid-code")
                  (push! text (at word 0)))) 0)
            (if (= (tag text) "code") (node (join text "\n")) (node "invalid-code"))))))))
