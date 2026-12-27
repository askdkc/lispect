
; Bignums store the minimum number of sign-extended 64-bit digits. The
; source magnitudes have base 2^29. For negative values the magnitude is
; -(x+1), so complementing each word reconstructs two's complement.
(defun sb_limb29 ((a i64) (i i64)) i64
  (unless (and (parse_int (text (label_at a i))) (>= (global 136) 0) (< (global 136) 536870912))
    (die (addr "bad CL integer limb")))
  (global 136))
(defun sb_bitlen ((x i64)) i64
  (if (= x 0) 0 (+ 1 (sb_bitlen (shr x 1)))))
(defun p_sb_big ((d i64) (limbs i64) (decimal i64)) i64
  (let* ((len (field (obj limbs) 32)) (neg (= (ld8 (text (+ (obj limbs) 56))) 49))
         (bits (+ (* (- len 1) 29) (sb_bitlen (sb_limb29 limbs (- len 1)))))
         (n (+ 1 (shr bits 6))) (bytes (sb_payload_bytes vm:bignum-widetag n)) (p (sb_allocate bytes)))
    (sys_memset p 0 bytes) (st p (+ vm:bignum-widetag (shl n 8)))
    (fold (i 0 len) (k 0)
      (let* ((word (sb_limb29 limbs i)) (bit (* i 29)) (offset (logand bit 63))
             (index (shr bit 6)) (slot (+ (+ p 8) (* index 8))))
        (when (< index n)
          (st slot (logior (ld slot) (shl word offset)))
          (when (and (> offset 35) (< (+ 1 index) n))
            (st (+ slot 8) (logior (field slot 8) (shr word (- 64 offset)))))) 0))
    (when neg
      (fold (i 1 (+ n 1)) (k 0)
        (let* ((atword (+ p (* 8 i)))) (st atword (logxor -1 (ld atword))) 0)))
    ; Keep the already existing decimal node as a rooted display cache.
    (value d (obj decimal) (+ p vm:other-pointer-lowtag) 0)))
(defun sb_big_text ((d i64) (p i64)) i64
  ; Multiply base-10^9 digits by 2^32, so the carry always fits signed i64.
  (let* ((n (sb_payload_length p)) (neg (< (field p (* n 8)) 0))
         (limbs (storage (* (+ (* n 3) 2) 8)))
         (count (fold (j 0 (* 2 n)) (used 0)
                  (let* ((i (- (- (* 2 n) j) 1)) (half (ld32 (+ (+ p 8) (* i 4))))
                         (bits (if neg (logxor 4294967295 half) half))
                         (carry (fold (k 0 used) (c bits)
                                  (let* ((q (+ limbs (* 8 k))) (v (+ (* (ld q) 4294967296) c)))
                                    (st q (rem v 1000000000)) (/ v 1000000000)))))
                    (st (+ limbs (* 8 used)) (rem carry 1000000000))
                    (st (+ limbs (* 8 (+ used 1))) (/ carry 1000000000))
                    (+ used (cond ((= carry 0) 0) ((< carry 1000000000) 1) (else 2))))))
         (extra (fold (j 0 count) (c (if neg 1 0))
                  (let* ((q (+ limbs (* 8 j))) (v (+ c (ld q))))
                    (st q (rem v 1000000000)) (/ v 1000000000))))
         (used (+ count extra)) (buf (storage (+ 32 (* 9 used)))))
    (when (> extra 0) (st (+ limbs (* 8 count)) 1))
    (when neg (st8 buf 45))
    (let* ((start (if neg 1 0))
           (offset (+ start (format_int (+ buf start) (field limbs (* 8 (- used 1))))))
           (end (fold (i 1 used) (k offset)
                  (let* ((q (+ buf k)) (x (field limbs (* 8 (- (- used 1) i)))))
                    (fold (j 0 9) (v x) (st8 (+ q (- 8 j)) (+ 48 (rem v 10))) (/ v 10))
                    (+ k 9)))))
      (string_out d buf end) (sys_free buf) (sys_free limbs))))

