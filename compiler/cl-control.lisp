(defun co-member ((xs node) (x node)) bool
  (let ((p (dl-box xs)) (n (iv-num 0)))
    (while (and (ci-more p) (< (pos n) 100000) (not (ci-eql (ci-car (at p 0)) x)))
      (ci-next p) (move n (+ 1 (pos n))))
    (and (ci-more p) (< (pos n) 100000))))
 ; A fixed-position list place resolves its owning cons once, before
; evaluating the replacement. All ordinal names share one index map.
(defun co-ordinal-index ((op str)) i64
  (cond ((= op "car") 0) ((= op "cadr") 1)
        (else
          (let ((names (read-all "first second third fourth fifth sixth seventh eighth ninth tenth")))
            (fold (i 0 (size names)) (n -1) (if (= (get names i) op) i n))))))
(defun co-ordinal-place? ((place node)) bool
  (and (ci-pair place) (>= (co-ordinal-index (ci-key (ci-car place))) 0)
       (ci-pair (ci-cdr place)) (ci-null (ci-cdr (ci-cdr place)))))
(defun co-ordinal-cell ((s node) (op str) (value node)) node
  (cf-nthcdr s (iv-num (co-ordinal-index op)) value))
 ; A C[AD]{1,4}R place owns the cons reached by its inner selectors.
; Resolve that cons before the value form, then lower to CAR/CDR.
(defun co-cxr-name? ((op str)) bool
  (let ((n (bytes op)))
    (and (>= n 3) (<= n 6) (= (byte-at op 0) 99) (= (byte-at op (- n 1)) 114)
      (fold (i 1 (- n 1)) (ok true)
        (and ok (or (= (byte-at op i) 97) (= (byte-at op i) 100)))))))
(defun co-cxr-place? ((place node)) bool
  (and (ci-pair place) (co-cxr-name? (ci-key (ci-car place)))
       (ci-pair (ci-cdr place)) (ci-null (ci-cdr (ci-cdr place)))))
(defun co-cxr-cell ((s node) (op str) (x node)) node
  (fold (i 2 (- (bytes op) 1)) (cell x)
    (let ((at-index (- (bytes op) i)))
      (cond ((not (ci-ok s)) (ci-nil))
            ((not (dl-kind cell "listp")) (ci-wrong s op cell "list"))
            ((= (byte-at op at-index) 97) (ci-car cell))
            (else (ci-cdr cell))))))
(defun co-capture-cxr ((s node) (env node) (place node)) node
  (let* ((op (ci-key (ci-car place))) (x (ce-one s env (ci-first place 1)))
         (cell (co-cxr-cell s op x)) (fn (ci-cl-symbol s (if (= (byte-at op 1) 97) "car" "cdr"))))
    (ci-two fn (ci-two (ci-cl-symbol s "quote") cell))))
(defun co-list-car-write ((s node) (cell node) (value node)) node
  (cond ((not (ci-ok s)) (ci-nil))
        ((ci-pair cell) (set-at! cell 0 value) value)
        (else (ci-type-error s "expected pair"))))
(defun co-assign-ordinal ((s node) (env node) (place node) (value-form node)) node
  (let* ((cell (co-ordinal-cell s (ci-key (ci-car place)) (ce-one s env (ci-first place 1))))
         (value (ce-one s env value-form)))
    (co-list-car-write s cell value)))
(defun co-list-elt-write ((s node) (list node) (index node) (value node)) node
  (let ((items (ci-pack s list)))
    (if (not (ci-ok s)) (ci-nil)
      (if (ca-subscript? index (iv-num (size items)))
        (co-list-car-write s (cf-nthcdr s index list) value)
        (ca-index-error s "setf elt" index (size items))))))
 ; ELT writes operate within the active sequence, including fill pointers,
; and retain the original invalid index in the type-error.
(defun co-elt-write ((s node) (args node) (value node)) node
  (let ((x (ci-arg args 0)) (index (ci-arg args 1)))
    (cond ((/= (size args) 2) (ci-bad s "elt"))
          ((not (cf-type s x (node "sequence"))) (ci-wrong s "elt" x "sequence"))
          ((or (ci-pair x) (ci-null x)) (co-list-elt-write s x index value))
          (else
            (let ((len (cond ((ca-vector-view? x) (ca-view-length x))
                             ((sh-pointer? x) (sh-count x))
                             (else (at (cq-shape x) 0)))))
              (if (ca-subscript? index len) (ca-linear-write s x index value)
                (ca-index-error s "setf elt" index (pos len))))))))
; The pinned cross-byte.lisp defines separate SB-XC generalized places
; whose byte specifiers are converted by SB-INT::UNCROSS-BYTE.
(defun co-field-op ((place node)) str
  (let ((key (ci-key (ci-car place))))
    (cond ((or (= key "ldb") (= key "sb-xc::ldb")) "ldb")
          ((or (= key "mask-field") (= key "sb-xc::mask-field")) "mask-field")
          (else ""))))
(defun co-cross-field? ((place node)) bool
  (ci-has " sb-xc::ldb sb-xc::mask-field " (ci-key (ci-car place))))
(defun co-field-place? ((place node)) bool
  (and (ci-pair place) (/= (co-field-op place) "")
       (ci-pair (ci-cdr place)) (ci-pair (ci-cdr (ci-cdr place)))
       (ci-null (ci-cdr (ci-cdr (ci-cdr place))))))
(defun co-field-spec ((s node) (env node) (place node)) node
  (let ((spec (ce-one s env (ci-first place 1))))
    (if (and (ci-ok s) (co-cross-field? place))
      (let ((fn (ci-get (at s 1) "sb-int::uncross-byte")))
        (if (found fn) (dl-primary (ce-call s env fn (one "args" spec)))
          (xb-uncross s spec)))
      spec)))
(defun co-field-write ((s node) (env node) (place node) (v node)) node
  (let* ((spec (co-field-spec s env place)) (base (ci-first place 2))
         (old (if (ci-ok s) (ce-one s env base) (ci-nil)))
         (merged (if (ci-ok s) (sp-byte-op s (if (= (co-field-op place) "ldb") "dpb" "deposit-field")
                   (add (two "args" v spec) old)) (ci-nil))))
    (if (ci-ok s) (progn (co-write s env base merged) v) (ci-nil))))
(defun co-write-slot ((s node) (reader node) (object node) (value node)) node
  (let ((index (pos (at reader 2))) (layout (sd-sequence-info s (get reader 1))))
    (if (found layout)
      (if (sd-readonly? s (at (at layout 1) (- index 1)))
        (ci-error s "undefined-function" "read-only structure slot")
        (co-elt-write s (two "args" object (at (at layout 2) (- index 1))) value))
    (if (and (cf-structure-instance? s object (get reader 1))
             (> index 0) (< index (size object)))
      (if (cf-structure-readonly? s (get reader 1) (- index 1))
        (ci-error s "undefined-function" "read-only structure slot")
        (sd-store s object index value))
      (ci-type-error s (get reader 1))))))
