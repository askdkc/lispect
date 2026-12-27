; Boundary between converted SBCL routines and the Lispect image.
; Primitives signal through the image transfer cell, including type/arity
; errors. The representation of a byte specifier is a (size . position) pair.
(defun sp-running ((s node) (stop node)) bool (and (ci-ok s) (= (size stop) 0)))
(defun sp-end ((stop node) (v node)) node (when (= (size stop) 0) (push! stop v)) v)
(defun sp-arity ((s node) (args node) (op str) (lo i64) (hi i64)) bool
  (if (and (>= (size args) lo) (or (< hi 0) (<= (size args) hi))) (ci-ok s)
    (progn (ci-bad s op) false)))
(defun sp-integer-args? ((s node) (op str) (args node)) bool
  (fold (i 0 (size args)) (ok true)
    (if (and ok (not (dl-number? (at args i))))
      (progn (ci-wrong s op (at args i) "integer") false) ok)))
(defun sp-valid ((s node) (args node) (op str) (lo i64) (hi i64) (key str)) bool
  (let ((n (size args)))
    (cond
      ((or (< n lo) (and (>= hi 0) (> n hi))) (ci-bad s op) false)
      ((not (ci-ok s)) false)
      ((and (/= key "") (or (/= (rem (- n lo) 2) 0)
         (and (ci-null (ci-opt args lo "allow-other-keys" (ci-nil)))
           (fold (i 0 (/ (- n lo) 2)) (bad false)
             (let ((k (ci-kw (at args (+ lo (* i 2))))))
               (or bad (and (not (ci-has (cat3 " " key " ") k)) (/= k "allow-other-keys"))))))))
       (ci-bad s (cat "invalid keywords for " op)) false)
      ((and (or (= op "digit-char") (= op "digit-char-p")) (= n 2)
            (not (and (integer? (get args 1)) (<= 2 (pos (at args 1))) (<= (pos (at args 1)) 36))))
       (ci-wrong s op (at args 1) "integer") false)
      ((and (or (= op "make-list") (= op "%make-list"))
            (or (not (dl-number? (at args 0))) (dl-neg? (tag (at args 0)))))
       (ci-wrong s op (at args 0) "unsigned-byte") false)
      ((and (or (= op "make-list") (= op "%make-list"))
            (or (not (integer? (tag (at args 0)))) (> (pos (at args 0)) 1000000)))
       (ci-unsupported s "list size") false)
      ((or (= op "gcd") (= op "lcm"))
       (sp-integer-args? s op args))
      (else true))))
(defun sp-part ((s node) (x node) (index i64)) node
  (cond ((ci-pair x) (at x index)) ((ci-null x) x) (else (ci-wrong s "list accessor" x "list"))))
(defun sp-endp ((s node) (x node)) bool
  (cond ((ci-null x) true) ((ci-pair x) false) (else (ci-wrong s "endp" x "list") true)))
(defun sp-mutate ((s node) (x node) (v node) (i i64)) node
  (cond ((not (ci-ok s)) (ci-nil))
        ((ci-pair x) (set-at! x i v) x) (else (ci-wrong s "list mutation" x "cons"))))
(defun sp-setcdr ((s node) (x node) (v node)) node (sp-mutate s x v 1) v)
(defun sp-args ((args node) (first i64)) node
  (cond ((<= (size args) first) (ci-nil))
        ((and (= first 0) (= (tag args) "args")) args)
        (else (fold (i first (size args)) (v (node "args")) (add v (at args i))))))
(defun sp-rest-ref ((s node) (index node) (args node)) node
  (if (and (integer? (tag index)) (>= (pos index) 0) (< (pos index) (size args)))
    (at args (pos index)) (ci-bad s "invalid rest argument index")))
(defun sp-length ((s node) (v node)) node
  (cond ((ci-null v) (iv-num 0)) ((= (tag v) "text") (dl-length v))
        ((or (= (tag v) "args") (= (tag v) "vector") (= (tag v) "bits")) (iv-num (size v)))
        (else (cf-call s (missing) "length" (one "args" v)))))
(defun sp-char-code ((s node) (v node)) node
  (if (and (= (tag v) "char") (> (bytes (get v 0)) 0))
    (if (= (bytes (get v 0)) 1) (iv-num (byte-at (get v 0) 0)) (dl-char-code v))
    (ci-wrong s "char-code" v "character")))
