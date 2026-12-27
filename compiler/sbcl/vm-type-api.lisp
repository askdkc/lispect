; SBCL src/compiler/generic/{vm-type,primtype}.lisp. CMUCL, Carnegie
; Mellon University. Public domain. See COPYING and CREDITS.
(defun wt-install ((s node)) unit
  (pe-functions s "sb-kernel" "vm-type" "containing-integer-type float-format-name")
  (xm-private s "sb-kernel" "vm-type" "%upgraded-array-element-type simplify-array-unions widetag-for-exactly-type widetags-from-union-type"))
(defun wt-array? ((x node)) bool (and (ir-kind? x "sb-kernel::array-type") (= (size x) 6)))
(defun wt-rank-one? ((x node)) bool
  (and (ci-pair (at x 2)) (ci-null (ci-cdr (at x 2)))))
(defun wt-primitive ((s node) (type node)) node
  (cond ((nt-union? type)
         (let ((choice (wt-number-primitive (ci-get (at s 21) "arm64-integer-primitives") type)))
           (vp-vm-name s (get choice 0))))
        ((wt-array? type)
         (let ((v (if (and (ci-null (at type 3)) (wt-rank-one? type)) (vv-element s type) (ci-nil))))
           (if (ci-null v) (ci-yes) (at v 8))))
        (else (missing))))
(defun wt-name ((x node)) node
  (if (and (ir-kind? x "sb-kernel::built-in-classoid") (> (size x) 2)) (sd-value x 2) x))
(defun wt-containing ((s node) (x node)) node
  (let ((range (if (nt-integer? x) (ix-range (nt-low x) (nt-high x)) (ix-integer x))))
    (if (not (found range)) (ci-type-error s "not an integer type")
      (let* ((name (wt-integer-name (at range 0) (at range 1))) (sym (ci-cl-symbol s name)))
        (if (ci-has " fixnum integer " name) sym (ci-two sym (iv-num 64)))))))
(defun wt-upgrade ((s node) (x node)) node
  (let ((any (ci-var s "sb-kernel::*universal-type*")) (wild (ci-var s "sb-kernel::*wild-type*")))
    (cond ((same-node? x any) any)
          ((or (same-node? x wild) (ir-kind? x "sb-kernel::unknown-type"))
           (if (found wild) wild (ci-bad s "missing wild type")))
          (else
           (let ((entry (saetp-by-ctype s x)))
             (cond ((not (ci-ok s)) (ci-nil)) ((not (ci-null entry)) (at entry 2))
                   ((found any) any) (else (ci-bad s "missing universal type"))))))))
(defun wt-apply ((s node) (key str) (args node)) node
  (let ((fn (ci-get (at s 1) key)))
    (if (found fn) (dl-primary (ce-call s (missing) fn args)) (ci-unsupported s key))))
(defun wt-wild ((s node) (bucket node) (props node) (exclude bool)) node
  (let* ((complexp (at bucket 1)) (star (ci-cl-symbol s "*")) (dims (at bucket 0))
         (array (ci-cl-symbol s "array")) (simple (ci-cl-symbol s "simple-array"))
         (base (dl-pair (if (ci-null complexp) simple array) (ci-two star dims)))
         (type (if (and (dl-truth complexp) (/= (ci-kw complexp) "maybe"))
                 (dl-pair (ci-cl-symbol s "and") (ci-two base (ci-two (ci-cl-symbol s "not") simple))) base))
         (spec (if (not exclude) type
                 (let ((excluded (fold (i 0 (size props)) (items (ci-nil))
                                  (if (= (logand (pos (at bucket 2)) (shl 1 i)) 0) items
                                    (dl-pair (ci-two (ci-cl-symbol s "not") (ci-two array (at (at props i) 1))) items)))))
                   (dl-pair (ci-cl-symbol s "and") (dl-pair type excluded))))))
    (wt-apply s "sb-kernel::specifier-type" (one "args" spec))))
