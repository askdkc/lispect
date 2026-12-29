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
; 3 searches association keys and 4 searches association values.
(defun lp_dp_list_hit ((mode i64) (cell item) (key item)) i64
  (if (< mode 2) 0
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
          (if (= tail 0) (dp_nil) (dp_bad_list original))))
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
