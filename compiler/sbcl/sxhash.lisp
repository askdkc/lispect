; SBCL 2.6.11 src/code/{string-hash,cross-sxhash,target-sxhash,bignum}.lisp
; CMUCL public domain. See COPYING and CREDITS. ARM64 has 62 positive
; fixnum bits and one tag bit. WORD-MIX uses an unsigned right shift.
(defun shx-positive ((word i64)) i64 (logand word 4611686018427387903))
(defun shx-mix ((x i64) (y i64)) i64
  (let ((xy (shx-positive (+ (* x 3622009729038463111) y))))
    (shx-positive (logxor 608948948376289905 (logxor xy (shr xy 5))))))
(defun shx-word-mix ((x i64) (y i64)) i64
  (let ((xy (+ (* x 3622009729038463111) y)))
    (logxor 608948948376289905 (logxor xy (logand (shr xy 5) 576460752303423487)))))
(defun shx-fixnum ((x i64)) i64
  (shx-positive (logxor (logxor (shl x 4) (shr x 1)) 1193941380939624010)))
(defun shx-single ((bits i64)) i64
  (let ((v (logand bits 4294967295)))
    (logxor 66194023 (shx-fixnum (logxor v (shr v 7))))))
(defun shx-double ((bits i64)) i64
  (shx-positive (logxor (logxor (shl bits 4) (shr bits 2)) (logxor -1 1193941380939624010))))
(defun shx-character ((code i64)) i64 (logxor 72185131 (shx-fixnum code)))
; %SXHASH-SIMPLE-SUBSTRING consumes character codes, including modified
; UTF-8 NUL. Hashing UTF-8 octets would disagree on non-ASCII strings.
(defun shx-string ((text str)) i64
  (let ((i (iv-num 0)) (h (iv-num 2166136261)))
    (while (< (pos i) (bytes text))
      (let* ((start (pos i)) (end (sp-next-char text start))
             (code (shx-code text start end)))
        (move h (shx-step (pos h) code))
        (move i end)))
    (shx-positive (pos h))))
(defun shx-symbol-name ((text str)) i64
  (if (= text "NIL") 0 (logand (logxor -1 (shx-string text)) 4294967295)))
(defun shx-symbol ((text str)) i64
  (let ((h (shx-symbol-name text))) (shx-mix h h)))
; %SXHASH-SIMPLE-BIT-VECTOR. The active view is already displacement
; adjusted. Assemble little-endian words with zeroed unused suffix bits.
(defun shx-bits ((items node)) i64
  (let ((n (size items)))
    (shx-positive
      (fold (j 0 (/ (+ n 63) 64)) (h (shx-word-mix 410823708 n))
        (let* ((start (* j 64))
               (word (fold (i start (dt-min n (+ start 64))) (w 0)
                       (logior w (shl (pos (at items i)) (- i start))))))
          (shx-word-mix word h))))))
; The minimal signed word count is shared with runtime/sbcl/layout.lisp.
; Complementing abs(x)-1 for negatives reconstructs each BIGNUM-REF.
(defun shx-limb ((h i64) (word i64)) i64
  (shx-mix h (shx-positive (logxor word (logand (shr word 7) 144115188075855871)))))
(defun shx-bignum ((x node)) i64
  (let* ((negative (dl-neg? (tag x))) (sign (if negative -1 0))
         (m (dl-box (if negative (dl-sub (dl-neg x) (iv-num 1)) x)))
         (base (node "18446744073709551616")) (h (iv-num 316495330)))
    (while (/= (get m 0) "0")
      (let* ((qr (dl-divmod (dl-load m) base)) (limb (cn-low-word (at qr 1))))
        (move h (shx-limb (pos h) (logxor sign limb)))
        (dl-store m (at qr 0))
        (when (and (< limb 0) (= (get m 0) "0")) (move h (shx-limb (pos h) sign)))))
    (pos h)))
(defun shx-integer ((x node)) i64
  (if (sx-fixnum? x) (shx-fixnum (pos x)) (shx-bignum x)))
(defun cf-sxhash-number ((x node)) i64
  (cond ((= (tag x) "single") (shx-single (cn-float-bits x)))
        ((= (tag x) "double") (shx-double (cn-float-bits x)))
        ((= (tag x) "ratio")
         (shx-mix (shx-mix 127810327 (shx-integer (at x 0))) (shx-integer (at x 1))))
        ((= (tag x) "complex")
         (let ((a (cf-sxhash-number (at x 0))) (b (cf-sxhash-number (at x 1))))
           (if (dl-float? (at x 0)) (shx-mix (shx-mix 535698211 a) b)
             (shx-mix (shx-mix 535698211 b) a))))
        (else (shx-integer x))))