; Header dispatch for SBCL 2.6.11, ARM64. Only headered objects have
; lowtag 15. Match gc-common.c NWORDS and the vector size rules.
(defun sb_tag ((p i64)) i64 (logand (ld p) 255))
(defun sb_words ((n i64) (bits i64)) i64
  (let* ((per (/ 64 bits))) (/ (+ n (- per 1)) per)))
(defun sb_rounded ((words i64)) i64
  (* 8 (logand (+ words 1) -2)))
(defun sb_payload_bytes ((kind i64) (n i64)) i64
  (when (or (< n 0) (> n 268435455)) (die (addr "bad CL array size")))
  (cond ((= kind vm:value-cell-widetag) 16) ((= kind vm:symbol-widetag) 48)
        ((= kind vm:simple-vector-widetag) (sb_bytes n))
        ((sb_lane_tag kind) (sb_lane_bytes kind n))
        ((= kind vm:simple-bit-vector-widetag) (sb_rounded (+ 2 (sb_words n 1))))
        ((= kind vm:simple-character-string-widetag) (sb_rounded (+ 2 (sb_words (+ n 1) 32))))
        ((= kind vm:bignum-widetag) (sb_rounded (+ 1 n)))
        ((or (= kind vm:ratio-widetag) (= kind vm:complex-rational-widetag)) 32)
        (else (die (addr "unknown CL array header")))))
(defun sb_headered ((kind i64)) bool
  (or (sb_lane_tag kind) (= kind vm:value-cell-widetag) (= kind vm:symbol-widetag) (= kind vm:simple-vector-widetag) (= kind vm:simple-bit-vector-widetag) (= kind vm:simple-character-string-widetag) (= kind vm:ratio-widetag) (= kind vm:complex-rational-widetag) (= kind vm:bignum-widetag)))
(defun sb_payload_length ((p i64)) i64
  (let* ((kind (sb_tag p)))
    (cond ((= kind vm:symbol-widetag) 5)
          ((or (sb_lane_tag kind) (= kind vm:simple-vector-widetag) (= kind vm:simple-bit-vector-widetag) (= kind vm:simple-character-string-widetag)) (shr (field p 8) 1))
          (else (shr (ld p) 8)))))
(defun sb_object_bytes ((p i64)) i64
  (if (sb_headered (sb_tag p))
    (sb_payload_bytes (sb_tag p) (sb_payload_length p)) 16))
(defun sb_boxed ((kind i64)) bool (or (= kind vm:value-cell-widetag) (= kind vm:simple-vector-widetag) (= kind vm:ratio-widetag) (= kind vm:complex-rational-widetag)))
(defun sb_first ((p i64)) i64
  (let* ((k (sb_tag p)))
    (cond ((or (= k vm:simple-vector-widetag) (= k vm:symbol-widetag)) (+ p 16)) ((or (= k vm:value-cell-widetag) (= k vm:ratio-widetag) (= k vm:complex-rational-widetag)) (+ p 8)) (else p))))
(defun sb_refs ((p i64)) i64
  (let* ((k (sb_tag p)))
    (cond ((not (sb_headered k)) 2) ((= k vm:symbol-widetag) 4) ((sb_boxed k) (sb_payload_length p)) (else 0))))
(defun sb_kind ((word i64)) i64
  (if (sb_vectorp word) (sb_tag (sb_base word)) 0))
(defun sb_title ((word i64)) i64
  (let* ((k (sb_kind word)))
    (cond ((= k 0) (addr "pair")) ((= k vm:symbol-widetag) (addr "sym")) ((= k vm:value-cell-widetag) (addr "box")) ((= k vm:simple-vector-widetag) (addr "vector")) ((= k vm:simple-bit-vector-widetag) (addr "bits"))
          ((sb_lane_tag k) (addr "numeric-data"))
          ((= k vm:ratio-widetag) (addr "ratio")) ((= k vm:complex-rational-widetag) (addr "complex")) ((= k vm:simple-character-string-widetag) (addr "text"))
          (else (die (addr "CL object has no string label"))))))
