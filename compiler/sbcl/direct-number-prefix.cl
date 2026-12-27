(in-package "LISPECT-XC-PRINT")
(import 'cl:fixnum "SB-XC")
(export 'cl:fixnum "SB-XC")
(defun fixnump (x) (typep x 'fixnum))
(import '(sb-kernel::float-sign-bit-set-p sb-ext::float-infinity-p sb-ext::float-nan-p))
; Reuse the image's scaled complex square root. A real argument to
; SBCL COMPLEX-SQRT has an implicit positive imaginary zero.
(defun complex-sqrt (z)
  (let ((value (sqrt (complex (float (realpart z) 1d0) (float (imagpart z) 1d0)))))
    (coerce-to-complex-type (realpart value) (imagpart value) z)))

(import 'sb-kernel::make-double-float)
; SBCL src/code/irrat.lisp CSSQS. The Lispect image has software
; floating-point modes. Scale before squaring instead of inspecting
; hardware sticky bits after a possible overflow.
(defun cssqs (z)
  (let* ((x (float (realpart z) 1d0))
         (y (float (imagpart z) 1d0))
         (largest (max (abs x) (abs y)))
         (e (if (zerop largest) 0 (nth-value 1 (decode-float largest))))
         (k (if (<= -510 e 510) 0 e)))
    (values (+ (* (scale-float x (- k)) (scale-float x (- k)))
               (* (scale-float y (- k)) (scale-float y (- k))))
            k)))
