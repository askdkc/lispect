(defun square (x)
  (* x x))

(format t "~S~%" (mapcar #'square '(6 3037000500)))
