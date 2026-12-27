; SBCL 2.6.11 src/compiler/arm64/cell.lisp raw instance accessors.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun rs64-base ((kind str)) i64
  (cond ((ci-has " word signed-word " kind) 4160749568)
        ((= kind "single") 3154116608)
        ((ci-has " double complex-single " kind) 4227858432)
        ((= kind "complex-double") 1015021568)
        (else -1)))
(defun rs64-access ((kind str) (load bool) (object i64) (reg i64) (index i64) (slot node) (tmp i64)) node
  (let* ((code (+ (rs64-base kind) (if load 4194304 0) (shl object 5) reg))
         (offset (if (found slot) (+ 5 (* (pos slot) 8)) 0)))
    (if (and (found slot) (<= offset 255))
      (one "words" (iv-num (+ code (shl offset 12))))
      (let ((out (if (found slot) (mv-wide tmp offset false)
                    (two "words" (iv-num (ch64-shift tmp index 2 false))
                                 (iv-num (+ 2432696320 (shl 5 10) (shl tmp 5) tmp))))))
        (add out (iv-num (+ code 2123776 (shl tmp 16))))))))