(defun co-write ((s node) (env node) (place node) (v node)) node
  (cond ((not (ci-ok s)) (ci-nil))
        ((= (tag place) "sym") (ci-store s env (ci-key place) v))
        ((co-getf-place? place) (co-write-getf s env place v))
        ((co-field-place? place) (co-field-write s env place v))
        (else
          (let* ((op (ci-name (ci-car place))) (vs (ce-args s env (ci-cdr place) false))
                 (x (ci-arg vs 0)) (y (ci-arg vs 1)) (fn (ce-function s env (ci-car place) false))
                 (setter (ce-function s env (ci-two (ci-cl-symbol s "setf") (ci-car place)) false))
                 (update (ci-get (at s 21) (cat "short-setter:" (ci-key (ci-car place))))))
            (cond ((not (ci-ok s)) (ci-nil))
                  ((found update) (ce-call s env update (add vs v)))
                  ((found setter)
                   (let* ((args (fold (i 0 (size vs)) (values (one "args" v)) (add values (at vs i))))
                          (hook (if (found (at s 55))
                                  (ci-get (at s 55) (cat "setf:" (ci-key (ci-car place)))) (missing))))
                     (if (and (found hook) (ci-null (ci-var s "lispect-xc-print::*emitting-trace*")))
                       (ce-call s env hook (two "args" setter (dl-suffix args 0)))
                       (ce-call s env setter args))))
                  ((= op "apply")
                   (let ((name (if (= (tag x) "builtin") (get x 0) "")))
                     (if (and (>= (size vs) 2) (ci-has " aref bit sbit " name))
                       (let* ((arguments (cf-invocation-args s vs true))
                              (quoted (fold (i 0 (size arguments)) (items (node "args"))
                                        (add items (ci-two (ci-cl-symbol s "quote") (at arguments i))))))
                         (co-write s env (dl-pair (ci-cl-symbol s name) (dl-suffix quoted 0)) v))
                       (ci-bad s "invalid APPLY place"))))
                  ((= op "elt") (co-elt-write s vs v))
                  ((or (= op "bit") (= op "sbit")) (ca-bit-access-write s op vs v))
                  ((and (= (tag x) "array") (ci-has " aref row-major-aref elt bit sbit char " op))
                   (ca-store-array s op vs v))
                  ((and (sh-buffer? x) (or (= op "aref") (= op "char") (= op "row-major-aref"))) (sh-put-char s x y v))
                  ((= op "subseq")
                   (ca-replace s x y (ci-arg vs 2) v))
                  ((and (= (tag x) "text") (ci-has " char schar aref row-major-aref elt " op))
                   (if (= (size vs) 2) (ca-store-string s x y v) (ci-bad s op)))
                  ((and (= (tag x) "bits") (ci-has " aref row-major-aref bit sbit elt " op))
                   (if (= (size vs) 2) (ca-store-bit s x y v) (ci-bad s op)))
                  ((= op "fill-pointer") (if (ca-view? x) (ca-view-set-fill s x v) (sh-fill s x v)))
                  ((and (= (tag x) "fill-vector") (or (= op "aref") (= op "row-major-aref") (= op "elt")))
                   (if (and (integer? (tag y)) (>= (pos y) 0) (< (pos y) (if (= op "elt") (pos (at x 0)) (size (at x 1)))))
                     (progn (set-at! (at x 1) (pos y) v) v) (ci-type-error s "index")))
                  ((= op "logical-pathname-translations") (cp-set-translations s vs v))
                  ((= (ci-key (ci-car place)) "lispect-xc-print::restart-associated-conditions")
                   (cs-restart-conditions s vs v))
                  ((= op "readtable-case")
                   (cond ((/= (tag x) "readtable") (ci-wrong s op x "readtable"))
                         ((ci-has " upcase downcase preserve invert " (ci-kw v))
                          (set-at! x 0 v)
                          (unless (= (ci-kw v) "upcase") (set-at! s 32 (ci-yes)) (set-at! x 3 (ci-yes))) v)
                         (else
                          (let ((choices (dl-pair (ci-cl-symbol s "member")
                                   (dl-pair (ci-keyword s "upcase") (dl-pair (ci-keyword s "downcase")
                                     (ci-two (ci-keyword s "preserve") (ci-keyword s "invert")))))))
                            (ci-exit s "error" (node "type-error")
                               (add (add (two "condition" (node "type-error") (node op)) v) choices))))))
                  ((= op "class-name") (cg-set-class-name s vs v))
                  ((= op "find-class") (cg-set-find-class s vs v))
                  ((= op "slot-value") (cg-slot s x y "store" v))
                  ((and (= (tag fn) "access") (= (get fn 0) "accessor")) (cg-slot s x (at fn 1) "store" v))
                  ((= op "macro-function")
                   (if (and (= (tag x) "sym") (cf-type s v (node "function")))
                     (progn (ci-put (at s 2) (ci-key x) (one "macro-hook" v)) v)
                     (ci-type-error s "macro-function")))
                  ((co-ordinal-place? place) (co-list-car-write s (co-ordinal-cell s (ci-key (ci-car place)) x) v))
                  ((= op "gethash") (cf-hash-set s y x v))
                  ((= op "get") (cf-put-symbol-property s vs v))
                  ((= op "symbol-plist")
                   (cond ((/= (size vs) 1) (ci-bad s op))
                         ((not (dl-kind x "symbolp")) (ci-wrong s op x "symbol"))
                         ((not (dl-kind v "listp")) (ci-wrong s op v "list"))
                         (else (ci-put (at s 9) (ci-key x) v))))
                  ((= op "symbol-value")
                   (cond ((/= (size vs) 1) (ci-bad s op))
                         ((not (dl-kind x "symbolp")) (ci-wrong s op x "symbol"))
                         (else (ci-store s (missing) (ci-key x) v))))
                  ((or (= op "symbol-function") (= op "fdefinition"))
                   (cond ((not (or (dl-kind x "symbolp") (and (= op "fdefinition") (se-simple-writer? x))))
                          (ci-wrong s op x "symbol"))
                         ((not (cf-type s v (node "function"))) (ci-wrong s op v "function"))
                         (else (ci-put (at s 1) (sx-name x) v))))
                  ((and (= (tag fn) "structure-op") (= (get fn 0) "get"))
                   (co-write-slot s fn x v))
                  ((and (or (= op "aref") (= op "row-major-aref") (= op "svref") (= op "elt")) (= (tag x) "vector"))
                   (if (= (size vs) 2) (ca-store-index s x y v) (ci-bad s op)))
                  (else
                    (let ((pair (cond ((= op "nth") (cf-nthcdr s x y)) ((= op "cadr") (ci-cdr x))
                                      ((or (= op "car") (= op "cdr") (= op "first") (= op "rest")) x)
                                      (else (ci-unsupported s (cat "place " op))))))
                      (if (ci-pair pair)
                        (progn (set-at! pair (if (or (= op "cdr") (= op "rest")) 1 0) v) v)
                        (ci-type-error s "expected pair")))))))))
 ; GETHASH place operands, including the optional default, precede
; the new value. A malformed place keeps the general writer path.
(defun co-hash-place-arity ((place node)) i64
  (if (and (ci-pair place) (= (ci-key (ci-car place)) "gethash")
           (ci-pair (ci-cdr place)) (ci-pair (ci-cdr (ci-cdr place))))
    (let ((tail (ci-cdr (ci-cdr (ci-cdr place)))))
      (cond ((ci-null tail) 2)
            ((and (ci-pair tail) (ci-null (ci-cdr tail))) 3)
            (else 0)))
    0))
(defun co-hash-place? ((place node)) bool (> (co-hash-place-arity place) 0))
(defun co-hash-place-write ((s node) (key node) (table node) (v node)) node
  (if (ci-ok s) (cf-hash-set s table key v) (ci-nil)))
(defun co-assign-hash ((s node) (env node) (place node) (value-form node)) node
  (let* ((key (ce-one s env (ci-first place 1)))
         (table (ce-one s env (ci-first place 2))))
    (when (= (co-hash-place-arity place) 3)
      (ce-one s env (ci-first place 3)) (progn0))
    (co-hash-place-write s key table (ce-one s env value-form))))
 ; ELT evaluates its sequence and index before the value; resolve the
; selected element at store time, because the value may mutate the spine.
(defun co-elt-place? ((place node)) bool
  (and (ci-pair place) (= (ci-key (ci-car place)) "elt")
       (ci-pair (ci-cdr place)) (ci-pair (ci-cdr (ci-cdr place)))
       (ci-null (ci-cdr (ci-cdr (ci-cdr place))))))
(defun co-capture-elt ((s node) (env node) (place node)) node
  (let* ((sequence (ce-one s env (ci-first place 1)))
         (index (ce-one s env (ci-first place 2)))
         (quote (ci-cl-symbol s "quote")))
    (dl-pair (ci-car place) (ci-two (ci-two quote sequence) (ci-two quote index)))))
 ; Capture place operands left-to-right before evaluating the new value.
(defun co-argument-place? ((place node)) bool
  (and (ci-pair place)
       (ci-has " apply aref row-major-aref bit sbit fill-pointer symbol-plist symbol-value get class-name find-class nth " (ci-key (ci-car place)))))
(defun co-capture-place-arguments ((s node) (env node) (place node)) node
  (let ((quote (ci-cl-symbol s "quote"))
        (args (ce-args s env (ci-cdr place) false)))
    (dl-pair (ci-car place)
      (dl-suffix (fold (i 0 (size args)) (forms (node "args"))
        (add forms (ci-two quote (at args i)))) 0))))
(defun co-getf-place? ((place node)) bool
  (and (ci-pair place) (= (ci-key (ci-car place)) "getf")))
(defun co-values-place? ((place node)) bool
  (and (ci-pair place) (= (ci-key (ci-car place)) "values")))
(defun co-capture-values ((s node) (env node) (place node)) node
  (let ((items (ci-pack s (ci-cdr place))))
    (dl-pair (ci-car place)
      (dl-suffix (fold (i 0 (size items)) (captured (node "args"))
        (add captured (if (ci-ok s) (co-capture-place s env (at items i)) (ci-nil)))) 0))))
(defun co-capture-field ((s node) (env node) (place node)) node
  (let* ((spec (ce-one s env (ci-first place 1))) (base (co-capture-place s env (ci-first place 2))))
    (dl-pair (ci-car place) (ci-two (ci-two (ci-cl-symbol s "quote") spec) base))))
(defun co-expand-place ((s node) (env node) (place node)) node
  (if (and (= (tag place) "sym") (ci-ok s)
           (not (found (ci-symbol-macro-cell s env (ci-key place)))))
    (progn (ci-budget s) place)
    (co-expand-general-place s env place)))
(defun co-expand-general-place ((s node) (env node) (place node)) node
  (let ((expanded (dl-box place)) (done (node "")))
    (while (and (ci-ok s) (not (found done)) (ci-budget s))
      (let ((form (dl-load expanded)))
        (if (= (tag form) "sym")
          (let ((m (ci-symbol-macro-cell s env (ci-key form))))
            (if (found m) (progn (dl-store expanded (at m 0)) (progn0)) (set-tag! done "yes")))
          (let ((packet (sh-macroexpand s env form false)))
            (dl-store expanded (at packet 0))
            (unless (dl-truth (at packet 1)) (set-tag! done "yes"))))))
    (dl-load expanded)))