(defun sp-fraction ((s node) (v node) (top bool)) node
  (if (dl-rational? v) (if top (dl-num v) (dl-den v)) (ci-wrong s "rational component" v "rational")))
(defun sp-check ((s node) (v node) (type str)) node
  (if (or (and (= type "unsigned-byte") (dl-number? v) (not (dl-neg? (tag v))))
          (and (/= type "unsigned-byte") (cf-type s v (node type)))) v (ci-wrong s "the" v type)))
(defun sp-typep ((s node) (v node) (type str)) node
  (if (or (= type "(and unsigned-byte fixnum)") (= type "(and fixnum unsigned-byte)")) (dl-bool (and (sx-fixnum? v) (>= (pos v) 0)))
    (dl-bool (cf-type s v (node type)))))
(defun sp-inc ((s node) (v node) (addp bool)) node
  (cond ((dl-number? v) (dl-add v (node (if addp "1" "-1"))))
        ((dl-numeric? v) (cn-op s v (iv-num 1) (if addp "+" "-")))
        (else (ci-wrong s "increment" v "number"))))
(defun sp-gcd2 ((s node) (x node) (y node)) node
  (if (and (dl-number? x) (dl-number? y)) (dl-gcd x y) (ci-type-error s "gcd")))
(defun sp-compare ((s node) (op str) (vs node)) node
  (if (not (ci-ok s)) (ci-nil)
    (if (and (= (size vs) 2) (dl-number? (at vs 0)) (dl-number? (at vs 1)))
      (let ((k (dl-cmp (at vs 0) (at vs 1))))
        (dl-bool (cond ((= op "=") (= k 0)) ((= op "<") (< k 0)) ((= op "<=") (<= k 0))
                       ((= op ">") (> k 0)) (else (>= k 0)))))
      (cf-numeric s op vs (ci-arg vs 0) (ci-arg vs 1)))))
(defun sp-binary ((s node) (op str) (x node) (y node)) node
  (cond ((not (ci-ok s)) (ci-nil))
        ((not (dl-numeric? x)) (ci-wrong s op x "number"))
        ((not (dl-numeric? y)) (ci-wrong s op y "number"))
        ((and (= op "/") (not (dl-float? x)) (not (dl-float? y)) (cn-number-equal y (iv-num 0))) (ci-division-error s op x y))
        ((and (dl-number? x) (dl-number? y)) (dl-exact-op x y op))
        (else (cn-op s x y op))))
(defun sp-unary ((s node) (op str) (x node)) node
  (if (and (= op "-") (dl-numeric? x))
    (cn-negate x)
    (sp-binary s op (iv-num (if (= op "/") 1 0)) x)))
(defun sp-primitive ((s node) (op str) (args node)) node
  (if (ci-ok s) (dl-primary (cf-call s (missing) op args)) (ci-nil)))
(defun sp-byte-op ((s node) (op str) (args node)) node
  (let* ((new (or (= op "dpb") (= op "deposit-field"))) (construct (= op "byte"))
         (spec (at args (if new 1 0))) (width (if construct spec (ci-car spec)))
         (start (if construct (at args 1) (ci-cdr spec))) (x (at args (- (size args) 1))))
    (cond
      ((or (not (dl-number? width)) (dl-neg? (tag width)))
       (ci-wrong s op width "unsigned-byte"))
      ((or (not (dl-number? start)) (dl-neg? (tag start)))
       (ci-wrong s op start "unsigned-byte"))
      (construct (dl-pair width start))
      ((= op "byte-size") width)
      ((= op "byte-position") start)
      ((and new (not (dl-number? (at args 0)))) (ci-wrong s op (at args 0) "integer"))
      ((not (dl-number? x)) (ci-wrong s op x "integer"))
      ((and (or (= op "ldb") (= op "ldb-test")) (integer? (tag width)) (<= (pos width) 62)
            (or (not (integer? (tag start))) (> (pos start) (* 4 (bytes (tag x))))))
       (let ((value (if (dl-neg? (tag x)) (- (shl 1 (pos width)) 1) 0)))
         (if (= op "ldb-test") (dl-bool (/= value 0)) (iv-num value))))
      ((or (not (integer? (tag width))) (not (integer? (tag start))) (> (pos width) 8192) (> (pos start) 65535))
       (ci-unsupported s "byte field outside image limits"))
      ((and (integer? (tag x)) (or (not new) (integer? (get args 0)))
            (<= (+ (pos width) (pos start)) 62))
       (let* ((p (pos start)) (w (pos width)) (mask (- (shl 1 w) 1)) (region (shl mask p))
              (raw (pos x)) (field (logand raw region)))
         (cond ((= op "ldb") (iv-num (shr field p))) ((= op "ldb-test") (dl-bool (/= field 0)))
               ((= op "mask-field") (iv-num field))
               (else (let* ((input (pos (at args 0)))
                            (source (if (= op "dpb") (shl (logand input mask) p) input)))
                       (iv-num (logior (logand source region) (logand raw (logxor -1 region)))))))))
      ((or (= op "ldb") (= op "ldb-test"))
       (let ((v (sp-load-field s width start x)))
         (if (= op "ldb-test") (dl-bool (/= (tag v) "0")) v)))
      (else
        (let* ((values (if new (one "args" (at args 0)) (node "args")))
               (params (add (add (add values width) start) x)))
          (sp-field s op params))))))