(defun p_sb_parts ((d i64) (kind i64) (x i64) (y i64)) i64
  (unless (or (= (ld kind) vm:ratio-widetag) (= (ld kind) vm:complex-rational-widetag)) (die (addr "bad numeric widetag")))
  (let* ((p (sb_allocate 32)))
    (st p (+ 512 (ld kind))) (st (+ p 8) (sb_pack x)) (st (+ p 16) (sb_pack y))
    (ref_out d (+ p vm:other-pointer-lowtag))))
(defun sb_bit_slot ((p i64) (i i64)) i64
  (when (or (< i 0) (>= i (sb_payload_length p))) (die (addr "CL bit index out of range")))
  (+ (+ p 16) (* 8 (shr i 6))))
(defun sb_bit_store ((p i64) (i i64) (w i64)) i64
  (let* ((slot (sb_bit_slot p i)) (mask (shl 1 (logand i 63))))
    (unless (or (= w 0) (= w 2)) (die (addr "invalid bit value")))
    (st slot (if (= w 0) (logand (ld slot) (logxor mask -1)) (logior (ld slot) mask)))))
(defun p_sb_bits ((d i64) (a i64)) i64
  (let* ((n (if (sb_managed (obj a)) (sb_count (obj a)) (field (obj a) 32)))
         (bytes (sb_payload_bytes vm:simple-bit-vector-widetag n)) (p (sb_allocate bytes)) (src (obj a)))
    (sys_memset p 0 bytes) (st p vm:simple-bit-vector-widetag) (st (+ p 8) (shl n 1))
    (if (and (sb_managed src) (= (sb_kind src) vm:simple-bit-vector-widetag))
      (progn (sys_memcpy (+ p 16) (+ (sb_base src) 16) (* 8 (sb_words n 1))) 0)
      (fold (i 0 n) (k 0)
        (sb_bit_store p i (if (sb_managed src) (ld (sb_index src i)) (sb_pack (child a i)))) 0))
    (ref_out d (+ p vm:other-pointer-lowtag))))
(defun sb_utf_len ((v i64)) i64
  (let* ((start (text v)))
    (fold (i 0 (length_of v)) (n 0)
      (if (= (logand (ld8 (+ start i)) 192) 128) n (+ n 1)))))
(defun sb_utf_width ((c i64)) i64
  (cond ((< c 128) 1) ((< c 192) (die (addr "invalid UTF-8 lead byte")))
        ((< c 224) 2) ((< c 240) 3) ((< c 245) 4)
        (else (die (addr "bad CL character")))))
(defun sb_write_text ((p i64) (v i64)) i64
  (let* ((n (sb_payload_length p)) (start (text v)) (len (length_of v)))
    (fold (i 0 n) (offset 0)
      (when (>= offset len) (die (addr "truncated CL string")))
      (let* ((a (+ start offset)) (c (ld8 a)) (k (sb_utf_width c)))
        (when (> (+ offset k) len) (die (addr "incomplete UTF-8")))
        (let* ((code (fold (j 1 k) (cp (logand c (cond ((= k 1) 127) ((= k 2) 31) ((= k 3) 15) (else 7))))
                       (let* ((b (ld8 (+ a j))))
                         (unless (= (logand b 192) 128) (die (addr "invalid UTF-8 continuation")))
                         (+ (* cp 64) (logand b 63))))))
          (st32 (+ (+ p 16) (* i 4)) code)
          (+ offset k))))
    (st32 (+ (+ p 16) (* n 4)) 0)))
(defun p_sb_string ((d i64) (v i64)) i64
  (let* ((n (sb_utf_len v)) (p (sb_allocate (sb_payload_bytes vm:simple-character-string-widetag n))))
    (st p vm:simple-character-string-widetag) (st (+ p 8) (shl n 1)) (sb_write_text p v)
    (ref_out d (+ p vm:other-pointer-lowtag))))
