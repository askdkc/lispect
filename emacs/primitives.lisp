; All inputs are Emacs Lisp items, never arbitrary integers. The generated
; predicates for individual pseudovectors come from the pinned pvec_type.
(defun lp_dp_nilp ((x item)) i64 (if (= x 0) 1 0))
(defun lp_dp_bare_symbol_p ((x item)) i64 (if (= (dp_tag x) 0) 1 0))
(defun lp_dp_consp ((x item)) i64 (if (= (dp_tag x) 3) 1 0))
(defun lp_dp_stringp ((x item)) i64 (if (= (dp_tag x) 4) 1 0))
(defun lp_dp_floatp ((x item)) i64 (if (= (dp_tag x) 7) 1 0))
(defun lp_dp_fixnump ((x item)) i64 (if (= (logand (dp_tag x) 3) 2) 1 0))
(defun lp_dp_vectorp ((x item)) i64 (if (= (lp_dp_kind x) -2) 1 0))
(defun lp_dp_integerp ((x item)) i64
  (if (/= (lp_dp_fixnump x) 0) 1 (lp_dp_bignump x)))
(defun lp_dp_numberp ((x item)) i64
  (if (/= (lp_dp_floatp x) 0) 1 (lp_dp_integerp x)))
(defun lp_dp_characterp ((x item)) i64
  (if (and (/= (lp_dp_fixnump x) 0) (>= (dp_fix x) 0) (<= (dp_fix x) 4194303)) 1 0))
(defun lp_dp_arrayp ((x item)) i64
  (if (or (/= (lp_dp_vectorp x) 0) (/= (lp_dp_stringp x) 0)
          (/= (lp_dp_char_table_p x) 0) (/= (lp_dp_bool_vector_p x) 0)) 1 0))
(defun lp_dp_string_multibyte ((x item)) i64
  (if (>= (dp_bytes x) 0) 1 0))
(defun lp_dp_symbolp ((x item)) i64
  (if (/= (lp_dp_bare_symbol_p x) 0) 1
    (if (/= (lp_dp_symbol_with_pos_p x) 0) (dp_positions) 0)))
(defun lp_dp_unwrap ((x item)) item
  (if (/= (lp_dp_symbol_with_pos_p x) 0) (dp_symbol x) x))
(defun lp_dp_eq ((x item) (y item)) i64
  (if (or (= x y) (and (/= (dp_positions) 0)
                       (= (lp_dp_unwrap x) (lp_dp_unwrap y)))) 1 0))
(defun lp_dp_aref ((x item) (slot i64)) item
  (if (= slot 1) (dp_code x) (dp_invalid)))
(defun lp_dp_car_safe ((x item)) item
  (if (/= (lp_dp_consp x) 0) (dp_first x) (dp_nil)))
(defun lp_dp_cdr_safe ((x item)) item
  (if (/= (lp_dp_consp x) 0) (dp_rest x) (dp_nil)))
(defun lp_dp_car ((x item)) item
  (if (/= (lp_dp_consp x) 0) (dp_first x)
    (if (= x 0) (dp_nil) (dp_bad_list x))))
(defun lp_dp_cdr ((x item)) item
  (if (/= (lp_dp_consp x) 0) (dp_rest x)
    (if (= x 0) (dp_nil) (dp_bad_list x))))
(defun lp_dp_xsetcar ((cell item) (v item)) item
  (if (/= (lp_dp_consp cell) 0) (dp_set_first cell v) (dp_bad_cons cell)))
(defun lp_dp_xsetcdr ((cell item) (v item)) item
  (if (/= (lp_dp_consp cell) 0) (dp_set_rest cell v) (dp_bad_cons cell)))
; Distinguish ordinary vectors from pseudovectors, ignoring the GC mark.
(defun lp_dp_kind ((x item)) i64
  (if (/= (dp_tag x) 5) -1
    (let* ((h (dp_header x)))
      (if (= (logand h 4611686018427387904) 0) -2 (logand (shr h 24) 63)))))

; FOR_EACH_TAIL and FOR_EACH_TAIL_SAFE share Brent's cycle detector.
; Mode 0 counts safely, 1 checks properness, 2 searches for a member,
; 3 searches association keys and 4 searches association values,
; and 5 counts a proper list with errors on cycles or dotted tails.
(defun lp_dp_list_hit ((mode i64) (cell item) (key item)) i64
  (if (or (< mode 2) (= mode 5)) 0
    (let* ((v (dp_first cell)))
      (if (= mode 2) (lp_dp_eq v key)
        (if (/= (lp_dp_consp v) 0)
            (lp_dp_eq (if (= mode 3) (dp_first v) (dp_rest v)) key)
          0)))))

; The checkpoint moves at lengths 2, 6, 14, ... . Beyond 65534 the
; iterator also polls once per 65536 steps between checkpoints.
(defun lp_dp_walk ((mode i64) (key item) (original item) (tail item)
                   (slow item) (limit i64) (n i64)) item
  (if (= (lp_dp_consp tail) 0)
      (if (= mode 0) (dp_length n)
        (if (= mode 1) (if (= tail 0) (dp_length n) (dp_nil))
          (if (= mode 5) (if (= tail 0) (dp_length n) (dp_bad_list tail))
            (if (= tail 0) (dp_nil) (dp_bad_list original)))))
    (if (/= (lp_dp_list_hit mode tail key) 0)
        (if (= mode 2) tail (dp_first tail))
      (let* ((len (+ n 1))
             (before (if (and (= mode 1) (= (logand len 65535) 0)) (dp_poll) 0))
             (next (dp_rest tail))
             (after (if (and (> mode 1) (or (= len limit) (= (logand len 65535) 65534)))
                        (dp_poll) 0)))
        (if (= len limit)
            (lp_dp_walk mode key original next next (+ (+ limit limit) 2) len)
          (if (= next slow)
              (if (= mode 0) (dp_length len)
                (if (= mode 1) (dp_nil) (dp_cycle next)))
            (lp_dp_walk mode key original next slow limit len)))))))

(defun lp_dp_symbol_name ((x item)) item
  (if (= (lp_dp_symbolp x) 0) (dp_bad_index 3 x)
    (dp_name (lp_dp_unwrap x))))

(defun lp_dp_print_name ((x item)) item
  (if (= (lp_dp_symbolp x) 0) x (dp_name (lp_dp_unwrap x))))

; Emacs counts characters in length and storage bytes in string-bytes.
; A negative byte field denotes a unibyte string.
(defun lp_dp_byte_count ((s item)) i64
  (let* ((bytes (dp_bytes s))) (if (< bytes 0) (dp_chars s) bytes)))

(defun lp_dp_string_bytes ((s item)) item
  (if (= (lp_dp_stringp s) 0) (dp_bad_length 2 s)
    (dp_length (lp_dp_byte_count s))))

; The multibyte flag and text properties are not part of string-equal.
; Compare the entire payload including embedded NULs, never a terminator.
(defun lp_dp_string_equal ((a item) (b item)) item
  (let* ((x (lp_dp_print_name a)) (y (lp_dp_print_name b)))
    (if (= (lp_dp_stringp x) 0) (dp_bad_length 2 x)
      (if (= (lp_dp_stringp y) 0) (dp_bad_length 2 y)
        (let* ((chars (dp_chars x)) (bytes (lp_dp_byte_count x)))
          (if (or (/= chars (dp_chars y)) (/= bytes (lp_dp_byte_count y))) (dp_nil)
            (if (or (= x y) (= bytes 0) (/= (dp_equal_data x y chars bytes) 0))
                (dp_true) (dp_nil))))))))

(defun lp_dp_size ((seq item)) i64
  (if (/= (lp_dp_stringp seq) 0) (dp_chars seq)
    (if (/= (lp_dp_consp seq) 0) (dp_fix (lp_dp_walk 5 (dp_nil) seq seq seq 2 0))
      (if (= seq 0) 0
        (if (/= (lp_dp_vectorp seq) 0) (dp_header seq)
          (if (/= (lp_dp_char_table_p seq) 0) 4194304
            (if (/= (lp_dp_bool_vector_p seq) 0) (dp_bool_size seq)
              (if (or (/= (lp_dp_closurep seq) 0) (/= (lp_dp_recordp seq) 0))
                  (logand (dp_header seq) 4095)
                (dp_bad_length 0 seq)))))))))

; Stop before reading the cdr that would exceed the caller's limit.
; Unlike length, these comparisons accept dotted tails.
(defun lp_dp_short_count ((tail item) (left i64)) i64
  (if (= (lp_dp_consp tail) 0) left
    (if (<= left 1) -1 (lp_dp_short_count (dp_rest tail) (- left 1)))))

(defun lp_dp_long_count ((tail item) (slow item) (limit i64) (n i64) (left i64)) i64
  (if (= (lp_dp_consp tail) 0) left
    (if (<= left 1) -1
      (let* ((next (dp_rest tail)) (len (+ n 1))
             (poll (if (or (= len limit) (= (logand len 65535) 65534)) (dp_poll) 0)))
        (if (= len limit)
            (lp_dp_long_count next next (+ (+ limit limit) 2) len (- left 1))
          (if (= next slow) (dp_cycle next)
            (lp_dp_long_count next slow limit len (- left 1))))))))

; The C length_internal argument is a signed 32-bit int on Darwin.
(defun lp_dp_count ((seq item) (bound i64)) i64
  (let* ((lo (logand bound 4294967295))
         (len (if (>= lo 2147483648) (- lo 4294967296) lo)))
    (if (< len 65535) (lp_dp_short_count seq len)
      (lp_dp_long_count seq seq 2 0 len))))

; op = 0 for length<, 1 for length>, 2 for length=.
(defun lp_dp_compare_length ((seq item) (length item) (op i64)) item
  (if (= (lp_dp_fixnump length) 0) (dp_bad_length 1 length)
    (let* ((n (dp_fix length)))
      (if (and (= op 2) (< n 0)) (dp_nil)
        (if (/= (lp_dp_consp seq) 0)
            (let* ((left (lp_dp_count seq (if (= op 0) n (+ n 1)))))
              (if (if (= op 0) (/= left -1) (if (= op 1) (= left -1) (= left 1)))
                  (dp_true) (dp_nil)))
          (let* ((size (lp_dp_size seq)))
            (if (if (= op 0) (< size n) (if (= op 1) (> size n) (= size n)))
                (dp_true) (dp_nil))))))))

; Copy the first cell separately, as Fcopy_sequence starts its cycle
; detector at the second cell. The input is never modified.
(defun lp_dp_spine_loop ((tail item) (output item) (prev item)
                         (slow item) (limit i64) (n i64)) item
  (if (= (lp_dp_consp tail) 0)
      (if (= tail 0) output (dp_bad_list tail))
    (let* ((cell (dp_new_cons (dp_first tail)))
           (linked (dp_set_rest prev cell))
           (next (dp_rest tail)) (len (+ n 1))
           (poll (if (or (= len limit) (= (logand len 65535) 65534)) (dp_poll) 0)))
      (if (= len limit)
          (lp_dp_spine_loop next output cell next (+ (+ limit limit) 2) len)
        (if (= next slow) (dp_cycle next)
          (lp_dp_spine_loop next output cell slow limit len))))))

(defun lp_dp_copy_spine ((xs item)) item
  (if (= xs 0) (dp_nil)
    (if (= (lp_dp_consp xs) 0) (dp_bad_list xs)
      (let* ((output (dp_new_cons (dp_first xs))) (tail (dp_rest xs)))
        (lp_dp_spine_loop tail output output tail 2 0)))))

(defun lp_dp_copy_sequence ((seq item)) item
  (if (or (= seq 0) (/= (lp_dp_consp seq) 0)) (lp_dp_copy_spine seq)
    (if (/= (lp_dp_stringp seq) 0)
        (let* ((chars (dp_chars seq)) (bytes (dp_bytes seq)))
          (if (< bytes 0) (dp_clone_text seq chars chars 0)
            (dp_clone_text seq chars bytes 1)))
      (if (/= (lp_dp_vectorp seq) 0) (dp_clone_slots seq (dp_header seq))
        (if (/= (lp_dp_recordp seq) 0) (dp_clone_slots seq (logand (dp_header seq) 4095))
          (if (/= (lp_dp_char_table_p seq) 0) (lp_dp_ct_clone seq)
            (if (/= (lp_dp_bool_vector_p seq) 0)
                (let* ((bits (dp_bool_size seq)))
                  (if (or (< bits 0) (> bits 9223372036854775744)) (dp_invalid)
                    (dp_clone_bits seq bits (shr (+ bits 7) 3))))
              (dp_bad_length 0 seq))))))))

; Normalize optional endpoints before checking the half-open interval.
; Report the original Lisp arguments, including nil and negative indices.
(defun lp_dp_endpoint ((x item) (size i64) (fallback i64)) i64
  (if (= x 0) fallback
    (if (= (lp_dp_fixnump x) 0) (dp_bad_index 0 x)
      (let* ((i (dp_fix x))) (if (< i 0) (+ i size) i)))))

(defun lp_dp_validate_subarray ((seq item) (from item) (to item) (size i64) (lo i64)) i64
  (let* ((hi (lp_dp_endpoint to size size)))
    (if (or (< lo 0) (> lo hi) (> hi size)) (dp_subrange seq from to) hi)))

(defun lp_dp_slice ((seq item) (from item) (to item) (props i64)) item
  (let* ((text (lp_dp_stringp seq))
         (size (if (/= text 0) (dp_chars seq)
                 (if (= props 0) (dp_bad_length 2 seq)
                   (if (/= (lp_dp_vectorp seq) 0) (dp_header seq) (dp_bad_index 1 seq)))))
         (lo (lp_dp_endpoint from size 0))
         (hi (lp_dp_validate_subarray seq from to size lo)))
    (if (/= text 0) (dp_slice_text seq lo hi props -1 -1)
      (dp_slice_vector seq lo hi))))

; The search engine supplies absolute character and byte positions.
; Check both byte offsets against the decoded boundaries before allocation.
; Vectors have only element positions and ignore the byte arguments.
(defun lp_dp_slice_both ((seq item) (lo i64) (start i64) (hi i64) (end i64)) item
  (let* ((text (lp_dp_stringp seq))
         (size (if (/= text 0) (dp_chars seq)
                 (if (/= (lp_dp_vectorp seq) 0) (dp_header seq) (dp_bad_index 1 seq)))))
    (if (or (< lo 0) (> lo hi) (> hi size))
        (dp_subrange seq (dp_signed_index lo) (dp_signed_index hi))
      (if (= text 0) (dp_slice_vector seq lo hi)
        (if (or (< start 0) (> start end)) (dp_invalid)
          (dp_slice_text seq lo hi 1 start end))))))