(defun sp-load-field ((s node) (w node) (p node) (x node)) node
  (if (and (dl-number? x) (integer? (tag w)) (integer? (tag p)))
    (bn-ldb (sp-words x) (pos p) (pos w)) (ci-type-error s "ldb")))


; Logical operations work on sign-extended base-2^29 digits. The product
; of a binary limb and a decimal limb is below 2^60. Small operands stay
; in machine registers. Arbitrary-size integers keep their decimal ABI.
(defun sp-words ((v node)) node
  (let* ((negative (dl-neg? (tag v))) (input (if negative (dl-neg (sp-inc-int v)) v))
         (digits (tag input)) (n (/ (+ (bytes digits) 8) 9)) (out (node (if negative "1" "0"))))
    (fold (i 0 n) (k 0)
      (let ((carry (fold (j 0 (size out)) (a (dl-limb digits (- (- n 1) i)))
                    (let ((value (+ (* (pos (at out j)) 1000000000) a)))
                      (move (at out j) (rem value 536870912)) (/ value 536870912)))))
        (when (> carry 0)
          (push! out (iv-num (rem carry 536870912)))
          (when (>= carry 536870912) (push! out (iv-num (/ carry 536870912))))) 0))
    out))
(defun sp-inc-int ((v node)) node (dl-add v (iv-num 1)))
(defun sp-bits-at ((words node) (i i64)) i64
  (let ((mag (if (< i (size words)) (pos (at words i)) 0)))
    (if (= (tag words) "1") (logxor 536870911 mag) mag)))
(defun sp-combine-bits ((op str) (x i64) (y i64)) i64
  (cond ((= op "logand") (logand x y)) ((= op "logior") (logior x y))
        ((= op "logxor") (logxor x y)) ((= op "logeqv") (logxor -1 (logxor x y)))
        ((= op "logandc1") (logand (logxor x -1) y)) ((= op "logandc2") (logand x (logxor y -1)))
        ((= op "logorc1") (logior (logxor x -1) y)) ((= op "logorc2") (logior x (logxor y -1)))
        ((= op "lognand") (logxor -1 (logand x y))) (else (logxor -1 (logior x y)))))
(defun sp-op2 ((op str) (x node) (y node)) node
  (if (and (integer? (tag x)) (integer? (tag y))) (iv-num (sp-combine-bits op (pos x) (pos y)))
    (let* ((a (sp-words x)) (b (sp-words y)) (len (dt-max (size a) (size b)))
           (negative (/= (logand (sp-combine-bits op (sp-bits-at a len) (sp-bits-at b len)) 1) 0))
           (digits (fold (i 0 len) (d "0")
             (let* ((j (- (- len 1) i)) (chunk (sp-combine-bits op (sp-bits-at a j) (sp-bits-at b j)))
                    (val (logand 536870911 (if negative (logxor -1 chunk) chunk))))
               (dl-combine (decimal val) d 536870912)))))
      (if negative (dl-neg (sp-inc-int (node digits))) (node digits)))))
