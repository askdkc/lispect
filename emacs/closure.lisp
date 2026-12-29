; Recognize only our serializable forwarding form. Nothing in an ordinary
; interpreted function is evaluated during this test. A miss, including
; a key not restored in this process yet, uses the ordinary evaluator.
(defun lp_dp_single ((xs item)) i64
  (if (and (/= (lp_dp_consp xs) 0) (= (dp_rest xs) 0)) 1 0))

(defun lp_dp_closure_state ((params item) (body item) (env item)) item
  (let* ((args (lp_dp_cdr_safe params))
         (call (lp_dp_car_safe body))
         (operands (lp_dp_cdr_safe call))
         (literal (lp_dp_car_safe operands))
         (last (lp_dp_cdr_safe operands))
         (quoted (lp_dp_cdr_safe literal))
         (state (lp_dp_car_safe quoted)))
    (if (and (/= (lp_dp_single env) 0) (= (dp_first env) (dp_true))
             (/= (lp_dp_single body) 0) (/= (lp_dp_single args) 0)
             (/= (lp_dp_single last) 0) (= (dp_first last) (dp_first args))
             (/= (lp_dp_single quoted) 0) (/= (lp_dp_vectorp state) 0)
             (= (dp_first params) (dp_rest_marker))
             (= (dp_first literal) (dp_quote_marker))
             (= (dp_first call) (dp_invoke_marker))
             (= (dp_first args) (dp_args_marker)))
        state (dp_nil))))

; State slot zero holds the key. The remaining slots are the captures.
; Refuse pseudovectors and cap the stack frame before any slot access.
(defun lp_dp_closure_width ((state item) (argc i64)) i64
  (if (and (>= argc 0) (<= argc 128) (/= (lp_dp_vectorp state) 0))
      (let* ((n (logand (dp_header state) 4611686018427387903)))
        (if (and (> n 0) (<= n 129)) n 0))
    0))

(defun lp_dp_closure_target ((key item)) item
  (if (and (/= (lp_dp_fixnump (lp_dp_car_safe key)) 0)
           (/= (lp_dp_stringp (lp_dp_cdr_safe key)) 0))
      (let* ((table (dp_inner_table)))
        (if (/= (lp_dp_hash_table_p table) 0)
            (let* ((fn (dp_inner_lookup table key)))
              (if (/= (dp_native_p fn) 0) fn (dp_nil)))
          (dp_nil)))
    (dp_nil)))