; Allocate a separate pair per occurrence. Do not recursively copy
; keys, values or non-cons elements, even if a value refers to the list.
(defun lp_dp_copy_entries ((tail item) (output item)) item
  (if (= tail 0) output
    (let* ((entry (dp_first tail))
           (stored (if (/= (lp_dp_consp entry) 0)
                     (dp_set_first tail (dp_new_pair (dp_first entry) (dp_rest entry)))
                     entry)))
      (lp_dp_copy_entries (dp_rest tail) output))))

(defun lp_dp_copy_alist ((xs item)) item
  (let* ((output (lp_dp_copy_spine xs)))
    (lp_dp_copy_entries output output)))

; Skip matching heads without changing them. Only a retained predecessor
; may be spliced. A dotted tail signals with the current result head.
(defun lp_dp_delq_loop ((key item) (tail item) (prev item) (output item)
                        (slow item) (limit i64) (n i64)) item
  (if (= (lp_dp_consp tail) 0)
      (if (= tail 0) output (dp_bad_list output))
    (let* ((hit (lp_dp_eq key (dp_first tail))) (next (dp_rest tail))
           (head (if (and (/= hit 0) (= prev 0)) next output))
           (linked (if (and (/= hit 0) (/= prev 0)) (dp_set_rest prev next) (dp_nil)))
           (kept (if (= hit 0) tail prev)) (len (+ n 1))
           (poll (if (or (= len limit) (= (logand len 65535) 65534)) (dp_poll) 0)))
      (if (= len limit)
          (lp_dp_delq_loop key next kept head next (+ (+ limit limit) 2) len)
        (if (= next slow) (dp_cycle next)
          (lp_dp_delq_loop key next kept head slow limit len))))))

; Keep the result and last new cell as tagged items across allocation.
; Copy only the spine. The original list and its elements remain shared.
(defun lp_dp_copy_prefix ((tail item) (left i64) (output item) (prev item)) item
  (if (or (= left 0) (= tail 0)) output
    (if (= (lp_dp_consp tail) 0) (dp_bad_list tail)
      (let* ((cell (dp_new_cons (dp_first tail)))
             (linked (dp_set_rest prev cell)))
        (lp_dp_copy_prefix (dp_rest tail) (- left 1) output cell)))))

; ntake uses the bounded traversal without nthcdr's quit callbacks.
; The count is already clamped to MOST_POSITIVE_FIXNUM, even for bignums.
; Resolve the final cell before writing anything into the original spine.
(defun lp_dp_cut_prefix ((original item) (left i64)) item
  (let* ((tail (if (<= left 127) (lp_dp_nth_short original original left)
                 (lp_dp_nth_loop original original (dp_length left) left original 2 0 0))))
    (if (= tail 0) original
      (if (= (lp_dp_consp tail) 0) (dp_bad_list original)
        (let* ((cut (dp_set_rest tail (dp_nil)))) original)))))

(defun lp_dp_prefix ((n item) (list item) (copying i64)) item
  (let* ((count (if (/= (lp_dp_fixnump n) 0) (dp_fix n)
                  (if (/= (lp_dp_bignump n) 0)
                      (if (< (dp_big_index n 0) 0) -1 2305843009213693951)
                    (dp_bad_index 0 n)))))
    (if (or (<= count 0) (= list 0)) (dp_nil)
      (if (= (lp_dp_consp list) 0) (dp_bad_list list)
        (if (= copying 0) (lp_dp_cut_prefix list (- count 1))
          (let* ((first (dp_new_cons (dp_first list))))
            (lp_dp_copy_prefix (dp_rest list) (- count 1) first first)))))))

; Bounded list access. Preserve the original list for dotted-tail errors.
(defun lp_dp_nth_end ((tail item) (original item)) item
  (if (= tail 0) (dp_nil) (dp_bad_list original)))

(defun lp_dp_nth_short ((tail item) (original item) (left i64)) item
  (if (<= left 0) tail
    (if (= (lp_dp_consp tail) 0) (lp_dp_nth_end tail original)
      (lp_dp_nth_short (dp_rest tail) original (- left 1)))))

; Once a cycle has been measured at most one more lap is needed.
(defun lp_dp_lap ((tail item) (left i64) (polling i64)) item
  (if (= left 0) tail
    (let* ((next (dp_rest tail))
           (poll (if (and (/= polling 0) (= (logand left 65535) 0)) (dp_poll) 0)))
      (lp_dp_lap next (- left 1) polling))))

(defun lp_dp_nth_loop ((tail item) (original item) (index item) (left i64)
                       (slow item) (limit i64) (steps i64) (polling i64)) item
  (if (= (lp_dp_consp tail) 0) (lp_dp_nth_end tail original)
    (let* ((next (dp_rest tail)) (rest (- left 1)) (count (+ steps 1)))
      (if (= rest 0) next
        (let* ((poll (if (and (/= polling 0) (= (logand rest 65535) 0)) (dp_poll) 0)))
          (if (= count limit)
              (lp_dp_nth_loop next original index rest next (+ (+ limit limit) 2) count polling)
            (if (/= next slow)
                (lp_dp_nth_loop next original index rest slow limit count polling)
              ; The checkpoint was set at (limit - 2) / 2. For a bignum
              ; reduce the original index and steps independently.
              (let* ((period (- count (shr (- limit 2) 1)))
                     (offset (if (/= (lp_dp_fixnump index) 0) rest
                               (- (+ (dp_big_index index period) period)
                                  (dp_remainder count period)))))
                (lp_dp_lap next (dp_remainder offset period) polling)))))))))

(defun lp_dp_nthcdr ((index item) (list item)) item
  (if (= (lp_dp_integerp index) 0) (dp_bad_index 0 index)
    (let* ((n (if (/= (lp_dp_fixnump index) 0) (dp_fix index)
                (if (< (dp_big_index index 0) 0) -1 9223372036854775807))))
      (if (<= n 127) (lp_dp_nth_short list list n)
        (lp_dp_nth_loop list list index n list 2 0 1)))))

; String index conversion uses tagged objects and integer offsets only.
; Direction 0 targets a character index, 1 targets a byte offset.
(defun lp_dp_axis ((direction i64) (chars i64) (bytes i64)) i64
  (if (= direction 0) chars bytes))

(defun lp_dp_head_width ((b i64)) i64
  (if (< b 128) 1
    (if (< b 192) (dp_invalid)
      (if (< b 224) 2 (if (< b 240) 3 (if (< b 248) 4
        (if (= b 248) 5 (dp_invalid))))))))

; Look back at most five bytes. Never read before the string starts.
(defun lp_dp_previous ((s item) (end i64) (distance i64)) i64
  (if (or (> distance 5) (> distance end)) (dp_invalid)
    (let* ((pos (- end distance)) (b (dp_byte s pos)))
      (if (= (logand b 192) 128)
          (lp_dp_previous s end (+ distance 1))
        (if (= (lp_dp_head_width b) distance) pos (dp_invalid))))))

(defun lp_dp_seek ((s item) (direction i64) (target i64) (forward i64)
                   (chars i64) (bytes i64) (c i64) (b i64)) i64
  (if (or (< c 0) (> c chars) (< b 0) (> b bytes)) (dp_invalid)
    (let* ((at (lp_dp_axis direction c b)))
      (if (if (= forward 1) (>= at target) (<= at target))
          (let* ((saved (dp_pos_save s c b))) (lp_dp_axis direction b c))
        (if (= forward 1)
            (let* ((width (lp_dp_head_width (dp_byte s b))))
              (if (> width (- bytes b)) (dp_invalid)
                (lp_dp_seek s direction target forward chars bytes (+ c 1) (+ b width))))
          (lp_dp_seek s direction target forward chars bytes (- c 1) (lp_dp_previous s b 1)))))))

(defun lp_dp_position ((s item) (index i64) (direction i64)) i64
  (let* ((chars (dp_chars s)) (raw (dp_bytes s)) (bytes (if (< raw 0) chars raw))
         (limit (lp_dp_axis direction chars bytes)))
    (if (or (< chars 0) (< bytes chars) (< index 0) (> index limit)) (dp_invalid)
      (if (= chars bytes) index
        (let* ((c (dp_pos_char)) (b (dp_pos_byte))
               (hit (if (and (/= (dp_pos_match s) 0) (>= c 0) (<= c chars)
                             (>= b c) (<= b bytes) (<= (- chars c) (- bytes b))) 1 0))
               (middle (lp_dp_axis direction c b))
               (below (if (and (= hit 1) (< middle index)) 1 0))
               (above (if (and (= hit 1) (>= middle index)) 1 0))
               (lo (if (= below 1) middle 0)) (hi (if (= above 1) middle limit)))
          ; Emacs chooses the upper boundary on a tie. For a byte index
          ; inside a character the scan direction determines the result.
          (if (< (- index lo) (- hi index))
              (lp_dp_seek s direction index 1 chars bytes
                          (if (= below 1) c 0) (if (= below 1) b 0))
            (lp_dp_seek s direction index 0 chars bytes
                        (if (= above 1) c chars) (if (= above 1) b bytes))))))))

; Decode Emacs multibyte strings, including raw bytes and five-byte
; characters. Each byte read independently checks the byte extent.
(defun lp_dp_decode ((s item) (pos i64) (code i64) (left i64)) i64
  (if (= left 0) code
    (let* ((b (dp_byte s pos)))
      (if (/= (logand b 192) 128) (dp_invalid)
        (lp_dp_decode s (+ pos 1) (+ (* code 64) (logand b 63)) (- left 1))))))

(defun lp_dp_code_from_head ((s item) (pos i64) (lead i64)) i64
  (let* ((next (+ pos 1)))
    (if (< lead 128) lead
      (if (< lead 192) (dp_invalid)
        (if (< lead 224)
            (+ (lp_dp_decode s next (logand lead 31) 1) (if (< lead 194) 4194176 0))
          (if (< lead 240) (lp_dp_decode s next (logand lead 15) 2)
            (if (< lead 248) (lp_dp_decode s next (logand lead 7) 3)
              (if (= lead 248) (lp_dp_decode s next 0 4) (dp_invalid)))))))))

(defun lp_dp_code_at_byte ((s item) (pos i64)) i64
  (lp_dp_code_from_head s pos (dp_byte s pos)))

(defun lp_dp_string_code ((s item) (i i64)) i64
  (if (< (dp_bytes s) 0) (dp_byte s i)
    (lp_dp_code_at_byte s (dp_byte_offset s i))))

; Bytes 128..255 map to the top 128 character codes in Emacs.
(defun lp_dp_promote ((byte i64)) i64
  (if (< byte 128) byte (+ 4194048 byte)))

(defun lp_dp_to_multi ((ch item)) item
  (if (= (lp_dp_characterp ch) 0) (dp_bad_index 2 ch)
    (let* ((c (dp_fix ch)))
      (if (>= c 256) (dp_bad_byte c) (dp_length (lp_dp_promote c))))))

(defun lp_dp_to_uni ((ch item)) item
  (if (= (lp_dp_characterp ch) 0) (dp_bad_index 2 ch)
    (let* ((c (dp_fix ch)))
      (if (< c 256) ch
        (dp_signed_index (if (>= c 4194176) (- c 4194048) -1))))))

(defun lp_dp_compare_end ((end item) (size i64)) item
  (if (and (/= (lp_dp_fixnump end) 0) (> (dp_fix end) size)) (dp_length size) end))

; Casing modes follow enum case_action. Keep only tagged table references
; and scalar state across lookups, which can initialize Unicode tables.
(defun lp_dp_case_lookup ((table item) (title item) (ch i64)) i64
  (let* ((special (if (= title 0) (dp_nil) (dp_char_entry title ch))))
    (if (/= (lp_dp_characterp special) 0) (dp_fix special)
      (let* ((value (dp_char_entry table ch)))
        (if (/= (lp_dp_characterp value) 0) (dp_fix value) ch)))))

(defun lp_dp_case_number ((obj item) (mode i64) (title item)) item
  (let* ((word (logand (dp_fix obj) 4294967295)))
    (if (> word 264241152) obj
      (let* ((flags (logand word 264241152)) (code (logand word 4194303))
             (multi (if (>= code 256) 1 (dp_case_multi)))
             (ch (if (= multi 0) (lp_dp_promote code) code))
             (table (dp_case_table (if (= mode 1) 1 0)))
             (mapped (lp_dp_case_lookup table title ch)))
        (if (= mapped ch) obj
          (dp_length (+ flags (if (= multi 0) (logand mapped 255) mapped))))))))

(defun lp_dp_case_bytes ((src item) (dst item) (mode i64) (title item)
                         (upper item) (lower item) (i i64) (n i64) (inside i64)) item
  (if (= i n) dst
    (let* ((ch (lp_dp_promote (dp_byte src i)))
           (word (if (>= mode 2) (dp_case_word ch) 0))
           (down (if (or (= mode 1) (and (= mode 2) (/= inside 0))) 1 0))
           (mapped (if (and (= mode 3) (/= inside 0)) ch
                     (if (= down 1) (lp_dp_case_lookup lower (dp_nil) ch)
                       (lp_dp_case_lookup upper title ch))))
           (byte (if (and (< ch 128) (>= mapped 256))
                   (lp_dp_case_lookup (dp_case_table (+ 2 down)) (dp_nil) ch) mapped))
           (stored (if (= mapped ch) dst (dp_case_write src dst i (logand byte 255)))))
      (lp_dp_case_bytes src dst mode title upper lower (+ i 1) n word))))

; Emacs encodes raw bytes with C0/C1 and reserves F8 for five-byte codes.
(defun lp_dp_encoded_width ((ch i64)) i64
  (if (or (< ch 0) (> ch 4194303)) (dp_invalid)
    (if (< ch 128) 1
      (if (or (< ch 2048) (>= ch 4194176)) 2
        (if (< ch 65536) 3 (if (< ch 2097152) 4 5))))))