(defun sp-logic ((s node) (op str) (args node)) node
  (let ((n (size args)))
    (cond
      ((not (ci-ok s)) (ci-nil))
      ((and (not (ci-has " logand logior logxor logeqv " op))
            (/= n (cond ((= op "boole") 3) ((= op "lognot") 1) (else 2)))) (ci-bad s op))
      ((not (sp-integer-args? s op args)) (ci-nil))
      ((= op "lognot") (if (= n 1) (dl-neg (sp-inc-int (at args 0))) (ci-bad s op)))
      ((or (= op "logand") (= op "logior") (= op "logxor") (= op "logeqv"))
       (if (= n 0) (iv-num (if (or (= op "logand") (= op "logeqv")) -1 0))
         (fold (i 1 n) (v (at args 0)) (sp-op2 op v (at args i)))))
      ((= op "boole") (cn-boole s args))
      ((/= n 2) (ci-bad s op))
      ((= op "logtest") (dl-bool (/= (tag (sp-op2 "logand" (at args 0) (at args 1))) "0")))
      ((= op "logbitp")
       (let ((idx (at args 0)) (x (at args 1)))
         (cond ((dl-neg? (tag idx)) (ci-wrong s op idx "unsigned-byte"))
               ((or (not (integer? (tag idx))) (> (pos idx) (* 4 (bytes (tag x))))) (dl-bool (dl-neg? (tag x))))
               (else (dl-bool (sb-logbit-raw (sx-integer x) (pos idx)))))))
      (else (sp-op2 op (at args 0) (at args 1))))))


(defun sp-setup ((s node)) unit
  (let* ((pkg (ci-new-pkg s "lispect-sb")) (saved (at s 4)))
    (push! (at pkg 2) (ci-package s "cl"))
    (set-at! s 4 (ci-env saved "*package*" pkg))
    (ci-global s "lispect-sb::*fasl-file-type*" (dl-text "lpc"))
    (cp-forms s "SBCL library" (sp-library) false (missing))
    (when (ci-ok s) (cp-forms s "SBCL printer" (sp-printer-library) false (missing)) (progn0))
    (when (and (ci-ok s) (not (found (ci-get (at s 21) "sbcl-source-host"))))
      (cp-forms s "SBCL time" (sp-time-library) false (missing)) (progn0))
    (when (and (ci-ok s) (not (found (ci-get (at s 21) "sbcl-source-host"))))
      (cn-libm-install s)
      (set-at! s 4 (ci-env (at s 4) "*features*"
                    (dl-pair (ci-keyword s "sb-xc-host") (ci-var s "*features*"))))
      (cp-forms s "SBCL number dispatch" (sp-number-library) false (missing))
      (when (ci-ok s) (cp-forms s "SBCL environment" (sp-environment-library) false (missing)) (progn0)))
    (set-at! s 4 saved)
    (unless (ci-ok s) (error (cat "invalid SBCL library: " (ci-show (at (at s 5) 1) true 0))))))
(defun sp-designator ((s node) (fn node)) node
  (cond ((cf-type s fn (node "function")) fn)
        ((= (tag fn) "sym")
         (let ((f (ce-function s (missing) fn false))) (if (found f) f (one "builtin" (node (ci-key fn))))))
        (else (ci-wrong s "function designator" fn "function"))))


; Cache translated entry IDs on the actual interned symbols. A package-local
; symbol with the same spelling cannot hit the cache. The evaluator checks
; macro and function bindings first so that lexical shadowing still works.
(defun sp-link ((s node)) unit
  (let ((pkg (ci-package s "cl")))
    (each (at s 18) (lambda ((bucket node)) unit
      (each bucket (lambda ((cell node)) unit
        (when (= (get cell 0) "sbcl")
          (let ((sym (ci-external pkg (tag cell))))
            (require (and (= (tag sym) "sym") (= (size sym) 3)) "noncanonical SBCL entry")
            (put sym (dialect-upper (tag cell))) (push! sym (at (at cell 0) 0))))))))))
(defun sp-public-call ((s node) (op str) (id i64) (args node)) node
  (if (ci-has " ldiff butlast nbutlast " op)
    (sl-checked-sb-list s op id args)
    (sp-dispatch s id args)))
(defun sp-shift ((v node) (count node)) node
  (let ((bits (pos count)))
    (cond ((or (= bits 0) (= (tag v) "0")) v)
          ((and (< bits 0) (integer? (tag v))) (iv-num (shr (pos v) (dt-max 0 (- (dt-max -63 bits))))))
          ((and (< bits 63) (>= bits 0) (integer? (tag v)))
           (let* ((n (pos v)) (y (shl n bits)))
             (if (= n (shr y bits)) (iv-num y) (bn-shift v bits))))
          (else (bn-shift v bits)))))


(defun sp-loop-bound ((s node) (bound node)) i64
  (if (integer? (tag bound)) (dt-max 0 (pos bound))
    (progn (ci-wrong s "dotimes" bound "integer") 0)))