; Adapt SBCL src/code/setf.lisp GET-SETF-EXPANSION: preserve five values,
; the lexical expansion environment and one evaluation of each place operand.
(defun co-setf-packet ((temps node) (forms node) (stores node) (writer node) (reader node)) node
  (add (add (add (two "values" temps forms) stores) writer) reader))
(defun co-setf-writer ((s node) (place node) (store node)) node
  (let* ((name (ci-car place)) (key (ci-key name))
         (setter (ci-two (ci-cl-symbol s "setf") name)))
    (if (or (found (ci-get (at s 21) (cat "short-setter:" key)))
            (found (ci-get (at s 21) (cat "defsetf:" key)))
            (and (ci-has " builtin structure-op " (tag (sx-defined s name))) (not (found (sx-defined s setter)))))
      (dl-pair (ci-cl-symbol s "setf") (ci-two place store))
      (dl-pair (ci-cl-symbol s "funcall")
               (dl-pair (ci-two (ci-cl-symbol s "function") setter)
                        (dl-pair store (ci-cdr place)))))))
(defun co-setf-variable-expansion ((s node) (place node)) node
  (let ((store (cf-gensym-counter s "NEW")))
    (co-setf-packet (ci-nil) (ci-nil) (ci-one store)
      (dl-pair (ci-cl-symbol s "setq") (ci-two place store)) place)))
(defun co-setf-call-expansion ((s node) (place node)) node
  (let* ((forms (ci-pack s (ci-cdr place)))
         (temps (fold (i 0 (size forms)) (out (node "args"))
                  (add out (cf-gensym-counter s "ARG"))))
         (store (cf-gensym-counter s "NEW"))
         (reader (dl-pair (ci-car place) (dl-suffix temps 0))))
    (if (ci-ok s)
      (co-setf-packet (dl-suffix temps 0) (dl-suffix forms 0) (ci-one store)
                     (co-setf-writer s reader store) reader) (ci-nil))))
(defun co-setf-expander ((s node) (place node)) node
  (if (ci-pair place)
    (ci-get (at s 21) (cat "define-setf-expander:" (ci-key (ci-car place))))
    (missing)))
(defun co-setf-expansion ((s node) (env node) (place node) (depth i64)) node
  (cond ((> depth 128) (ci-unsupported s "setf expansion depth"))
        ((not (ci-ok s)) (ci-nil))
        (else
          (let ((expander (co-setf-expander s place)))
            (if (found expander) (sh-expand s env expander place)
              (let ((expanded (sh-macroexpand-step s env place)))
                (cond ((not (ci-ok s)) (ci-nil))
                      ((dl-truth (at expanded 1)) (co-setf-expansion s env (at expanded 0) (+ depth 1)))
                      ((= (tag place) "sym") (co-setf-variable-expansion s place))
                      ((co-field-place? place) (xb-place s env place depth))
                      ((co-the-place? place)
                       (let ((parts (ci-pack s (ci-cdr place))))
                         (if (= (size parts) 2) (co-setf-expansion s env (at parts 1) (+ depth 1))
                           (ci-bad s "the place"))))
                      ((and (ci-pair place) (= (tag (ci-car place)) "sym")
                            (not (or (co-getf-place? place) (co-field-place? place) (co-values-place? place))))
                       (co-setf-call-expansion s place))
                      (else (ci-unsupported s "setf expansion for place")))))))))
(defun co-get-setf-expansion ((s node) (args node)) node
  (let ((n (size args)) (e (ci-arg args 1)))
    (cond ((or (< n 1) (> n 2)) (ci-bad s "get-setf-expansion"))
          ((not (or (ci-null e) (= (tag e) "environment")))
           (ci-type-error s "setf expansion environment"))
          (else (co-setf-expansion s (if (= (tag e) "environment") (at e 0) (missing))
                                  (ci-arg args 0) 0)))))
(defun co-capture-ordinal ((s node) (env node) (place node)) node
  (let ((cell (co-ordinal-cell s (ci-key (ci-car place)) (ce-one s env (ci-first place 1)))))
    (ci-two (ci-cl-symbol s "car") (ci-two (ci-cl-symbol s "quote") cell))))
; SBCL src/code/defsetfs.lisp DEFINE-SETF-EXPANDER THE forwards
; the underlying place, not the type as an evaluated operand. The native
; compiler already treats THE as a declaration (sx-convert); preserve the
; same rule here, including nested macros and multiple-value places.
(defun co-the-place? ((place node)) bool
  (and (ci-pair place) (= (ci-key (ci-car place)) "the")))
(defun co-capture-the ((s node) (env node) (place node)) node
  (let ((args (ci-cdr place)))
    (if (and (ci-pair args) (ci-pair (ci-cdr args))
             (ci-null (ci-cdr (ci-cdr args))))
      (co-capture-place s env (ci-first args 1))
      (ci-bad s "the place"))))
(defun co-capture-place ((s node) (env node) (place node)) node
  (co-capture-expanded s env (co-expand-place s env place)))
; CO-ASSIGN has already expanded the place to a fixed point. Reuse it
; before capturing the operands, including symbol macros and VALUES.
(defun co-capture-expanded ((s node) (env node) (expanded node)) node
    (cond ((not (ci-pair expanded)) expanded)
          ((co-the-place? expanded) (co-capture-the s env expanded))
          ((co-getf-place? expanded) (co-capture-getf s env expanded))
          ((co-field-place? expanded) (co-capture-field s env expanded))
          ((co-values-place? expanded) (co-capture-values s env expanded))
          ((co-ordinal-place? expanded) (co-capture-ordinal s env expanded))
          ((co-cxr-place? expanded) (co-capture-cxr s env expanded))
          (else (co-capture-place-arguments s env expanded))))
(defun co-capture-getf ((s node) (env node) (place node)) node
  (let ((forms (ci-pack s (ci-cdr place))) (quote (ci-cl-symbol s "quote")))
    (if (and (>= (size forms) 2) (<= (size forms) 3))
      (let* ((base (co-capture-place s env (at forms 0)))
             (indicator (ce-one s env (at forms 1)))
             (fallback (if (= (size forms) 3) (ce-one s env (at forms 2)) (ci-nil))))
        (dl-pair (ci-car place) (dl-suffix (add (two "args" base (ci-two quote indicator)) (ci-two quote fallback)) 0)))
      (ci-bad s "getf place"))))
(defun co-write-getf ((s node) (env node) (place node) (v node)) node
  (let* ((base (ci-first place 1)) (indicator (ce-one s env (ci-first place 2)))
         (plist (ce-one s env base)) (modified (cf-putf s plist indicator v)))
    (when (ci-ok s) (co-write s env base modified) (progn0)) v))
(defun co-assign ((s node) (env node) (forms node) (parallel bool)) node
  (let ((p (dl-box forms)) (v (dl-box (ci-nil))) (pending (node "")))
    (while (and (ci-more p) (ci-ok s))
      (let ((place (co-expand-place s env (ci-pop p))))
        (unless (ci-more p) (ci-bad s "missing value") (progn0))
        (let ((value-form (ci-pop p)))
          (cond
            ((and (not parallel) (co-hash-place? place))
             (dl-store v (co-assign-hash s env place value-form)) (progn0))
            ((and (not parallel) (co-ordinal-place? place))
             (dl-store v (co-assign-ordinal s env place value-form)) (progn0))
            (else
              (let* ((store-place (co-capture-expanded s env place))
                     (value (if (co-values-place? store-place) (sn-operand s env value-form) (ce-one s env value-form))))
                (if parallel (push! pending (two "" store-place value))
                  (progn (dl-store v (co-store-packet s env store-place value)) (progn0)))))))))
    (each pending (lambda ((pair node)) unit (co-store-packet s env (at pair 0) (at pair 1)) (progn0)))
    (if parallel (ci-nil) (at v 0))))
 ; Capture every operand before reading any place, and read before any store.
; A VALUES place gets one value per component, padding with NIL.
(defun co-store-packet ((s node) (env node) (place node) (v node)) node
  (if (co-values-place? place)
    (let ((parts (ci-pack s (ci-cdr place))) (packet (dl-values v)))
      (fold (i 0 (size parts)) (stored (node "values"))
        (if (ci-ok s)
          (let ((value (dl-get packet i))) (co-store-packet s env (at parts i) value) (add stored value))
          stored)))
    (co-write s env place (dl-primary v))))