(defun lp_dp_encoded_byte ((ch i64) (width i64) (index i64)) i64
  (if (= index 0)
      (if (= width 1) ch
        (if (= width 2) (+ 192 (logand (shr ch 6) (if (>= ch 4194176) 1 31)))
          (if (= width 3) (+ 224 (shr ch 12)) (if (= width 4) (+ 240 (shr ch 18)) 248))))
    (let* ((left (- width index))
           (bits (if (= left 1) ch (if (= left 2) (shr ch 6)
                   (if (= left 3) (shr ch 12) (shr ch 18))))))
      (+ 128 (logand bits 63)))))

; Special mappings are at most six bytes. Verify their encoded character
; count and canonical widths before copying into the multibyte output.
(defun lp_dp_case_expansion ((piece item) (pos i64) (chars i64) (bytes i64)) item
  (if (= pos bytes) (if (= chars (dp_chars piece)) piece (dp_invalid))
    (let* ((head (dp_byte piece pos)) (width (lp_dp_head_width head)))
      (if (> width (- bytes pos)) (dp_invalid)
        (let* ((code (lp_dp_code_from_head piece pos head)))
          (if (/= (lp_dp_encoded_width code) width) (dp_invalid)
            (lp_dp_case_expansion piece (+ pos width) (+ chars 1) bytes)))))))

; Return a tagged character or the short expansion from a Unicode table.
(defun lp_dp_case_piece ((mode i64) (inside i64) (ch i64) (title item)
                         (upper item) (lower item) (su item) (sd item) (st item)) item
  (if (and (= mode 3) (/= inside 0)) (dp_length ch)
    (let* ((action (if (< mode 2) mode (if (= inside 0) 2 1)))
           (table (if (= action 0) su (if (= action 1) sd st)))
           (piece (if (= table 0) (dp_nil) (dp_char_entry table ch))))
      (if (and (/= (lp_dp_stringp piece) 0) (<= (lp_dp_byte_count piece) 6))
          (lp_dp_case_expansion piece 0 0 (lp_dp_byte_count piece))
        (dp_length (if (= action 1) (lp_dp_case_lookup lower (dp_nil) ch)
                     (lp_dp_case_lookup upper title ch)))))))

(defun lp_dp_case_sigma ((src item) (next i64) (last i64) (inside i64)
                         (ch i64) (piece item)) item
  (if (and (/= inside 0) (= ch 931)
           (or (/= (lp_dp_stringp piece) 0) (/= (dp_fix piece) ch))
           (or (/= last 0) (= (dp_case_word (lp_dp_code_at_byte src next)) 0)))
      (dp_length 962) piece))

(defun lp_dp_case_emit ((dst item) (pos i64) (piece item) (width i64) (index i64)) i64
  (if (= index width) 0
    (let* ((byte (if (/= (lp_dp_stringp piece) 0) (dp_byte piece index)
                   (lp_dp_encoded_byte (dp_fix piece) width index)))
           (stored (dp_case_put dst (+ pos index) byte)))
      (lp_dp_case_emit dst pos piece width (+ index 1)))))

; Measure first. The second pass gets exactly one fresh multibyte result.
; All positions survive relocation as integers. Verify both counts again
; before publishing the string, including after any lazy table lookups.
(defun lp_dp_case_run ((src item) (dst item) (mode i64) (title item)
                       (upper item) (lower item) (su item) (sd item) (st item)
                       (i i64) (pos i64) (inside i64) (chars i64) (bytes i64)) item
  (if (= i (dp_chars src))
      (if (/= pos (dp_bytes src)) (dp_invalid)
        (if (= dst 0)
            (lp_dp_case_run src (dp_case_new chars bytes) mode title upper lower su sd st 0 0 0 0 0)
          (if (and (= (dp_chars dst) chars) (= (dp_bytes dst) bytes)) dst (dp_invalid))))
    (let* ((head (dp_byte src pos)) (ch (lp_dp_code_from_head src pos head))
           (next (+ pos (lp_dp_head_width head))) (word (dp_case_word ch))
           (last (if (= (+ i 1) (dp_chars src)) 1 0))
           (mapped (lp_dp_case_piece mode inside ch title upper lower su sd st))
           (piece (lp_dp_case_sigma src next last inside ch mapped))
           (text (lp_dp_stringp piece))
           (count (if (= text 0) 1 (dp_chars piece)))
           (width (if (= text 0) (lp_dp_encoded_width (dp_fix piece)) (lp_dp_byte_count piece))))
      (if (or (< count 0) (< width count) (> width 6)) (dp_invalid)
        (if (> bytes (- 2305843009213693951 width)) (dp_case_overflow)
          (let* ((written (if (= dst 0) 0 (lp_dp_case_emit dst bytes piece width 0))))
            (lp_dp_case_run src dst mode title upper lower su sd st
                            (+ i 1) next word (+ chars count) (+ bytes width))))))))

(defun lp_dp_casify ((obj item) (mode i64)) item
  (let* ((title (if (< mode 2) (dp_nil) (dp_case_table 4)))
         (su (if (= mode 1) (dp_nil) (dp_case_table 5)))
         (sd (if (= mode 0) (dp_nil) (dp_case_table 6)))
         (st (if (< mode 2) (dp_nil) (dp_case_table 7)))
         (down (dp_case_table 1))
         (lower (if (= (lp_dp_ct_extra down (dp_length 1)) 0) (lp_dp_ct_set down 0) down)))
    (if (and (/= (lp_dp_fixnump obj) 0) (>= (dp_fix obj) 0))
        (lp_dp_case_number obj mode title)
      (if (= (lp_dp_stringp obj) 0) (dp_bad_index 4 obj)
        (let* ((n (dp_chars obj)))
          (if (= n 0) obj
            (let* ((upper (if (= mode 1) (dp_nil) (dp_case_table 0))))
              (if (< (dp_bytes obj) 0)
                  (lp_dp_case_bytes obj (dp_clone_text obj n n 0) mode title upper lower 0 n 0)
                (lp_dp_case_run obj (dp_nil) mode title upper lower su sd st 0 0 0 0 0)))))))))

(defun lp_dp_upper_code ((c i64)) i64
  (if (or (< c 0) (> c 4194303)) (dp_invalid)
    (dp_fix (lp_dp_casify (dp_length c) 0))))

(defun lp_dp_compare_order ((a i64) (b i64) (ignore item)) i64
  (if (or (= a b) (= ignore 0)) (lp_dp_order a b)
    (let* ((left (lp_dp_upper_code a)) (right (lp_dp_upper_code b)))
      (lp_dp_order left right))))

; Keep tagged objects and integer offsets across the case-table calls.
; The result counts matching characters, independent of their byte widths.
(defun lp_dp_compare_loop ((x item) (y item) (mx i64) (my i64) (px i64) (py i64)
                           (nx i64) (ny i64) (matched i64) (ignore item)) item
  (if (= matched nx) (if (= matched ny) (dp_true) (dp_signed_index (- -1 matched)))
    (if (= matched ny) (dp_length (+ matched 1))
      (let* ((bx (dp_byte x px)) (by (dp_byte y py))
             (a (if (= mx 0) (lp_dp_promote bx) (lp_dp_code_from_head x px bx)))
             (b (if (= my 0) (lp_dp_promote by) (lp_dp_code_from_head y py by)))
             (nextx (+ px (if (= mx 0) 1 (lp_dp_head_width bx))))
             (nexty (+ py (if (= my 0) 1 (lp_dp_head_width by))))
             (order (lp_dp_compare_order a b ignore)))
        (if (= order 0)
            (lp_dp_compare_loop x y mx my nextx nexty nx ny (+ matched 1) ignore)
          (dp_signed_index (* order (+ matched 1))))))))

(defun lp_dp_compare_strings ((x item) (ax item) (bx item) (y item) (ay item) (by item)
                              (ignore item)) item
  (if (= (lp_dp_stringp x) 0) (dp_bad_length 2 x)
    (if (= (lp_dp_stringp y) 0) (dp_bad_length 2 y)
      (let* ((cx (dp_chars x)) (cy (dp_chars y))
             (ex (lp_dp_compare_end bx cx)) (ey (lp_dp_compare_end by cy))
             (lx (lp_dp_endpoint ax cx 0)) (hx (lp_dp_validate_subarray x ax ex cx lx))
             (ly (lp_dp_endpoint ay cy 0)) (hy (lp_dp_validate_subarray y ay ey cy ly))
             (px (lp_dp_position x lx 0)) (py (lp_dp_position y ly 0)))
        (lp_dp_compare_loop x y (lp_dp_string_multibyte x) (lp_dp_string_multibyte y)
                            px py (- hx lx) (- hy ly) 0 ignore)))))

(defun lp_dp_order ((a i64) (b i64)) i64
  (if (< a b) -1 (if (> a b) 1 0)))

; Compare numeric characters when only the first string is multibyte.
; Each unibyte value denotes itself, including the range 128..255.
(defun lp_dp_mixed_order ((x item) (y item) (cx i64) (cy i64) (i i64) (pos i64)) i64
  (if (or (= i cx) (= i cy)) (lp_dp_order cx cy)
    (let* ((a (lp_dp_code_at_byte x pos)) (b (dp_byte y i)))
      (if (/= a b) (lp_dp_order a b)
        (lp_dp_mixed_order x y cx cy (+ i 1) (+ pos (lp_dp_head_width (dp_byte x pos))))))))

; A different continuation byte can occur up to four bytes past the head.
(defun lp_dp_diff_head ((x item) (pos i64) (back i64)) i64
  (if (or (> back 4) (> back pos)) (dp_invalid)
    (let* ((at (- pos back)))
      (if (= (logand (dp_byte x at) 192) 128)
          (lp_dp_diff_head x pos (+ back 1)) at))))

(defun lp_dp_diff_byte ((x item) (y item) (i i64) (limit i64)) i64
  (if (>= i limit) limit
    (if (/= (dp_byte x i) (dp_byte y i)) i
      (lp_dp_diff_byte x y (+ i 1) limit))))

(defun lp_dp_string_order ((x item) (y item)) i64
  (let* ((cx (dp_chars x)) (cy (dp_chars y))
         (nx (lp_dp_byte_count x)) (ny (lp_dp_byte_count y))
         (single (if (and (= cx nx) (= cy ny)) 1 0)))
    (if (or (< cx 0) (< cy 0) (< nx cx) (< ny cy)) (dp_invalid)
      (if (= x y) 0
        (if (and (= single 0) (< (dp_bytes y) 0)) (lp_dp_mixed_order x y cx cy 0 0)
          (if (and (= single 0) (< (dp_bytes x) 0)) (- 0 (lp_dp_mixed_order y x cy cx 0 0))
            (let* ((limit (if (< nx ny) nx ny))
                   (prefix (if (< limit 16) 0 (dp_prefix16 x y nx ny)))
                   (diff (lp_dp_diff_byte x y prefix limit)))
              (if (= diff limit) (lp_dp_order nx ny)
                (if (/= single 0) (lp_dp_order (dp_byte x diff) (dp_byte y diff))
                  (let* ((pos (lp_dp_diff_head x diff 0)))
                    (lp_dp_order (lp_dp_code_at_byte x pos) (lp_dp_code_at_byte y pos))))))))))))

(defun lp_dp_checked_name ((s item)) item
  (let* ((x (lp_dp_print_name s))) (if (= (lp_dp_stringp x) 0) (dp_bad_length 2 x) x)))

(defun lp_dp_string_lessp ((a item) (b item)) item
  (let* ((x (lp_dp_checked_name a)) (y (lp_dp_checked_name b)))
    (if (< (lp_dp_string_order x y) 0) (dp_true) (dp_nil))))

(defun lp_dp_index ((array item) (idx item)) item
  (if (= (lp_dp_fixnump idx) 0) (dp_bad_length 1 idx)
    (let* ((i (dp_fix idx)))
      (if (/= (lp_dp_char_table_p array) 0)
          (if (/= (lp_dp_characterp idx) 0) (dp_char_entry array i) (dp_bad_index 2 idx))
        (if (and (= (lp_dp_arrayp array) 0) (= (lp_dp_recordp array) 0)
                 (= (lp_dp_closurep array) 0))
            (dp_bad_index 1 array)
          (if (or (< i 0) (>= i (lp_dp_size array))) (dp_range array idx)
            (if (/= (lp_dp_stringp array) 0) (dp_length (lp_dp_string_code array i))
              (if (/= (lp_dp_bool_vector_p array) 0)
                  (if (= (dp_bit array i) 0) (dp_nil) (dp_true))
                (dp_vector_entry array i)))))))))

(defun lp_dp_elt ((seq item) (n item)) item
  (if (or (= seq 0) (/= (lp_dp_consp seq) 0)) (lp_dp_car (lp_dp_nthcdr n seq))
    (if (/= (lp_dp_arrayp seq) 0) (lp_dp_index seq n) (dp_bad_length 0 seq))))

; A char-table has 68 standard Lisp slots. Its size must fit the
; pseudovector header before allocation, without narrowing to a host int.
(defun lp_dp_ct_new ((purpose item) (init item)) item
  (if (= (lp_dp_symbolp purpose) 0) (dp_bad_index 3 purpose)
    (let* ((n (dp_ct_capacity purpose)))
      (if (= n 0) (dp_ct_allocate purpose init 68)
        (if (or (= (lp_dp_fixnump n) 0) (< (dp_fix n) 0)) (dp_bad_index 7 n)
          (if (> (dp_fix n) 4027) (dp_range purpose n)
            (dp_ct_allocate purpose init (+ 68 (dp_fix n)))))))))

(defun lp_dp_ct_type ((table item)) item
  (if (= (lp_dp_char_table_p table) 0) (dp_bad_index 6 table) (dp_ct_type table)))

(defun lp_dp_ct_parent ((table item)) item
  (if (= (lp_dp_char_table_p table) 0) (dp_bad_index 6 table) (dp_ct_parent table)))

; Detect both a proposed back edge and a pre-existing cycle. Only the
; completed check returns the proposed parent to the single store.
(defun lp_dp_ct_chain ((table item) (parent item) (cursor item) (slow item)
                       (step i64) (limit i64)) item
  (if (= cursor 0) parent
    (if (= cursor table) (dp_ct_cycle)
      (let* ((next (lp_dp_ct_parent cursor)) (count (+ step 1)))
        (if (= next slow) (dp_ct_cycle)
          (if (= count limit) (lp_dp_ct_chain table parent next next 0 (+ limit limit))
            (lp_dp_ct_chain table parent next slow count limit)))))))