(defun sb_unbox_string ((d i64) (p i64)) i64
  ; Finish reading the old address before an allocating call can move it.
  (let* ((n (sb_payload_length p)) (buf (storage (+ 1 (* 4 n))))
         (end (fold (i 0 n) (cursor buf)
                (sb_encode cursor (ld32 (+ (+ p 16) (* 4 i))))))
         (tmp (enter 1)))
    (string_out tmp buf (- end buf)) (sys_free buf) (p_node d tmp) (leave tmp)))
(defun sb_fetch ((d i64) (o i64) (i i64)) i64
  (let* ((kind (sb_kind o)) (p (sb_base o)))
    (cond ((= kind vm:symbol-widetag)
           (let* ((info (sb_symbol_info o)))
             (when (or (< i 0) (>= i (field info 32))) (die (addr "bad symbol index")))
             (transfer d (item (field info 80) i))))
          ((= kind vm:simple-character-string-widetag)
           (unless (= i 0) (die (addr "invalid CL string access")))
           (sb_unbox_string d p))
          ((= kind vm:simple-bit-vector-widetag)
           (sb_unpack d (* 2 (logand 1 (shr (ld (sb_bit_slot p i)) (logand i 63))))))
          (else (sb_unpack d (ld (sb_index o i)))))))

; Adapted from SBCL src/code/bignum.lisp, BIGNUM-LOGCOUNT and
; BIGNUM-INTEGER-LENGTH. The top digit carries the sign extension.
(defun sb_popcount ((x i64)) i64
  (if (= x 0) 0 (+ 1 (sb_popcount (logand x (- x 1))))))
(defun sb_word_length ((x i64)) i64
  (if (< x 0) 64 (sb_bitlen x)))
 ; SBCL src/code/numbers.lisp LOGBITP. Read the two's-complement
; payload directly, extending the highest word for out-of-range bits.
(defun p_sb_logbit ((d i64) (v i64) (index i64)) i64
  (let* ((w (sb_pack v)) (bit (ld index)))
    (when (< bit 0) (die (addr "negative bit index")))
    (if (= (logand w 1) 0)
      (boolean_out d (if (>= bit 63) (< w 0)
                       (/= 0 (logand (shr w (+ bit 1)) 1))))
      (progn
        (unless (and (sb_managed w) (= (sb_kind w) vm:bignum-widetag))
          (die (addr "not a CL integer")))
        (let* ((p (sb_base w)) (n (sb_payload_length p)) (i (shr bit 6)))
          (boolean_out d (if (>= i n) (< (field p (* 8 n)) 0)
                           (/= 0 (logand (shr (field p (* 8 (+ 1 i))) (logand bit 63)) 1)))))))))
(defun p_sb_measure ((d i64) (v i64) (length i64)) i64
  (let* ((w (sb_pack v)) (want-length (/= 0 (ld length))))
    (if (= (logand w 1) 0)
      (let* ((x (shr w 1)) (bits (if (< x 0) (logxor x -1) x)))
        (number_out d (if want-length (sb_bitlen bits) (sb_popcount bits))))
      (progn
        (unless (and (sb_managed w) (= (sb_kind w) vm:bignum-widetag)) (die (addr "not a CL integer")))
        (let* ((p (sb_base w)) (n (sb_payload_length p)) (sign (if (< (field p (* 8 n)) 0) -1 0)))
          (number_out d
            (if want-length
              (fold (i 0 n) (k 0)
                (let* ((digit (logxor sign (field p (* 8 (+ 1 i))))))
                  (if (= digit 0) k (+ (* 64 i) (sb_word_length digit)))))
              (let* ((ones (fold (i 1 (+ 1 n)) (k 0) (+ k (sb_popcount (field p (* 8 i)))))))
                (if (= sign 0) ones (- (* 64 n) ones))))))))))
