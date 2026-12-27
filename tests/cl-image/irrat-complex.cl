(let ((z #c(0.3d0 -0.2d0)))
  (dolist (op '(sin cos tan sinh cosh tanh asin acos atan asinh acosh atanh exp phase cis))
    (let ((v (funcall op (if (eq op 'cis) (realpart z) z))))
      (format t "~A ~A ~A~%" op (sb-kernel:double-float-bits (realpart v))
                               (sb-kernel:double-float-bits (imagpart v))))))
t