(defun lp_dp_ct_parent_set ((table item) (parent item)) item
  (if (= (lp_dp_char_table_p table) 0) (dp_bad_index 6 table)
    (dp_ct_attach table (lp_dp_ct_chain table parent parent parent 0 1))))

(defun lp_dp_ct_access ((table item) (n item) (value item) (write i64)) item
  (if (= (lp_dp_char_table_p table) 0) (dp_bad_index 6 table)
    (if (= (lp_dp_fixnump n) 0) (dp_bad_length 1 n)
      (let* ((i (dp_fix n)) (count (- (logand (dp_header table) 4095) 68)))
        (if (or (< i 0) (>= i count)) (dp_range table n)
          (dp_ct_access table i value write))))))

(defun lp_dp_ct_extra ((table item) (n item)) item
  (lp_dp_ct_access table n (dp_nil) 0))

(defun lp_dp_ct_link ((table item) (n item) (value item)) item
  (lp_dp_ct_access table n value 1))

; A case table uses slots 0, 1 and 2 for upcase, canonicalization and
; equivalence. Never access those slots on a short or unrelated table.
(defun lp_dp_ct_predicate ((table item)) item
  (if (or (= (lp_dp_char_table_p table) 0) (< (logand (dp_header table) 4095) 71)
          (= (lp_dp_eq (lp_dp_ct_type table) (dp_ct_purpose)) 0))
      (dp_nil)
    (let* ((up (lp_dp_ct_extra table (dp_length 0)))
           (canon (lp_dp_ct_extra table (dp_length 1)))
           (eqv (lp_dp_ct_extra table (dp_length 2))))
      (if (and (or (= up 0) (/= (lp_dp_char_table_p up) 0))
               (or (and (= canon 0) (= eqv 0))
                   (and (/= (lp_dp_char_table_p canon) 0)
                        (or (= eqv 0) (/= (lp_dp_char_table_p eqv) 0)))))
          (dp_true) (dp_nil)))))

; Identity must cover the entire table before cycles are spliced together.
(defun lp_dp_ct_walk ((table item) (i i64) (end i64) (elt item) (action i64)) item
  (if (> i end) table
    (let* ((key (dp_length i))
           (prior (if (= action 0) key (lp_dp_index table elt)))
           (linked (if (= action 0) key (lp_dp_ct_update table (dp_fix elt) (dp_fix elt) key)))
           (stored (lp_dp_ct_update table i i prior)))
      (lp_dp_ct_walk table (+ i 1) end elt action))))

(defun lp_dp_ct_visit ((table item) (range item) (elt item) (action i64)) item
  (if (or (= (lp_dp_fixnump elt) 0) (< (dp_fix elt) 0)) table
    (if (= action 2)
        (let* ((up (lp_dp_ct_extra table (dp_length 0)))
               (canon (lp_dp_ct_extra table (dp_length 1)))
               (value (lp_dp_index table (lp_dp_index up elt))))
          (lp_dp_ct_assign canon range value))
      (let* ((pair (lp_dp_consp range))
             (start (if (= pair 0) range (dp_first range)))
             (end (if (= pair 0) range (dp_rest range))))
        (if (or (= (lp_dp_characterp start) 0) (= (lp_dp_characterp end) 0)
                (> (dp_fix start) (dp_fix end))) (dp_invalid)
          (lp_dp_ct_walk table (dp_fix start) (dp_fix end) elt action))))))

(defun lp_dp_ct_cycles ((src item)) item
  (let* ((dst (lp_dp_ct_new (dp_ct_purpose) (dp_nil)))
         (identity (dp_ct_map src dst 0)))
    (dp_ct_map src dst 1)))

(defun lp_dp_ct_set ((table item) (standard i64)) item
  (if (= (lp_dp_ct_predicate table) 0) (dp_bad_index 5 table)
    (let* ((old-up (lp_dp_ct_extra table (dp_length 0)))
           (old-canon (lp_dp_ct_extra table (dp_length 1)))
           (old-eqv (lp_dp_ct_extra table (dp_length 2)))
           (up (if (= old-up 0) (lp_dp_ct_link table (dp_length 0) (lp_dp_ct_cycles table)) old-up))
           (canon (if (= old-canon 0)
                    (lp_dp_ct_link table (dp_length 1) (lp_dp_ct_new (dp_ct_purpose) (dp_nil))) old-canon))
           (mapped (if (= old-canon 0) (dp_ct_map table table 2) table))
           (eqv (if (= old-eqv 0) (lp_dp_ct_link table (dp_length 2) (lp_dp_ct_cycles canon)) old-eqv))
           (saved (lp_dp_ct_link canon (dp_length 2) eqv)))
      (dp_ct_publish table up canon eqv standard))))

(defun lp_dp_ct_fill ((table item) (mode i64) (i i64)) item
  (if (= i 128) table
    (let* ((value (if (and (/= mode 1) (>= i 65) (<= i 90)) (+ i 32)
                    (if (and (/= mode 0) (>= i 97) (<= i 122)) (- i 32) i)))
           (stored (lp_dp_ct_update table i i (dp_length value))))
      (lp_dp_ct_fill table mode (+ i 1)))))

(defun lp_dp_ct_ascii ((down item)) item
  (let* ((filled (lp_dp_ct_fill down 0 0))
         (canon (lp_dp_ct_link down (dp_length 1) (lp_dp_ct_clone down)))
         (up (lp_dp_ct_link down (dp_length 0) (lp_dp_ct_new (dp_ct_purpose) (dp_nil))))
         (ready (lp_dp_ct_fill up 1 0))
         (eqv (lp_dp_ct_fill (lp_dp_ct_new (dp_ct_purpose) (dp_nil)) 2 0))
         (linked (lp_dp_ct_link down (dp_length 2) eqv)))
    (lp_dp_ct_set down 1)))

; A root covers 64 blocks of 65536 characters. Each successive subtable
; splits its block into 16, 32 or 128 entries. The first word after the
; header contains depth and minimum character, never a tagged Lisp value.
(defun lp_dp_ct_width ((depth i64)) i64
  (if (= depth 1) 16 (if (= depth 2) 32 (if (= depth 3) 128 (dp_invalid)))))

(defun lp_dp_ct_mask ((depth i64)) i64
  (if (= depth 1) 65535 (if (= depth 2) 4095 (if (= depth 3) 127 (dp_invalid)))))

(defun lp_dp_ct_sub_new ((depth i64) (base i64) (init item)) item
  (if (or (< base 0) (> base 4194303) (/= (logand base (lp_dp_ct_mask depth)) 0))
      (dp_invalid)
    (dp_sub_new depth base init (lp_dp_ct_width depth))))

(defun lp_dp_ct_base ((sub item) (depth i64)) i64
  (let* ((info (dp_sub_info sub)) (base (shr info 32)))
    (if (or (/= (logand info 4294967295) depth)
            (/= (logand (dp_header sub) 4095) (+ 1 (lp_dp_ct_width depth)))
            (< base 0) (> base 4194303) (/= (logand base (lp_dp_ct_mask depth)) 0))
        (dp_invalid) base)))

(defun lp_dp_ct_repeat ((dst item) (i i64) (end i64) (value item)) item
  (if (= i end) dst
    (let* ((stored (dp_sub_write dst i value 3)))
      (lp_dp_ct_repeat dst (+ i 1) end value))))

(defun lp_dp_ct_continuations ((src item) (pos i64) (end i64)) i64
  (if (= pos end) 1
    (if (/= (logand (dp_byte src pos) 192) 128) 0
      (lp_dp_ct_continuations src (+ pos 1) end))))

; A property string can be supplied by Lisp. Report malformed runs
; before a truncated or invalid sequence reaches the ordinary decoder.
(defun lp_dp_ct_token ((src item) (pos i64) (bytes i64)) i64
  (if (or (< pos 0) (>= pos bytes)) (dp_ct_corrupt)
    (let* ((head (dp_byte src pos)))
      (if (< head 128) head
        (if (or (< head 192) (> head 248)) (dp_ct_corrupt)
          (let* ((width (lp_dp_head_width head)))
            (if (or (> width (- bytes pos))
                    (= (lp_dp_ct_continuations src (+ pos 1) (+ pos width)) 0)) (dp_ct_corrupt)
              (let* ((c (lp_dp_code_from_head src pos head)))
                (if (or (> c 4194303) (/= width (lp_dp_encoded_width c))) (dp_ct_corrupt) c)))))))))

; Type 1 encodes a starting index followed by values. Type 2 encodes
; values optionally followed by a count biased by 128. A zero in type 1
; denotes nil, whereas a zero in type 2 is a real fixnum.
(defun lp_dp_ct_decode ((src item) (dst item) (kind i64) (pos i64) (bytes i64) (i i64)) item
  (if (or (= pos bytes) (and (= kind 1) (= i 128))) dst
    (let* ((v (lp_dp_ct_token src pos bytes))
           (next (+ pos (lp_dp_encoded_width v)))
           (run (if (and (= kind 2) (< next bytes) (>= (dp_byte src next) 128)) 1 0))
           (marker (if (= run 1) (lp_dp_ct_token src next bytes) 0))
           (count (if (= run 1) (- marker 128) 1))
           (after (if (= run 1) (+ next (lp_dp_encoded_width marker)) next))
           (value (if (and (= kind 1) (= v 0)) (dp_nil) (dp_length v))))
      (if (or (< count 0) (> count (- 128 i))) (dp_ct_corrupt)
        (let* ((filled (lp_dp_ct_repeat dst i (+ i count) value)))
          (lp_dp_ct_decode src dst kind after bytes (+ i count)))))))

; Publish only a complete expansion. Never retain a string data pointer
; across allocation or expose an incomplete child through the source tree.
(defun lp_dp_ct_unpack ((table item) (i i64)) item
  (if (or (/= (lp_dp_kind table) 33) (< i 0) (>= i 32)
          (/= (logand (dp_header table) 4095) 33)
          (/= (logand (dp_sub_info table) 4294967295) 2)) (dp_ct_corrupt)
    (let* ((base (lp_dp_ct_base table 2)) (src (dp_sub_get table i)))
      (if (= (lp_dp_stringp src) 0) (dp_ct_corrupt)
        (let* ((bytes (lp_dp_byte_count src)) (kind (if (> bytes 0) (dp_byte src 0) 0)))
          (if (or (< kind 1) (> kind 2) (and (= kind 1) (< bytes 2))) (dp_ct_corrupt)
            (let* ((start (if (= kind 1) (lp_dp_ct_token src 1 bytes) 0))
                   (pos (if (= kind 1) (+ 1 (lp_dp_encoded_width start)) 1)))
              (if (> start 128) (dp_ct_corrupt)
                (let* ((dst (lp_dp_ct_sub_new 3 (+ base (* 128 i)) (dp_nil)))
                       (ready (lp_dp_ct_decode src dst kind pos bytes start)))
                  (if (/= (dp_sub_get table i) src) (dp_ct_corrupt)
                    (dp_sub_write table i ready 2)))))))))))

; Enumeration passes one private range pair through the lookup. Every
; inherited lookup can narrow its upper bound but can never widen it.
(defun lp_dp_ct_bound ((range item) (c i64) (mask i64) (value item)) item
  (if (= range 0) value
    (let* ((end (+ c (- mask (logand c mask))))
           (saved (if (< end (dp_fix (dp_rest range))) (dp_set_rest range (dp_length end)) range)))
      value)))

(defun lp_dp_ct_descend ((sub item) (c i64) (depth i64) (unicode i64) (range item)) item
  (let* ((base (lp_dp_ct_base sub depth)) (delta (- c base)))
    (if (or (< delta 0) (> delta (lp_dp_ct_mask depth))) (dp_invalid)
      (let* ((idx (if (= depth 1) (shr delta 12) (if (= depth 2) (shr delta 7) delta)))
             (entry (dp_sub_get sub idx))
             (value (if (= depth 2) (lp_dp_ct_resolve sub idx entry unicode) entry)))
        (if (/= (lp_dp_kind value) 33)
            (lp_dp_ct_bound range c (if (= depth 1) 4095 (if (= depth 2) 127 0)) value)
          (if (= depth 3) (dp_invalid)
            (lp_dp_ct_descend value c (+ depth 1) unicode range)))))))

(defun lp_dp_ct_find ((table item) (c i64) (slow item) (step i64) (limit i64) (range item)) item
  (if (or (< c 0) (> c 4194303) (= (lp_dp_char_table_p table) 0)
          (< (logand (dp_header table) 4095) 68)) (dp_invalid)
    (let* ((ascii (if (and (= range 0) (< c 128)) 1 0))
           (entry (dp_ct_root table (if (= ascii 1) 4 (+ 5 (shr c 16)))))
           (found (if (/= (lp_dp_kind entry) 33) (lp_dp_ct_bound range c 65535 entry)
                    ; With 0 <= c < 128, the only aligned depth-three
                    ; base containing c is zero. Its packed info is 3.
                    (if (= ascii 1)
                      (let* ((leaf (dp_ascii_get entry c)))
                        (if (= (lp_dp_kind leaf) 33) (dp_invalid) leaf))
                      (lp_dp_ct_descend entry c 1 (lp_dp_ct_unicode_p table) range))))
           (value (if (= found 0) (dp_ct_root table 1) found)))
      (if (/= value 0) value
        (let* ((parent (dp_ct_parent table)) (count (+ step 1)))
          (if (= (lp_dp_char_table_p parent) 0) (dp_nil)
            (if (= parent slow) (dp_ct_cycle)
              (if (= count limit) (lp_dp_ct_find parent c parent 0 (+ limit limit) range)
                (lp_dp_ct_find parent c slow count limit range)))))))))

(defun lp_dp_ct_unicode_p ((table item)) i64
  (if (and (= (logand (dp_header table) 4095) 73)
           (/= (lp_dp_eq (dp_ct_type table) (dp_ct_unicode)) 0)) 1 0))

(defun lp_dp_ct_resolve ((table item) (idx i64) (entry item) (unicode i64)) item
  (if (and (= unicode 1) (/= (lp_dp_stringp entry) 0) (> (dp_chars entry) 0))
      (let* ((kind (dp_byte entry 0)))
        (if (or (= kind 1) (= kind 2)) (lp_dp_ct_unpack table idx) entry))
    entry))

