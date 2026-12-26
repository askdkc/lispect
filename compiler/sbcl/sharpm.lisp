; SBCL 2.6.11 src/code/sharpm.lisp. Derived from CMUCL, Carnegie
; Mellon University, public domain. See COPYING and CREDITS.
; SHARP-LEFT-PAREN and SHARP-STAR share the last-element fill rule.
; Check the full decimal prefix before narrowing it to an array index.
(defun sm-fill ((s node) (items node) (prefix str)) node
  (if (= prefix "") items
    (let ((len (cr-int prefix)) (n (size items)))
      (cond ((>= (dl-cmp len (iv-num (ca-size-limit))) 0)
             (ci-error s "reader-error" "vector length exceeds array limit"))
            ((> n (pos len)) (ci-error s "reader-error" "vector longer than specified"))
            ((and (> (pos len) 0) (= n 0)) (ci-error s "reader-error" "missing vector initializer"))
            (else (fold (i n (pos len)) (out items) (add out (at items (- n 1)))))))))
(defun sm-vector ((s node) (body node) (prefix str)) node
  (let ((items (ci-pack s body)))
    (if (not (ci-ok s)) (progn (ci-take s) (ci-error s "reader-error" "improper vector list"))
      (let ((filled (sm-fill s items prefix)))
        (if (ci-ok s) (dl-vector filled) (ci-nil))))))
(defun sm-bits ((s node) (text str) (prefix str)) node
  (if (fold (i 0 (bytes text)) (ok true)
        (and ok (or (= (byte-at text i) 48) (= (byte-at text i) 49))))
    (sm-fill s (dl-bit-vector text) prefix)
    (ci-error s "reader-error" "illegal bit or escape after #*")))
(defun sm-complex ((s node) (body node)) node
  (cond ((not (and (ci-pair body) (ci-pair (ci-cdr body)) (ci-null (ci-cdr (ci-cdr body)))))
         (ci-error s "reader-error" "expected two components after #C"))
        ((not (and (dl-real? (ci-car body)) (dl-real? (ci-first body 1))))
         (ci-type-error s "expected real components after #C"))
        (else (cn-complex s (ci-car body) (ci-first body 1)))))
; SHARP-R delegates to the normal rational token grammar. A trailing
; decimal point forces base ten even inside a non-decimal radix.
(defun sm-base ((op str) (prefix str)) i64
  (cond ((= op "b") 2) ((= op "o") 8) ((= op "x") 16)
        ((= prefix "") 0)
        (else (let ((n (cr-int prefix))) (if (integer? (tag n)) (pos n) 0)))))
(defun sm-rational ((s node) (text str) (base i64)) node
  (let ((n (bytes text)))
    (cond ((or (< base 2) (> base 36)) (ci-error s "reader-error" "expected radix 2 through 36"))
          ((cr-radix-integer? text base) (cr-radix s text base))
          ((and (> n 1) (= (byte-at text (- n 1)) 46) (cr-radix-integer? (slice text 0 (- n 1)) 10))
           (cr-int (slice text 0 (- n 1))))
          (else
            (let ((slash (cr-radix-ratio-slash text base)))
              (if (< slash 1) (ci-error s "reader-error" "expected a rational after radix prefix")
                (let ((d (cr-radix s (slice text (+ slash 1) n) base)))
                  (if (= (tag d) "0") (ci-error s "reader-error" "zero denominator")
                    (dl-ratio (cr-radix s (slice text 0 slash) base) d)))))))))
(defun sm-escaped? ((raw str)) bool
  (or (repl-contains raw "\\") (repl-contains raw "|")))
(defun sm-symbol-ok? ((s node) (raw str) (spelling str) (base i64)) bool
  (cond ((>= (cr-unescaped-colon raw) 0)
         (ci-error s "reader-error" "package marker after #:") false)
        ((and (not (sm-escaped? raw)) (cr-radix-integer? spelling base))
         (ci-error s "reader-error" "numeric syntax after #:") false)
        (else (ci-ok s))))
; FEATUREP uses symbol identity. The reader binds *PACKAGE* to KEYWORD
; only while reading the expression, not while reading the selected form.
(defun sm-feature ((s node) (x node) (features node)) bool
  (cond ((dl-kind x "symbolp")
         (fold (i 0 (size features)) (yes false) (or yes (ci-eql x (at features i)))))
        ((not (ci-pair x)) (ci-error s "error" "invalid feature expression") false)
        (else
          (let* ((head-sym (ci-car x)) (op (ci-name head-sym)) (args (ci-pack s (ci-cdr x))))
            (cond ((not (and (or (ci-keyword? head-sym) (= (ci-key head-sym) op))
                             (ci-has " and or not " op)))
                   (ci-error s "error" "unknown feature operator") false)
                  ((= op "not")
                   (if (= (size args) 1) (not (sm-feature s (at args 0) features))
                     (progn (ci-error s "error" "NOT needs one feature expression") false)))
                  (else (fold (i 0 (size args)) (answer (= op "and"))
                          (if (and (ci-ok s) (= answer (= op "and")))
                            (sm-feature s (at args i) features) answer))))))))