(defun co-shift-places ((s node) (env node) (forms node) (rotate bool)) node
  (let* ((args (ci-pack s forms)) (n (- (size args) (if rotate 0 1))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((and (not rotate) (< n 1)) (ci-bad s "shiftf"))
          ((= n 0) (ci-nil))
          (else
            (let* ((places (fold (i 0 n) (acc (node "args"))
                             (add acc (if (ci-ok s) (co-capture-place s env (at args i)) (ci-nil)))))
                   (old (fold (i 0 n) (acc (node "args"))
                          (let ((place (at places i)))
                            (add acc (if (ci-ok s) (if (co-values-place? place) (sn-operand s env place)
                                                       (ce-one s env place)) (ci-nil))))))
                   (last-value (if rotate (at old 0) (if (ci-ok s) (sn-operand s env (at args n)) (ci-nil)))))
              (fold (i 0 n) (dummy 0)
                (when (ci-ok s) (co-store-packet s env (at places i)
                                   (if (= i (- n 1)) last-value (at old (+ i 1)))) (progn0)) 0)
              (if rotate (ci-nil) (at old 0)))))))
(defun co-update ((s node) (env node) (op str) (a node) (b node)) node
  (cond
    ((= op "pop") (let* ((place (co-capture-place s env a))
                         (x (ce-one s env place))) (co-write s env place (ci-cdr x)) (ci-car x)))
    ((= op "push")
     (let* ((x (ce-one s env a)) (place (co-capture-place s env b))
            (ls (ce-one s env place)))
       (co-write s env place (dl-pair x ls))))
    (else
      (let* ((place (co-capture-place s env a))
             (y (if (ci-null b) (iv-num 1) (ce-one s env b))) (x (ce-one s env place)))
        (if (and (dl-numeric? x) (dl-numeric? y))
          (let ((v (cn-op s x y (if (= op "incf") "+" "-"))))
            (if (ci-ok s) (co-write s env place v) (ci-nil)))
          (ci-type-error s op))))))
 ; PUSHNEW evaluates ITEM, captures the place once, reads its current value,
; and evaluates the keyword operands in order. ADJOIN owns the comparison.
(defun co-pushnew ((s node) (env node) (xs node)) node
  (if (not (and (ci-pair xs) (ci-pair (ci-cdr xs)))) (ci-bad s "pushnew")
    (let* ((item (ce-one s env (ci-car xs)))
           (place (co-capture-place s env (ci-first xs 1)))
           (old (ce-one s env place))
           (opts (ce-args s env (ci-cdr (ci-cdr xs)) false))
           (args (two "args" item old)))
      (each opts (lambda ((v node)) unit (push! args v) (progn0)))
      (if (ci-ok s) (co-write s env place (sl-set s env "adjoin" args)) (ci-nil)))))
 ; REMF evaluates place operands, then the indicator, then reads the place.
(defun co-remf ((s node) (env node) (xs node)) node
  (if (and (ci-pair xs) (ci-pair (ci-cdr xs)) (ci-null (ci-cdr (ci-cdr xs))))
    (let* ((place (dl-primary (sh-macroexpand s env (ci-car xs) false)))
           (captured (cond ((co-the-place? place) (co-capture-the s env place))
                           ((ci-pair place) (co-capture-place-arguments s env place))
                           (else place)))
           (indicator (ce-one s env (ci-first xs 1)))
           (plist (ce-one s env captured))
           (removal (if (ci-ok s) (cf-remove-property s plist indicator) (two "property-removal" plist (ci-nil)))))
      (when (and (ci-ok s) (dl-truth (at removal 1)))
        (co-write s env captured (at removal 0)) (progn0))
      (at removal 1))
    (ci-bad s "remf")))
; MULTIPLE-VALUE-SETQ is SETF of a VALUES place. Capture symbol-macro
; operands in source order before evaluating the value form once.
(defun co-set-values ((s node) (env node) (names node) (form node)) node
  (let* ((vars (ci-pack s names))
         (places (fold (i 0 (size vars)) (acc (node "args"))
                   (add acc (if (ci-ok s) (co-capture-place s env (at vars i)) (ci-nil)))))
         (vals (if (ci-ok s) (dl-values (sn-operand s env form)) (node "values"))))
    (fold (i 0 (size places)) (dummy 0)
      (when (ci-ok s) (co-write s env (at places i) (ci-arg vals i)) (progn0)) 0)
    (ci-arg vals 0)))
 ; The exhaustive CASE forms treat T and OTHERWISE as ordinary keys,
; and NIL as an empty key list. TYPECASE uses type designators instead.
(defun co-case-keys? ((op str)) bool (or (= op "case") (= op "ecase") (= op "ccase")))
(defun co-case-match? ((s node) (op str) (x node) (key node)) bool
  (cond ((and (or (= op "case") (= op "typecase"))
              (or (= (ci-key key) "otherwise") (= (tag key) "t"))) true)
        ((co-case-keys? op)
         (cond ((ci-null key) false) ((ci-pair key) (co-member key x)) (else (ci-eql x key))))
        (else (cf-type s x key))))
 ; The expected type is the set of accepted keys, or union of accepted types.
(defun co-case-expected ((s node) (op str) (clauses node)) node
  (let ((p (dl-box clauses)) (types (dl-box (ci-nil))))
    (while (ci-more p)
      (let ((k (ci-car (ci-pop p))))
        (if (co-case-keys? op)
          (if (ci-pair k)
            (let ((keys (dl-box k)))
              (while (ci-more keys) (dl-store types (dl-pair (ci-pop keys) (at types 0)))))
            (when (not (ci-null k)) (dl-store types (dl-pair k (at types 0))) (progn0)))
          (progn (dl-store types (dl-pair k (at types 0))) (progn0)))))
    (dl-pair (ci-cl-symbol s (if (co-case-keys? op) "member" "or")) (at types 0))))
(defun co-case-condition ((s node) (op str) (x node) (clauses node)) node
  (add (add (two "condition" (node "type-error") (node op)) x)
       (co-case-expected s op clauses)))
(defun co-case-error ((s node) (op str) (x node) (clauses node)) node
  (ci-exit s "error" (node "type-error") (co-case-condition s op x clauses)))
(defun co-case-select ((s node) (op str) (x node) (xs node)) node
  (let ((p (dl-box xs)) (selected (dl-box (missing))))
    (while (and (ci-more p) (ci-ok s) (not (found (at selected 0))))
      (let ((clause (ci-pop p)))
        (when (co-case-match? s op x (ci-car clause))
          (dl-store selected clause) (progn0))))
    (at selected 0)))
(defun co-case ((s node) (env node) (op str) (x node) (xs node)) node
  (let ((clause (co-case-select s op x xs)))
    (cond ((not (ci-ok s)) (ci-nil))
          ((found clause) (ce-body s env (ci-cdr clause)))
          ((begins op "e") (co-case-error s op x xs))
          (else (ci-nil)))))
 ; Capture the place's operands once. Only STORE-VALUE changes the place and
; retries the dispatch; an unrelated transfer retains its original identity.
(defun co-correctable-case ((s node) (env node) (op str) (place node) (clauses node)) node
  (let* ((captured (co-capture-place s env place))
         (current (dl-box (ce-one s env captured))) (selected (dl-box (missing))))
    (while (and (ci-ok s) (not (found (at selected 0))) (ci-budget s))
      (let ((choice (co-case-select s op (at current 0) clauses)))
        (if (found choice) (progn (dl-store selected choice) (progn0))
          (let* ((condition (co-case-condition s op (at current 0) clauses))
                 (packet (cs-request-store-value s condition)))
            (when (ci-ok s) (dl-store current (co-write s env captured (at packet 0))) (progn0))))))
    (if (and (ci-ok s) (found (at selected 0))) (ce-body s env (ci-cdr (at selected 0))) (ci-nil))))
; With no interactive place updates, CONTINUE retries the original test.
(defun co-assert ((s node) (env node) (xs node)) node
  (let ((test (ci-car xs)) (details (ci-cdr (ci-cdr xs))))
    (while (and (ci-budget s) (not (dl-truth (ce-one s env test))) (ci-ok s))
      (let ((args (if (ci-null details) (one "args" (dl-text "Assertion failed"))
                    (ce-args s env details false))))
        (when (ci-ok s)
          (cs-continue-error s (cs-condition-designator s "assert" "simple-error" args)) (progn0))))
    (ci-nil)))
; Port the restartable CHECK-TYPE expansion from SBCL macros.lisp.
; TYPE is syntax; evaluate a generalized place again after STORE-VALUE
; just as the upstream DO expansion does.
(defun co-check-type-condition ((s node) (value node) (type node) (description node)) node
  (add (add (two "condition" (node "type-error")
                 (node (if (= (tag description) "text") (get description 0) "check-type"))) value) type))
(defun co-check-type ((s node) (env node) (xs node)) node
  (let* ((args (ci-pack s xs)) (place (ci-arg args 0)) (type (ci-arg args 1)))
    (if (or (< (size args) 2) (> (size args) 3)
            (and (ci-pair type) (= (ci-key (ci-car type)) "quote")))
      (ci-bad s "check-type")
      (let ((value (dl-box (ce-one s env place))) (done (node "no")))
        (while (and (ci-ok s) (= (tag done) "no") (ci-budget s))
          (if (cf-type s (at value 0) type)
            (set-tag! done "yes")
            (when (ci-ok s)
              (let* ((description (if (= (size args) 3) (ce-one s env (at args 2)) (ci-nil)))
                     (condition (co-check-type-condition s (at value 0) type description))
                     (packet (if (ci-ok s) (cs-request-store-value s condition) (ci-nil))))
                (when (ci-ok s)
                  (co-write s env (co-capture-place s env place) (at packet 0))
                  (when (ci-ok s) (dl-store value (ce-one s env place)) (progn0))
                  (progn0))))))
        (ci-nil)))))
(defun co-case-clause ((s node) (env node) (clause node) (err node)) node
  (let* ((spec (ci-first clause 1)) (body (ci-cdr (ci-cdr clause))) (saved (at s 4))
         (specials (ce-let-specials s body))
         (scope (if (ci-pair spec) (ce-let-bind s env (ci-key (ci-car spec)) err specials) env))
         (value (ce-body s (ce-special-scope scope specials) body)))
    (set-at! s 4 saved) value))
(defun co-ignore-protected ((s node) (env node) (xs node) (token node)) node
  (let* ((saved (at s 27))
         (handler (add (add (two "case-handler" (node "error") (ci-nil)) saved) token)))
    (set-at! s 27 (dl-pair handler saved))
    (let ((v (ce-body s env xs)))
      (set-at! s 27 saved) v)))
; SBCL src/code/error.lisp HANDLER-CASE. Call the normal-return
; lambda with the complete packet after restoring the outer handlers.
; A condition from this lambda must never enter its sibling clauses.
(defun co-case-success ((s node) (env node) (clauses node) (packet node)) node
  (let ((p (dl-box clauses)) (success (dl-box (missing))))
    (while (and (ci-more p) (not (found (dl-load success))))
      (let ((clause (ci-pop p)))
        (when (= (ci-kw (ci-car clause)) "no-error")
          (dl-store success clause) (progn0))))
    (if (not (found (dl-load success))) packet
      (let ((fn (sn-template s env (ci-nil) (ci-cdr (dl-load success)))))
        (if (ci-ok s) (ce-call s env fn (dl-values packet)) (ci-nil))))))
(defun co-handler ((s node) (env node) (op str) (xs node)) node
  (let* ((ignore (= op "ignore-errors")) (bind (= op "handler-bind")) (token (node "case-token"))
         (v (cond (ignore (co-ignore-protected s env xs token)) (bind (cs-handlers s env xs)) (else (cs-case-protected s env xs token))))
         (status (at s 5)))
    (if (and (= (tag status) "handler-case") (same-node? (at status 0) token))
      (let ((choice (ci-take s)))
        (if ignore (two "values" (ci-nil) (at choice 1))
          (co-case-clause s env (at choice 0) (at choice 1))))
    (if (or (/= (tag status) "error") (and bind (> (size status) 2) (= (get status 2) "notified")))
      (if (and (ci-ok s) (= op "handler-case")) (co-case-success s env (ci-cdr xs) v) v)
      (let ((err (ci-take s)) (p (dl-box (if bind (ci-car xs) (ci-cdr xs)))) (r (dl-box (missing))))
        (when ignore (dl-store r (two "values" (ci-nil) err)) (progn0))
        (while (and (ci-more p) (ci-ok s) (not (found (at r 0))))
          (let* ((clause (ci-pop p)) (ty (ci-car clause)) (spec (ci-first clause 1)))
            (when (cf-type s err ty)
              (if bind
                (progn (ce-call s env (ce-one s env spec) (one "args" err)) (progn0))
                (progn (dl-store r (co-case-clause s env clause err)) (progn0))))))
        (if (found (at r 0)) (at r 0)
          (progn (when (ci-ok s) (set-at! s 5 status)) (ci-nil))))))))
; The loop variable and body declarations share one lexical scope, including
; the result form; the source expression is evaluated in the outer scope.
(defun co-iteration-scope ((s node) (env node) (key str) (value node) (specials node)) node
  (ce-special-scope (ce-let-bind s env key value specials) specials))
(defun co-peek ((p node)) str (ci-name (ci-car (at p 0))))
; A LOOP type is syntax, not a form to evaluate.
(defun co-optional-type ((s node) (p node) (clause str)) node
  (let ((name (co-peek p)))
    (cond ((= name "of-type") (ci-pop p)
           (if (ci-more p) (ci-pop p) (ci-bad s (cat "missing LOOP type for " clause))))
          ((ci-has " t bit fixnum bignum signed-byte unsigned-byte integer ratio rational real float short-float single-float double-float long-float complex number symbol list character string vector " name)
           (ci-pop p))
          (else (missing)))))
; A DO/DOING clause owns every consecutive compound form. The next
; non-compound token belongs to the surrounding LOOP grammar.
(defun co-do-forms ((p node) (first node)) node
  (let ((forms (one "args" first)))
    (while (and (ci-more p) (ci-pair (ci-car (at p 0))))
      (push! forms (ci-pop p)))
    (dl-suffix forms 0)))
(defun co-conditional-action? ((op str)) bool
  (ci-has " when if unless " op))
(defun co-aggregate-boolean? ((op str)) bool
  (ci-has " always never thereis " op))
; SBCL src/code/loop.lisp LOOP-DO-IF's GET-CLAUSE groups actions on
; each side of ELSE. For the early host, retain their order as native
; action records under the same test. See sbcl/COPYING (MIT, Symbolics).
(defun co-branch-actions ((s node) (p node)) node
  (let ((first (co-action s p)))
    (if (/= (co-peek p) "and") first
      (let ((body (one "branch-actions" first)))
        (while (and (ci-ok s) (= (co-peek p) "and"))
          (ci-pop p)
          (if (or (not (ci-more p)) (ci-has " and else end " (co-peek p)))
            (progn (ci-bad s "missing LOOP action after AND") (progn0))
            (push! body (co-action s p))))
        body))))
(defun co-conditional-action ((s node) (p node) (op str) (form node)) node
  (let ((act (two op form (co-branch-actions s p))))
    (when (and (ci-ok s) (= (co-peek p) "else"))
      (ci-pop p) (push! act (co-branch-actions s p)) (progn0))
    (when (and (ci-ok s) (= (co-peek p) "end")) (ci-pop p) (progn0))
    act))
(defun co-action-core ((s node) (p node)) node
  (let* ((op (ci-name (ci-pop p))) (form (ci-pop p)))
    (cond
      ((co-conditional-action? op)
       (co-conditional-action s p op form))
      ((or (= op "do") (= op "doing"))
       (one "do-body" (co-do-forms p form)))
      ((= op "minimizing") (one "minimize" form))
      ((= op "maximizing") (one "maximize" form))
      ((ci-has " collect collecting sum summing count counting append appending nconc nconcing while until return always never thereis minimize maximize " op)
       (one op form))
      (else (ci-unsupported s (cat "loop action " op))))))
 ; Parse INTO at the accumulator itself, not the enclosing conditional.
(defun co-accumulator-kind ((op str)) str
  (cond ((or (begins op "collect") (begins op "append") (begins op "nconc")) "list")
        ((or (begins op "sum") (begins op "count")) "number")
        ((or (= op "minimize") (= op "maximize")) "extreme")
        (else "")))
(defun co-action ((s node) (p node)) node
  (let* ((a (co-action-core s p)) (op (tag a)) (kind (co-accumulator-kind op))
         (target (if (and (ci-ok s) (= (co-peek p) "into"))
                     (progn (ci-pop p) (ci-pop p)) (missing))))
    (if (and (found target) (or (= kind "") (/= (tag target) "sym") (ci-keyword? target)))
      (ci-bad s "invalid LOOP INTO")
      (progn
        (when (and (ci-ok s) (or (= kind "number") (= kind "extreme")))
          (let ((type (co-optional-type s p op)))
            (when (found type) (push! a type))))
        (if (found target) (two "into" a target) a)))))
; SUM and COUNT start with an additive identity of the declared float format.
; Unrestricted COMPLEX starts at exact zero so addition preserves exact parts.
(defun co-accumulator-zero ((s node) (action node)) node
  (let ((zero (iv-num 0)) (type (if (> (size action) 1) (at action 1) (missing))))
    (if (or (not (found type)) (ci-null type)) zero
      (let* ((parts (cf-complex-restricted-kind type))
             (scalar (if (= parts "") type (node parts)))
             (kind (cond
                     ((dl-truth (dl-primary (cf-subtypep s (two "args" scalar (node "double-float"))))) "double")
                     ((dl-truth (dl-primary (cf-subtypep s (two "args" scalar (node "float"))))) "single")
                     (else ""))))
        (if (= kind "") zero
          (let ((value (dl-to-float zero kind)))
            (if (= parts "") value (dl-complex value value))))))))
; Register accumulators before iteration, including unvisited branches.
(defun co-list-builder () node
  (let ((head (dl-pair (ci-nil) (ci-nil)))) (two "loop-list" head head)))
(defun co-collector-result ((state node)) node
  (let ((list-result (ci-cdr (at (at state 0) 0))))
    (if (ci-null list-result) (at state 1) list-result)))
(defun co-register-collectors ((s node) (scope node) (names node) (states node) (state node) (a node) (evaluate bool)) unit
  (let* ((op (tag a)) (kind (co-accumulator-kind op)))
    (cond ((= op "branch-actions")
           (each a (lambda ((part node)) unit
             (when (ci-ok s) (co-register-collectors s scope names states state part evaluate)))))
          ((co-conditional-action? op)
           (co-register-collectors s scope names states state (at a 1) evaluate)
           (when (and (ci-ok s) (= (size a) 3))
             (co-register-collectors s scope names states state (at a 2) evaluate)))
          ((= op "into")
           (let* ((action (at a 0)) (key (ci-key (at a 1))) (kind (co-accumulator-kind (tag action)))
                  (prior (lookup states key)))
             (cond ((found prior)
                    (let ((sub (at prior 0)))
                      (if (/= (tag sub) kind) (progn (ci-bad s "incompatible LOOP named accumulators") (progn0))
                        (push! a sub))))
                   ((found (lookup names key)) (ci-bad s "repeated LOOP accumulator variable") (progn0))
                   (else
                    (let* ((initial (if (and evaluate (= kind "number")) (co-accumulator-zero s action) (ci-nil)))
                           (sub (two kind (co-list-builder) initial)))
                      (push! states (one key sub))
                      (put names key)
                      (when evaluate
                        (dl-store scope (ci-env (at scope 0) key initial))
                        (push! a sub)))))))
          ((and (/= kind "") (found (at state 2)))
           (ci-bad s "anonymous LOOP accumulation with ALWAYS, NEVER or THEREIS") (progn0))
          ((and evaluate (= kind "number"))
           (unless (dl-numeric? (at state 1))
             (set-at! state 1 (co-accumulator-zero s a))))
          (else (progn0)))))
 ; Parse the arithmetic clauses in source order; evaluation order is
 ; independent of their keyword order. Keep one driver representation.
(defun co-range-clause? ((name str)) bool
  (ci-has " from upfrom downfrom below to upto above downto by " name))
(defun co-range-driver ((s node) (env node) (p node) (var node) (kind str) (expr node) (evaluate bool)) node
  (let ((clause (node kind)) (form (dl-box expr)) (start (dl-box (iv-num 0)))
        (high (dl-box (missing))) (step (dl-box (iv-num 1)))
        (from (node "")) (bound (node "")) (by (node "")))
    (while (and (ci-ok s) (found clause))
      (let* ((name (tag clause)) (value (if evaluate (ce-one s env (at form 0)) (ci-nil))))
        (cond ((ci-has " from upfrom downfrom " name)
               (if (found from) (ci-bad s "duplicate LOOP start")
                 (progn (set-tag! from name) (dl-store start value))) (progn0))
              ((= name "by")
               (if (found by) (ci-bad s "duplicate LOOP step")
                 (progn (set-tag! by name) (dl-store step value))) (progn0))
              (else (if (found bound) (ci-bad s "duplicate LOOP bound")
                      (progn (set-tag! bound name) (dl-store high value))) (progn0))))
      (if (co-range-clause? (co-peek p))
        (progn (set-tag! clause (ci-name (ci-pop p))) (dl-store form (ci-pop p)) (progn0))
        (set-tag! clause "")))
    (let* ((down (or (= (tag from) "downfrom") (ci-has " above downto " (tag bound))))
           (end (if (and down (= (tag bound) "to")) "downto" (tag bound)))
           (delta (at step 0)))
      (cond ((not (ci-ok s)) (ci-nil))
            ((or (and (= (tag from) "upfrom") down)
                 (and (= (tag from) "downfrom") (ci-has " below upto " (tag bound))))
             (ci-bad s "conflicting LOOP directions"))
            ((not evaluate) (missing))
            ((not (and (dl-numeric? (at start 0)) (dl-real? delta)
                       (cn-real-test s ">" delta (iv-num 0))
                       (or (not (found (at high 0)))
                           (and (dl-real? (at start 0)) (dl-real? (at high 0))))))
             (ci-type-error s "loop bounds"))
            (else (add (add (add (two "range" var (at start 0)) (at high 0)) (node end))
                       (if down (cn-negate delta) delta)))))))
(defun co-driver ((s node) (env node) (p node) (names node) (evaluate bool)) node
  (let* ((var (ci-pop p)) (start (ci-name (ci-pop p)))
         (kind (cond ((= start "of-type") (ci-pop p) (ci-name (ci-pop p)))
                     ((ci-has " t fixnum integer float real number symbol list " start) (ci-name (ci-pop p)))
                     (else start))) (expr (ci-pop p)))
    (cond ((= kind "being") (co-being-driver s env p var expr names evaluate))
          ((= kind "=")
           (if (= (co-peek p) "then")
             (progn (ci-pop p) (add (add (two "then" var expr) (ci-pop p)) (missing)))
             (two "compute" var expr)))
          ((or (= kind "in") (= kind "on") (= kind "across"))
           (let ((seq (if evaluate (ce-one s env expr) (ci-nil))))
             (if (and evaluate (/= kind "across") (not (dl-kind seq "listp")))
               (ci-wrong s "LOOP list source" seq "list")
               (let ((d (two kind var (if (and evaluate (= kind "across")) (dl-suffix (cf-sequence s seq) 0) seq))))
                 (if (= (co-peek p) "by")
                   (progn (ci-pop p)
                     (let ((by (ci-pop p))) (if evaluate (add d (ce-one s env by)) d)))
                   d)))))
          ((co-range-clause? kind) (co-range-driver s env p var kind expr evaluate))
          (else (ci-unsupported s (cat "loop driver " kind))))))
; Arithmetic LOOP advances from the visible lexical variable, including
; any body assignment; the first value is the evaluated start expression.
(defun co-range-value ((s node) (env node) (d node) (started bool)) node
  (cond ((not started) (at d 1))
        ((ci-null (at d 0)) (cn-op s (at d 1) (at d 4) "+"))
        (else
         (let ((cell (ci-local env (ci-key (at d 0)))))
           (if (and (found cell) (dl-numeric? (at cell 0)))
               (cn-op s (at cell 0) (at d 4) "+")
               (ci-type-error s "loop variable"))))))
 ; IN consumes elements and rejects a non-NIL dotted tail; ON walks
; successive cons tails and terminates when no cons remains.
(defun co-list-step ((s node) (env node) (d node) (done node)) node
  (let ((v (at d 1)))
    (cond ((ci-pair v)
           (set-at! d 1 (if (> (size d) 2)
             (dl-primary (ce-call s env (at d 2) (one "args" v))) (ci-cdr v)))
           (if (= (tag d) "on") v (ci-car v)))
          ((and (= (tag d) "in") (not (ci-null v))) (ci-wrong s "LOOP IN tail" v "list"))
          (else (set-tag! done "t") (ci-nil)))))
(defun co-step ((s node) (env node) (d node) (done node) (started bool)) node
  (let ((v (at d 1)))
    (cond
      ((= (tag d) "then")
       (let ((next (if (found (at d 3))
                     (ce-one s env (at d 2))
                     (ce-one s env v))))
         (set-at! d 3 next) next))
      ((= (tag d) "compute") (ce-one s env v))
      ((= (tag d) "range")
       (let ((bound (get d 3)) (hi (at d 2)) (next (co-range-value s env d started)))
         ; An ignored NIL variable keeps its own current value, not a binding.
         (when (and (ci-ok s) (ci-null (at d 0))) (set-at! d 1 next))
         (when (and (ci-ok s) (found hi))
           (let ((op (cond ((= bound "below") ">=") ((= bound "above") "<=")
                           ((= bound "downto") "<") (else ">"))))
             (when (cn-real-test s op next hi) (set-tag! done "t"))))
         next))
      (else (co-list-step s env d done)))))
(defun co-list-push ((builder node) (value node)) unit
  (let ((tail (ci-one value)))
    (set-at! (at builder 1) 1 tail)
    (set-at! builder 1 tail)))
(defun co-list-splice ((s node) (builder node) (input node) (copy bool) (op str)) unit
  (cond ((ci-null input) (progn0))
        ((not (ci-pair input)) (ci-wrong s op input "list") (progn0))
        (else
         (let ((p (dl-box input)))
           (if copy
             (progn
               (while (and (ci-more p) (ci-budget s)) (co-list-push builder (ci-pop p)))
               (when (ci-ok s) (set-at! (at builder 1) 1 (dl-load p))))
             (progn
               (while (and (ci-pair (ci-cdr (dl-load p))) (ci-budget s)) (ci-next p))
               (when (ci-ok s)
                 (set-at! (at builder 1) 1 input)
                 (set-at! builder 1 (dl-load p)))))))))
(defun co-effect ((s node) (env node) (act node) (state node) (it node)) unit
  (let* ((op (tag act)) (form (at act 0))
         (v (cond ((or (= op "into") (= op "branch-actions")) (ci-nil))
                  ((= op "do-body") (ce-body s env form))
                  ((and (found it) (= (tag form) "sym") (= (ci-name form) "it")) it)
                  ((= op "return") (sn-operand s env form))
                  (else (ce-one s env form))))
         (yes (dl-truth v)))
    (when (ci-ok s)
      (cond
        ((= op "branch-actions")
         (fold (i 0 (size act)) (unused 0)
           (when (and (ci-ok s) (not (found state)))
             (co-effect s env (at act i) state (if (= i 0) it (missing)))) 0)
         (progn0))
        ((= op "into")
         (let ((sub (at act 2)))
           (co-effect s env form sub it)
           (when (ci-ok s) (ci-store s env (ci-key (at act 1)) (co-collector-result sub)) (progn0))))
        ((co-conditional-action? op)
         (let ((branch (if (= yes (/= op "unless")) 1 2)))
           (when (< branch (size act))
             (co-effect s env (at act branch) state (if (= branch 1) v (missing))))))
        ((or (= op "while") (= op "until")) (when (= yes (= op "until")) (set-tag! state "done")))
        ((or (co-aggregate-boolean? op) (= op "return"))
         (when (or (= op "return") (= yes (/= op "always")))
           (set-at! state 1 (if (or (= op "return") (= op "thereis")) v (ci-nil))) (set-tag! state "exit")))
        ((begins op "collect") (co-list-push (at state 0) v))
        ((or (begins op "append") (begins op "nconc")) (co-list-splice s (at state 0) v (begins op "append") op))
        ((or (begins op "sum") (begins op "count"))
         (let ((n (if (begins op "sum") v (iv-num (if yes 1 0)))))
           (if (and (dl-numeric? n) (dl-numeric? (at state 1))) (set-at! state 1 (cn-op s (at state 1) n "+"))
             (progn (ci-type-error s op) (progn0)))))
        ((or (= op "maximize") (= op "minimize"))
         (cond ((not (dl-real? v)) (ci-type-error s op) (progn0))
               ((or (ci-null (at state 1)) (cn-real-test s (if (= op "maximize") ">" "<") v (at state 1))) (set-at! state 1 v))
               (else (progn0))))
        (else (progn0))))))
(defun co-loop-variable ((s node) (names node) (var node) (depth i64)) unit
  (cond ((or (not (ci-ok s)) (ci-null var)) (progn0))
        ((> depth 150) (ci-bad s "loop binding too deep") (progn0))
        ((ci-pair var)
         (co-loop-variable s names (ci-car var) (+ 1 depth))
         (co-loop-variable s names (ci-cdr var) (+ 1 depth)))
        ((or (/= (tag var) "sym") (found (lookup names (ci-key var))))
         (ci-bad s "invalid or repeated loop variable") (progn0))
        (else (put names (ci-key var)))))
 ; Hash iteration has already copied each entry into a fresh pair.
; Collecting exactly those two values with the original CONS does not
; need a second list, lexical cells, or evaluator dispatch.
(defun co-hash-pair-collect? ((s node) (env node) (drivers node) (actions node)) bool
  (and (ci-ok s) (= (size drivers) 1) (= (size actions) 1)
       (= (tag (at drivers 0)) "hash-entries")
       (ci-has " collect collecting " (tag (at actions 0)))
       (let* ((pattern (at (at drivers 0) 0)) (k (ci-car pattern)) (v (ci-cdr pattern))
              (form (at (at actions 0) 0)) (op (ci-car form)))
         (and (= (tag k) "sym") (= (tag v) "sym") (not (ci-keyword? k)) (not (ci-keyword? v))
              (not (ci-eql k v)) (= (ci-key op) "cons")
              (ci-pair (ci-cdr form)) (ci-pair (ci-cdr (ci-cdr form)))
              (ci-null (ci-cdr (ci-cdr (ci-cdr form))))
              (ci-eql k (ci-first form 1)) (ci-eql v (ci-first form 2))
              (not (found (ce-function s env op true)))
              (not (found (ce-function s env op false)))))))
(defun co-hash-pair-collect ((s node) (driver node)) node
  (let ((items (at driver 1)) (cur (dl-box (at driver 1))))
    ; Charge real traversal work; do not increase the evaluation limit.
    (while (and (ci-more cur) (ci-budget s)) (ci-next cur))
    (if (ci-ok s) items (ci-nil))))
; FOR ... AND forms one parallel binding/stepping group. Separate FOR
; clauses remain sequential. Evaluate each group before exposing any value.
(defun co-driver-group ((s node) (env node) (p node) (names node) (evaluate bool)) node
  (co-loop-variable s names (ci-car (at p 0)) 0)
  (let ((first (if (ci-ok s) (co-driver s env p names evaluate) (missing))))
    (if (/= (co-peek p) "and") first
      (let ((group (one "parallel-drivers" first)))
        (while (and (ci-ok s) (= (co-peek p) "and"))
          (ci-pop p)
          (co-loop-variable s names (ci-car (at p 0)) 0)
          (when (ci-ok s) (push! group (co-driver s env p names evaluate))))
        group))))
 ; Initialize driver bindings once, after one sequential/parallel group
; has evaluated its initial forms. A later FOR can see the earlier
; arithmetic start, while IN/ACROSS/= variables initially contain NIL.
(defun co-initial-driver-scope ((env node) (d node)) node
  (if (= (tag d) "parallel-drivers")
    (fold (i 0 (size d)) (scope env) (co-initial-driver-scope scope (at d i)))
    (cg-bind env (at d 0) (if (= (tag d) "range") (at d 1) (ci-nil)))))
(defun co-bind-driver-value ((scope node) (d node) (v node)) unit
  (co-rebind (at scope 0) (at d 0) v))
(defun co-step-driver-group ((s node) (scope node) (d node) (state node) (started bool)) unit
  (if (= (tag d) "parallel-drivers")
    (let ((pending (node "")))
      (each d (lambda ((member node)) unit
        (when (and (ci-ok s) (not (found state)))
          (let ((v (co-step s (at scope 0) member state started)))
            (when (and (ci-ok s) (not (found state)))
              (push! pending (two "driver-value" member v)))))))
      (when (ci-ok s)
        (each pending (lambda ((item node)) unit
          (co-bind-driver-value scope (at item 0) (at item 1))))))
    (let ((v (co-step s (at scope 0) d state started)))
      (when (and (ci-ok s) (not (found state)))
        (co-bind-driver-value scope d v)))))
; SBCL src/code/loop.lisp LOOP-OPTIONAL-TYPE and LOOP-DO-WITH.
; The type form is syntax, not an initializer. WITH ... AND evaluates
; the initializers in the same incoming scope; separate WITHs are sequential.
(defun co-with-default ((s node) (var node) (type node)) node
  (cond ((or (not (found type)) (ci-null type) (ci-null var)) (ci-nil))
        ((ci-pair var)
         (dl-pair (co-with-default s (ci-car var) (if (ci-pair type) (ci-car type) type))
                  (co-with-default s (ci-cdr var) (if (ci-pair type) (ci-cdr type) type))))
        ((cf-type s (ci-nil) type) (ci-nil))
        ((cf-type s (iv-num 0) type) (iv-num 0))
        ((cf-type s (dl-to-float (iv-num 0) "single") type) (dl-to-float (iv-num 0) "single"))
        ((cf-type s (dl-to-float (iv-num 0) "double") type) (dl-to-float (iv-num 0) "double"))
        ((cf-type s (one "char" (node "x")) type) (one "char" (node "x")))
        ((cf-type s (dl-text "") type) (dl-text ""))
        ((cf-type s (dl-vector (node "args")) type) (dl-vector (node "args")))
        (else (ci-unsupported s "LOOP WITH implicit typed initializer"))))
(defun co-with-group ((s node) (env node) (p node) (names node) (evaluate bool)) node
  (let ((pending (node "")) (more (node "yes")))
    (while (and (ci-ok s) (found more))
      (let ((var (ci-pop p)))
        (co-loop-variable s names var 0)
        (let* ((type (co-optional-type s p "WITH"))
               (v (if (= (co-peek p) "=")
                    (progn (ci-pop p) (let ((form (ci-pop p))) (if evaluate (ce-one s env form) (ci-nil))))
                    (if evaluate (co-with-default s var type) (ci-nil)))))
          (when (and evaluate (ci-ok s)) (push! pending (two "with-binding" var v)))))
      (if (= (co-peek p) "and") (progn (ci-pop p) (progn0)) (set-tag! more "")))
    (if (ci-ok s)
      (fold (i 0 (size pending)) (scope env)
        (let ((binding (at pending i))) (cg-bind scope (at binding 0) (at binding 1))))
      env)))
(defun co-loop-forms ((s node) (p node) (forms node) (op str)) unit
  (if (not (ci-pair (ci-car (dl-load p))))
    (progn (ci-bad s (cat3 "missing LOOP " op " form")) (progn0))
    (while (ci-pair (ci-car (dl-load p))) (push! forms (ci-pop p)))))
(defun co-repeat-count ((s node) (value node)) i64
  (if (not (dl-real? value))
    (progn (ci-wrong s "repeat" value "real") 0)
    (let ((count (dl-primary (cf-numeric s "ceiling" (one "args" value) value (ci-nil)))))
      (cond ((not (ci-ok s)) 0)
            ((dl-neg? (tag count)) 0)
            ((integer? (tag count)) (pos count))
            (else 9223372036854775807)))))
(defun co-loop ((s node) (env node) (xs node) (evaluate bool)) node
  (let ((p (dl-box xs)) (drivers (node "")) (names (node "")) (actions (node "")) (scope (dl-box env))
        (label (dl-box (ci-nil))) (initially (node "args")) (finally (node "args"))
        (state (add (two "" (co-list-builder) (ci-nil)) (node "")))
        (limit (node "-1")) (again (iv-num 0)))
    (when evaluate
      (let ((name (if (= (co-peek p) "named") (ci-first xs 1) (ci-nil))))
        (dl-store scope (ce-block-scope env name)) (progn0)))
    (while (and (ci-more p) (ci-ok s))
      (let ((op (co-peek p)))
        (cond
          ((= op "named") (ci-pop p) (dl-store label (ci-pop p)) (progn0))
          ((= op "end") (ci-pop p) (progn0))
          ((or (= op "for") (= op "as")) (ci-pop p)
           (let ((d (co-driver-group s (dl-load scope) p names evaluate)))
             (when (and evaluate (ci-ok s)) (push! drivers d)
               (dl-store scope (co-initial-driver-scope (dl-load scope) d))) (progn0)))
          ((= op "initially") (ci-pop p) (co-loop-forms s p initially op))
          ((= op "finally") (ci-pop p) (co-loop-forms s p finally op))
          ((= op "with") (ci-pop p)
           (dl-store scope (co-with-group s (dl-load scope) p names evaluate)) (progn0))
          ((= op "repeat") (ci-pop p)
           (let ((form (ci-pop p)))
             (when evaluate (move limit (co-repeat-count s (ce-one s (dl-load scope) form))))))
          ((ci-pair (ci-car (dl-load p))) (push! actions (one "do" (ci-pop p))))
          (else
            (let ((a (co-action s p)))
              (when (co-aggregate-boolean? op) (set-tag! (at state 2) "aggregate"))
              (when (or (= op "never") (= op "always")) (set-at! state 1 (ci-yes)))
              (push! actions a))))))
    (let ((states (node "")))
      (each actions (lambda ((a node)) unit
        (when (ci-ok s) (co-register-collectors s scope names states state a evaluate)))))
    (cond ((not evaluate) (ci-nil))
          ((not (ci-ok s)) (ce-end-block s (ce-block-target (dl-load scope) (dl-load label)) (ci-nil)))
          ((and (ci-null (dl-load label)) (= (size initially) 0) (= (size finally) 0) (= (pos limit) -1)
                (co-hash-pair-collect? s (dl-load scope) drivers actions))
           (co-hash-pair-collect s (at drivers 0)))
          (else
           (ce-body s (dl-load scope) (dl-suffix initially 0))
           (while (and (ci-ok s) (not (found state)) (/= (pos again) (pos limit)) (ci-budget s))
             (each drivers (lambda ((d node)) unit
               (when (and (ci-ok s) (not (found state)))
                 (co-step-driver-group s scope d state (> (pos again) 0)))))
             (each actions (lambda ((a node)) unit
               (when (and (ci-ok s) (not (found state)))
                 (co-effect s (dl-load scope) a state (missing)))))
             (move again (+ 1 (pos again))))
           (when (= (get s 5) "loop-finish") (ci-take s) (progn0))
           (when (and (ci-ok s) (/= (tag state) "exit"))
             (ce-body s (dl-load scope) (dl-suffix finally 0)) (progn0))
           (ce-end-block s (ce-block-target (dl-load scope) (dl-load label))
             (if (= (tag state) "exit") (at state 1) (co-collector-result state)))))))
(defun co-rebind ((env node) (pattern node) (v node)) unit
  (cond ((ci-null pattern) (progn0))
        ((ci-pair pattern) (co-rebind env (ci-car pattern) (ci-car v)) (co-rebind env (ci-cdr pattern) (ci-cdr v)))
        (else (let ((cell (ci-local env (ci-key pattern))))
                (when (found cell) (set-at! cell 0 v))))))


; PROG and DO bodies have lexical tags and an implicit NIL block. DO
; stages the step values, DO* makes each assignment visible to the next.
(defun co-program ((s node) (env node) (op str) (bindings node) (tail node)) node
  (let* ((serial (or (= op "do*") (= op "prog*"))) (looping (or (= op "do") (= op "do*")))
         (specs (ci-pack s bindings)) (body (if looping (ci-cdr tail) tail)) (end (ci-car tail))
         (specials (ce-let-specials s body))
         (scope (dl-box (ce-block-scope env (ci-nil)))) (saved (at s 4)) (steps (node "args")) (deferred (node "")))
    (each specs (lambda ((b node)) unit
      (let* ((var (if (ci-pair b) (ci-car b) b))
             (value (ce-one s (if serial (at scope 0) env) (ci-first b 1))))
        (if serial (progn (dl-store scope (ce-let-bind s (at scope 0) (ci-key var) value specials)) (progn0))
          (push! deferred (one (ci-key var) value)))
        (when (ci-pair (ci-cdr (ci-cdr b))) (push! steps var) (push! steps (ci-first b 2))))))
    (each deferred (lambda ((b node)) unit (dl-store scope (ce-let-bind s (at scope 0) (tag b) (at b 0) specials)) (progn0)))
    (let* ((e (ce-special-scope (at scope 0) specials)) (step (dl-suffix steps 0)) (regions (sn-tagbody s e body 0))
           (v (if looping
                (progn
                  (while (and (ci-budget s) (ci-null (ce-one s e (ci-car end))) (ci-ok s))
                    (sn-go-regions s e regions)
                    (when (ci-ok s) (co-assign s e step (not serial)) (progn0)))
                  (ce-body s e (ci-cdr end)))
                (sn-go-regions s e regions))))
      (set-at! s 4 saved) (ce-end-block s (ce-block-target (dl-load scope) (ci-nil)) v))))


; Package iteration snapshots only the symbols visible under the requested rule.
(defun co-symbol-driver ((s node) (env node) (p node) (var node) (evaluate bool)) node
  (let* ((name (ci-name (ci-pop p))) (rel (co-peek p))
         (explicit (or (= rel "of") (= rel "in")))
         (form (if explicit (progn (ci-pop p) (ci-pop p)) (missing))))
    (if (not evaluate) (missing)
      (let* ((designator (if explicit (ce-one s env form) (ci-var s "*package*")))
             (pkg (cf-package-designator s designator)) (items (node "args")))
        (cond
          ((not (ci-ok s)) (ci-nil))
          ((not (cf-package-designator? designator))
           (ci-wrong s "loop package" designator "package-designator"))
          ((not (found pkg)) (cs-missing-package s designator))
          (else
            (sh-symbols pkg (begins name "external-symbol") items)
            (when (or (= name "symbol") (= name "symbols"))
              (each (at pkg 2) (lambda ((used node)) unit
                (let ((inherited (node "args")))
                  (sh-symbols used true inherited)
                  (each inherited (lambda ((sym node)) unit
                    (when (same-node? (ci-search pkg (ci-name sym)) sym) (push! items sym))))))))
            (two "in" var (dl-suffix items 0))))))))
(defun co-being-driver ((s node) (env node) (p node) (var node) (quantifier node) (names node) (evaluate bool)) node
  (cond ((not (ci-has " each the " (ci-name quantifier))) (ci-bad s "invalid LOOP iteration quantifier"))
        ((ci-has " symbol symbols external-symbol external-symbols present-symbol present-symbols " (co-peek p))
         (co-symbol-driver s env p var evaluate))
        (else (co-hash-driver s env p var names evaluate))))
(defun co-hash-driver ((s node) (env node) (p node) (var node) (names node) (evaluate bool)) node
  (let* ((name (ci-name (ci-pop p))) (keys (ci-has " hash-key hash-keys " name))
         (rel (ci-name (ci-pop p))) (form (ci-pop p))
         (other (if (= (co-peek p) "using")
                    (progn (ci-pop p)
                      (let ((spec (ci-pop p)))
                        (if (and (sn-arity spec 2 2)
                                 (= (ci-name (ci-car spec)) (if keys "hash-value" "hash-key")))
                          (ci-first spec 1)
                          (ci-bad s "invalid LOOP hash USING clause"))))
                    (ci-nil))))
    (co-loop-variable s names other 0)
    (cond ((not (ci-ok s)) (ci-nil))
          ((not (and (ci-has " of in " rel) (or keys (ci-has " hash-value hash-values " name))))
           (ci-unsupported s (cat "loop iteration over " name)))
          ((not evaluate) (missing))
          (else
           (let ((h (ce-one s env form)) (items (node "args"))
                 (pattern (if keys (dl-pair var other) (dl-pair other var))))
             (cond ((not (ci-ok s)) (ci-nil))
                   ((/= (tag h) "hash") (ci-wrong s "loop hash source" h "hash-table"))
                   (else
                    (each (at h 0) (lambda ((bucket node)) unit
                      (each bucket (lambda ((entry node)) unit
                        (when (and (> (size entry) 1) (found (at entry 0)))
                          (push! items (dl-pair (at entry 1) (at entry 0))))))))
                    (two "hash-entries" pattern (dl-suffix items 0)))))))))