; The ASCII cache is either a uniform value or the leaf at character 0.
(defun lp_dp_ct_ascii_entry ((table item)) item
  (let* ((first (dp_ct_root table 5)))
    (if (/= (lp_dp_kind first) 33) first
      (if (/= (lp_dp_ct_base first 1) 0) (dp_invalid)
        (let* ((second (dp_sub_get first 0)))
          (if (/= (lp_dp_kind second) 33) second
            (if (/= (lp_dp_ct_base second 2) 0) (dp_invalid)
              (let* ((leaf (lp_dp_ct_resolve second 0 (dp_sub_get second 0) (lp_dp_ct_unicode_p table))))
                (if (and (= (lp_dp_kind leaf) 33) (/= (lp_dp_ct_base leaf 3) 0))
                    (dp_invalid) leaf)))))))))

(defun lp_dp_ct_store ((table item) (depth i64) (idx i64) (value item)) item
  (if (= depth 0)
      (if (or (< idx 0) (>= idx 64)) (dp_invalid) (dp_ct_write table (+ 5 idx) value))
    (dp_sub_write table idx value depth)))

; Copy only structural nodes. Lisp values, parent and extra slots retain
; identity. Separate loops bound stack use to the four chartab levels.
(defun lp_dp_ct_copy3 ((src item) (dst item) (base i64) (i i64)) item
  (if (= i 128) dst
    (let* ((entry (dp_sub_get src i))
           (value (if (/= (lp_dp_kind entry) 33) entry (dp_invalid)))
           (stored (lp_dp_ct_store dst 3 i value)))
      (lp_dp_ct_copy3 src dst base (+ i 1)))))

(defun lp_dp_ct_copy2 ((src item) (dst item) (base i64) (i i64)) item
  (if (= i 32) dst
    (let* ((entry (dp_sub_get src i))
           (value (if (/= (lp_dp_kind entry) 33) entry
               (let* ((start (+ base (* i 128))))
                 (if (/= (lp_dp_ct_base entry 3) start) (dp_invalid)
                   (lp_dp_ct_copy3 entry (lp_dp_ct_sub_new 3 start (dp_nil)) start 0)))))
           (stored (lp_dp_ct_store dst 2 i value)))
      (lp_dp_ct_copy2 src dst base (+ i 1)))))

(defun lp_dp_ct_copy1 ((src item) (dst item) (base i64) (i i64)) item
  (if (= i 16) dst
    (let* ((entry (dp_sub_get src i))
           (value (if (/= (lp_dp_kind entry) 33) entry
               (let* ((start (+ base (* i 4096))))
                 (if (/= (lp_dp_ct_base entry 2) start) (dp_invalid)
                   (lp_dp_ct_copy2 entry (lp_dp_ct_sub_new 2 start (dp_nil)) start 0)))))
           (stored (lp_dp_ct_store dst 1 i value)))
      (lp_dp_ct_copy1 src dst base (+ i 1)))))

(defun lp_dp_ct_copy0 ((src item) (dst item) (base i64) (i i64)) item
  (if (= i 64) dst
    (let* ((entry (dp_ct_root src (+ 5 i)))
           (value (if (/= (lp_dp_kind entry) 33) entry
               (let* ((start (+ base (* i 65536))))
                 (if (/= (lp_dp_ct_base entry 1) start) (dp_invalid)
                   (lp_dp_ct_copy1 entry (lp_dp_ct_sub_new 1 start (dp_nil)) start 0)))))
           (stored (lp_dp_ct_store dst 0 i value)))
      (lp_dp_ct_copy0 src dst base (+ i 1)))))

(defun lp_dp_ct_copy_extras ((src item) (dst item) (i i64) (count i64)) item
  (if (= i count) dst
    (let* ((slot (dp_length i))
           (stored (lp_dp_ct_link dst slot (lp_dp_ct_extra src slot))))
      (lp_dp_ct_copy_extras src dst (+ i 1) count))))

(defun lp_dp_ct_clone ((src item)) item
  (if (= (lp_dp_char_table_p src) 0) (dp_invalid)
    (let* ((slots (logand (dp_header src) 4095)))
      (if (< slots 68) (dp_invalid)
        (let* ((dst (dp_ct_allocate (dp_ct_type src) (dp_ct_root src 1) slots))
               (parent (lp_dp_ct_parent_set dst (dp_ct_parent src)))
               (table (lp_dp_ct_copy0 src dst 0 0))
               (ascii (dp_ct_write table 4 (lp_dp_ct_ascii_entry table))))
          (lp_dp_ct_copy_extras src table 0 (- slots 68)))))))

; Compare in source order. A user test may reenter Lisp and mutate the
; table. Keep only tagged objects across it and fetch the next slot anew.
(defun lp_dp_ct_match ((test item) (eqsym item) (value item) (first item)) i64
  (if (= test 0) (if (= (dp_ct_equal value first) 0) 0 1)
    (if (/= (lp_dp_eq test eqsym) 0) (lp_dp_eq value first)
      (if (= (dp_ct_invoke test value first) 0) 0 1))))

; A nonuniform first child cannot represent its parent. Later children
; still need compaction even when the parent can no longer collapse.
(defun lp_dp_ct_can_merge ((test item) (eqsym item) (i i64) (merge i64)
                           (value item) (first item)) i64
  (if (= i 0) (if (= (lp_dp_kind value) 33) 0 1)
    (if (= merge 0) 0 (lp_dp_ct_match test eqsym value first))))

(defun lp_dp_ct_fold3 ((table item) (test item) (eqsym item) (base i64)
                       (i i64) (first item) (merge i64)) item
  (if (= i 128) (if (= merge 1) first table)
    (let* ((entry (dp_sub_get table i))
           (value (if (/= (lp_dp_kind entry) 33) entry (dp_invalid)))
           (ok (lp_dp_ct_can_merge test eqsym i merge value first)))
      (lp_dp_ct_fold3 table test eqsym base (+ i 1) (if (= i 0) value first) ok))))

(defun lp_dp_ct_fold2 ((table item) (test item) (eqsym item) (base i64)
                       (i i64) (first item) (merge i64)) item
  (if (= i 32) (if (= merge 1) first table)
    (let* ((entry (dp_sub_get table i))
           (value (if (/= (lp_dp_kind entry) 33) entry
               (let* ((start (+ base (* i 128))))
                 (if (/= (lp_dp_ct_base entry 3) start) (dp_invalid)
                   (lp_dp_ct_store table 2 i
                     (lp_dp_ct_fold3 entry test eqsym start 0 (dp_nil) 1))))))
           (ok (lp_dp_ct_can_merge test eqsym i merge value first)))
      (lp_dp_ct_fold2 table test eqsym base (+ i 1) (if (= i 0) value first) ok))))

(defun lp_dp_ct_fold1 ((table item) (test item) (eqsym item) (base i64)
                       (i i64) (first item) (merge i64)) item
  (if (= i 16) (if (= merge 1) first table)
    (let* ((entry (dp_sub_get table i))
           (value (if (/= (lp_dp_kind entry) 33) entry
               (let* ((start (+ base (* i 4096))))
                 (if (/= (lp_dp_ct_base entry 2) start) (dp_invalid)
                   (lp_dp_ct_store table 1 i
                     (lp_dp_ct_fold2 entry test eqsym start 0 (dp_nil) 1))))))
           (ok (lp_dp_ct_can_merge test eqsym i merge value first)))
      (lp_dp_ct_fold1 table test eqsym base (+ i 1) (if (= i 0) value first) ok))))

(defun lp_dp_ct_compact ((table item) (test item) (eqsym item) (i i64)) item
  (if (= i 64)
      (let* ((cache (dp_ct_write table 4 (lp_dp_ct_ascii_entry table)))) (dp_nil))
    (let* ((entry (dp_ct_root table (+ 5 i)))
           (stored (if (/= (lp_dp_kind entry) 33) entry
                     (let* ((start (* i 65536)))
                       (if (/= (lp_dp_ct_base entry 1) start) (dp_invalid)
                         (lp_dp_ct_store table 0 i
                           (lp_dp_ct_fold1 entry test eqsym start 0 (dp_nil) 1)))))))
      (lp_dp_ct_compact table test eqsym (+ i 1)))))

(defun lp_dp_ct_optimize ((table item) (test item) (eqsym item)) item
  (if (= (lp_dp_char_table_p table) 0) (dp_bad_index 6 table)
    (lp_dp_ct_compact table test eqsym 0)))

; Split only partially overwritten blocks. A new child starts with its
; parent's old value in every slot, so its untouched neighbors survive.
(defun lp_dp_ct_child ((table item) (depth i64) (idx i64) (base i64) (unicode i64)) item
  (let* ((entry (if (= depth 0) (dp_ct_root table (+ 5 idx)) (dp_sub_get table idx)))
         (sub (if (= depth 2) (lp_dp_ct_resolve table idx entry unicode) entry)))
    (if (= (lp_dp_kind sub) 33)
        (if (= (lp_dp_ct_base sub (+ depth 1)) base) sub (dp_invalid))
      (let* ((fresh (lp_dp_ct_sub_new (+ depth 1) base sub)))
        (lp_dp_ct_store table depth idx fresh)))))

(defun lp_dp_ct_patch ((table item) (depth i64) (target i64) (c i64)
                       (value item) (unicode i64)) item
  (let* ((idx (if (= depth 0) (shr c 16)
                (if (= depth 1) (logand (shr c 12) 15)
                  (if (= depth 2) (logand (shr c 7) 31) (logand c 127))))))
    (if (= depth target) (lp_dp_ct_store table depth idx value)
      (let* ((base (- c (logand c (lp_dp_ct_mask (+ depth 1)))))
             (child (lp_dp_ct_child table depth idx base unicode)))
        (lp_dp_ct_patch child (+ depth 1) target c value unicode)))))

; Choose the largest aligned block wholly contained in the requested
; inclusive interval. A full-table write takes just 64 root stores.
(defun lp_dp_ct_blocks ((table item) (lo i64) (hi i64) (value item) (unicode i64)) item
  (if (> lo hi) value
    (let* ((span (- hi lo))
           (level (if (and (= (logand lo 65535) 0) (>= span 65535)) 0
                    (if (and (= (logand lo 4095) 0) (>= span 4095)) 1
                      (if (and (= (logand lo 127) 0) (>= span 127)) 2 3))))
           (step (if (= level 3) 1 (+ 1 (lp_dp_ct_mask (+ level 1)))))
           (stored (lp_dp_ct_patch table 0 level lo value unicode)))
      (lp_dp_ct_blocks table (+ lo step) hi value unicode))))

(defun lp_dp_ct_update ((table item) (lo i64) (hi i64) (value item)) item
  (if (or (= (lp_dp_char_table_p table) 0) (< (logand (dp_header table) 4095) 68)
          (< lo 0) (> lo 4194303) (< hi 0) (> hi 4194303)) (dp_invalid)
    (if (> lo hi) value
      (let* ((cached (if (and (< lo 128) (= lo hi)) (dp_ct_root table 4) (dp_nil))))
        (if (= (lp_dp_kind cached) 33)
            (if (= (lp_dp_ct_base cached 3) 0) (lp_dp_ct_store cached 3 lo value) (dp_invalid))
          (let* ((stored (lp_dp_ct_blocks table lo hi value (lp_dp_ct_unicode_p table)))
                 (cache (if (< lo 128) (dp_ct_write table 4 (lp_dp_ct_ascii_entry table)) (dp_nil))))
            stored))))))

; Range queries use local defaults, never inherited values. In lookup
; mode return the item itself. In scan mode return the tagged edge of
; the matching block, or nil at the first mismatch.
(defun lp_dp_ct_probe ((node item) (depth i64) (c i64) (fallback item)
                       (unicode i64) (dir i64) (wanted item)) item
  (let* ((mask (if (= depth 0) 4194303 (lp_dp_ct_mask depth)))
         (base (if (= depth 0) 0 (lp_dp_ct_base node depth)))
         (delta (- c base)))
    (if (or (< delta 0) (> delta mask)) (dp_invalid)
      (let* ((idx (if (= depth 0) (shr delta 16)
                    (if (= depth 1) (shr delta 12) (if (= depth 2) (shr delta 7) delta))))
             (raw (if (= depth 0) (dp_ct_root node (+ 5 idx)) (dp_sub_get node idx)))
             (entry (if (= depth 2) (lp_dp_ct_resolve node idx raw unicode) raw)))
        (if (= (lp_dp_kind entry) 33)
            (if (= depth 3) (dp_invalid)
              (lp_dp_ct_probe entry (+ depth 1) c fallback unicode dir wanted))
          (let* ((value (if (= entry 0) fallback entry)))
            (if (= dir 0) value
              (if (= (lp_dp_eq value wanted) 0) (dp_nil)
                (let* ((span (if (= depth 3) 0 (lp_dp_ct_mask (+ depth 1))))
                       (start (- c (logand c span))))
                  (dp_length (if (< dir 0) start (+ start span))))))))))))

(defun lp_dp_ct_local ((table item) (c i64)) item
  (lp_dp_ct_probe table 0 c (dp_ct_root table 1) (lp_dp_ct_unicode_p table) 0 (dp_nil)))

(defun lp_dp_ct_seek ((table item) (c i64) (limit i64) (dir i64) (wanted item)
                      (fallback item) (unicode i64)) i64
  (let* ((edge (lp_dp_ct_probe table 0 c fallback unicode dir wanted)))
    (if (= edge 0) (- c dir)
      (let* ((last (dp_fix edge)))
        (if (or (and (< dir 0) (<= last limit)) (and (> dir 0) (>= last limit))) limit
          (lp_dp_ct_seek table (+ last dir) limit dir wanted fallback unicode))))))

(defun lp_dp_ct_limit ((table item) (c i64) (bound i64) (dir i64) (value item)) i64
  (let* ((limit (if (< bound 0) (if (< dir 0) 0 4194303)
                  (if (> bound 4194303) 4194303 bound))))
    (if (or (< c 0) (> c 4194303) (and (/= dir 1) (/= dir -1))) (dp_invalid)
      (if (or (and (< dir 0) (>= limit c)) (and (> dir 0) (<= limit c))) limit
        (lp_dp_ct_seek table c limit dir value (dp_ct_root table 1) (lp_dp_ct_unicode_p table))))))

