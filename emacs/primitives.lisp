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

; Emacs counts characters in length and storage bytes in string-bytes.
; A negative byte field denotes a unibyte string.
(defun lp_dp_string_bytes ((s item)) item
  (if (= (lp_dp_stringp s) 0) (dp_bad_length 2 s)
    (let* ((bytes (dp_bytes s)))
      (dp_length (if (< bytes 0) (dp_chars s) bytes)))))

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
