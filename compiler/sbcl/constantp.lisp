; SBCL 2.6.11 src/compiler/{early-constantp,constantp,fndb}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; MISSING denotes a nonconstant. NIL and zero values are both valid results.
; Only operators declared foldable and implemented by our CL intrinsics
; are eligible. No execution of arbitrary calls while checking CONSTANTP.
(defun kc-foldable? ((op str)) bool
  (or (ci-has " + - * / 1+ 1- = /= < > <= >= max min abs signum zerop plusp minusp evenp oddp gcd lcm isqrt expt " op)
      (ci-has " floor ceiling truncate round ffloor fceiling ftruncate fround mod rem numerator denominator realpart imagpart " op)
      (ci-has " byte byte-size byte-position ldb ldb-test dpb mask-field deposit-field logbitp logtest ash integer-length logcount " op)
      (ci-has " logand logior logxor logeqv lognot logandc1 logandc2 logorc1 logorc2 lognand lognor boole " op)
      (ci-has " atom consp listp null not symbolp integerp numberp rationalp realp floatp complexp characterp stringp arrayp vectorp " op)
      (ci-has " bit-vector-p simple-vector-p simple-string-p simple-bit-vector-p packagep eq eql equal equalp " op)
      (ci-has " length car cdr caar cadr cdar cddr first second third rest nth nthcdr values-list symbol-name char-code code-char " op)))
(defun kc-symbol ((s node) (env node) (x node)) node
  (let* ((key (ci-key x)) (cell (ci-local (at env 1) key)))
    (cond ((ci-keyword? x) x) ((found cell) (at cell 0))
          ((or (found (ci-get (at s 21) (cat "constant:" key)))
               (and (= (get x 2) "common-lisp") (not (found (ci-get (at s 12) key)))))
           (ci-var s key))
          (else (missing)))))
(defun kc-sequence ((s node) (env node) (forms node) (start i64) (first bool) (depth i64)) node
  (fold (i start (size forms)) (out (ci-nil))
    (if (not (found out)) out
      (let ((v (kc-probe s env (at forms i) depth)))
        (if (and first (> i start) (found v)) out v)))))
(defun kc-if ((s node) (env node) (forms node) (depth i64)) node
  (if (or (< (size forms) 2) (> (size forms) 3)) (missing)
    (let* ((test (kc-probe s env (at forms 0) depth))
           (yes (if (found test) (kc-probe s env (at forms 1) depth) (missing)))
           (no (if (found yes) (kc-probe s env (ci-arg forms 2) depth) (missing))))
      (if (and (found no) (dl-truth (dl-primary test))) yes no))))
; PROGV bindings are scoped to this probe. They never mutate the caller.
(defun kc-progv ((s node) (env node) (forms node) (depth i64)) node
  (if (< (size forms) 3) (missing)
    (let* ((names (dl-primary (kc-probe s env (at forms 0) depth)))
           (values0 (dl-primary (kc-probe s env (at forms 1) depth))))
      (if (not (and (dl-kind names "listp") (dl-kind values0 "listp"))) (missing)
        (let ((vars (ci-pack s names)) (vals (ci-pack s values0)))
          (if (or (< (size vals) (size vars)) (not (ci-ok s))) (missing)
            (let ((bindings
                    (fold (i 0 (size vars)) (scope (at env 1))
                      (let ((sym (at vars i)))
                        (if (or (/= (tag sym) "sym") (found (kc-symbol s env sym)) (= (tag scope) "invalid"))
                          (node "invalid")
                          (two (ci-key sym) (one "box" (at vals i)) scope))))))
              (if (= (tag bindings) "invalid") (missing)
                (kc-sequence s (two (tag env) (at env 0) bindings) forms 2 false depth)))))))))
(defun kc-application ((s node) (env node) (op str) (forms node) (depth i64)) node
  (if (not (kc-foldable? op)) (missing)
    (let ((args (node "args")))
      (fold (i 0 (size forms)) (k 0)
        (when (and (ci-ok s) (= (size args) i))
          (let ((value (kc-probe s env (at forms i) depth)))
            (when (found value) (push! args (dl-primary value))))) 0)
      (if (and (ci-ok s) (= (size args) (size forms))) (kc-invoke s env op args) (missing)))))
