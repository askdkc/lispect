; SBCL 2.6.11 src/compiler/arm64/c-call.lisp, threaded Darwin target.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; The live ranges from DESTROYED-C-REGISTERS cover :EVAL through
; :RESULT. Each temporary contributes a read followed by a write.
(defun co64-temps () node
  (let ((temps (node "vector")))
    (fold (i 0 32) (k 0) (push! temps (iv-num (ve-temp 25 (iv-num (- 31 i))))) k)
    (fold (i 0 19) (k 0) (push! temps (iv-num (ve-temp 4 (iv-num (- 18 i))))) k)
    (push! temps (iv-num (ve-temp 4 (iv-num 22))))
    (push! temps (iv-num (ve-temp 4 (iv-num 20))))
    (push! temps (iv-num (ve-temp 1 (iv-num 2))))
    (push! temps (iv-num (ve-temp 4 (iv-num 19))))
    (push! temps (iv-num (ve-temp 23 (iv-num 30)))) temps))
(defun co64-order ((named bool)) node
  (let* ((temps (if named 2 3)) (refs (node "vector")))
    (each (read-all "103 105 107 111") (lambda ((idx node)) unit (push! refs (iv-num (+ temps (pos idx))))))
    (unless named (push! refs (iv-num 0)))
    (push! refs (iv-num (+ temps 109))) (push! refs (iv-num (- temps 2)))
    (fold (i 0 51) (k 0) (push! refs (iv-num (+ temps 1 (* 2 i)))) k)
    (fold (i 0 51) (k 0) (push! refs (iv-num (+ temps (* 2 i)))) k)
    (push! refs (iv-num (+ temps 108))) (push! refs (iv-num (- temps 1)))
    (each (read-all "102 104 106 110") (lambda ((idx node)) unit (push! refs (iv-num (+ temps (pos idx))))))
    refs))
(defun co64-pair ((a i64) (b i64) (base i64) (slot i64)) i64
  (+ 2835349504 (shl (logand slot 127) 15) (shl b 10) (shl base 5) a))
(defun co64-enter () node
  (two "words" (iv-num (co64-pair 29 22 27 0)) (iv-num (co64-pair 27 20 21 33))))
(defun co64-leave () node
  (let ((out (node "words")))
    ; X19, X20 and X22 are preserved across the C call.
    (fold (i 10 18) (k 0) (push! out (iv-num (+ 3531603968 i))) k)
    (push! out (iv-num (+ 4177526784 (shl 34 10) (shl 21 5) 31))) out))
