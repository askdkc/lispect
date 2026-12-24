; SBCL 2.6.11 src/code/cross-float-reader.lisp. CMUCL public domain.
; See COPYING and CREDITS. Host conversion is independent of runtime
; floating-point modes. Target overflow saturates to signed infinity.
(defun xc-flonum-from-rational ((v node) (kind str)) node
  (if (= (tag v) "0") (cn-from-bits kind 0 0 0)
    (let* ((a (dl-abs-exact v)) (e (dl-log-floor a 2))
           (sign (if (dl-neg? (tag (dl-num v))) 1 0)) (width (- (cn-format-digits kind) 1))
           (exp (+ (+ 1 (cn-bias kind)) e)) (max-exp (cn-special-exp kind))
           (hidden (shl 1 width)))
      (cond ((>= exp max-exp) (cn-from-bits kind sign max-exp 0))
            ((<= exp 0)
             (let ((sig (pos (dl-nearest (dl-scale a 2 (- (cn-subnormal-exponent kind)))))))
               (if (= sig hidden) (cn-from-bits kind sign 1 0) (cn-from-bits kind sign 0 sig))))
            (else
             (let ((sig (pos (dl-nearest (dl-scale a 2 (- width e))))))
               (if (= sig (* hidden 2)) (cn-from-bits kind sign (+ exp 1) 0)
                 (cn-from-bits kind sign exp (- sig hidden)))))))))
(defun xc-read-decimal ((digits node) (places i64) (exp node) (kind str) (negative bool)) node
  (if (= (tag digits) "0") (cn-from-bits kind (if negative 1 0) 0 0)
    (let ((e (cr-truncate-exponent exp (node (dl-mag (tag digits))) places)))
      (xc-flonum-from-rational (dl-scale digits 10 (- e places)) kind))))

; PARSE-XFLOAT-MATH-FILE reads (function arguments . values) records.
; A list of zero values is distinct from a missing entry.
(defun xc-journal-record ((s node) (row node) (line i64) (insert (fn (node node) bool))) unit
  (cond ((not (and (ci-pair row) (ci-pair (ci-cdr row))))
         (ci-error s "error" (cat "malformed math record " (decimal line))) (progn0))
        (else
         (let ((key (dl-pair (ci-car row) (ci-first row 1))) (vals (ci-cdr (ci-cdr row))))
           (when (not (funcall insert key vals))
             (ci-error s "error" (cat "duplicate math record " (decimal line))) (progn0))))))
; src/cold/shared.lisp MATH-JOURNAL-PATHNAME prefers the host copy.
(defun xc-journal-name ((prefix str) (input bool) (exists bool)) str
  (cat (if (and input (not exists)) "output/" prefix) "xfloat-math.lisp-expr"))

; WITH-MEMOIZED-MATH-OP binds the key expression once. GETHASH's
; secondary value distinguishes an empty value list from a cache miss.
(defun xc-memo-form ((cl (fn (str) node)) (get-cache node) (record node)
                     (name node) (expr node) (body node) (args node) (answer node) (present node)) node
  (let* ((quoted (ci-two (funcall cl "quote") name))
         (key (dl-pair (funcall cl "cons") (ci-two quoted args)))
         (lookup-form (dl-pair (funcall cl "gethash") (ci-two key (ci-one get-cache))))
         (hit (ci-two (funcall cl "values-list") answer))
         (compute (dl-pair (funcall cl "progn") body))
         (fn (ci-two (funcall cl "function") record))
         (miss (dl-pair (funcall cl "multiple-value-call")
                        (dl-pair fn (dl-pair quoted (ci-two args compute)))))
         (branch (dl-pair (funcall cl "if") (dl-pair present (ci-two hit miss))))
         (bind (dl-pair (funcall cl "multiple-value-bind")
                        (dl-pair (ci-two answer present) (ci-two lookup-form branch)))))
    (dl-pair (funcall cl "let") (ci-two (ci-one (ci-two args expr)) bind))))