(defun lp_dp_ct_query ((table item) (range item)) item
  (if (= (lp_dp_char_table_p table) 0) (dp_bad_index 6 table)
    (if (= range 0) (dp_ct_root table 1)
      (if (/= (lp_dp_characterp range) 0)
          (lp_dp_ct_find table (dp_fix range) table 0 1 (dp_nil))
        (if (= (lp_dp_consp range) 0) (dp_ct_bad_query)
          (let* ((a (dp_first range)) (b (dp_rest range)))
            (if (= (lp_dp_characterp a) 0) (dp_bad_index 2 a)
              (if (= (lp_dp_characterp b) 0) (dp_bad_index 2 b)
                (lp_dp_ct_local table (dp_fix a))))))))))

; A nil range changes the default only. A t range replaces all explicitly
; indexed blocks and the ASCII cache without touching the default.
(defun lp_dp_ct_assign ((table item) (range item) (value item)) item
  (if (= (lp_dp_char_table_p table) 0) (dp_bad_index 6 table)
    (if (/= (lp_dp_eq range (dp_true)) 0) (lp_dp_ct_update table 0 4194303 value)
      (if (= range 0) (dp_ct_write table 1 value)
        (if (/= (lp_dp_characterp range) 0)
            (lp_dp_ct_update table (dp_fix range) (dp_fix range) value)
          (if (= (lp_dp_consp range) 0) (dp_ct_bad_range)
            (let* ((a (dp_first range)) (b (dp_rest range)))
              (if (= (lp_dp_characterp a) 0) (dp_bad_index 2 a)
                (if (= (lp_dp_characterp b) 0) (dp_bad_index 2 b)
                  (lp_dp_ct_update table (dp_fix a) (dp_fix b) value))))))))))

; Coalesce adjacent equal values without enumerating uniform blocks one
; character at a time. Read the first differing block again after a call,
; since a visitor can change the table or replace its parent.
(defun lp_dp_ct_scan ((table item) (range item) (pos i64) (start i64) (prior item)) item
  (if (> pos 4194303)
      (let* ((a (dp_set_first range (dp_length start)))
             (b (dp_set_rest range (dp_length 4194303)))) prior)
    (let* ((reset (dp_set_rest range (dp_length 4194303)))
           (value (lp_dp_ct_find table pos table 0 1 range))
           (next (+ 1 (dp_fix (dp_rest range)))))
      (if (or (<= next pos) (> next 4194304)) (dp_invalid)
        (if (= prior 0) (lp_dp_ct_scan table range next pos value)
          (if (/= (lp_dp_eq prior value) 0) (lp_dp_ct_scan table range next start prior)
            (let* ((a (dp_set_first range (dp_length start)))
                   (b (dp_set_rest range (dp_length (- pos 1))))) prior)))))))

(defun lp_dp_ct_next ((table item) (range item) (pos i64)) item
  (if (or (< pos 0) (> pos 4194304) (= (lp_dp_consp range) 0)) (dp_invalid)
    (if (= pos 4194304) (dp_nil) (lp_dp_ct_scan table range pos pos (dp_nil)))))

; The C callback consumes raw values. Only the Lisp path decodes the
; index in a run-length Unicode property table using extra slot four.
(defun lp_dp_ct_lisp_value ((table item) (value item)) item
  (if (and (/= (lp_dp_ct_unicode_p table) 0)
           (= (lp_dp_ct_extra table (dp_length 1)) (dp_length 0))
           (/= (lp_dp_fixnump value) 0) (>= (dp_fix value) 0))
      (let* ((values (lp_dp_ct_extra table (dp_length 4))))
        (if (and (/= (lp_dp_vectorp values) 0) (< (dp_fix value) (dp_header values)))
            (dp_vector_entry values (dp_fix value)) value))
    value))

; Property lookup can load Lisp, run GC and replace registry entries.
; The successful load path rereads the original pair. A failed lookup
; must consult the current registry again for the public fallback.
(defun lp_dp_uc_pair ((prop item)) item
  (let* ((alist (dp_uc_registry)))
    (lp_dp_walk 3 prop alist alist alist 2 0)))

(defun lp_dp_uc_prepare ((table item)) item
  (if (or (= (lp_dp_char_table_p table) 0) (= (lp_dp_ct_unicode_p table) 0)) (dp_nil)
    (let* ((decoder (lp_dp_ct_extra table (dp_length 1))))
      (if (or (= decoder 0) (= decoder (dp_length 0)))
          (let* ((cache (dp_ct_write table 4 (lp_dp_ct_ascii_entry table)))) table)
        (dp_nil)))))

(defun lp_dp_uc_lookup ((prop item)) item
  (let* ((pair (lp_dp_uc_pair prop)))
    (if (= pair 0) (dp_nil)
      (let* ((entry (dp_rest pair)))
        (if (= (lp_dp_stringp entry) 0) (lp_dp_uc_prepare entry)
          (if (= (dp_uc_load entry) 0) (dp_nil)
            (lp_dp_uc_prepare (dp_rest pair))))))))

(defun lp_dp_uc_table ((prop item)) item
  (let* ((table (lp_dp_uc_lookup prop)))
    (if (= table 0) (lp_dp_cdr (lp_dp_uc_pair prop)) table)))

(defun lp_dp_uc_read ((table item) (c i64)) item
  (lp_dp_ct_lisp_value table (lp_dp_ct_find table c table 0 1 (dp_nil))))

(defun lp_dp_uc_find ((values item) (value item) (i i64) (count i64)) i64
  (if (= i count) i
    (if (/= (lp_dp_eq value (dp_vector_entry values i)) 0) i
      (lp_dp_uc_find values value (+ i 1) count))))

; The numeric encoder appends the newly assigned index, as in chartab.c.
; Publish only after checking the fresh vector and its exact length.
(defun lp_dp_uc_index ((table item) (value item) (numeric i64)) item
  (if (and (= numeric 1) (= (lp_dp_fixnump value) 0)) (dp_bad_length 1 value)
    (let* ((values (lp_dp_ct_extra table (dp_length 4))))
      (if (= (lp_dp_vectorp values) 0) (dp_uc_bad_table)
        (let* ((count (dp_header values)))
          (if (or (< count 0) (> count 2147483647)) (dp_uc_bad_table)
            (let* ((i (lp_dp_uc_find values value 0 count)) (index (dp_length i)))
              (if (< i count) index
                (if (= numeric 0) (dp_uc_bad_value value)
                  (let* ((fresh (dp_uc_append values index)))
                    (if (or (= (lp_dp_vectorp fresh) 0) (/= (dp_header fresh) (+ count 1))
                            (/= (lp_dp_ct_extra table (dp_length 4)) values))
                        (dp_uc_bad_table)
                      (let* ((saved (lp_dp_ct_link table (dp_length 4) fresh))) index))))))))))))

(defun lp_dp_uc_encode ((table item) (value item)) item
  (let* ((encoder (lp_dp_ct_extra table (dp_length 2))))
    (if (= encoder (dp_length 0))
        (if (or (= value 0) (/= (lp_dp_characterp value) 0)) value (dp_bad_index 0 value))
      (if (= encoder (dp_length 1)) (lp_dp_uc_index table value 0)
        (if (= encoder (dp_length 2)) (lp_dp_uc_index table value 1) value)))))

(defun lp_dp_uc_access ((table item) (ch item) (value item) (write i64)) item
  (if (= (lp_dp_char_table_p table) 0) (dp_bad_index 6 table)
    (if (= (lp_dp_characterp ch) 0) (dp_bad_index 2 ch)
      (if (= (lp_dp_ct_unicode_p table) 0) (dp_uc_bad_table)
        (if (= write 0) (lp_dp_uc_read table (dp_fix ch))
          (let* ((encoded (lp_dp_uc_encode table value))
                 (stored (lp_dp_ct_update table (dp_fix ch) (dp_fix ch) encoded)))
            (dp_nil)))))))

; Charset ranges use unsigned 32-bit code points, not Emacs character
; numbers. Preserve the host's narrowing before clipping each endpoint.
(defun lp_dp_cs_limit ((value item) (bound i64) (upper i64)) i64
  (if (= value 0) bound
    (if (or (= (lp_dp_fixnump value) 0) (< (dp_fix value) 0)) (dp_bad_index 7 value)
      (let* ((code (logand (dp_fix value) 4294967295)))
        (if (if (= upper 0) (< code bound) (> code bound)) bound code)))))

(defun lp_dp_cs_map ((fn item) (charset item) (arg item) (from item) (to item)) item
  (let* ((id (if (= (lp_dp_symbolp charset) 0) -1 (dp_cs_lookup charset))))
    (if (< id 0) (dp_bad_index 8 charset)
      (let* ((lo (lp_dp_cs_limit from (dp_cs_min id) 0))
             (hi (lp_dp_cs_limit to (dp_cs_max id) 1)))
        (dp_cs_dispatch fn arg id lo hi)))))

; Charset encoders use explicit leaves only. Unlike ordinary character
; tables, a uniform non-leaf value, parent or default confers no membership.
; Return the leaf or a tagged cursor immediately past a missing block.
(defun lp_dp_cs_segment ((table item) (c i64) (depth i64)) item
  (let* ((base (if (= depth 0) 0 (lp_dp_ct_base table depth)))
         (offset (- c base)))
    (if (or (< offset 0) (and (> depth 0) (> offset (lp_dp_ct_mask depth)))) (dp_invalid)
      (if (= depth 3) table
        (let* ((entry (if (= depth 0) (dp_ct_root table (+ 5 (shr c 16)))
                        (dp_sub_get table (if (= depth 1) (shr offset 12) (shr offset 7))))))
          (if (= (lp_dp_kind entry) 33) (lp_dp_cs_segment entry c (+ depth 1))
            (let* ((mask (lp_dp_ct_mask (+ depth 1))))
              (dp_length (+ 1 (+ c (- mask (logand c mask))))))))))))

(defun lp_dp_cs_member ((leaf item) (c i64) (id i64) (lo i64) (hi i64)) i64
  (if (= (dp_sub_get leaf (logand c 127)) 0) 0
    (if (= id -1) 1
      (let* ((code (dp_cs_encode id c))) (if (and (>= code lo) (<= code hi)) 1 0)))))

(defun lp_dp_cs_edge ((leaf item) (c i64) (stop i64) (id i64) (lo i64) (hi i64) (state i64)) i64
  (if (>= c stop) stop
    (if (/= (lp_dp_cs_member leaf c id lo hi) state) c
      (lp_dp_cs_edge leaf (+ c 1) stop id lo hi state))))

(defun lp_dp_cs_yield ((range item) (start i64) (end i64)) i64
  (let* ((a (dp_set_first range (dp_length start)))
         (b (dp_set_rest range (dp_length (- end 1))))) end))

; The callback receives a cons even for an isolated character. Retain
; only the next cursor across calls, reacquiring the leaf on reentry.
(defun lp_dp_cs_scan ((table item) (range item) (pos i64) (id i64)
                      (lo i64) (hi i64) (start i64)) i64
  (if (= pos 4194304) (if (< start 0) -1 (lp_dp_cs_yield range start pos))
    (let* ((leaf (lp_dp_cs_segment table pos 0))
           (gap (lp_dp_fixnump leaf))
           (state (if (/= gap 0) 0 (lp_dp_cs_member leaf pos id lo hi))))
      (if (and (>= start 0) (= state 0)) (lp_dp_cs_yield range start pos)
        (let* ((stop (+ pos (- 128 (logand pos 127))))
               (next (if (/= gap 0) (dp_fix leaf)
                       (lp_dp_cs_edge leaf (+ pos 1) stop id lo hi state)))
               (first (if (and (< start 0) (= state 1)) pos start)))
          (if (or (<= next pos) (> next 4194304)) (dp_invalid)
            (lp_dp_cs_scan table range next id lo hi first)))))))

(defun lp_dp_cs_next ((table item) (range item) (pos i64) (id i64) (lo i64) (hi i64)) i64
  (if (or (= (lp_dp_consp range) 0) (< pos 0) (> pos 4194304) (< id -1)
          (< lo 0) (> lo 4294967295) (< hi 0) (> hi 4294967295))
      (dp_invalid)
    (lp_dp_cs_scan table range pos id lo hi -1)))

; Window access modes mirror decode_any_window, decode_valid_window
; and decode_live_window. A deleted window still has the window tag.
(defun lp_dp_win_predicate ((obj item) (mode i64)) item
  (if (= (lp_dp_windowp obj) 0) (dp_nil)
    (let* ((contents (dp_win_item obj 80)))
      (if (if (= mode 1) (/= contents 0) (/= (lp_dp_bufferp contents) 0))
          (dp_true) (dp_nil)))))

(defun lp_dp_win_decode ((obj item) (mode i64)) item
  (if (= obj 0) (dp_win_selected 0)
    (if (if (= mode 0) (/= (lp_dp_windowp obj) 0)
          (/= (lp_dp_win_predicate obj mode) 0)) obj (dp_win_error mode obj))))

(defun lp_dp_win_mini ((obj item)) item
  (if (/= (logand (dp_win_number (lp_dp_win_decode obj 1) 516) 1) 0)
      (dp_true) (dp_nil)))

(defun lp_dp_win_child ((obj item) (kind i64)) item
  (let* ((w (lp_dp_win_decode obj (if (= kind 0) 0 1)))
         (contents (dp_win_item w 80)))
    (if (= kind 0) (if (/= (lp_dp_bufferp contents) 0) contents (dp_nil))
      (if (and (/= (lp_dp_windowp contents) 0)
               (= (logand (dp_win_number w 516) 2) (if (= kind 1) 0 2)))
          contents (dp_nil)))))

(defun lp_dp_win_normal ((obj item) (horizontal item)) item
  (dp_win_item (lp_dp_win_decode obj 1) (if (= horizontal 0) 40 48)))

; Match assq_no_quit for well-formed parameter lists. Stop on a broken
; or circular list rather than following an unchecked cdr indefinitely.
(defun lp_dp_win_lookup ((key item) (tail item) (slow item) (step i64) (limit i64)) item
  (if (= (lp_dp_consp tail) 0) (dp_nil)
    (let* ((pair (dp_first tail)))
      (if (and (/= (lp_dp_consp pair) 0) (/= (lp_dp_eq (dp_first pair) key) 0)) (dp_rest pair)
        (let* ((next (dp_rest tail)) (n (+ step 1)))
          (if (= next slow) (dp_nil)
            (if (= n limit) (lp_dp_win_lookup key next next 0 (+ limit limit))
              (lp_dp_win_lookup key next slow n limit))))))))

