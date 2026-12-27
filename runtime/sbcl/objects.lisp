; ARM64 SBCL 2.6.11 lowtags and widetags. Word-sized fields contain
; immediate values or tagged pointers. Only the image boundary uses
; Lispect's rooted three-word value descriptors.
(defun sb_vectorp ((o i64)) bool (= (logand o 15) vm:other-pointer-lowtag))
(defun sb_count ((o i64)) i64
  (cond ((not (sb_vectorp o)) 2) ((= (sb_kind o) vm:symbol-widetag) (field (sb_symbol_info o) 32)) ((= (sb_kind o) vm:simple-character-string-widetag) 1) ((= (sb_kind o) vm:bignum-widetag) 0) (else (sb_payload_length (sb_base o)))))
(defun sb_index ((o i64) (i i64)) i64
  (when (or (< i 0) (>= i (sb_count o))) (die (addr "tagged object index out of range")))
  (when (and (sb_vectorp o) (not (sb_boxed (sb_kind o)))) (die (addr "not a boxed CL object")))
  (+ (sb_first (sb_base o)) (* 8 i)))
(defun sb_code ((v i64)) i64
  (let* ((p (text v)) (n (length_of v)))
    (if (or (< n 1) (> n 4)) -1
      (fold (i 1 n) (code (logand (ld8 p) (cond ((= n 1) 127) ((= n 2) 31) ((= n 3) 15) (else 7))))
        (if (or (< code 0) (/= (logand (ld8 (+ p i)) 192) 128)) -1
          (+ (* 64 code) (logand (ld8 (+ p i)) 63)))))))
(defun sb_pack ((v i64)) i64
  (let* ((o (obj v)))
    (when (= o 0) (die (addr "expected node in CL payload")))
    (if (sb_managed o) o
      (let* ((name (text (+ o 56))) (n (field o 32)) (b (ld8 name)) (other (+ o 3)))
        (cond
          ((and (= n 0) (= b 110) (equal_text name (addr "nil"))) 7)
          ((and (= n 0) (or (digit b) (= b 45)) (parse_int name)
                (>= (global 136) -4611686018427387904) (<= (global 136) 4611686018427387903))
           (shl (global 136) 1))
          ((and (= b 99) (= n 1) (equal_text name (addr "char")))
           (let* ((c (obj (field o 80))))
             (if (or (= c 0) (sb_managed c)) other
               (let* ((code (sb_code (+ c 56))))
                 (if (< code 0) other (+ (shl code 8) vm:character-widetag))))))
          (else other))))))
(defun sb_encode ((p i64) (code i64)) i64
  (let* ((n (cond ((and (> code 0) (< code 128)) 1) ((< code 2048) 2)
                  ((< code 65536) 3) (else 4))))
    (st8 p (if (= n 1) code
             (+ (if (= n 2) 192 (if (= n 3) 224 240)) (shr code (* 6 (- n 1))))))
    (fold (i 1 n) (k 0)
      (st8 (+ p i) (+ 128 (logand (shr code (* 6 (- (- n 1) i))) 63))) 0)
    (+ p n)))
(defun sb_string_char ((d i64) (code i64)) i64
  (let* ((p (+ (state) 172))) (string_out d p (- (sb_encode p code) p))))
(defun sb_unpack ((d i64) (word i64)) i64
  (cond ((sb_managed word) (ref_out d word))
        ((= (logand word 15) 3) (ref_out d (sb_base word)))
        (else
          (let* ((tmp (enter 1)))
            (cond ((= word 7) (literal tmp (addr "nil")) (p_node d tmp))
                  ((= (logand word 1) 0) (decimal_out tmp (shr word 1)) (p_node d tmp))
                  ((= (logand word 255) vm:character-widetag)
                   (sb_string_char tmp (shr word 8)) (p_node tmp tmp)
                   (let* ((label (enter 1)))
                     (literal label (addr "char")) (p_node d label)
                     (append_value (obj d) tmp) (leave label)))
                  (else (die (addr "invalid CL word"))))
            (leave tmp)))))
(defun sb_store ((o i64) (i i64) (word i64)) i64
  (let* ((slot (sb_index o i)))
    (when (and (sb_old o) (sb_young word)) (sb_record 112 slot))
    (st slot word)))
