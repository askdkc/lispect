; SBCL 2.6.11 src/compiler/generic/{static-syms,parms,vm-macs,objdef}
; and arm64/{parms,vm}.lisp. CMUCL, Carnegie Mellon University,
; public domain. See COPYING and CREDITS.
; Threaded Darwin ARM64, without linkage-space or immobile-space.
; Keep the package-qualified keys in Genesis order, including T at zero.
(defun vm64-static-symbols () node
  (read-all "t sb-vm::*current-catch-block* sb-vm::*current-unwind-protect-block*
    sb-vm::*immobile-codeblob-tree* sb-vm::*immobile-codeblob-vector*
    sb-vm::*dynspace-codeblob-tree* sb-vm::*linkage-name-map*
    sb-impl::**finalizer-store** sb-impl::*finalizer-rehashlist*
    sb-impl::*finalizers-triggered* sb-impl::*run-gc-hooks* sb-thread::*starting-threads*
    sb-vm::*free-tls-index* sb-vm::*tls-symbol-map* sb-kernel::*gc-epoch*
    sb-kernel::%%data-vector-reffers%% sb-vm::%%data-vector-reffers/check-bounds%%
    sb-kernel::%%data-vector-setters%% sb-vm::%%data-vector-setters/check-bounds%%"))
(defun vm64-static-functions () node
  (read-all "sb-kernel::two-arg-+ sb-kernel::two-arg-- sb-kernel::two-arg-* sb-kernel::two-arg-/
    sb-kernel::two-arg-< sb-kernel::two-arg-> sb-kernel::two-arg-= eql sb-kernel::%negate
    length error format equalp sb-c::check-ds-list sb-c::check-ds-list/&rest write-string write-char princ
    sb-kernel::hairy-data-vector-set sb-kernel::hairy-data-vector-ref sb-kernel::vector-hairy-data-vector-set
    sb-kernel::vector-hairy-data-vector-ref sb-kernel::hairy-data-vector-set/check-bounds
    sb-kernel::hairy-data-vector-ref/check-bounds sb-kernel::vector-hairy-data-vector-set/check-bounds
    sb-kernel::vector-hairy-data-vector-ref/check-bounds sb-kernel::%ldb sb-kernel::vector-unsigned-byte-8-p"))
(defun vm64-static-index ((names node)) node
  (let ((table (ci-table 63)))
    (fold (i 0 (size names)) (k 0) (ci-put table (get names i) (iv-num i)) 0)
    table))
(defun vm64-pad ((words i64)) i64 (logand (+ (shl words 3) 15) -16))
(defun vm64-tail-offset ((count i64)) i64
  (let* ((symbol-size 6) (nil-value (+ 16 7)) (nil-slots (- (- nil-value 7) 8))
         (nil-words (+ 2 (/ (vm64-pad (- symbol-size 1)) 8)))
         (start (+ nil-slots (* 8 (- nil-words 1)))))
    (- (logior 3 (+ (* count (vm64-pad symbol-size)) start)) nil-value)))
(defun vm64-static-offset ((tail i64) (index i64) (fun bool)) i64
  (let ((base (+ (+ (* index (vm64-pad 4)) tail) (+ (vm64-pad (+ 1 2)) (- 15 3)))))
    (if fun (+ (- base 15) (* 3 8)) base)))
(defun vm64-static-symbol ((table node) (value node)) node
  (cond ((ci-null value) (node "t"))
        ((or (= (tag value) "t") (= (tag value) "sym"))
         (let ((v (ci-get table (ci-key value)))) (if (found v) v (ci-nil))))
        (else (ci-nil))))
; IMMEDIATE-CONSTANT-SC returns a second value only for the wired NIL.
(defun vm64-immediate ((table node) (value node)) node
  (cond ((ci-null value) (two "values" (iv-num 0) (iv-num 26)))
        ((or (sx-fixnum? value) (= (tag value) "char") (dl-truth (vm64-static-symbol table value))) (iv-num 5))
        ((or (dl-float? (dl-realpart value)) (= (tag value) "simd-pack")) (iv-num 24))
        (else (ci-nil))))