(defun kc-special ((s node) (env node) (op str) (forms node) (depth i64)) node
  (let ((n (size forms)))
    (cond ((not (ci-ok s)) (missing))
          ((= op "quote") (if (= n 1) (at forms 0) (missing)))
          ((= op "if") (kc-if s env forms depth))
          ((= op "progn") (kc-sequence s env forms 0 false depth))
          ((or (= op "multiple-value-prog1") (= op "unwind-protect"))
           (if (> n 0) (kc-sequence s env forms 0 true depth) (missing)))
          ((= op "block")
           (if (and (> n 0) (dl-kind (at forms 0) "symbolp")) (kc-sequence s env forms 1 false depth) (missing)))
          ((= op "progv") (kc-progv s env forms depth))
          ((and (= op "the") (= n 2))
           (let ((value (kc-probe s env (at forms 1) depth)))
             (if (and (found value) (kc-ctype? s (dl-primary value) (at forms 0))) value (missing))))
          ((and (= op "sb-c::with-source-form") (= n 2)) (kc-probe s env (at forms 1) depth))
          ((and (= op "sb-kernel::the*") (= n 2) (ci-pair (at forms 0))
                (dl-truth (ci-opt (ci-pack s (ci-cdr (at forms 0))) 0 "use-annotations" (ci-nil))))
           (kc-probe s env (at forms 1) depth))
          (else (kc-application s env op forms depth)))))
(defun kc-probe ((s node) (env node) (x node) (depth i64)) node
  (cond ((or (not (ci-ok s)) (> depth 160)) (missing))
        ((and (= (bq-marker x) "quasiquote") (ci-pair (ci-cdr x)) (ci-null (ci-cdr (ci-cdr x))))
         (kc-quasiquote s env (ci-first x 1) (+ depth 1)))
        (else
          (let ((form (if (= (tag env) "expand") (kc-expand s (at env 0) x) x)))
            (cond ((not (ci-ok s)) (missing))
                  ((= (tag form) "sym") (kc-symbol s env form))
                  ((not (ci-pair form)) form)
                  ((/= (tag (ci-car form)) "sym") (missing))
                  (else (kc-special s env (ci-key (ci-car form)) (ci-pack s (ci-cdr form)) (+ depth 1))))))))
; CONSTANT-QUASIQUOTE-FORM-P declines nested backquotes. Walk the
; template once and retain its constant value for CONSTANT-FORM-VALUE.
(defun kc-qq-item ((s node) (env node) (x node) (depth i64) (items node)) unit
  (let ((v (kc-quasiquote s env x depth)))
    (cond ((not (found v)) (set-tag! items "unknown"))
          ((> (bq-kind x) 0)
           (if (dl-kind v "listp")
             (each (ci-pack s v) (lambda ((item node)) unit (push! items item)))
             (set-tag! items "unknown")))
          (else (push! items v)))))
(defun kc-quasiquote ((s node) (env node) (x node) (depth i64)) node
  (cond ((or (> depth 160) (not (ci-ok s)) (= (bq-marker x) "quasiquote")) (missing))
        ((>= (bq-kind x) 0) (dl-primary (kc-probe s env (bq-expr x) (+ depth 1))))
        ((= (tag x) "vector")
         (let ((items (node "args")))
           (each x (lambda ((item node)) unit
             (when (= (tag items) "args") (kc-qq-item s env item (+ depth 1) items))))
           (if (= (tag items) "unknown") (missing) (dl-vector items))))
        ((not (ci-pair x)) x)
        (else
          (let ((items (node "args")) (p (dl-box x)) (fast (dl-box x)))
            (while (and (ci-ok s) (= (tag items) "args") (not (bq-tail? (at p 0))))
              (kc-qq-item s env (ci-pop p) (+ depth 1) items)
              (when (ci-more fast) (ci-next fast))
              (when (ci-more fast) (ci-next fast))
              (when (and (ci-more p) (same-node? (at p 0) (at fast 0))) (set-tag! items "unknown")))
            (if (or (= (tag items) "unknown") (> (bq-kind (at p 0)) 0)) (missing)
              (let ((tail (kc-quasiquote s env (at p 0) (+ depth 1))))
                (if (found tail) (dl-tail-list (add items tail) true) (missing))))))))