(defun p_sb_cons ((d i64) (x i64) (y i64)) i64
  ; Allocate before borrowing any input pointer. A collection can rewrite
  ; both arguments, even when the caller is an AOT-compiled function.
  (let* ((p (sb_allocate 16)))
    (st p (sb_pack x)) (st (+ p 8) (sb_pack y)) (ref_out d (+ p vm:list-pointer-lowtag))))
(defun p_sb_vector ((d i64) (xs i64)) i64
  (let* ((n (if (sb_managed (obj xs)) (sb_count (obj xs)) (field (obj xs) 32)))
         (p (sb_allocate (sb_bytes n))) (src (obj xs)))
    (st p vm:simple-vector-widetag) (st (+ p 8) (shl n 1))
    (fold (i 0 n) (k 0)
      (let* ((word (cond ((not (sb_managed src)) (sb_pack (child xs i)))
                        ((= (sb_kind src) vm:simple-bit-vector-widetag)
                         (* 2 (logand 1 (shr (ld (sb_bit_slot (sb_base src) i)) (logand i 63)))))
                        (else (ld (sb_index src i))))))
        (sb_store (+ p vm:other-pointer-lowtag) i word) 0))
    (ref_out d (+ p vm:other-pointer-lowtag))))
(defun p_sb_gc ((d i64) (full i64)) i64
  (if (= (ld full) 0) (sb_minor 0) (collect)) (number_out d 0))
(defun p_sb_stat ((d i64) (key i64)) i64
  (sb_init)
  (let* ((k (ld key)))
    (number_out d
      (cond ((= k 0) (sb_get 136)) ((= k 1) (sb_get 144)) ((= k 2) (sb_get 152))
            ((= k 3) (sb_get 160)) ((= k 4) (- (sb_get 8) (sb_get 0)))
            ((= k 5) (- (sb_get 32) (sb_get 24))) ((= k 6) (sb_get 96))
            ((= k 7) (sb_get 120)) ((= k 8) (global 184))
            ((= k 9) (sb_get 424)) ((= k 10) (sb_get 432)) (else (die (addr "unknown CL GC statistic")))))))
; Expose the tag or immediate encoding only, never a heap address.
(defun p_sb_kind ((d i64) (v i64)) i64
  (let* ((w (sb_pack v)))
    (number_out d (cond ((= (logand w 1) 0) 0) ((= (logand w 255) vm:character-widetag) vm:character-widetag)
                        ((= w 7) -1) ((sb_vectorp w) (sb_kind w)) (else (logand w 15))))))
(defun p_tag ((d i64) (a i64)) i64
  (let* ((o (obj a)))
    (if (sb_managed o)
      (if (= (sb_kind o) vm:bignum-widetag)
        (if (= (ld a) 0) (sb_big_text d (sb_base o)) (transfer d (+ (ld a) 56)))
        (literal d (sb_title o)))
      (transfer d (+ o 56)))))
(defun p_size ((d i64) (a i64)) i64
  (let* ((o (obj a)))
    (number_out d (if (sb_managed o) (sb_count o) (field o 32)))))
(defun p_at ((d i64) (a i64) (i i64)) i64
  (if (sb_managed (obj a)) (sb_fetch d (obj a) (ld i))
    (transfer d (child a (ld i)))))
(defun p_set ((d i64) (a i64) (i i64) (b i64)) i64
  (let* ((o (obj a)))
    (cond ((not (sb_managed o)) (sb_host_barrier o b) (transfer (child a (ld i)) b) 0)
          ; The package metadata is deliberately mutable; symbol names and
          ; identity keys remain immutable. Match sb_fetch's host info slot.
          ((= (sb_kind o) vm:symbol-widetag)
           (let* ((info (sb_symbol_info o)))
             (unless (and (= (ld i) 2) (< 2 (field info 32))) (die (addr "invalid symbol metadata store")))
             (sb_host_barrier info b)
             (transfer (item (field info 80) 2) b) 0))
          ((= (sb_kind o) vm:simple-bit-vector-widetag) (sb_bit_store (sb_base o) (ld i) (sb_pack b)))
          ((= (sb_kind o) vm:simple-character-string-widetag)
           (when (or (/= (ld i) 0) (sb_managed (obj b)) (= (obj b) 0)) (die (addr "invalid string store")))
           (let* ((label (+ (obj b) 56)))
             (unless (= (sb_utf_len label) (sb_payload_length (sb_base o))) (die (addr "string size changed")))
             (sb_write_text (sb_base o) label)))
          (else (sb_store o (ld i) (sb_pack b)))))
  (number_out d 0))