(defun lp_dp_win_parameter ((obj item) (key item)) item
  (let* ((params (dp_win_item (lp_dp_win_decode obj 0) 200)))
    (lp_dp_win_lookup key params params 0 1)))

; On the pinned NS target, frame slots 1..25 are traced. A terminal
; pointer is used only as a liveness test and never enters an item.
(defun lp_dp_fr_p ((obj item)) i64 (if (= (lp_dp_kind obj) 10) 1 0))

(defun lp_dp_fr_check ((x item) (live i64)) item
  (if (or (= (lp_dp_fr_p x) 0) (and (/= live 0) (= (dp_fr_live x) 0)))
      (dp_fr_error live x) x))

(defun lp_dp_fr_decode ((obj item) (live i64)) item
  (lp_dp_fr_check (if (= obj 0) (dp_fr_global 0) obj) live))

(defun lp_dp_fr_method ((frame item)) i64
  (logand (shr (dp_fr_num frame 272) 24) 15))

(defun lp_dp_fr_predicate ((obj item) (live i64)) item
  (if (or (= (lp_dp_fr_p obj) 0) (and (/= live 0) (= (dp_fr_live obj) 0))) (dp_nil)
    (let* ((method (lp_dp_fr_method obj)))
      (if (< method 2) (dp_true)
        (if (> method 8) (dp_invalid) (dp_fr_symbol method))))))

(defun lp_dp_fr_system ((obj item)) item
  (let* ((type (lp_dp_fr_predicate (lp_dp_fr_decode obj 0) 0)))
    (if (= type (dp_true)) (dp_nil) type)))

(defun lp_dp_fr_visible ((obj item)) item
  (let* ((bits (dp_fr_num (lp_dp_fr_check obj 1) 272)))
    (if (/= (logand bits 2048) 0) (dp_true)
      (if (/= (logand bits 4096) 0) (dp_fr_symbol 9) (dp_nil)))))

(defun lp_dp_fr_id ((obj item)) item
  (let* ((id (dp_fr_num (lp_dp_fr_decode obj 1) 224)))
    (if (= id 0) (dp_nil) (dp_length id))))

(defun lp_dp_fr_from ((obj item)) item
  (if (/= (lp_dp_win_predicate obj 1) 0) (dp_win_item obj 8)
    (lp_dp_fr_decode obj 1)))

; Follow strict ancestors. A nil target requests the root itself.
(defun lp_dp_fr_walk ((cursor item) (target item) (slow item) (step i64) (limit i64)) item
  (let* ((parent (dp_fr_item cursor 32)) (n (+ step 1)))
    (if (= parent 0) (if (= target 0) cursor (dp_nil))
      (if (= parent target) (dp_true)
        (if (= parent slow) (dp_invalid)
          (if (= n limit) (lp_dp_fr_walk parent target parent 0 (+ limit limit))
            (lp_dp_fr_walk parent target slow n limit)))))))

(defun lp_dp_fr_root ((x item)) item
  (let* ((frame (lp_dp_fr_decode x 1))) (lp_dp_fr_walk frame (dp_nil) frame 0 1)))

(defun lp_dp_fr_ancestor ((a item) (d item)) item
  (let* ((ancestor (lp_dp_fr_decode a 1)) (child (lp_dp_fr_decode d 1)))
    (lp_dp_fr_walk child ancestor child 0 1)))

(defun lp_dp_fr_leaf ((window item) (slow item) (step i64) (limit i64)) item
  (let* ((child (dp_win_item window 80)) (n (+ step 1)))
    (if (= (lp_dp_windowp child) 0) window
      (if (= child slow) (dp_invalid)
        (if (= n limit) (lp_dp_fr_leaf child child 0 (+ limit limit))
          (lp_dp_fr_leaf child slow n limit))))))

(defun lp_dp_fr_first ((obj item)) item
  (let* ((window (dp_fr_item (lp_dp_fr_from obj) 56)))
    (lp_dp_fr_leaf window window 0 1)))

; frame-list preserves order and omits tooltips. visible-frame-list
; prepends each visible frame, including visible tooltips.
(defun lp_dp_fr_collect ((tail item) (visible i64) (head item) (last item)
                         (slow item) (step i64) (limit i64)) item
  (if (= (lp_dp_consp tail) 0) head
    (let* ((frame (dp_first tail)) (bits (dp_fr_num frame 272))
           (include (if (= visible 0) (= (logand bits 1073741824) 0) (/= (logand bits 2048) 0)))
           (entry (if include (dp_new_pair frame (if (= visible 0) (dp_nil) head)) (dp_nil)))
           (linked (if (and include (= visible 0) (/= last 0)) (dp_set_rest last entry) (dp_nil)))
           (first (if (and include (or (/= visible 0) (= head 0))) entry head))
           (final (if include entry last)) (next (dp_rest tail)) (n (+ step 1)))
      (if (= slow next) (dp_invalid)
        (if (= n limit) (lp_dp_fr_collect next visible first final next 0 (+ limit limit))
          (lp_dp_fr_collect next visible first final slow n limit))))))

(defun lp_dp_fr_list ((visible i64)) item
  (let* ((frames (dp_fr_global 2)))
    (lp_dp_fr_collect frames visible (dp_nil) (dp_nil) frames 0 1)))

(defun lp_dp_fr_size ((obj item) (gui i64) (tty i64)) item
  (let* ((frame (lp_dp_fr_decode obj 0)))
    (dp_signed_index (if (= (lp_dp_fr_method frame) 5) (dp_fr_num frame gui)
                       (if (= tty 0) 1 (dp_fr_num frame tty))))))

(defun lp_dp_fr_scroll ((obj item) (offset i64) (mask i64)) item
  (let* ((frame (lp_dp_fr_decode obj 0)))
    (dp_signed_index (if (= (logand (dp_fr_num frame 272) mask) 0) 0 (dp_fr_num frame offset)))))

(defun lp_dp_fr_fringe ((obj item)) item
  (let* ((frame (lp_dp_fr_decode obj 0)))
    (dp_signed_index (+ (dp_fr_num frame 444) (dp_fr_num frame 448)))))

(defun lp_dp_fr_border ((obj item) (child i64)) item
  (let* ((frame (lp_dp_fr_decode obj 0)) (width (dp_fr_num frame 428)))
    (dp_signed_index (if (and (>= width 0) (or (/= child 0) (/= (dp_fr_item frame 32) 0)))
                         width (dp_fr_num frame 432)))))

(defun lp_dp_fr_position ((obj item)) item
  (let* ((frame (lp_dp_fr_decode obj 1)))
    (dp_new_pair (dp_signed_index (dp_fr_num frame 408)) (dp_signed_index (dp_fr_num frame 412)))))

; Process records are borrowed only for the duration of a checked
; operation. Refresh may allocate, so reload status after it returns.
(defun lp_dp_proc_check ((proc item)) item
  (if (= (lp_dp_processp proc) 0) (dp_bad_index 9 proc) proc))

(defun lp_dp_proc_id ((proc item)) item
  (let* ((pid (dp_proc_pid proc)))
    (if (= pid 0) (dp_nil) (dp_signed_index pid))))

(defun lp_dp_proc_exit ((proc item)) item
  (let* ((ready (if (= (logand (dp_proc_flags proc) 32) 0) proc (dp_proc_refresh proc)))
         (status (dp_proc_item ready 96)))
    (if (= (lp_dp_consp status) 0) (dp_length 0)
      (let* ((tail (dp_rest status)))
        (if (= (lp_dp_consp tail) 0) (dp_invalid) (dp_first tail))))))

(defun lp_dp_proc_plist ((proc item) (plist item)) item
  (if (or (= plist 0) (/= (lp_dp_consp plist) 0))
      (dp_proc_store proc plist) (dp_bad_list plist)))

(defun lp_dp_proc_coding ((proc item)) item
  (dp_new_pair (dp_proc_item proc 104) (dp_proc_item proc 120)))

; Registry operations preserve order and return the first matching
; association. Only list construction allocates a new spine.
(defun lp_dp_proc_scan ((tail item) (mode i64) (key item) (head item) (last item)
                        (slow item) (step i64) (limit i64)) item
  (if (= tail 0) head
    (if (= (lp_dp_consp tail) 0) (dp_bad_list tail)
      (let* ((pair (dp_first tail)) (proc (lp_dp_cdr pair))
             (hit (if (= mode 1)
                      (if (and (/= (lp_dp_consp pair) 0) (/= (lp_dp_stringp (dp_first pair)) 0))
                          (lp_dp_string_equal key (dp_first pair)) (dp_nil))
                    (if (= mode 2)
                        (if (/= (lp_dp_eq key (dp_proc_item (lp_dp_proc_check proc) 56)) 0)
                            (dp_true) (dp_nil))
                      (dp_nil)))))
        (if (/= hit 0) proc
          (let* ((cell (if (= mode 0) (dp_new_pair proc (dp_nil)) (dp_nil)))
                 (link (if (= last 0) (dp_nil) (dp_set_rest last cell)))
                 (out (if (= head 0) cell head))
                 (next (dp_rest tail)) (n (+ step 1)))
            (if (= next slow) (dp_cycle next)
              (if (= n limit) (lp_dp_proc_scan next mode key out cell next 0 (+ limit limit))
                (lp_dp_proc_scan next mode key out cell slow n limit)))))))))

(defun lp_dp_proc_registry ((mode i64) (key item)) item
  (let* ((alist (dp_proc_registry)))
    (lp_dp_proc_scan alist mode key (dp_nil) (dp_nil) alist 0 1)))

(defun lp_dp_proc_named ((name item)) item
  (if (/= (lp_dp_processp name) 0) name
    (if (= (lp_dp_stringp name) 0) (dp_bad_length 2 name)
      (lp_dp_proc_registry 1 name))))

(defun lp_dp_proc_buffer ((buffer item)) item
  (if (= buffer 0) (dp_nil)
    (let* ((buf (dp_proc_buffer buffer)))
      (if (= buf 0) (dp_nil) (lp_dp_proc_registry 2 buf)))))

; Buffer names are compared without properties. For a weak marker link,
; compare addresses inside the ABI and return only a rooted buffer item.
(defun lp_dp_buf_decode ((buffer item)) item
  (if (= buffer 0) (dp_buf_current)
    (if (= (lp_dp_bufferp buffer) 0) (dp_bad_index 10 buffer) buffer)))

(defun lp_dp_buf_live ((obj item)) item
  (if (and (/= (lp_dp_bufferp obj) 0) (/= (dp_buf_item obj 8) 0)) (dp_true) (dp_nil)))

(defun lp_dp_buf_scan ((tail item) (key item) (weak i64) (slow item) (step i64) (limit i64)) item
  (if (= (lp_dp_consp tail) 0) (dp_nil)
    (let* ((pair (dp_first tail)) (buffer (lp_dp_cdr pair))
           (matches (if (= weak 0) (lp_dp_string_equal (lp_dp_car pair) key)
                      (if (and (/= (lp_dp_bufferp buffer) 0) (/= (dp_buf_matches key buffer) 0))
                          (lp_dp_buf_live buffer) (dp_nil)))))
      (if (/= matches 0) buffer
        (let* ((next (dp_rest tail)) (n (+ step 1)))
          (if (= next slow) (dp_cycle next)
            (if (= n limit) (lp_dp_buf_scan next key weak next 0 (+ limit limit))
              (lp_dp_buf_scan next key weak slow n limit))))))))

(defun lp_dp_buf_lookup ((arg item)) item
  (if (/= (lp_dp_bufferp arg) 0) arg
    (if (= (lp_dp_stringp arg) 0) (dp_bad_length 2 arg)
      (let* ((registry (dp_buf_registry)))
        (lp_dp_buf_scan registry arg 0 registry 0 1)))))

(defun lp_dp_buf_modified ((buffer item)) item
  (let* ((tick (dp_buf_text buffer 48)))
    (if (< (dp_buf_text buffer 64) tick)
        (if (= (dp_buf_num buffer 912) tick) (dp_buf_autosaved) (dp_true))
      (dp_nil))))

(defun lp_dp_buf_at ((buffer item) (offset i64)) item
  (if (= (dp_buf_num buffer 768) (dp_buf_num buffer offset)) (dp_true) (dp_nil)))

(defun lp_dp_buf_marker ((buffer item) (offset i64)) item
  (if (and (/= offset 768) (/= offset 784) (/= offset 800)) (dp_invalid)
    (let* ((pos (dp_buf_num buffer offset)) (bytepos (dp_buf_num buffer (+ offset 8)))
           (end (dp_buf_text buffer 16)) (bytes (dp_buf_text buffer 32)))
      (if (or (< pos 1) (> pos end) (< bytepos pos) (> bytepos bytes)
              (and (= pos 1) (/= bytepos 1)) (and (= pos end) (/= bytepos bytes))
              (> (- bytepos pos) (- bytes end))) (dp_invalid)
        (lp_dp_mk_build buffer pos bytepos)))))

(defun lp_dp_mk_check ((marker item)) item
  (if (= (lp_dp_markerp marker) 0) (dp_bad_index 11 marker) marker))

(defun lp_dp_mk_buffer ((marker item)) item
  (if (= (dp_mk_attached marker) 0) (dp_nil)
    (let* ((current (dp_buf_current)))
      (if (/= (dp_buf_matches marker current) 0)
          (if (/= (lp_dp_buf_live current) 0) current (dp_nil))
        (let* ((registry (dp_buf_registry)))
          (lp_dp_buf_scan registry marker 1 registry 0 1))))))

(defun lp_dp_mk_position ((marker item)) item
  (let* ((checked (lp_dp_mk_check marker)))
    (if (= (dp_mk_attached checked) 0) (dp_nil) (dp_signed_index (dp_mk_position checked)))))

(defun lp_dp_mk_copy ((marker item) (type item)) item
  (if (and (/= marker 0) (= (lp_dp_fixnump marker) 0) (= (lp_dp_markerp marker) 0))
      (dp_bad_index 12 marker)
    (let* ((fresh (lp_dp_pv_new 5 0 5 3))
           (owner (if (/= (lp_dp_markerp marker) 0) (lp_dp_mk_buffer marker) (dp_nil)))
           ; A missing weak owner must never default to the current buffer.
           (moved (if (or (/= owner 0) (/= (lp_dp_fixnump marker) 0))
                      (lp_dp_mk_move fresh marker owner 0) fresh))
           (flag (dp_mk_set fresh type)))
      fresh)))