(defun wt-simplify ((s node) (input node) (typep bool)) node
  (let* ((props (ci-var s "sb-vm::*specialized-array-element-type-properties*"))
         (list0 (if (and (ir-kind? input "sb-kernel::union-type") (= (size input) 4)) (at input 3) input))
         (types (ci-pack s list0)) (out (node "args")) (changed (missing)))
    (if (< (size types) (if typep (/ (size props) 2) (size props))) input
      (let ((buckets (wt-collect types props (lambda ((a node) (b node)) bool (ci-equal s a b)))))
        (fold (i 0 (size types)) (k 0)
          (let* ((bucket (at buckets i)) (action (wt-bucket-action bucket typep (size props))))
            (cond ((= action "keep") (push! out (at types i)))
                  ((= action "skip") (progn0))
                  (else
                   (when (ci-ok s) (push! out (wt-wild s bucket props (= action "exclude"))))
                   (set-at! bucket 2 (iv-num -1)) (set-tag! changed "yes")))) k)
        (cond ((not (ci-ok s)) (ci-nil)) ((not (found changed)) input)
              (typep (dl-suffix out 0)) (else (wt-apply s "sb-kernel::type-union" out)))))))
(defun wt-array-codes ((s node) (type node)) node
  (let ((props (ci-var s "sb-vm::*specialized-array-element-type-properties*"))
        (elt (at type 5)) (complexp (at type 3)))
    (cond ((not (and (wt-rank-one? type) (= (ci-key (ci-car (at type 2))) "*")
                     (same-node? (at type 4) elt))) (ci-nil))
          ((same-node? elt (ci-var s "sb-kernel::*wild-type*"))
           (if (ci-null complexp)
             (dl-suffix (fold (i 0 (size props)) (all (node "codes")) (add all (at (at props i) 6))) 0)
             (ci-nil)))
          (else
           (let ((entry (vv-specialized props elt)))
             (cond ((ci-null entry) (ci-nil)) ((ci-null complexp) (ci-one (at entry 6)))
                   ((ci-null (at entry 7)) (ci-nil)) ((= (ci-kw complexp) "maybe") (ci-two (at entry 7) (at entry 6)))
                   (else (ci-one (at entry 7)))))))))
(defun wt-union ((s node) (input node)) node
  (let* ((types (ci-pack s (wt-simplify s input true)))
         (pair (= (fold (i 0 (size types)) (mask 0) (logior mask (wt-bignum-side (at types i)))) 3))
         (rest (node "args")) (kept (node "args")) (symbols (missing))
         (tags (fold (i 0 (size types)) (out (if pair (ci-one (iv-num 17)) (ci-nil)))
                 (let* ((type (at types i)) (name (wt-name type)) (exact (wt-exact name))
                        (array (if (wt-array? type) (wt-array-codes s type) (ci-nil))))
                   (cond ((and pair (/= (wt-bignum-side type) 0)) out)
                         (else
                          (push! kept type)
                          (cond ((>= exact 0) (dl-pair (iv-num exact) out))
                                ((= (ci-key name) "symbol") (set-tag! symbols "yes") (dl-pair (iv-num 45) out))
                                ((ci-pair array)
                                 (let ((items (ci-pack s array)))
                                   (fold (j 0 (size items)) (tail out)
                                     (dl-pair (at items (- (- (size items) 1) j)) tail))))
                                (else (push! rest type) out))))))))
    (cond ((and (found symbols) (ci-null (ci-cdr tags))) (two "values" (ci-nil) (dl-suffix kept 0)))
          ((found symbols)
           (let* ((null0 (wt-apply s "sb-kernel::specifier-type" (one "args" (ci-cl-symbol s "null"))))
                  (covered (fold (i 0 (size rest)) (ok false)
                             (or ok (and (ci-ok s) (dl-truth (wt-apply s "sb-kernel::csubtypep" (two "args" null0 (at rest i)))))))))
             (two "values" tags (if covered (dl-suffix rest 0) (dl-pair null0 (dl-suffix rest 0))))))
          (else (two "values" tags (dl-suffix rest 0))))))
(defun wt-call ((s node) (op str) (n i64) (x node) (y node)) node
  (cond ((and (= op "simplify-array-unions") (or (= n 1) (= n 2))) (wt-simplify s x (dl-truth y)))
        ((/= n 1) (ci-bad s op))
        ((= op "containing-integer-type") (wt-containing s x))
        ((= op "widetags-from-union-type") (wt-union s x))
        ((= op "widetag-for-exactly-type") (let ((code (wt-exact (wt-name x)))) (if (< code 0) (ci-nil) (iv-num code))))
        ((= op "%upgraded-array-element-type") (wt-upgrade s x))
        ((and (= op "float-format-name") (dl-float? x)) (ci-cl-symbol s (cat (tag x) "-float")))
        (else (ci-type-error s op))))