(defun p_retag ((d i64) (a i64) (b i64)) i64
  (if (sb_managed (obj a))
    (progn
      (unless (equal_text (text b) (sb_title (obj a)))
        (die (addr "cannot retag a CL object"))) (number_out d 0))
    (host_retag d a b)))
(defun p_push ((d i64) (a i64) (v i64)) i64
  (cond ((not (sb_managed (obj a))) (host_push d a v))
        ((= (sb_kind (obj a)) vm:symbol-widetag) (append_value (sb_symbol_info (obj a)) v) (number_out d 0))
        (else (die (addr "cannot grow a fixed CL object")))))
(defun label_at ((a i64) (i i64)) i64
  (let* ((o (obj (child a i))))
    (if (sb_managed o)
      (let* ((p (+ (state) (if (sb_vectorp o) 224 192))))
        (literal p (sb_title o)) p)
      (+ o 56))))
(defun p_join ((d i64) (a i64) (sep i64)) i64
  (if (not (sb_managed (obj a))) (host_join d a sep)
    (let* ((tmp (enter 2)) (v (item tmp 1)))
      (p_node tmp sep)
      (fold (i 0 (sb_count (obj a))) (k 0)
        (sb_fetch v (obj a) i) (append_value (obj tmp) v) 0)
      (host_join d tmp sep) (leave tmp))))

; SBCL src/compiler/generic/objdef.lisp, 64-bit VALUE-CELL and SYMBOL.
; The info slot roots package and reader metadata in the host heap.
; Name is a moving string. Global and function bindings still live in
; the per-image tables, so value/fdefn start unbound and empty.
(defun p_sb_cell ((d i64) (v i64)) i64
  (let* ((p (sb_allocate 16)))
    (st p (+ 256 vm:value-cell-widetag)) (st (+ p 8) (sb_pack v)) (ref_out d (+ p vm:other-pointer-lowtag))))
(defun p_sb_symbol ((d i64) (name i64) (info i64)) i64
  (let* ((p (sb_allocate 48)))
    (unless (and (sb_managed (obj name)) (= (sb_kind (obj name)) vm:simple-character-string-widetag)
                 (/= (obj info) 0) (not (sb_managed (obj info))))
      (die (addr "invalid CL symbol fields")))
    (st p vm:symbol-widetag) (st (+ p 8) 0) (st (+ p 16) vm:unbound-marker-widetag) (st (+ p 24) 0)
    (st (+ p 32) (+ (obj info) 3)) (st (+ p 40) (obj name))
    (ref_out d (+ p vm:other-pointer-lowtag))))
(defun sb_symbol_info ((o i64)) i64
  (sb_base (field (sb_base o) 32)))
(defun p_sb_symbol_name ((d i64) (sym i64)) i64
  (unless (and (sb_managed (obj sym)) (= (sb_kind (obj sym)) vm:symbol-widetag))
    (die (addr "expected CL symbol")))
  (ref_out d (field (sb_base (obj sym)) 40)))

; Darwin clock IDs from _time.h. Select a clock at the private ABI
; boundary, then convert to the Lisp time unit in the image.
(defun p_sb_clock ((d i64) (kind i64)) i64
  (number_out d (sys_clock_gettime_nsec_np
    (cond ((= (ld kind) 0) 0) ((= (ld kind) 1) 4) (else 12)))))
; Environment links are host nodes with a rooted cell and a parent.
; Walk without allocating intermediate boxes or building macro names.
(defun sb_frame_match ((frame i64) (name i64) (macros i64)) bool
  (when (or (= frame 0) (sb_managed frame)) (die (addr "invalid environment frame")))
  (or (= (field frame 32) 0)
      (let* ((label (text (+ frame 56))))
        (or (equal_text label name)
            (and (/= macros 0) (prefix label (addr "symbol-macro:"))
                 (equal_text (+ label 13) name))))))
(defun p_sb_frame ((d i64) (env i64) (key i64) (macros i64)) i64
  (transfer d env)
  (while (not (sb_frame_match (obj d) (text key) (ld macros)))
    (transfer d (child d 1))) 0)
; Identity, including for moving conses, is valid until the next GC.
; Neither the scan nor the result conversion allocates.
(defun p_sb_site ((d i64) (cache i64) (form i64)) i64
  (let* ((n (field (obj cache) 32)))
    (number_out d 0)
    (while (and (< (ld d) n) (/= (obj (child (child cache (ld d)) 0)) (obj form)))
      (st d (+ 1 (ld d)))) 0))
