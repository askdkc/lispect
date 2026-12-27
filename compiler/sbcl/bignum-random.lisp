; SBCL 2.6.11 src/code/bignum-random.lisp on ARM64. Derived from
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun mt-integer-seed ((seed node)) node
  (if (and (integer? (tag seed)) (<= (pos seed) 4294967295)) (mt-seed (pos seed))
    (let ((words (sp-words seed)))
      (mt-key-seed (/ (+ (bn-length words) 31) 32)
        (lambda ((i i64)) i64 (bn-window words (* i 32)))))))
(defun mt-partial-digit ((state node) (n i64)) i64
  (let ((word (if (<= n 32) (mt-chunk state) (mt-big-chunk state))))
    (logand word (- (shl 1 n) 1))))
; SBCL fills low digits first. Within each complete ARM64 digit the
; high chunk is drawn first. Preserve both orders and consume no extra
; chunks when the bit count is an exact multiple of 64.
(defun mt-concatenate ((state node) (prefix i64) (bits i64)) node
  (let* ((digits (node "digits")) (extra (rem bits 64)))
    (fold (i 0 (/ bits 64)) (k 0)
      (let ((hi (mt-chunk state)) (lo (mt-chunk state)))
        (push! digits (iv-num lo)) (push! digits (iv-num hi)) 0))
    (let* ((top (if (= extra 0) (iv-num prefix)
                  (dl-add (dl-scale (iv-num prefix) 2 extra) (iv-num (mt-partial-digit state extra)))))
           (n (size digits)))
      (fold (i 0 n) (acc top)
        (node (dl-combine (get digits (- (- n 1) i)) (tag acc) 4294967296))))))
(defun mt-make-bignum ((state node) (bits i64)) node (mt-concatenate state 0 bits))
; %RANDOM-BIGNUM. A positive ARM64 bignum has at least 63 bits. Reject
; an excessive leading chunk before drawing any of the lower digits.
(defun mt-bignum ((state node) (bound node)) node
  (let* ((words (sp-words bound)) (bits (bn-length words)))
    (if (bn-lower-zero? words (- bits 1)) (mt-make-bignum state (- bits 1))
      (let* ((shift (- bits 32)) (first (bn-window words shift)) (out (dl-box (missing))))
        (while (not (found (at out 0)))
          (let ((chunk (mt-chunk state)))
            (when (<= chunk first)
              (let ((candidate (mt-concatenate state chunk shift)))
                (when (or (< chunk first) (< (dl-cmp candidate bound) 0))
                  (dl-store out candidate))))))
        (at out 0)))))
