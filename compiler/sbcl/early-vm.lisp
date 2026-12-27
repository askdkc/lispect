; SBCL 2.6.11 src/compiler/generic/early-vm.lisp and arm64/parms.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Darwin ARM64 has one fixnum tag bit. The sign is not a payload bit.
(defun sv-constants ((define (fn (str i64) unit))) unit
  (let* ((bits 64) (byte-bits 8) (bytes-per-word (/ bits byte-bits))
         (low (cn-word-length (- (* 2 bytes-per-word) 1))) (wide 8)
         (tag-bits 1) (fixnum-bits (- bits tag-bits)))
    (funcall define "n-byte-bits" byte-bits)
    (funcall define "n-word-bits" bits)
    (funcall define "n-machine-word-bits" bits)
    (funcall define "n-lowtag-bits" low)
    (funcall define "lowtag-mask" (- (shl 1 low) 1))
    (funcall define "lowtag-limit" (shl 1 low))
    (funcall define "n-fixnum-tag-bits" tag-bits)
    (funcall define "fixnum-tag-mask" (- (shl 1 tag-bits) 1))
    (funcall define "n-fixnum-bits" fixnum-bits)
    (funcall define "n-positive-fixnum-bits" (- fixnum-bits 1))
    (funcall define "word-shift" (- (cn-word-length bytes-per-word) 1))
    (funcall define "n-word-bytes" bytes-per-word)
    (funcall define "n-machine-word-bytes" bytes-per-word)
    (funcall define "n-widetag-bits" wide)
    (funcall define "widetag-mask" (- (shl 1 wide) 1))
    (funcall define "character-widetag" 81)
    (funcall define "instance-data-start" 1)
    (funcall define "short-header-max-words" 32767)))
(defun sv-exact-limits ((define (fn (str i64) unit)) (kind str)) unit
  (let ((magnitude (shl 1 (cn-format-digits kind))))
    (funcall define (cat3 "most-positive-exactly-" kind "-float-integer") magnitude)
    (funcall define (cat3 "most-negative-exactly-" kind "-float-integer") (- magnitude))))
