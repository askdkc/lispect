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
; Refuse pseudovectors and leave room for prefix and byte arithmetic
; within ptrdiff_t. Above 128 arguments the tail takes one list slot.
(defun lp_dp_closure_width ((state item) (argc i64)) i64
  (if (and (>= argc 0) (<= argc 72057594037927935) (/= (lp_dp_vectorp state) 0))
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

; A documented command retains its formal argument list for func-arity.
; Check the forwarding expression against those exact names and the
; actual argument count. Leave arity errors to the original evaluator.
(defun lp_dp_command_args ((params item) (names item) (tail item)
                           (argc i64) (optional i64) (fuel i64)) i64
  (if (= params 0)
      (if (and (= names 0) (= tail 0) (<= argc 0)) 1 0)
    (if (or (<= fuel 0) (= (lp_dp_consp params) 0)) 0
      (let* ((name (dp_first params)) (more (dp_rest params)))
        (if (= name (dp_optional_marker))
            (if (= optional 0)
                (lp_dp_command_args more names tail argc 1 (- fuel 1)) 0)
          (if (= name (dp_rest_marker))
              (if (and (= names 0) (/= (lp_dp_single more) 0)
                       (/= tail 0) (/= (lp_dp_bare_symbol_p tail) 0)
                       (= (dp_first more) tail)) 1 0)
            (if (and (/= name 0) (/= (lp_dp_bare_symbol_p name) 0)
                     (= name (lp_dp_car_safe names)) (or (> argc 0) (/= optional 0)))
                (lp_dp_command_args more (dp_rest names) tail (- argc 1) optional (- fuel 1))
              0)))))))

(defun lp_dp_command_test ((test item)) i64
  (let* ((args (lp_dp_cdr_safe test)) (quoted (lp_dp_car_safe args))
         (value (lp_dp_cdr_safe quoted)))
    (if (and (/= (lp_dp_single args) 0) (/= (lp_dp_single value) 0)
             (= (dp_first test) (dp_called_marker))
             (= (dp_first quoted) (dp_quote_marker))
             (= (dp_first value) (dp_any_marker))) 1 0)))

; Prefix operands are ordinary slot names or zero-argument getters for
; mutable cells. Do not execute an arbitrary expression as a getter.
(defun lp_dp_command_binding ((binding item) (expr item) (mutable item)) i64
  (let* ((name (lp_dp_car_safe binding)))
    (if (or (= name 0) (= (lp_dp_bare_symbol_p name) 0)) 0
      (if (= mutable 0) (if (= name expr) 1 0)
        (let* ((operand (lp_dp_cdr_safe expr)) (fn (lp_dp_car_safe operand))
               (args (lp_dp_cdr_safe fn)) (body (lp_dp_cdr_safe args)))
          (if (and (= name mutable) (/= (lp_dp_single operand) 0)
                   (/= (lp_dp_single body) 0) (= (dp_first body) name)
                   (= (dp_first args) 0) (= (dp_first expr) (dp_function_marker))
                   (= (dp_first fn) (dp_lambda_marker))) 1 0))))))

(defun lp_dp_command_end ((env item) (prefix item)) i64
  (if (and (= prefix 0) (/= (lp_dp_single env) 0) (= (dp_first env) (dp_true))) 1 0))

(defun lp_dp_command_state ((params item) (body item) (argc i64)) item
  (let* ((call (lp_dp_car_safe body)) (args (lp_dp_cdr_safe call))
         (quoted (lp_dp_car_safe args)) (value (lp_dp_cdr_safe quoted))
         (tests (lp_dp_cdr_safe args)) (slots (lp_dp_cdr_safe tests))
         (actuals (lp_dp_cdr_safe slots)) (last (lp_dp_cdr_safe actuals))
         (positional (lp_dp_car_safe actuals)))
    (if (and (/= (lp_dp_single body) 0) (/= (lp_dp_single last) 0)
             (/= (lp_dp_single value) 0) (/= (lp_dp_vectorp (dp_first value)) 0)
             (= (dp_first call) (dp_command_marker))
             (= (dp_first quoted) (dp_quote_marker))
             (/= (lp_dp_command_test (dp_first tests)) 0)
             (= (lp_dp_car_safe (dp_first slots)) (dp_list_marker))
             (= (lp_dp_car_safe positional) (dp_list_marker))
             (>= argc 0) (<= argc 72057594037927935)
             (/= (lp_dp_command_args params (dp_rest positional) (dp_first last) argc 0 130) 0))
        (dp_first value) (dp_nil))))

(defun lp_dp_command_prefix ((body item)) item
  (let* ((call (lp_dp_car_safe body)) (args (lp_dp_cdr_safe call))
         (tests (lp_dp_cdr_safe args)) (slots (lp_dp_cdr_safe tests)))
    (lp_dp_cdr_safe (lp_dp_car_safe slots))))
