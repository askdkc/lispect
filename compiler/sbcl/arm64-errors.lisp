; SBCL 2.6.11 src/compiler/{generic/interr,generic/type-error,arm64/macros,
; arm64/target-insts}.lisp. CMUCL, Carnegie Mellon University. Public domain.
; See COPYING and CREDITS.
(defun er64-position ((table node) (name str)) i64
  (fold (i 0 (size table)) (match -1) (if (= (get (at table i) 0) name) i match)))
(defun er64-length ((table node) (code i64)) i64
  (if (and (>= code 0) (< code (size table))) (pos (at (at table code) 1)) 0))
(defun er64-description ((row node)) str
  (let ((spec (at row 2)) (name (get row 0)))
    (if (= (tag spec) "\"") (get spec 0)
      (cat3 "Object is not of type " (dialect-upper (slice name 11 (- (bytes name) 6))) "."))))
(defun er64-immediate ((value i64)) i64
  (cond ((or (< value -2097151) (> value 2097151)) -1)
        ((< value 0) (so-pack 61 (- value))) (else (so-pack 5 value))))
(defun er64-first ((sc i64) (offset i64)) i64
  (cond ((or (< offset 0) (>= offset 31)) 31)
        ((or (= sc 0) (= sc 4)) offset)
        ((= sc 21) (+ 32 offset))
        ((= sc 2) (+ 64 offset))
        (else 31)))
(defun er64-location ((first i64)) i64
  (let ((sc (logand (shr first 5) 3)))
    (so-pack (cond ((= sc 1) 21) ((= sc 2) 2) (else 0)) (logand first 31))))
(defun er64-bytes ((word i64)) node
  (fold (i 0 4) (out (node "bytes")) (add out (iv-num (logand (shr word (* 8 i)) 255)))))
(defun er64-emit ((table node) (trap i64) (code i64) (first i64) (rest node)) node
  (cond ((= trap 15) (er64-bytes (tl64-break 15 0)))
        ((or (and (/= trap 10) (/= trap 16)) (< code 0) (>= code (size table))
             (/= (er64-length table code) (+ (size rest) (if (= first 31) 0 1))))
         (missing))
        (else
         (let ((out (er64-bytes (tl64-break (if (= trap 16) (+ trap code) trap) first))))
           (when (= trap 10) (push! out (iv-num code)))
           (each rest (lambda ((item node)) unit
             (let ((octets (fp-varint-write (pos item))))
               (if (= (size octets) 0) (set-tag! out "")
                 (each octets (lambda ((byte node)) unit (push! out byte)))))))
           (while (/= (rem (size out) 4) 0) (push! out (iv-num 0)))
           out))))
; OFFSET follows BRK. The count returned excludes the separate CERROR
; number, the embedded first operand and the trailing alignment padding.
(defun er64-snarf ((table node) (bytes0 node) (offset i64) (trap i64) (only bool)) node
  (cond ((or (< offset 4) (> offset (size bytes0)) (< trap 0) (> trap 255)
             (and (< trap 16) (>= offset (size bytes0)))) (missing))
        (else
         (let* ((inst (nf-read bytes0 (- offset 4) 4))
                (code (if (>= trap 16) (- trap 16) (pos (at bytes0 offset))))
                (first (logand (shr inst 13) 255)) (count (er64-length table code))
                (start (+ offset (if (< trap 16) 1 0))) (cursor (iv-num start))
                (values0 (node "locations")) (lengths (node "lengths")))
           (when (and (not only) (/= (logand first 31) 31))
             (push! values0 (iv-num (er64-location first))) (push! lengths (iv-num 0)))
           (fold (i (if (or (= first 31) (= count 0)) 0 1) count) (k 0)
             (when (found cursor)
               (let ((decoded (fp-varint-read bytes0 (pos cursor))))
                 (if (/= (tag decoded) "varint") (set-tag! cursor "")
                   (progn
                     (unless only
                       (push! values0 (at decoded 0))
                       (push! lengths (iv-num (- (pos (at decoded 1)) (pos cursor)))))
                     (move cursor (pos (at decoded 1))))))) k)
           (if (not (found cursor)) (missing)
             (add (add (two "values" (iv-num (if only 0 code)) (iv-num (- (pos cursor) start)))
                       (dl-suffix values0 0)) (dl-suffix lengths 0)))))))
(defun er64-sysreg ((index i64)) str
  (let ((regs (s64-sysregs)))
    (fold (i 0 (size regs)) (name "")
      (let ((entry (at regs i))) (if (= (pos (at entry 1)) index) (get entry 0) name)))))
(defun er64-syscode ((name str)) i64
  (let* ((regs (s64-sysregs)) (index (er64-position regs name)))
    (if (< index 0) -1 (pos (at (at regs index) 1)))))
