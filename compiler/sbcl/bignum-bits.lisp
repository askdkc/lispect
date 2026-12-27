; SBCL 2.6.11 src/code/bignum.lisp and src/code/numbers.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; SBCL uses native digits. The Lispect image already has SP-WORDS,
; a vector of 29-bit limbs of the integer or its one's complement.
(defun bn-length ((words node)) i64
  (let ((last (- (size words) 1)))
    (if (< last 0) 0 (+ (* 29 last) (cn-word-length (pos (at words last)))))))
(defun bn-bit? ((words node) (bit i64)) bool
  (/= (logand (sp-bits-at words (/ bit 29)) (shl 1 (rem bit 29))) 0))
(defun bn-lower-zero? ((words node) (bits i64)) bool
  (let ((end (/ bits 29)) (partial (rem bits 29)))
    (and (or (<= end (size words)) (= (tag words) "0"))
         (fold (i 0 (dt-min end (size words))) (ok true) (and ok (= (sp-bits-at words i) 0)))
         (= (logand (sp-bits-at words end) (- (shl 1 partial) 1)) 0))))
; LDB-BIGNUM=>FIXNUM. At most three 29-bit limbs overlap a 32-bit
; window. A negative starting bit inserts low zeros for an ASH left.
(defun bn-window ((words node) (bit i64)) i64
  (cond ((<= bit -32) 0)
        ((< bit 0) (logand (shl (bn-window words 0) (- bit)) 4294967295))
        (else
          (let ((j (/ bit 29)) (offset (rem bit 29)))
            (logand 4294967295
              (logior (shr (sp-bits-at words j) offset)
                (logior (shl (sp-bits-at words (+ j 1)) (- 29 offset))
                        (shl (sp-bits-at words (+ j 2)) (- 58 offset)))))))))
; The top fragment may be partial. For a negative result, complement
; only the selected bits, then restore the sign once at the boundary.
(defun bn-slice ((words node) (start i64) (width i64) (negative bool)) node
  (let* ((n (/ (+ width 31) 32)) (invert (if negative 4294967295 0))
         (text (fold (i 0 n) (out "0")
                 (let* ((offset (* (- (- n i) 1) 32)) (count (dt-min 32 (- width offset)))
                        (bits (logxor invert (bn-window words (+ start offset))))
                        (limb (logand bits (- (shl 1 count) 1))))
                   (dl-combine (decimal limb) out 4294967296)))))
    (if negative (dl-neg (sp-inc-int (node text))) (node text))))
(defun bn-ldb ((words node) (start i64) (width i64)) node
  (if (> width 62) (bn-slice words start width false)
    (let* ((low (bn-window words start))
           (both (if (> width 32) (cn-join-words (bn-window words (+ start 32)) low) low)))
      (iv-num (logand both (- (shl 1 width) 1))))))
(defun bn-mask-signed ((v node) (width i64)) node
  (if (= width 0) (iv-num 0)
    (let ((words (sp-words v)))
      (if (> width (bn-length words)) v
        (bn-slice words 0 (- width 1) (bn-bit? words (- width 1)))))))
(defun bn-shift ((v node) (count i64)) node
  (let* ((words (sp-words v)) (width (+ (bn-length words) count)) (negative (= (tag words) "1")))
    (if (<= width 0) (iv-num (if negative -1 0))
      (bn-slice words (- count) width negative))))
(defun bn-ash ((s node) (x node) (count node)) node
  (cond ((not (and (dl-number? x) (dl-number? count))) (ci-type-error s "ash"))
        ((or (= (tag x) "0") (= (tag count) "0")) x)
        ((and (dl-neg? (tag count))
              (or (not (integer? (tag count))) (< (pos count) (* -4 (bytes (tag x))))))
         (iv-num (if (dl-neg? (tag x)) -1 0)))
        ((or (not (integer? (tag count))) (>= (pos count) 65536))
         (ci-error s "error" "cannot represent left shift in image"))
        (else (sp-shift x count))))
(defun bn-two-words ((hi i64) (lo i64) (n i64)) i64
  (cond ((= n 0) lo) ((= n 64) hi)
        (else (logior (shl hi (- 64 n)) (logand (shr lo n) (shr 9223372036854775807 (- n 1)))))))
