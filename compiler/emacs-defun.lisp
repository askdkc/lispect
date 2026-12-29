; The host's DEFUN declaration creates the registration record. Retain
; that declaration verbatim, including doc strings and optional arity.
; Replace only its definition with a prototype. Source fingerprints and
; exact signatures gate both declaration and implementation generation.
(defun dp-files () node
  (read-all "
    (data.c eq null consp atom listp nlistp bare-symbol-p symbol-with-pos-p symbolp
     vectorp recordp stringp multibyte-string-p char-table-p vector-or-char-table-p
     bool-vector-p arrayp sequencep bufferp markerp user-ptrp subrp closurep
     byte-code-function-p interpreted-function-p module-function-p char-or-string-p
     integerp integer-or-marker-p numberp number-or-marker-p floatp threadp mutexp
     condition-variable-p car car-safe cdr cdr-safe setcar setcdr remove-pos-from-symbol)
    (fns.c identity length safe-length length< length> length= proper-list-p string-bytes memq assq rassq hash-table-p)
    (buffer.c overlayp)
    (window.c windowp window-configuration-p)
    (character.c characterp)
    (process.c processp)
    (lread.c obarrayp)
    (treesit.c treesit-parser-p treesit-node-p treesit-compiled-query-p)"))

(defun dp-kinds () node
  (read-all "
    (recordp PVEC_RECORD) (char_table_p PVEC_CHAR_TABLE) (bool_vector_p PVEC_BOOL_VECTOR)
    (bufferp PVEC_BUFFER) (markerp PVEC_MARKER) (user_ptrp PVEC_USER_PTR)
    (subrp PVEC_SUBR) (closurep PVEC_CLOSURE) (module_functionp PVEC_MODULE_FUNCTION)
    (threadp PVEC_THREAD) (mutexp PVEC_MUTEX) (condvarp PVEC_CONDVAR)
    (hash_table_p PVEC_HASH_TABLE) (overlayp PVEC_OVERLAY) (windowp PVEC_WINDOW)
    (window_configurationp PVEC_WINDOW_CONFIGURATION) (processp PVEC_PROCESS)
    (obarrayp PVEC_OBARRAY) (symbol_with_pos_p PVEC_SYMBOL_WITH_POS)
    (bignump PVEC_BIGNUM) (ts_parserp PVEC_TS_PARSER) (ts_nodep PVEC_TS_NODE)
    (ts_compiled_query_p PVEC_TS_COMPILED_QUERY)"))

(defun dp-values ((lh str)) node
  (let ((p (cc-tokens (cc-between lh "enum pvec_type\n{" "PVEC_TAG_MAX ="))) (out (node "")))
    (while (< (pos p) (size p))
      (let ((name (cc-take p)))
        (require (begins name "PVEC_") "DEFUN: unexpected enum member")
        (cc-expect p ",")
        (push! out (one (lower name) (iv-num (size out))))))
    out))

(defun dp-specs () node
  (read-all "
    (dp_tag i64 item) (dp_header i64 item) (dp_bytes i64 item) (dp_fix i64 item)
    (dp_symbol item item) (dp_code item item) (dp_positions i64)
    (dp_first item item) (dp_rest item item)
    (dp_set_first item item item) (dp_set_rest item item item)
    (dp_chars i64 item) (dp_bool_size i64 item) (dp_bad_length never i64 item)
    (dp_length item i64) (dp_poll i64) (dp_cycle never item)
    (dp_invalid never) (dp_bad_list never item) (dp_bad_cons never item)
    (dp_rest_marker item) (dp_quote_marker item)
    (dp_invoke_marker item) (dp_args_marker item)
    (dp_optional_marker item) (dp_called_marker item) (dp_any_marker item)
    (dp_function_marker item) (dp_lambda_marker item)
    (dp_command_marker item) (dp_list_marker item)
    (dp_inner_table item) (dp_inner_lookup item item item) (dp_native_p item item)
    (dp_nil item) (dp_true item)"))

(defun dp-macros () node
  (let ((env (node "")))
    (each (cc-tokens "CONSP NILP BARE_SYMBOL_P SYMBOL_WITH_POS_P SYMBOLP VECTORP RECORDP STRINGP
      STRING_MULTIBYTE CHAR_TABLE_P BOOL_VECTOR_P ARRAYP BUFFERP MARKERP USER_PTRP SUBRP
      CLOSUREP MODULE_FUNCTIONP CHARACTERP INTEGERP NUMBERP FLOATP THREADP MUTEXP CONDVARP
      CAR CDR CAR_SAFE CDR_SAFE HASH_TABLE_P OVERLAYP WINDOWP WINDOW_CONFIGURATIONP
      PROCESSP OBARRAYP TS_PARSERP TS_NODEP TS_COMPILED_QUERY_P EQ AREF")
      (lambda ((key node)) unit
        (let ((name (tag key)))
          (push! env (two (cat ".call." name) (node (cat "lp_dp_" (lower name)))
                       (iv-num (if (or (= name "EQ") (= name "AREF")) 2 1)))))))
    (push! env (two ".call.XSYMBOL_WITH_POS_SYM" (node "dp_symbol") (iv-num 1)))
    (push! env (one "Qt" (one "(" (node "dp_true"))))
    (push! env (one "Qnil" (one "(" (node "dp_nil"))))
    (push! env (one "CLOSURE_CODE" (iv-num 1))) env))

(defun dp-body ((p node) (env node)) node
  (if (= (cc-look p) "CHECK_CONS")
    (progn
      (cc-take p) (cc-expect p "(")
      (let ((cell (cc-take p)))
        (cc-expect p ")") (cc-expect p ";")
        (let ((op (cc-take p)))
          (require (or (= op "XSETCAR") (= op "XSETCDR")) "DEFUN: expected cell mutation")
          (cc-expect p "(") (cc-expect p cell) (cc-expect p ",")
          (let ((value (cc-take p)))
            (cc-expect p ")") (cc-expect p ";") (cc-expect p "return")
            (cc-expect p value) (cc-expect p ";")
            (require (= (cc-look p) "") "DEFUN: trailing mutation")
            (iv-bin (cat "lp_dp_" (lower op)) (at (lookup env cell) 0) (at (lookup env value) 0))))))
    (let ((stmts (node "block")))
      (while (< (pos p) (size p)) (push! stmts (cc-stmt p)))
      (cc-block env stmts 0 (node "") 0))))

; Translate the list helpers only when their cutoff, stopping condition
; and error arguments match the routines that the checked walker models.
(defun dp-length-helpers ((s str) (out node)) str
  (let* ((a (cc-find s "\nptrdiff_t\nlist_length (" 0))
         (b (+ 2 (cc-find s "\n}" a)))
         (c (cc-find s "\nstatic inline\nEMACS_INT length_internal (" b))
         (d (+ 2 (cc-find s "\n}" c))))
    (require (= (join (cc-tokens (slice s a b)) " ")
                (join (cc-tokens "ptrdiff_t list_length (Lisp_Object list) {
                  ptrdiff_t i = 0; FOR_EACH_TAIL (list) i++; CHECK_LIST_END (list, list); return i; }") " "))
             "DEFUN: unsupported list_length")
    (require (= (join (cc-tokens (slice s c d)) " ")
                (join (cc-tokens "static inline EMACS_INT length_internal (Lisp_Object sequence, int len) {
                  if (len < 0xffff) while (CONSP (sequence)) {
                    if (--len <= 0) return -1; sequence = XCDR (sequence); }
                  else FOR_EACH_TAIL (sequence) if (--len <= 0) return -1; return len; }") " "))
             "DEFUN: unsupported length_internal")
    (put out "(defun lp_dp_list_length ((list item)) i64 (dp_fix (lp_dp_walk 5 (dp_nil) list list list 2 0)))")
    (cat3 (slice s 0 a) (slice s b c) (slice s d (bytes s)))))

(defun dp-length-body ((fn str) (p node)) node
  (cond
    ((= fn "Flength")
     (require (= (join p " ") (join (cc-tokens "EMACS_INT val;
        if (STRINGP (sequence)) val = SCHARS (sequence);
        else if (CONSP (sequence)) val = list_length (sequence);
        else if (NILP (sequence)) val = 0;
        else if (VECTORP (sequence)) val = ASIZE (sequence);
        else if (CHAR_TABLE_P (sequence)) val = MAX_CHAR + 1;
        else if (BOOL_VECTOR_P (sequence)) val = bool_vector_size (sequence);
        else if (CLOSUREP (sequence) || RECORDP (sequence)) val = PVSIZE (sequence);
        else wrong_type_argument (Qsequencep, sequence); return make_fixnum (val);") " "))
       "DEFUN: unsupported sequence length")
     (at (read-all "(dp_length (lp_dp_size sequence))") 0))
    ((= fn "Fstring_bytes")
     (require (= (join p " ") (join (cc-tokens "CHECK_STRING (string); return make_fixnum (SBYTES (string));") " "))
              "DEFUN: unsupported string byte count")
     (at (read-all "(lp_dp_string_bytes string)") 0))
    (else
     (let* ((op (cond ((= fn "Flength_less") 0) ((= fn "Flength_greater") 1) (else 2)))
            (expected (cat4 "CHECK_FIXNUM (length); EMACS_INT len = XFIXNUM (length); "
              (if (= op 2) "if (len < 0) return Qnil;" "")
              "if (CONSP (sequence)) return length_internal (sequence, len"
              (cat4 (if (= op 0) "" "+ 1") ") == "
                (cond ((= op 0) "-1 ? Qnil : Qt;") ((= op 1) "-1 ? Qt : Qnil;") (else "1 ? Qt : Qnil;"))
                (cat3 "else return XFIXNUM (Flength (sequence)) "
                      (cond ((= op 0) "<") ((= op 1) ">") (else "==")) " len ? Qt : Qnil;")))))
       (require (= (join p " ") (join (cc-tokens expected) " ")) "DEFUN: unsupported length comparison")
       (at (read-all (cat3 "(lp_dp_compare_length sequence length " (decimal op) ")")) 0)))))

; Accept only the pinned traversal idioms. In particular, changing a
; comparator, the returned cell or the quit policy requires a new rule.
(defun dp-list-body ((fn str) (p node) (env node)) node
  (let* ((mode (cond ((= fn "Fsafe_length") 0) ((= fn "Fproper_list_p") 1)
                     ((= fn "Fmemq") 2) ((= fn "Fassq") 3) ((= fn "Frassq") 4) (else -1))))
    (if (< mode 0)
      (if (or (= fn "Flength") (= fn "Flength_less") (= fn "Flength_greater")
              (= fn "Flength_equal") (= fn "Fstring_bytes"))
        (dp-length-body fn p) (dp-body p env))
      (let* ((pattern
               (cond ((= mode 0) "ptrdiff_t len = 0; FOR_EACH_TAIL_SAFE (list) len++; return make_fixnum (len);")
                     ((= mode 1) "ptrdiff_t len = 0; Lisp_Object last_tail = object; Lisp_Object tail = object;
                       FOR_EACH_TAIL_SAFE (tail) { len++; rarely_quit (len); last_tail = XCDR (tail); }
                       if (!NILP (last_tail)) return Qnil; return make_fixnum (len);")
                     ((= mode 2) "Lisp_Object tail = list; FOR_EACH_TAIL (tail)
                       if (EQ (XCAR (tail), elt)) return tail; CHECK_LIST_END (tail, list); return Qnil;")
                     (else (cat3 "Lisp_Object tail = alist; FOR_EACH_TAIL (tail)
                       if (CONSP (XCAR (tail)) && EQ (" (if (= mode 3) "XCAR" "XCDR")
                       " (XCAR (tail)), key)) return XCAR (tail); CHECK_LIST_END (tail, alist); return Qnil;"))))
             (list0 (cond ((= mode 1) "object") ((>= mode 3) "alist") (else "list")))
             (key (cond ((< mode 2) "(dp_nil)") ((= mode 2) "elt") (else "key"))))
        (require (= (join p " ") (join (cc-tokens pattern) " ")) "DEFUN: unsupported list traversal")
        (at (read-all (cat4 "(lp_dp_walk " (decimal mode) " "
                       (cat4 key " " (cat4 list0 " " list0 " ") (cat list0 " 2 0)")))) 0)))))

(defun dp-entry ((s str) (name str) (start i64) (out node)) node
  (let* ((prefix (cat3 "\nDEFUN (\"" name "\",")) (a (+ (cc-find s prefix start) (bytes prefix)))
         (brace (+ 1 (cc-find s "\n{" a))) (end (+ 2 (cc-find s "\n}" brace)))
         (header (cc-tokens (slice s a (cc-find s "doc:" a))))
         (fn (cc-ident (cc-take header))) (pos0 (iv-num (- brace 2)))
         (env (dp-macros)) (args (node "(")))
    (require (and (begins fn "F") (= fn (cat "F" (lower (slice fn 1 (bytes fn))))))
             "DEFUN: unexpected external spelling")
    (cc-expect header ",") (cc-take header) (cc-expect header ",")
    (let ((minimum (cc-number (cc-take header))))
      (cc-expect header ",")
      (let ((maximum (cc-number (cc-take header))))
        (while (and (> (pos pos0) a) (/= (byte-at s (pos pos0)) 10))
          (move pos0 (- (pos pos0) 1)))
        (let ((ps (cc-tokens (slice s (+ (pos pos0) 1) brace))))
          (cc-expect ps "(")
          (while (not (cc-eat ps ")"))
            (when (> (size args) 0) (cc-expect ps ","))
            (cc-eat ps "register") (cc-expect ps "Lisp_Object")
            (let ((arg0 (cc-ident (cc-take ps))))
              (push! env (one arg0 (node (lower arg0))))
              (push! args (iv-binding (lower arg0) (node "item")))))
          (require (and (= (cc-look ps) "") (<= minimum maximum) (= maximum (size args))
                        (>= minimum 1) (<= maximum 2)) "DEFUN: ABI mismatch"))))
    (let* ((body (dp-list-body fn (cc-tokens (slice s (+ brace 1) (- end 1))) env))
           (d (two "(" (node "defun") (node (cat "lp_dp_export_" (lower fn))))))
      (push! d args) (put d "item") (push! d body) (put out (iv-text d)))
    (one (decimal end) (iv-num brace))))

(defun dp-file ((src str) (row node) (out node)) str
  (let ((s (if (= (head row) "fns.c") (dp-length-helpers src out) src)) (parts (node "")) (cursor (node "0")))
    (fold (i 1 (size row)) (k 0)
      (let ((span (dp-entry s (get row i) (pos cursor) out)))
        (put parts (slice s (pos cursor) (pos (at span 0))))
        (put parts ";") (move cursor (pos span)) 0))
    (put parts (slice s (pos cursor) (bytes s))) (join parts "")))

(defun dp-source ((dir str)) str
  (let ((values0 (dp-values (cc-source dir "lisp.h"))) (out (node "")))
    (each (dp-kinds) (lambda ((row node)) unit
      (let ((ref (lookup values0 (get row 1))))
        (require (found ref) (get row 1))
        (put out (cat4 "(defun lp_dp_" (head row) " ((x item)) i64 (if (= (lp_dp_kind x) "
                  (cat (get ref 0) ") 1 0))"))))))
    (each (dp-files) (lambda ((row node)) unit
      (dp-file (cc-source dir (head row)) row out) (progn0)))
    (join out "\n")))

(defun dp-selected ((file str)) bool
  (let ((rows (dp-files)))
    (fold (i 0 (size rows)) (yes false) (or yes (= file (head (at rows i)))))))

(defun dp-adapt ((src str) (file str)) str
  (let ((rows (dp-files)))
    (fold (i 0 (size rows)) (s src)
      (let ((row (at rows i)))
        (if (/= file (head row)) s
          (let ((code (dp-file s row (node ""))))
            (cond ((= file "data.c") (cat code (dp-host)))
                  ((= file "fns.c") (cat code "
static_assert (USHRT_WIDTH == 16 && INT_WIDTH == 32);
static_assert (offsetof (struct Lisp_String, u.s.size) == 0);
static_assert (offsetof (struct Lisp_Bool_Vector, size) == 8 && PVEC_BOOL_VECTOR == 12);
EMACS_INT dp_bad_length (EMACS_INT, Lisp_Object);
EMACS_INT dp_bad_length (EMACS_INT kind, Lisp_Object value)
{
  wrong_type_argument (kind == 0 ? Qsequencep : kind == 1 ? Qfixnump : Qstringp, value);
}
EMACS_INT dp_poll (void);
EMACS_INT dp_poll (void) { maybe_quit (); return 0; }
"))
                  (else code))))))))

(defun dp-host () str
  "
static_assert (USE_LSB_TAG && INTTYPEBITS == 2 && NIL_IS_ZERO && iQt == 1);
static_assert (Lisp_Symbol == 0 && Lisp_Int0 == 2 && Lisp_Int1 == 6 && Lisp_Cons == 3);
static_assert (Lisp_String == 4 && Lisp_Vectorlike == 5 && Lisp_Float == 7);
static_assert (sizeof (Lisp_Object) == 8 && sizeof (struct Lisp_Symbol) == 48);
static_assert (offsetof (struct Lisp_String, u.s.size_byte) == 8 && MAX_CHAR == 4194303);
static_assert (offsetof (struct Lisp_Cons, u.s.car) == 0 && offsetof (struct Lisp_Cons, u.s.u.cdr) == 8);
static_assert (PSEUDOVECTOR_SIZE_MASK == 4095 && PSEUDOVECTOR_FLAG == (1LL << 62));
static_assert (PSEUDOVECTOR_AREA_BITS == 24 && PVEC_TYPE_MASK == (63 << 24));
static_assert (PVEC_SYMBOL_WITH_POS == 6 && PVEC_CLOSURE == 31 && CLOSURE_CODE == 1);
static_assert (offsetof (struct Lisp_Symbol_With_Pos, sym) == 8);
static_assert (offsetof (struct Lisp_Vector, contents) == 8);
EMACS_INT dp_positions (void);
EMACS_INT dp_positions (void) { return symbols_with_pos_enabled ? 1 : 0; }
AVOID lp_wrong_list (Lisp_Object);
AVOID lp_wrong_cons (Lisp_Object);
AVOID lp_wrong_list (Lisp_Object x) { wrong_type_argument (Qlistp, x); }
AVOID lp_wrong_cons (Lisp_Object x) { wrong_type_argument (Qconsp, x); }
")

(defun dp-export ((d node)) unit
  (let* ((label (get d 1)) (offset (bytes "lp_dp_export_f"))
         (name (cat "F" (slice label offset (bytes label)))) (args (node "")))
    (each (at d 2) (lambda ((p node)) unit (put args (cat "i64 %p_" (head p)))))
    (print (cat4 "define i64 @" name "(" (cat (join args ", ") ") {")))
    (print (cat4 "%result = call i64 @ml_" label "(" (cat (join args ", ") ")")))
    (print "ret i64 %result\n}")))

(defun dp-ir ((src str)) unit
  (let ((defs (read-all src)) (ops (read-all "let* if + - = /= < <= > >= logand and or shr")))
    (each (dp-specs) (lambda ((row node)) unit (put ops (head row))))
    (each defs (lambda ((d node)) unit
      (require (and (iv-arity d "defun" 4) (begins (get d 1) "lp_dp_")
                    (or (= (get d 3) "i64") (= (get d 3) "item")))
               "DEFUN: invalid definition")
      (when (= (get d 1) "lp_dp_list_length")
        (require (and (= (get d 3) "i64") (= (iv-text (at d 2)) "((list item))"))
                 "DEFUN: invalid list_length ABI"))
      (let ((exported (begins (get d 1) "lp_dp_export_")))
        (when exported
          (require (and (begins (get d 1) "lp_dp_export_f") (= (get d 3) "item")
                        (> (size (at d 2)) 0) (<= (size (at d 2)) 2)) "DEFUN: invalid entry ABI"))
        (each (at d 2) (lambda ((p node)) unit
          (require (or (= (get p 1) "item") (and (not exported) (= (get p 1) "i64")))
                   "DEFUN: invalid argument type"))))
      (put ops (get d 1))))
    (each defs (lambda ((d node)) unit
      (ml-check-op (at d 4) ops)
      (ml-tail-count (at d 4) (get d 1) true) (progn0)))
    (each (nm-check-module src "defun") (lambda ((d node)) unit
      (ml-function d)
      (when (= (get d 1) "lp_dp_list_length")
        (print "define i64 @list_length(i64 %list) {
%result = call i64 @ml_lp_dp_list_length(i64 %list)
ret i64 %result
}"))
      (when (begins (get d 1) "lp_dp_export_") (dp-export d))))))
