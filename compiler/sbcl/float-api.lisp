; SBCL 2.6.11 src/cold/exports.lisp and src/code/float.lisp.
; CMUCL public domain. See COPYING and CREDITS.
(defun cn-export-fns ((s node) (pkg node) (names str)) unit
  (each (read-all names) (lambda ((name node)) unit
    (let ((sym (ci-export-name pkg (tag name))))
      (ci-put (at s 18) (ci-key sym) (one "float-extension" name)) (progn0)))))
(defun cn-export-infinity ((s node) (pkg node) (name str) (kind str) (negative bool)) unit
  (let* ((suffix (if negative "-float-negative-infinity" "-float-positive-infinity"))
         (key (ci-key (ci-export-name pkg (cat name suffix)))))
    (ci-global s key (cn-from-bits kind (if negative 1 0) (cn-special-exp kind) 0))
    (ci-put (at s 21) (cat "constant:" key) (ci-yes)) (progn0)))
(defun cn-install-floats ((s node)) unit
  (let ((ext (ci-new-pkg s "sb-ext")) (kernel (ci-new-pkg s "sb-kernel")))
    (cn-install-kernel s kernel)
    (cn-install-bignum-floats s)
    (each (read-all "single-float-exponent double-float-exponent single-float-int-exponent
                     double-float-int-exponent single-float-significand double-float-significand")
      (lambda ((name node)) unit (ci-export-name kernel (tag name)) (progn0)))
    (each (read-all "single-from-bits double-from-bits")
      (lambda ((name node)) unit
        (let ((sym (ci-intern kernel (tag name))))
          (ci-put (at s 18) (ci-key sym) (one "float-fields" name)) (progn0))))
    (cn-export-fns s ext "float-denormalized-p float-nan-p float-trapping-nan-p float-infinity-p")
    (cn-export-fns s kernel "float-infinity-or-nan-p float-sign-bit float-sign-bit-set-p
      make-single-float make-double-float %make-double-float single-float-bits
      double-float-bits double-float-high-bits double-float-low-bits")
    (each (read-all "single short double long") (lambda ((name node)) unit
      (let ((kind (if (ci-has " single short " (tag name)) "single" "double")))
        (cn-export-infinity s ext (tag name) kind false)
        (cn-export-infinity s ext (tag name) kind true))))))
(defun cn-fields-call ((s node) (op str) (args node)) node
  (if (/= (size args) 3) (ci-bad s op)
    (let ((kind (if (= op "single-from-bits") "single" "double"))
          (sign (at args 0)) (exp (at args 1)) (sig (at args 2)))
      (if (cn-valid-fields? kind sign exp sig)
        (cn-from-bits kind (pos sign) (pos exp) (pos sig)) (ci-type-error s op)))))
(defun cn-word32? ((v node) (signed bool)) bool
  (and (integer? (tag v))
       (if signed (and (>= (pos v) -2147483648) (<= (pos v) 2147483647))
         (and (>= (pos v) 0) (<= (pos v) 4294967295)))))
(defun cn-make-from-words ((s node) (op str) (x node) (y node)) node
  (cond ((= op "%make-double-float")
         (if (integer? (tag x)) (cn-make-float "double" (pos x)) (ci-wrong s op x "signed-byte")))
        ((not (cn-word32? x true)) (ci-wrong s op x "signed-byte"))
        ((= op "make-single-float") (cn-make-float "single" (pos x)))
        ((not (cn-word32? y false)) (ci-wrong s op y "unsigned-byte"))
        (else (cn-make-double (pos x) (pos y)))))
(defun cn-float-extension ((s node) (op str) (args node) (x node) (y node)) node
  (cond ((/= (size args) (if (= op "make-double-float") 2 1)) (ci-bad s op))
        ((ci-has " make-single-float make-double-float %make-double-float " op)
         (cn-make-from-words s op x y))
        ((not (dl-float? x)) (ci-wrong s op x "float"))
        ((= op "float-sign-bit") (iv-num (cn-sign-bit x)))
        ((= op "float-sign-bit-set-p") (dl-bool (cn-sign-bit-set x)))
        ((= op "float-infinity-or-nan-p") (dl-bool (cn-special? x)))
        ((= op "float-infinity-p") (dl-bool (cn-infinite? x)))
        ((= op "float-nan-p") (dl-bool (cn-nan? x)))
        ((= op "float-denormalized-p") (dl-bool (cn-denormalized? x)))
        ((= op "float-trapping-nan-p") (dl-bool (cn-trapping? x)))
        ((= op "single-float-bits")
         (if (= (tag x) "single") (iv-num (cn-float-bits x)) (ci-wrong s op x "single-float")))
        ((/= (tag x) "double") (ci-wrong s op x "double-float"))
        ((= op "double-float-low-bits") (iv-num (logand (cn-float-bits x) 4294967295)))
        ((= op "double-float-high-bits") (iv-num (cn-high-word (cn-float-bits x))))
        (else (sx-integer (iv-num (cn-float-bits x))))))

; FLOAT-TRAP-MASK and GET/SET-FLOATING-POINT-MODES in float-trap.lisp.
(defun cn-trap-mask ((s node) (names node)) i64
  (let ((xs (ci-pack s names)))
    (fold (i 0 (size xs)) (bits 0)
      (let ((bit (cn-trap-bit (ci-kw (at xs i)))))
        (when (= bit 0) (ci-error s "error" "unknown float trap kind") (progn0))
        (logior bits bit)))))
(defun cn-exception-keys ((s node) (bits i64)) node
  (let ((keys (read-all "divide-by-zero invalid inexact overflow underflow")))
    (fold (i 0 (size keys)) (tail (ci-nil))
      (let ((key (get keys i)))
        (if (= (logand bits (cn-trap-bit key)) 0) tail (dl-pair (ci-keyword s key) tail))))))
(defun cn-get-modes ((s node)) node
  (let* ((m (cn-modes s)) (p (node "args")))
    (push! p (ci-keyword s "traps")) (push! p (cn-exception-keys s (shr m 8)))
    (push! p (ci-keyword s "rounding-mode")) (push! p (ci-keyword s (cn-rounding-name s)))
    (push! p (ci-keyword s "current-exceptions")) (push! p (cn-exception-keys s m))
    (push! p (ci-keyword s "accrued-exceptions")) (push! p (cn-exception-keys s m))
    (push! p (ci-keyword s "fast-mode")) (push! p (dl-bool (cn-fast-mode s)))
    (dl-suffix p 0)))
(defun cn-update-modes ((s node) (args node)) node
  (if (not (sp-valid s args "set-floating-point-modes" 0 -1
                   "traps current-exceptions accrued-exceptions rounding-mode fast-mode")) (ci-nil)
    (let* ((traps (ci-opt args 0 "traps" (missing)))
           (current (ci-opt args 0 "current-exceptions" (missing)))
           (sticky (ci-opt args 0 "accrued-exceptions" current))
           (mode (cn-rounding-code (ci-kw (ci-opt args 0 "rounding-mode" (ci-keyword s (cn-rounding-name s))))))
           (fast (dl-truth (ci-opt args 0 "fast-mode" (dl-bool (cn-fast-mode s)))))
           (enabled (if (found traps) (cn-trap-mask s traps) (shr (cn-modes s) 8)))
           (bits (if (found sticky) (cn-trap-mask s sticky) (logand (cn-modes s) 255))))
      (cond ((not (ci-ok s)) (ci-nil))
            ((< mode 0) (ci-error s "error" "unknown rounding mode"))
            (else (cn-set-modes s (logior (cn-pack-modes enabled bits mode fast)
                                  (if (found traps) 0 (logand (cn-modes s) (cn-power-range-bit))))) (node "values"))))))
; Expand into the native LET and UNWIND-PROTECT path. Only selected
; trap and sticky bits are restored, even on a non-local exit.
(defun cn-mask-form ((let-op node) (protect node) (progn-op node) (start node) (restore node)
                     (orig node) (mask node) (forms node)) node
  (let* ((enter (ci-two start mask)) (leave (dl-pair restore (ci-two orig mask)))
         (body (dl-pair progn-op forms))
         (protected (dl-pair protect (ci-two body leave))))
    (dl-pair let-op (ci-two (ci-one (ci-two orig enter)) protected))))
(defun cn-expand-mask ((s node) (form node)) node
  (if (not (and (ci-pair form) (ci-pair (ci-cdr form)))) (ci-bad s "with-float-traps-masked")
    (let ((mask (iv-num (cn-trap-mask s (ci-first form 1)))) (pkg (ci-package s "sb-int")))
      (cn-mask-form (ci-cl-symbol s "let") (ci-cl-symbol s "unwind-protect") (ci-cl-symbol s "progn")
                    (ci-intern pkg "%mask-traps") (ci-intern pkg "%restore-traps")
                    (ci-gen s "orig-modes") mask (ci-cdr (ci-cdr form))))))
(defun cn-install-modes ((s node)) unit
  (let* ((pkg (ci-package s "sb-int")) (name (ci-export-name pkg "with-float-traps-masked"))
         (expand (ci-key (ci-intern pkg "%expand-mask"))))
    (ci-put (at s 18) (ci-key (ci-export-name pkg "fp-zero-p")) (one "float-kernel" (node "fp-zero-p")))
    (ci-put (at s 2) (ci-key name) (one "macro-hook" (one "builtin" (node expand))))
    (each (read-all "get-floating-point-modes set-floating-point-modes %expand-mask %mask-traps %restore-traps")
      (lambda ((op node)) unit
        (let ((sym (if (begins (tag op) "%") (ci-intern pkg (tag op)) (ci-export-name pkg (tag op)))))
          (ci-put (at s 18) (ci-key sym) (one "float-modes" op)) (progn0))))))
(defun cn-modes-call ((s node) (op str) (args node) (x node) (y node)) node
  (cond ((= op "set-floating-point-modes") (cn-update-modes s args))
        ((= op "get-floating-point-modes") (if (= (size args) 0) (cn-get-modes s) (ci-bad s op)))
        ((= op "%expand-mask") (if (= (size args) 2) (cn-expand-mask s x) (ci-bad s op)))
        ((not (and (integer? (tag x)) (>= (pos x) 0) (< (pos x) 33554432))) (ci-type-error s op))
        ((= op "%mask-traps")
         (if (/= (size args) 1) (ci-bad s op)
           (let ((orig (cn-modes s)))
             (cn-set-modes s (cn-mask-modes orig (logand 31 (pos x)))) (iv-num orig))))
        ((or (/= (size args) 2) (not (integer? (tag y)))) (ci-bad s op))
        (else (cn-set-modes s (cn-restore-modes (pos x) (cn-modes s) (logand 31 (pos y)))) (ci-nil))))

(defun cn-install-kernel ((s node) (pkg node)) unit
  (each (read-all "count-trailing-zeros integer-float-p quiet< quiet= round-single round-double
       %single-float %double-float %single-float-no-double-float
       decode-single-float decode-double-float integer-decode-single-float integer-decode-double-float
       scale-single-float scale-double-float %unary-floor %unary-ceiling %unary-round
       %unary-truncate unary-truncate %unary-truncate/single-float %unary-truncate/double-float")
    (lambda ((name node)) unit
      (let ((sym (if (= (tag name) "integer-float-p") (ci-intern pkg (tag name)) (ci-export-name pkg (tag name)))))
        (ci-put (at s 18) (ci-key sym) (one "float-kernel" name)) (progn0))))
  (each (read-all "single double") (lambda ((item node)) unit
    (fold (i 0 2) (n 0)
      (let* ((name (cat3 (if (= i 0) "most-positive-fixnum-" "most-negative-fixnum-") (tag item) "-float"))
             (key (ci-key (ci-intern pkg name))))
        (ci-global s key (cn-fixnum-limit (tag item) (= i 1)))
        (ci-put (at s 21) (cat "constant:" key) (ci-yes)) 0))
    (progn0))))
(defun cn-kernel-truncate ((s node) (x node)) node
  (let ((kind (tag x)))
    (if (and (not (cn-special? x)) (>= (cn-order x (cn-fixnum-limit kind true)) 0)
             (<= (cn-order x (cn-fixnum-limit kind false)) 0))
      (cn-unary-integer s x "truncate" false) (ci-error s "error" "bad float arg"))))
(defun cn-kernel-call ((s node) (op str) (args node) (x node) (y node)) node
  (let ((quiet (begins op "quiet")) (scale (begins op "scale-")))
    (cond ((/= (size args) (if (or quiet scale (begins op "round-")) 2 1)) (ci-bad s op))
          ((= op "fp-zero-p") (dl-bool (and (dl-float? x) (= (get x 0) "0"))))
          ((= op "integer-float-p") (cn-integer-float s x))
          ((= op "count-trailing-zeros")
           (if (dl-number? x) (iv-num (cn-trailing-zeros (cn-low-word x))) (ci-wrong s op x "integer")))
          ((not (dl-real? x)) (ci-wrong s op x "real"))
          (quiet (if (dl-real? y) (cn-quiet-test s (= op "quiet<") x y) (ci-wrong s op y "real")))
          ((begins op "round-")
           (cond ((/= (tag x) (slice op 6 (bytes op))) (ci-type-error s op))
                 ((ci-has " floor ceiling round truncate " (ci-kw y)) (cn-frint s x (ci-kw y)))
                 (else (ci-type-error s op))))
          ((= op "%double-float") (cn-fit s x "double"))
          ((and (= op "%single-float-no-double-float") (= (tag x) "double")) (ci-type-error s op))
          ((begins op "%single-float") (cn-fit s x "single"))
          ((ci-has " %unary-floor %unary-ceiling %unary-round %unary-truncate " op)
           (sx-integer (cn-unary-integer s x (slice op 7 (bytes op)) false)))
          ((= op "unary-truncate") (cn-box-integer-result (cn-unary-integer s x "truncate" true)))
          ((/= (tag x) (if (repl-contains op "single") "single" "double"))
           (ci-wrong s op x (if (repl-contains op "single") "single-float" "double-float")))
          ((begins op "%unary-truncate/") (cn-kernel-truncate s x))
          (scale (if (dl-number? y) (cn-scale-float s x y) (ci-wrong s op y "integer")))
          ((cn-special? x) (cn-invalid s op))
          ((begins op "integer-decode-") (cn-decompose x true))
          (else (cn-decode x)))))

(defun cn-install-bignum-floats ((s node)) unit
  (let ((pkg (ci-new-pkg s "sb-bignum")))
    (each (read-all "bignum-to-single-float bignum-to-double-float
             %unary-truncate-single-float-to-bignum %unary-truncate-double-float-to-bignum
             unary-truncate-single-float-to-bignum unary-truncate-double-float-to-bignum
             unary-truncate-single-float-to-bignum-div unary-truncate-double-float-to-bignum-div")
      (lambda ((name node)) unit
        (let ((key (ci-key (ci-export-name pkg (tag name)))))
          (ci-put (at s 18) key (one "float-bignum" name)) (progn0))))))
(defun cn-box-integer-result ((v node)) node
  (if (= (tag v) "values")
    (two "values" (sx-integer (at v 0)) (at v 1))
    (sx-integer v)))
(defun cn-bignum-call ((s node) (op str) (args node) (x node) (y node) (z node)) node
  (let ((kind (if (repl-contains op "single") "single" "double"))
        (divide (repl-contains op "-div")))
    (cond ((/= (size args) (if divide 3 1)) (ci-bad s op))
          ((begins op "bignum-to-")
           (if (and (dl-number? x) (not (sx-fixnum? x))) (cn-bignum-float s x kind)
             (ci-wrong s op x "bignum")))
          ((or (/= (tag x) kind) (and divide (or (/= (tag y) kind) (/= (tag z) kind)))) (ci-type-error s op))
          ((cn-special? x) (cn-invalid s "truncate"))
          ((not (cn-outside-fixnum x)) (ci-type-error s op))
          (divide (cn-box-integer-result (cn-truncate-bignum-div s x y z)))
          (else (cn-box-integer-result (cn-truncate-bignum s x (not (begins op "%"))))))))
