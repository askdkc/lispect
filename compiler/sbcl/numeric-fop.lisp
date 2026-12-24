; SBCL 2.6.11 src/compiler/dump.lisp DUMP-FLOAT, DUMP-COMPLEX and
; DUMP-SPECIALIZED-VECTOR, and src/code/load.lisp numeric FOPs.
; CMUCL public domain. See COPYING and CREDITS.
; Each record contains a complete numeric expression, including the original opcodes.
; The enclosing object graph and stream header remain Lispect-specific.
(defun nf-put ((out node) (word i64) (n i64)) unit
  (fold (j 0 n) (k 0)
    (push! out (iv-num (logand (shr word (* j 8)) 255))) 0) (progn0))
(defun nf-read ((src node) (start i64) (n i64)) i64
  (fold (j 0 n) (v 0)
    (logior v (shl (pos (at src (+ start j))) (* j 8)))))
(defun nf-float-code ((x node)) i64
  (cond ((= (tag x) "single") 46) ((= (tag x) "double") 47)
        ((and (= (tag x) "complex") (= (get x 0) (get x 1)))
         (cond ((= (get x 0) "single") 72) ((= (get x 0) "double") 73) (else 0)))
        (else 0)))
(defun nf-width ((code i64)) i64 (if (or (= code 46) (= code 72)) 4 8))
(defun nf-dump-float ((x node)) node
  (let* ((code (nf-float-code x)) (n (nf-width code)) (out (one "numeric-fop" (iv-num code))))
    (nf-put out (cn-float-bits (dl-realpart x)) n)
    (when (>= code 72) (nf-put out (cn-float-bits (dl-imagpart x)) n))
    out))
(defun nf-load-component ((r node) (start i64) (n i64)) node
  (let ((word (nf-read r start n)))
    (if (= n 4) (cn-make-float "single" (sa-signed-lane word 2147483648))
      (cn-make-float "double" word))))
(defun nf-load-float ((r node)) node
  (let* ((code (pos (at r 0))) (n (nf-width code)) (re (nf-load-component r 1 n)))
    (if (< code 72) re (dl-complex re (nf-load-component r (+ 1 n) n)))))
; FOP-SPEC-VECTOR stores only live octets. No word or object alignment
; bytes are present in the stream.
(defun nf-byte-count ((kind i64) (n i64)) i64
  (shr (+ (shl n (sb_lane_shift kind)) 7) 3))
(defun nf-dump-vector ((kind i64) (n i64) (read-lane (fn (i64) i64))) node
  (let* ((out (one "numeric-fop" (iv-num 43))) (width (sb_lane_width kind))
         (count (sb_lane_count kind n)) (per (/ 64 width))
         (bytes0 (nf-byte-count kind n)))
    (each (fp-varint-write n) (lambda ((b node)) unit (push! out b)))
    (push! out (iv-num kind))
    (fold (j 0 (sb_lane_words kind n)) (k 0)
      (let* ((start (* j per))
             (word (fold (i start (dt-min (+ start per) count)) (v 0)
                     (sb_lane_insert v width i (funcall read-lane i)))))
        (nf-put out word (dt-min 8 (- bytes0 (* j 8)))) 0))
    out))
(defun nf-vector-info ((r node)) node
  (let ((length-field (fp-varint-read r 1)))
    (if (/= (tag length-field) "varint") (missing)
      (let* ((n (pos (at length-field 0))) (at-tag (pos (at length-field 1)))
             (kind (if (< at-tag (size r)) (pos (at r at-tag)) 0)) (start (+ at-tag 1)))
        (if (and (sb_lane_tag kind) (< n (ca-size-limit)) (= (size r) (+ start (nf-byte-count kind n))))
          (add (two "vector-info" (iv-num kind) (iv-num n)) (iv-num start))
          (missing))))))
(defun nf-lane-valid? ((kind i64) (v i64)) bool
  (cond ((or (= kind 153) (= kind 161) (= kind 169) (= kind 181))
         (if (= kind 181) (>= v 0) (< v (shl 1 (- (sb_lane_width kind) 1)))))
        ((= kind 177) (and (>= v 0) (= (logand v 1) 0)))
        ((= kind 201) (= (logand v 1) 0))
        (else true)))
(defun nf-load-vector ((r node) (info node) (write-lane (fn (i64 i64) unit))) bool
  (let* ((kind (pos (at info 0))) (n (pos (at info 1))) (base (pos (at info 2)))
         (width (sb_lane_width kind)) (per (/ 64 width)) (count (sb_lane_count kind n)))
    (fold (j 0 (sb_lane_words kind n)) (ok true)
      (and ok
        (let* ((at-byte (+ base (* j 8))) (start (* j per))
               (word (nf-read r at-byte (dt-min 8 (- (size r) at-byte)))))
          (fold (i start (dt-min (+ start per) count)) (valid true)
            (and valid (let ((v (sb_lane_extract word width i)))
              (and (nf-lane-valid? kind v) (progn (funcall write-lane i v) true))))))))))
(defun nf-valid? ((r node)) bool
  (and (> (size r) 0)
       (fold (i 0 (size r)) (ok true)
         (and ok (integer? (get r i)) (>= (pos (at r i)) 0) (<= (pos (at r i)) 255)))
       (let ((code (pos (at r 0))))
         (cond ((and (>= code 34) (<= code 40)) (found (nf-load-exact r)))
               ((= code 43) (found (nf-vector-info r)))
               ((= code 46) (= (size r) 5))
               ((or (= code 47) (= code 72)) (= (size r) 9))
               ((= code 73) (= (size r) 17))
               (else false)))))