; string-hash.lisp on 64-bit targets. The unsigned high 31 bits are
; isolated after each right shift, independently of Lispect's sign bit.
(defun shx-fmix-step ((word i64)) i64
  (logxor word (logand (shr word 33) 2147483647)))
(defun shx-fmix64 ((word i64)) i64
  (let* ((k (shx-fmix-step word))
         (a (shx-fmix-step (* k -49064778989728563))))
    (shx-fmix-step (* a -4265267296055464877))))
; cross-sxhash.lisp %MAKE-LISP-OBJ, PLUS-MOD-FIXNUM and DESCRIPTOR-HASH32
(defun shx-from-fixnum-bits ((bits i64)) i64
  (logior (shx-positive (shr bits 1)) (if (< bits 0) -4611686018427387904 0)))
(defun shx-plus-mod-fixnum ((a i64) (b i64)) i64
  (shx-from-fixnum-bits (+ (shl a 1) (shl b 1))))
(defun shx-descriptor ((x node)) i64
  (let ((bits (if (= (tag x) "char")
                (logior (shl (pos (dl-char-code x)) 8) 81)
                (shl (pos x) 1))))
    (logand (shr bits 1) 4294967295)))
; NUMBER-HASH partitions a signed integer in low-first 62-bit chunks,
; including the sign bit. This is distinct from the target SXHASH.
(defun shx-cross-big ((x node)) i64
  (let* ((negative (dl-neg? (tag x)))
         (m (dl-box (if negative (dl-sub (dl-neg x) (iv-num 1)) x)))
         (base (node "4611686018427387904")) (h (iv-num 48059))
         (sign (if negative 4611686018427387903 0)))
    (while (/= (get m 0) "0")
      (let* ((qr (dl-divmod (dl-load m) base)) (limb (pos (at qr 1))))
        (move h (shx-mix (shx-fixnum (logxor sign limb)) (pos h)))
        (dl-store m (at qr 0))
        (when (and (>= limb 2305843009213693952) (= (get m 0) "0"))
          (move h (shx-mix (shx-fixnum sign) (pos h))))))
    (pos h)))
(defun shx-cross-number ((x node)) i64
  (cond ((sx-fixnum? x) (shx-fixnum (pos x)))
        ((dl-number? x) (shx-cross-big x))
        ((= (tag x) "ratio") (shx-mix (shx-cross-number (at x 0)) (shx-cross-number (at x 1))))
        ((= (tag x) "single") (shx-fixnum (cn-float-bits x)))
        (else (let ((word (cn-float-bits x)))
                (shx-mix (shx-fixnum (logand word 4294967295)) (shx-fixnum (cn-high-word word)))))))
(defun shx-unsigned-word ((v i64)) node
  (if (< v 0) (dl-add (node "18446744073709551616") (iv-num v)) (iv-num v)))

; %SXHASH-SIMPLE-SUBSTRING/TRUNCATING visits both ends alternately.
(defun shx-step ((h i64) (code i64)) i64 (shx-positive (* (logxor h code) 16777619)))
(defun shx-prev-char ((text str) (end i64)) i64
  (let ((i (iv-num (- end 1))))
    (while (and (> (pos i) 0) (= (logand (byte-at text (pos i)) 192) 128))
      (move i (- (pos i) 1))) (pos i)))
(defun shx-code ((text str) (start i64) (end i64)) i64
  (if (= end (+ start 1)) (byte-at text start)
    (pos (dl-char-code (one "char" (node (slice text start end)))))))
(defun shx-truncating ((text str) (limit i64)) node
  (let* ((len (pos (dl-vlength (dl-text text)))) (n (dt-min limit len))
         (lo (iv-num 0)) (hi (iv-num (bytes text)))
         (hash (fold (i 0 n) (h len)
                 (if (= (rem i 2) 0)
                   (let* ((start (pos lo)) (end (sp-next-char text start)))
                     (move lo end) (shx-step h (shx-code text start end)))
                   (let* ((end (pos hi)) (start (shx-prev-char text end)))
                     (move hi start) (shx-step h (shx-code text start end)))))))
    (two "values" (iv-num hash) (iv-num (- len n)))))
(defun shx-layout-symbol ((name str) (package str)) i64
  (logior 2305843009213693952
    (shx-mix (shx-positive (shx-fmix64 (shx-string name)))
             (shx-string (if (= package "") "uninterned" package)))))
(defun shx-layout-anonymous ((state node)) i64
  (logior 2305843009213693952 (pos (dl-random state (iv-num 1152921504606846976)))))