; Indirect buffers own distinct marker references but share a chain.
(defun lp_dp_mk_root ((buffer item)) item
  (let* ((parent (dp_buf_parent buffer)))
    (if (= parent 0) buffer parent)))

(defun lp_dp_mk_neighbor ((buffer item) (next item)) i64
  (if (= next 0) 1
    (let* ((owner (lp_dp_mk_buffer next)))
      (if (and (/= owner 0) (= (lp_dp_mk_root owner) (lp_dp_mk_root buffer))) 1 0))))

; Scan before changing either link. No callback, allocation or polling
; can invalidate a predecessor between the search and the splice.
(defun lp_dp_mk_unlink ((buffer item) (marker item) (prev item) (tail item)
                        (slow item) (step i64) (limit i64)) item
  (if (= tail 0) (dp_invalid)
    (let* ((next (dp_mk_next tail)) (n (+ step 1)))
      (if (or (= next tail) (= next slow) (and (/= next 0) (= next prev))) (dp_invalid)
        (if (= tail marker)
            (if (and (= prev 0) (= (lp_dp_mk_neighbor buffer next) 0)) (dp_invalid)
              (dp_mk_cut buffer marker prev))
          (if (= n limit) (lp_dp_mk_unlink buffer marker tail next next 0 (+ limit limit))
            (lp_dp_mk_unlink buffer marker tail next slow n limit)))))))

(defun lp_dp_mk_detach ((marker item)) item
  (if (= (dp_mk_attached marker) 0) marker
    (let* ((buffer (lp_dp_mk_buffer marker)))
      (if (= buffer 0) (dp_invalid)
        (let* ((head (dp_mk_head buffer)))
          (lp_dp_mk_unlink buffer marker (dp_nil) head head 0 1))))))

(defun lp_dp_mk_attach ((marker item) (buffer item) (pos i64) (bytepos i64)) item
  (let* ((end (dp_buf_text buffer 16)) (bytes (dp_buf_text buffer 32)))
    (if (or (< pos 1) (> pos end) (< bytepos pos) (> bytepos bytes)
            (and (= pos 1) (/= bytepos 1)) (and (= pos end) (/= bytepos bytes))
            (> (- bytepos pos) (- bytes end))) (dp_invalid)
      (let* ((removed (if (= (dp_buf_matches marker buffer) 0) (lp_dp_mk_detach marker) marker)))
        (dp_mk_place buffer marker pos bytepos)))))

(defun lp_dp_mk_build ((buffer item) (pos i64) (bytepos i64)) item
  (if (= (lp_dp_buf_live buffer) 0) (dp_invalid)
    (lp_dp_mk_attach (lp_dp_pv_new 5 0 5 3) buffer pos bytepos)))

(defun lp_dp_mk_clip ((n i64) (lo i64) (hi i64)) i64
  (if (< n lo) lo (if (> n hi) hi n)))

(defun lp_dp_mk_both ((obj item) (arg item) (pos i64) (bytepos i64) (restricted i64)) item
  (let* ((buffer (lp_dp_buf_decode arg)) (marker (lp_dp_mk_check obj)))
    (if (= (lp_dp_buf_live buffer) 0) (lp_dp_mk_detach marker)
      (if (= restricted 0) (lp_dp_mk_attach marker buffer pos bytepos)
        (lp_dp_mk_attach marker buffer
          (lp_dp_mk_clip pos (dp_buf_num buffer 784) (dp_buf_num buffer 800))
          (lp_dp_mk_clip bytepos (dp_buf_num buffer 792) (dp_buf_num buffer 808)))))))

; Only reuse a byte coordinate when the source has the same buffer.
; The same-owner fast path also preserves positions outside narrowing.
(defun lp_dp_mk_move ((obj item) (position item) (arg item) (restricted i64)) item
  (let* ((buffer (lp_dp_buf_decode arg)) (marker (lp_dp_mk_check obj))
         (source (lp_dp_markerp position)))
    (if (or (= position 0) (and (/= source 0) (= (dp_mk_attached position) 0))
            (= (lp_dp_buf_live buffer) 0)) (lp_dp_mk_detach marker)
      (if (and (= source 0) (= (lp_dp_fixnump position) 0)) (dp_bad_index 12 position)
        (let* ((same (and (/= source 0) (/= (dp_buf_matches position buffer) 0)))
               (raw (if (= source 0) (dp_fix position) (dp_mk_position position))))
          (if (and same (/= (dp_buf_matches marker buffer) 0))
              (lp_dp_mk_attach marker buffer raw (dp_mk_byte position))
            (let* ((lo (if (= restricted 0) 1 (dp_buf_num buffer 784)))
                   (hi (if (= restricted 0) (dp_buf_text buffer 16) (dp_buf_num buffer 800)))
                   (pos (lp_dp_mk_clip raw lo hi))
                   (bytepos (if same
                              (lp_dp_mk_clip (dp_mk_byte position)
                                (if (= restricted 0) 1 (dp_buf_num buffer 792))
                                (if (= restricted 0) (dp_buf_text buffer 32) (dp_buf_num buffer 808)))
                              (dp_mk_convert buffer pos))))
              (lp_dp_mk_attach marker buffer pos bytepos))))))))

(defun lp_dp_mk_coord ((marker item) (byte i64)) i64
  (if (= (dp_mk_attached marker) 0) (dp_mk_error)
    (if (= byte 0) (dp_mk_position marker) (dp_mk_byte marker))))

; 256 free lists cover 16-byte slots through the overflow bin.
; A split needs space for both the new header and the next link.
(defun lp_dp_pool_index ((bytes i64)) i64
  (if (or (< bytes 16) (> bytes 4088) (/= (logand bytes 7) 0)) (dp_invalid)
    (if (>= bytes 2056) 255 (shr (- bytes 16) 3))))

(defun lp_dp_pool_remainder ((bytes i64) (need i64)) i64
  (if (or (< need 16) (> need 2040) (/= (logand need 7) 0)
          (< bytes need) (> bytes 4088) (/= (logand bytes 7) 0)) (dp_invalid)
    (let* ((rest (- bytes need)))
      (if (and (> rest 0) (< rest 16)) (dp_invalid) rest))))

(defun lp_dp_pool_scan ((index i64)) i64
  (if (= index 256) index
    (if (/= (dp_pool_present index) 0) index
      (lp_dp_pool_scan (+ index 1)))))

(defun lp_dp_pool_pick ((need i64)) i64
  (if (> need 2040) (dp_invalid)
    (let* ((exact (lp_dp_pool_index need)))
      (if (/= (dp_pool_present exact) 0) exact
        (let* ((hint (dp_pool_hint)) (first (+ exact 2)))
          (if (or (< hint 0) (> hint 256)) (dp_invalid)
            (lp_dp_pool_scan (if (> hint first) hint first))))))))

; The pinned 64-bit layout reserves one header word and one additional
; link for large objects. Check before shifting or adding either word.
(defun lp_dp_vec_storage ((n i64) (clear i64)) item
  (if (or (< n 0) (< clear 0) (> clear 1)) (dp_invalid)
    (if (= n 0) (dp_vec_empty)
      (if (> n 1152921504606846973) (dp_vec_oom)
        (let* ((bytes (+ 8 (* n 8))) (large (if (> bytes 2040) 1 0)))
          (dp_vec_storage n bytes clear large))))))

; The traced length and the untraced remainder have independent 12-bit
; fields. Require every traced word to be cleared before publication.
(defun lp_dp_pv_new ((words i64) (traced i64) (clear i64) (kind i64)) item
  (if (or (< words 1) (> words 8190) (< traced 0) (> traced 4095)
          (< clear traced) (> clear words) (< kind 0) (> kind 35)) (dp_invalid)
    (let* ((rest (- words traced)))
      (if (> rest 4095) (dp_invalid)
        (let* ((header (+ 4611686018427387904
                          (+ (* kind 16777216) (+ (* rest 4096) traced)))))
          (dp_pv_allocate words clear header))))))

(defun lp_dp_vec_count ((count i64) (record i64)) i64
  (if (or (< count record) (> count 2305843009213693951)) (dp_invalid)
    (if (and (= record 1) (> count 4095)) (dp_record_error count) count)))

(defun lp_dp_vec_make ((n i64) (init item)) item
  (dp_vec_init (lp_dp_vec_count n 0) init (dp_nil) 0))

(defun lp_dp_vec_public ((length item) (init item)) item
  (if (or (= (lp_dp_fixnump length) 0) (< (dp_fix length) 0)) (dp_bad_index 7 length)
    (lp_dp_vec_make (dp_fix length) init)))

(defun lp_dp_rec_make ((type item) (slots item) (init item)) item
  (if (or (= (lp_dp_fixnump slots) 0) (< (dp_fix slots) 0)) (dp_bad_index 7 slots)
    (let* ((size (+ 1 (dp_fix slots))))
      (if (> size 4095) (dp_record_error size)
        (dp_vec_init size init type 1)))))

; One size word precedes the packed 64-bit words. Nonzero padding must
; never escape through a complement, a fill or a variadic constructor.
(defun lp_dp_bits_alloc ((n i64) (clear i64)) item
  (if (< n 0) (dp_invalid)
    (if (> n 2305843009213693951) (dp_vec_oom)
      (dp_bits_new n (+ 1 (shr (+ n 63) 6)) clear))))

(defun lp_dp_bits_size ((obj item)) i64
  (if (= (lp_dp_bool_vector_p obj) 0) (dp_bad_index 13 obj)
    (let* ((n (dp_bool_size obj)))
      (if (or (< n 0) (> n 2305843009213693951)) (dp_invalid) n))))

(defun lp_dp_bits_fill ((obj item) (init item)) item
  (let* ((n (lp_dp_bits_size obj)))
    (if (= n 0) obj (dp_bits_fill obj n init))))

(defun lp_dp_bits_make ((length item) (init item)) item
  (if (or (= (lp_dp_fixnump length) 0) (< (dp_fix length) 0)) (dp_bad_index 7 length)
    (let* ((n (dp_fix length)))
      (if (= init 0) (lp_dp_bits_alloc n 1)
        (lp_dp_bits_fill (lp_dp_bits_alloc n 0) init)))))

; Modes 0..3 implement xor, union, intersection and difference. Mode 4
; stops on the first element outside the superset. Mode 5 complements A.
; Fetch both operands before any store so either may alias the destination.
(defun lp_dp_bits_loop ((a item) (b item) (dst item) (mode i64)
                        (n i64) (words i64) (i i64) (changed i64)) item
  (if (= i words)
      (if (= mode 4) (dp_true) (if (= changed 0) (dp_nil) dst))
    (let* ((x (dp_bits_read a n i)) (y (if (= mode 5) x (dp_bits_read b n i)))
           (word (dp_bits_combine x y mode)))
      (if (and (= mode 4) (/= word 0)) (dp_nil)
        (let* ((write (and (/= mode 4) (or (/= changed 0) (/= word (dp_bits_read dst n i)))))
               (stored (if write (dp_bits_write dst n i word) dst)))
          (lp_dp_bits_loop a b stored mode n words (+ i 1) (if write 1 changed)))))))

(defun lp_dp_bits_op ((a item) (b item) (dest item) (mode i64)) item
  (let* ((n (lp_dp_bits_size a)) (other (if (= mode 5) n (lp_dp_bits_size b)))
         (size (if (= dest 0) n (lp_dp_bits_size dest))))
    (if (or (/= n other) (/= n size))
        (dp_bits_wrong (dp_length n) (dp_length (if (= mode 5) size other))
                       (if (or (= mode 5) (= dest 0)) (dp_nil) (dp_length size)))
      (let* ((dst (if (= dest 0) (lp_dp_bits_alloc n 0) dest))
             (changed (if (or (= dest 0) (= mode 5)) 1 0)))
        (lp_dp_bits_loop a b dst mode n (shr (+ n 63) 6) 0 changed)))))

(defun lp_dp_bits_pop ((a item) (n i64) (i i64) (total i64)) item
  (if (= i (shr (+ n 63) 6)) (dp_length total)
    (lp_dp_bits_pop a n (+ i 1) (+ total (dp_bits_ones (dp_bits_read a n i))))))

(defun lp_dp_bits_scan ((a item) (n i64) (pos i64) (start i64) (bit i64)) item
  (if (= pos n) (dp_length (- n start))
    (let* ((offset (logand pos 63)) (word (dp_bits_read a n (shr pos 6)))
           (count (dp_bits_run word offset bit)) (next (+ pos count)))
      (if (>= next n) (dp_length (- n start))
        (if (< (+ count offset) 64) (dp_length (- next start))
          (lp_dp_bits_scan a n next start bit))))))

(defun lp_dp_bits_consecutive ((a item) (b item) (i item)) item
  (let* ((n (lp_dp_bits_size a)))
    (if (or (= (lp_dp_fixnump i) 0) (< (dp_fix i) 0)) (dp_bad_index 7 i)
      (if (> (dp_fix i) n) (dp_range a i)
        (lp_dp_bits_scan a n (dp_fix i) (dp_fix i) (if (= b 0) 0 1))))))

; Reclaimed cells take priority. A fresh run never crosses the end of
; a cons block or the next 16-bit quit checkpoint.
(defun lp_dp_cons_batch ((left i64) (room i64)) i64
  (if (or (< left 1) (< room 0) (> room 2030)) (dp_invalid)
    (let* ((until (logand left 65535)))
      (if (or (= room 0) (= until 0)) 1 (if (< room until) room until)))))

(defun lp_dp_cons_fill ((left i64) (init item) (tail item)) item
  (if (= left 0) tail
    (let* ((count (lp_dp_cons_batch left (dp_cons_room)))
           (head (dp_cons_run init tail count))
           (poll (if (= (logand left 65535) 0) (dp_poll) 0)))
      (lp_dp_cons_fill (- left count) init head))))

(defun lp_dp_make_list ((length item) (init item)) item
  (if (or (= (lp_dp_fixnump length) 0) (< (dp_fix length) 0)) (dp_bad_index 7 length)
    (lp_dp_cons_fill (dp_fix length) init (dp_nil))))
