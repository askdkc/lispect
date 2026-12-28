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
  (let* ((p (sb_alloc_list 16)))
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
            ((= k 3) (sb_get 160)) ((= k 4) (sb_nursery_bytes))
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
; Environment frames have exactly two slots for their entire lifetime.
; Root the tagged value cell across allocation of the host frame. Use
; APPEND_VALUE for both slots to retain the old-to-young write barrier.
(defun p_sb_env ((d i64) (env i64) (key i64) (v i64)) i64
  (let* ((cell (enter 1)))
    (p_sb_cell cell v)
    (let* ((o (fixed_object 2)))
      (transfer (+ o 56) key)
      (append_value o cell) (append_value o env)
      (ref_out d o) (leave cell))))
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
; SBCL DEF-MATH-RTN. The ABI transfers IEEE payloads as unboxed words.
(defun p_sb_libm ((d i64) (op i64) (x i64) (y i64)) i64
  (number_out d (sb_math (ld op) (ld x) (ld y))))
; SBCL src/runtime/time.c GET_TIMEZONE, Darwin ARM64. In the SDK
; struct tm has nine ints and an aligned long at byte 40. The result
; packs seconds west and the DST bit so one localtime_r call supplies
; both values, including historical offsets that are not whole minutes.
(defun p_sb_timezone ((d i64) (seconds i64)) i64
  (let* ((tm (storage 56)) (status (sys_localtime_r seconds tm)))
    (if (= status 0)
      (number_out d 2147483647)
      (number_out d (+ (* -2 (field tm 40)) (if (= (ld32 (+ tm 32)) 1) 1 0))))
    (sys_free tm)))
; SBCL src/runtime/wrap.c sb_nanosleep. Darwin timespec has two
; signed 64-bit fields. On EINTR only sleep the unconsumed interval.
(defun p_sb_nanosleep ((d i64) (seconds i64) (nanoseconds i64)) i64
  (let* ((request (storage 40)) (remaining (+ request 16)) (status (+ request 32)))
    (st request (ld seconds)) (st (+ request 8) (ld nanoseconds))
    (st status (sys_nanosleep request remaining))
    (while (and (/= (ld status) 0) (= (ld32 (sys___error)) 4))
      (st request (ld remaining)) (st (+ request 8) (ld (+ remaining 8)))
      (st status (sys_nanosleep request remaining)))
    (number_out d (ld status))
    (sys_free request)))
; The CL tables compare whole, space-delimited names, including
; compound array types containing spaces. Use the string lengths as
; bounds. No substring or temporary cons is allocated during dispatch.
(defun p_sb_has ((d i64) (choices i64) (key i64)) i64
  (let* ((len (length_of choices)) (n (length_of key))
         (src (text choices)) (name (text key)))
    (boolean_out d
      (and (> n 0) (>= len (+ n 2))
           (fold (i 1 (- len n)) (hit false)
             (or hit (and (= (ld8 (+ src i)) (ld8 name))
                          (= (ld8 (+ src (- i 1))) 32)
                          (= (ld8 (+ src (+ i n))) 32)
                          (= (sys_strncmp (+ src i) name n) 0))))))))
; Byte recurrence shared by CI-BUCKET and read-only table lookup.
(defun p_sb_name_hash ((d i64) (key i64)) i64
  (let* ((src (text key)) (len (length_of key)))
    (number_out d
      (fold (i 0 len) (h 5381) (+ (* h 33) (ld8 (+ src i)))))))

; The ARM64 image already has 256 shared values for source characters
; or octets. Keep binary input out of the NUL-terminated text interface.
(defun p_sb_directory ((d i64) (path i64) (table i64) (out i64)) i64
  ; Darwin arm64 dirent64.d_name starts at byte 21. Copy the name
  ; before the next readdir. NUL separates entries even with newlines.
  (when (or (sb_managed (obj table)) (sb_managed (obj out))
            (/= (field (obj table) 32) 256) (/= (field (obj out) 32) 0))
    (die (addr "invalid directory byte table")))
  (let* ((dir (sys_opendir (text path))))
    (if (= dir 0) (boolean_out d false)
      (let* ((cursor (storage 8)))
        (st cursor (sys_readdir dir))
        (while (/= (ld cursor) 0)
          (let* ((name (+ (ld cursor) 21)))
            (fold (i 0 (+ 1 (sys_strlen name))) (unused 0)
              (append_value (obj out) (child table (ld8 (+ name i)))) 0))
          (st cursor (sys_readdir dir)))
        (sys_free cursor)
        (boolean_out d (= (sys_closedir dir) 0))))))
(defun p_sb_read_table ((d i64) (path i64) (table i64) (out i64)) i64
  (when (or (sb_managed (obj table)) (sb_managed (obj out))
            (/= (field (obj table) 32) 256) (/= (field (obj out) 32) 0))
    (die (addr "invalid input byte table")))
  (let* ((file (sys_fopen (text path) (addr "rb"))))
    (if (= file 0) (boolean_out d false)
      (let* ((buf (storage 65536)) (count (storage 8)))
        (st count 65536)
        (while (= (ld count) 65536)
          (st count (sys_fread buf 1 65536 file))
          (fold (i 0 (ld count)) (unused 0)
            (append_value (obj out) (child table (ld8 (+ buf i)))) 0))
        (sys_free count) (sys_free buf)
        (let* ((failed (sys_ferror file)) (closed (sys_fclose file)))
          (boolean_out d (and (= failed 0) (= closed 0))))))))

; Checked, canonical lower-case encoding shared by the FASL checksum
; and trusted build-root output. Keep the host path checks unchanged.
(defun sb_hex_range ((data i64) (begin i64) (n i64) (buf i64)) bool
  (let* ((digits (addr "0123456789abcdef")))
    (fold (i begin n) (ok true)
      (if (and ok (parse_int (text (label_at data i))) (>= (global 136) 0) (< (global 136) 256))
        (let* ((byte (global 136)) (p (+ buf (* 2 (- i begin)))))
          (st8 p (ld8 (+ digits (shr byte 4))))
          (st8 (+ p 1) (ld8 (+ digits (logand byte 15)))) true)
        false))))
(defun p_sb_octet_hex ((d i64) (data i64)) i64
  (when (sb_managed (obj data)) (die (addr "invalid output buffer")))
  (let* ((n (field (obj data) 32)) (buf (storage (+ 1 (* n 2)))))
    (if (sb_hex_range data 0 n buf) (string_out d buf (* n 2)) (literal d (addr "")))
    (sys_free buf)))

; LPCF2 hashes the lowercase hexadecimal payload. Produce the same
; bytes without building a second graph of one string per input octet.
(defun p_sb_fasl_digest ((d i64) (data i64) (start i64)) i64
  (let* ((n (field (obj data) 32)) (begin (ld start)))
    (when (or (sb_managed (obj data)) (< begin 0) (> begin n) (> (- n begin) 16777216))
      (die (addr "invalid FASL byte range")))
    (let* ((length (* 2 (- n begin))) (buf (storage (+ length 1)))
           (digits (addr "0123456789abcdef"))
           (valid (sb_hex_range data begin n buf)))
      (let* ((digest (storage 32)) (hex (storage 64)))
        (if (and valid (/= (sys_digest buf length digest) 0))
          (progn
            (fold (i 0 32) (unused 0)
              (let* ((byte (ld8 (+ digest i))) (p (+ hex (* 2 i))))
                (st8 p (ld8 (+ digits (shr byte 4))))
                (st8 (+ p 1) (ld8 (+ digits (logand byte 15))))) 0)
            (string_out d hex 64))
          (literal d (addr "")))
        (sys_free hex) (sys_free digest) (sys_free buf)))))

 ; src/code/bsd-os.lisp and src/code/unix.lisp. Apple LP64 places
; pw_dir at offset 48 of passwd, and st_uid at offset 16 of stat.
(defun sb_account_string ((d i64) (uid i64) (field_offset i64)) i64
  (let* ((buf (storage 16384)) (pw (storage 80)))
    (if (and (= (sys_getpwuid_r uid pw buf 16384 (+ pw 72)) 0)
             (/= (field pw 72) 0) (/= (field pw field_offset) 0))
      (string_out d (field pw field_offset) (sys_strlen (field pw field_offset)))
      (literal d (addr "")))
    (sys_free buf)
    (sys_free pw)))
(defun p_sb_host_string ((d i64) (op i64) (key i64)) i64
  (let* ((kind (ld op)) (buf (storage 4104)))
    (cond ((= kind 0)
           (st (+ buf 4096) 4095)
           (if (= (sys_sysctlbyname (text key) buf (+ buf 4096) 0 0) 0)
             (string_out d buf (sys_strlen buf)) (literal d (addr ""))))
          ((= kind 1)
           (if (= (sys_gethostname buf 4095) 0) (string_out d buf (sys_strlen buf)) (literal d (addr ""))))
          ((= kind 2)
           (let* ((home (sys_getenv (addr "HOME"))))
             (if (and (/= home 0) (/= (ld8 home) 0)) (string_out d home (sys_strlen home))
               (sb_account_string d (sys_getuid) 48))))
          ((= kind 3)
           (if (= (sys_stat (text key) buf) 0)
             (sb_account_string d (ld32 (+ buf 16)) 0)
             (literal d (addr ""))))
          (else (die (addr "unknown host string selector"))))
    (sys_free buf)))
; Darwin ARM64 struct stat has st_mtimespec.tv_sec at byte 48.
; stat follows symbolic links. Empty text distinguishes failure from epoch 0.
(defun p_sb_file_date ((d i64) (path i64)) i64
  (let* ((info (storage 256)))
    (if (= (sys_stat (text path) info) 0)
      (decimal_out d (field info 48))
      (literal d (addr "")))
    (sys_free info)))

; Package names use the compiler's ASCII fold, preserving non-ASCII bytes.
(defun p_sb_upper ((d i64) (s i64)) i64
  (let* ((n (length_of s)) (o (allocate (+ n 1))) (p (text s)))
    (fold (i 0 n) (k 0)
      (let* ((b (ld8 (+ p i))))
        (st8 (+ (+ o 96) i) (if (and (>= b 97) (<= b 122)) (- b 32) b)) 0))
    (ref_out d o)))

; CI-TABLE buckets contain host nodes, one per key. Return the same
; binding cell so a subsequent CI-PUT updates all existing references.
(defun p_sb_binding ((d i64) (bucket i64) (key i64)) i64
  (sb_lookup_bucket d (obj bucket) (text key) false))
; Search from the end for the last binding, just like LOOKUP. No borrowed
; pointer survives the allocation on a miss.
(defun sb_lookup_bucket ((d i64) (xs i64) (name i64) (value_only bool)) i64
  (let* ((items (field xs 80)))
    (number_out d (field xs 32))
    (while (and (> (ld d) 0)
                (not (equal_text (text (+ (obj (item items (- (ld d) 1))) 56)) name)))
      (st d (- (ld d) 1)))
    (if (> (ld d) 0)
      (let* ((cell (item items (- (ld d) 1))))
        (transfer d (if value_only (child cell 0) cell)))
      (let* ((empty (allocate 0)))
        (literal (+ empty 56) (addr "")) (ref_out d empty)))))
(defun p_sb_lookup ((d i64) (table i64) (key i64) (val i64)) i64
  (let* ((mask (- (field (obj table) 32) 1)) (name (text key)) (want (/= (ld val) 0)))
    (p_sb_name_hash d key)
    (let* ((bucket (child table (logand mask (sb_hmix (ld d))))))
      (sb_lookup_bucket d (obj bucket) name want))))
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
; Compare f: or m: in place, without allocating prefixed keys or
; traversal boxes. A macro query also stops at a shadowing f: frame.
(defun sb_operator_match ((frame i64) (name i64) (macro i64)) bool
  (when (or (= frame 0) (sb_managed frame)) (die (addr "invalid operator frame")))
  (if (= (field frame 32) 0) true
    (let* ((p (text (+ frame 56))) (kind (ld8 p)))
      (and (or (= kind 102) (and (/= macro 0) (= kind 109)))
           (= (ld8 (+ p 1)) 58) (equal_text (+ p 2) name)))))
(defun p_sb_operator_frame ((d i64) (env i64) (key i64) (macro i64)) i64
  (transfer d env)
  (let* ((name (text key)))
    (while (not (sb_operator_match (obj d) name (ld macro)))
      (transfer d (child d 1)))) 0)
; Identity, including for moving conses, is valid until the next GC.
; Neither the scan nor the result conversion allocates.
(defun p_sb_site ((d i64) (cache i64) (form i64)) i64
  (let* ((n (field (obj cache) 32)))
    (number_out d 0)
    (while (and (< (ld d) n) (/= (obj (child (child cache (ld d)) 0)) (obj form)))
      (st d (+ 1 (ld d)))) 0))
